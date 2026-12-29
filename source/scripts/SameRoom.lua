-- Hades co-op online. Licencia MIT.
-- Todos entran siempre a la misma sala, y cada uno conserva la recompensa de su propia puerta.
--
-- Cada uno elige una puerta y espera. Cuando todos eligieron, uno solo decide a que sala van: el que mas lejos
-- llego en su fuga o, si van iguales, el primero de la lista (Friends.lua). Los demas lo ven salir y entran a esa
-- misma sala. "Altura" es cuantas salas llevan juntos: quien se quedo atras alcanza a los otros con su proxima
-- puerta. Nunca sale uno solo: para eso hay que salir de la sala de Steam en el menu online.
-- La fuga tambien empieza de a todos: el que usa la salida de la casa espera a que los otros la usen.
-- Quien murio y esta mirando va solo a donde vaya el amigo que mira.
-- Si unos eligen una tienda y otros no, se separan: cada grupo va a lo suyo y se juntan en la sala siguiente.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local RunEx = ModRequire "../TN_CoopMod/RunEx.lua"
local OwnRun = ModRequire "OwnRun.lua"
local Extras = ModRequire "Extras.lua"
local Friends = ModRequire "Friends.lua"
local Look = ModRequire "Look.lua"
local SharedEnemies = ModRequire "SharedEnemies.lua"
local T = ModRequire "Texts.lua"
local Window = ModRequire "Window.lua"

-- Las mismas marcas que Session en protocol.h
local READY, LEAVING, NEXT_FLIP, EXIT_LEFT, EXIT_RIGHT, FLIPPED = 2, 4, 8, 16, 32, 64
local OWNER, FIGHTING, DEAD, HOME, CHALLENGE = 128, 256, 512, 1024, 2048
local PACT_VALID = 262144
local PACT_FIELDS = {
    { Name = "BossDifficultyShrineUpgrade", Mul = 1, Max = 4, Mod = 8 },
    { Name = "EnemySpeedShrineUpgrade", Mul = 8, Max = 2, Mod = 4 },
    { Name = "EnemyEliteShrineUpgrade", Mul = 32, Max = 2, Mod = 4 },
    { Name = "MinibossCountShrineUpgrade", Mul = 128, Max = 1, Mod = 4 },
    { Name = "EnemyShieldShrineUpgrade", Mul = 512, Max = 2, Mod = 4 },
    { Name = "EnemyHealthShrineUpgrade", Mul = 2048, Max = 2, Mod = 4 },
    { Name = "EnemyDamageShrineUpgrade", Mul = 8192, Max = 5, Mod = 8 },
    { Name = "EnemyCountShrineUpgrade", Mul = 65536, Max = 3, Mod = 4 },
}
local PACT_BY_NAME = {}
for _, field in ipairs(PACT_FIELDS) do
    PACT_BY_NAME[field.Name] = field
end

local HADES, CHARON = "D_Boss01", "CharonFight01"
local SHOPS = { A_Shop01 = true, B_Shop01 = true, C_Shop01 = true }
local SILENCE = 4
local ALONE_AFTER = 12 -- segundos esperando
local ALONE = "Para seguir sin esperar, sal de la sala en el menú online"

local SameRoom = {}

local original = {}
local stopped = false
local pending -- { Door, From, Since }: puerta elegida, esperando
local leaving -- { From, Room, Depth, Flip, Exit }: saliendo
local start -- { From, Since, Going }: use la salida de la casa; Going: ya empieza la fuga
local notice -- texto grande para el jugador, o nil
local revives = {} -- por numero de jugador: cuantas veces lo revivi
local watched -- el amigo al que miro si estoy muerto
local hostPact, pactHost -- niveles de Pacto del anfitrion mientras estoy en una fuga, sin tocar mi partida guardada
local meetup, lastHost, attemptedMeetup, missedHost, hadParty
local presentingUntil = 0 -- animacion de bendicion en curso: no salir hasta que termine

local function HasFlag(flags, flag)
    return math.floor(flags / flag) % 2 == 1
end

-- Por la red llegan numeros: el nombre se busca entre los de este juego.
local function Names(data)
    local byHash
    return function(hash)
        if not byHash then
            byHash = {}
            for name in pairs(data()) do
                byHash[HcoHash(name)] = name
            end
        end
        return byHash[hash]
    end
end
local RoomName = Names(function() return RoomData end)
local EncounterName = Names(function() return EncounterData end)

------------------------------------------------------------------- Donde estoy

-- La sala de mi fuga, o nil en la casa, muerto o con la fuga terminada. Mirando cuenta como estar en la sala.
local function MyRoom()
    local me = CoopPlayers.GetHero(1)
    local room = CurrentRun and CurrentRun.CurrentRoom
    if not room or not me or me.IsDead or CurrentDeathAreaRoom or RunEx.IsRunEnded() or not RoomData[room.Name]
        or not RoomData[GetMapName({})] then
        return nil
    end
    return room
end

local function Depth(room)
    return room.HcoDepth or #(CurrentRun.RoomHistory or {}) + 1
end

-- El final de la historia es de cada uno: ahi no se espera ni se sigue a nadie.
local function IsEnding(name)
    local data = RoomData[name]
    return data ~= nil and (data.RoomSetName == "Surface" or name == "E_Intro" or name == "E_Story01" or name == "Return01")
end

local function IsShared(room)
    return room.Name ~= HADES and room.Name ~= CHARON and not IsEnding(room.Name)
end

------------------------------------------------------------------- Lo que saben los demas de mi

local function PackMyPact()
    local reader = original.GetNumMetaUpgrades or GetNumMetaUpgrades
    if not reader then
        return 0
    end
    local value = PACT_VALID
    for _, field in ipairs(PACT_FIELDS) do
        local level = math.max(0, math.min(field.Max, math.floor(tonumber(reader(field.Name)) or 0)))
        value = value + level * field.Mul
    end
    return value
end

local function UnpackPact(value)
    if not value or math.floor(value / PACT_VALID) % 2 ~= 1 then
        return nil
    end
    local out = {}
    for _, field in ipairs(PACT_FIELDS) do
        out[field.Name] = math.min(field.Max, math.floor(value / field.Mul) % field.Mod)
    end
    return out
end

local function RefreshHostPact()
    if stopped or not Friends.Any() or not MyRoom() or OwnRun.Spectating or Friends.MyOrder == 0 or not Look.Has("SyncPact") then
        hostPact, pactHost = nil, nil
        return
    end
    pactHost = Friends.Best(function(friend)
        local peer = friend.Peer
        return friend.Order == 0 and friend.Connected and peer and peer.InRun and not peer.Dead and not peer.Silent and peer.Pact
    end)
    hostPact = pactHost and UnpackPact(pactHost.Peer.Pact) or nil
end

local function SendVitals(room)
    local me = CoopPlayers.GetHero(1)
    local encounter = leaving and leaving.Room.Encounter or room and room.Encounter
    HcoVitals(OwnRun.Spectating and 0 or me.Health or 0, me.MaxHealth or 0, TableLength(me.LastStands or {}),
        SharedEnemies.MySeed(), encounter and encounter.Name or "", Extras.Of(leaving and leaving.Room or room))
    HcoPact(PackMyPact())
end

local function SendSession(room)
    SendVitals(room)
    if not room then
        HcoSession("", "", 0, 0, (start or CurrentDeathAreaRoom) and HOME + (start and READY or 0) or 0)
        return
    end
    local flags, nextRoom = room.Flipped and FLIPPED or 0, ""
    local challengeActive = room.StartedChallengeEncounter and room.ChallengeEncounter and not room.ChallengeEncounter.Completed
    flags = flags + (SharedEnemies.IsOwner() and OWNER or 0) + (SharedEnemies.IsFighting() and FIGHTING or 0)
        + (OwnRun.Spectating and DEAD or 0) + (challengeActive and CHALLENGE or 0)
    if leaving then
        nextRoom = leaving.Room.Name
        flags = flags + LEAVING + (leaving.Flip and NEXT_FLIP or 0)
        if leaving.Exit then
            flags = flags + (leaving.Exit == "Left" and EXIT_LEFT or EXIT_RIGHT)
        end
    elseif pending then
        nextRoom = pending.Door.Room.Name
        flags = flags + READY
    end
    HcoSession(room.Name, nextRoom, Depth(room), CurrentRun.RunDepthCache or 1, flags)
end

-- Lo ultimo que se supo de ese amigo, o nil.
local function ReadPeer(number)
    local room, nextRoom, depth, runDepth, flags, _, _, _, age = HcoPeer(number)
    if not room then
        return nil
    end
    local peer = {
        InRun = room ~= 0, Room = RoomName(room), Next = RoomName(nextRoom), Depth = depth, RunDepth = runDepth,
        Ready = HasFlag(flags, READY), Leaving = HasFlag(flags, LEAVING), Flipped = HasFlag(flags, FLIPPED),
        NextFlip = HasFlag(flags, NEXT_FLIP), Silent = age > SILENCE * 1000,
        Exit = HasFlag(flags, EXIT_LEFT) and "Left" or HasFlag(flags, EXIT_RIGHT) and "Right" or nil,
        Owner = HasFlag(flags, OWNER), Fighting = HasFlag(flags, FIGHTING), Dead = HasFlag(flags, DEAD),
        Home = HasFlag(flags, HOME), Challenge = HasFlag(flags, CHALLENGE),
    }
    local health, maxHealth, lastStands, revivesDone, _, encounter, extras = HcoPeerVitals(number)
    if health then
        peer.Health, peer.MaxHealth, peer.LastStands, peer.Revives = health, maxHealth, lastStands, revivesDone
        peer.Fight, peer.Extras = EncounterName(encounter), extras
    end
    local pact = HcoPeerPact(number)
    if pact then
        peer.Pact = pact
    end
    return peer
end

local function ReadPeers()
    for _, friend in ipairs(Friends.All()) do
        friend.Peer = ReadPeer(friend.Number)
        friend.DeadSince = friend.Peer and friend.Peer.Dead and (friend.DeadSince or HcoTime()) or nil
    end
end

------------------------------------------------------------------- Que sala toca

-- Hacia que lado sale el personaje por esa puerta: el juego lo calcula igual, pero mas tarde.
local function ExitDirection(door)
    local exits = GetIdsByType({ Name = "HeroExit" })
    local exit = door.ObjectId and not IsEmpty(exits)
        and GetClosest({ Id = door.ObjectId, DestinationIds = exits, Distance = 600 }) or 0
    if not exit or exit <= 0 then
        return nil
    end
    local angle = GetAngleBetween({ Id = door.ObjectId, DestinationId = exit })
    return (angle < 90 or angle > 270) and "Right" or "Left"
end

local function HasSide(room)
    return room.EntranceDirection ~= nil and room.EntranceDirection ~= "LeftRight"
end

local function ChooseFlip(room, exit)
    if exit and HasSide(room) then
        return room.EntranceDirection ~= exit
    end
    return RandomChance(room.FlipHorizontalChance or 0.5)
end

-- La recompensa de mi puerta sirve en la otra sala, salvo que esa sala tenga una fija (tiendas,
-- jefes, historia) o que no admita ese tipo.
local function KeepsReward(room, mine)
    local data, reward = RoomData[mine.Name] or {}, mine.ChosenRewardType
    if not reward or data.ForcedReward or data.NoReward or data.ForcedRewardStore == "Secrets" then
        return false
    end
    if room.NoReward or room.ForcedReward or room.ForcedRewards or room.FirstClearRewardStore
        or (room.ForcedRewardStore and room.ForcedRewardStore ~= mine.RewardStoreName)
        or (room.EligibleRewards and not Contains(room.EligibleRewards, reward))
        or (room.IneligibleRewards and Contains(room.IneligibleRewards, reward)) then
        return false
    end
    return reward ~= "Devotion" or room.DevotionEncounters ~= nil
end

local function BuildRoom(name, mine)
    local data = RoomData[name]
    local room
    if KeepsReward(data, mine) then
        room = CreateRoom(data, { SkipChooseReward = true, SkipChooseEncounter = true })
        room.ChosenRewardType, room.ForceLootName = mine.ChosenRewardType, mine.ForceLootName
        room.RewardStoreName, room.RewardOverrides = mine.RewardStoreName, mine.RewardOverrides
        room.UseOptionalOverrides = mine.UseOptionalOverrides
        if room.ChosenRewardType == "Devotion" then
            SetupRoomReward(CurrentRun, room, {})
        end
    else
        local store
        if not data.ForcedRewardStore and not data.FirstClearRewardStore and CurrentRun.RewardStores
            and CurrentRun.RewardStores[mine.RewardStoreName or ""] and mine.RewardStoreName ~= "Secrets" then
            store = mine.RewardStoreName
        end
        room = CreateRoom(data, { SkipChooseEncounter = true, RewardStoreName = store })
    end
    return room
end

local function UseEncounter(room, name)
    room.Encounter = SetupEncounter(EncounterData[name], room)
    RecordEncounter(CurrentRun, room.Encounter)
end

-- La pelea se elige antes de salir, para que sea la misma en todos. wanted es la que eligio el que decide, o
-- nil si elijo yo. La prueba de dos dioses depende de la recompensa: esa es de cada uno.
local function ChooseFight(room, wanted)
    local legal = room.LegalEncounters or {}
    if room.ChosenRewardType == "Devotion" then
        wanted = nil
    end
    -- El 10mo escape (BossHadesPeaceful) depende de la historia de cada partida: nunca se impone ni se pisa.
    if room.Name == HADES and (wanted == "BossHadesPeaceful"
        or (EncounterData.BossHadesPeaceful and IsEncounterEligible(CurrentRun, room, EncounterData.BossHadesPeaceful))) then
        wanted = nil
    end
    if wanted and Contains(legal, wanted) and not (room.Encounter and room.Encounter.Name == wanted) then
        UseEncounter(room, wanted)
    end
    if room.Encounter then
        return
    end
    for _, name in pairs(legal) do
        if EncounterData[name] and IsEncounterEligible(CurrentRun, room, EncounterData[name]) then
            return -- la elige el juego al salir
        end
    end
    -- Mi partida puede no cumplir los requisitos de esa sala (por ejemplo, un jefe que todavia no
    -- conozco). El juego no encontraria que poner adentro: se usa el primero de su lista.
    for _, name in ipairs(legal) do
        if EncounterData[name] then
            UseEncounter(room, name)
            return
        end
    end
end

-- Una de las dos puertas es una tienda y la otra no: cada uno va a la suya.
local function Splits(mine, theirs)
    return theirs ~= nil and (SHOPS[mine] ~= SHOPS[theirs] or not Extras.RoomUnlocked(RoomData[theirs]))
end

-- Quien elige la sala: siempre da lo mismo en todos los PC.
local function Leads(a, b)
    if a.RunDepth ~= b.RunDepth then
        return a.RunDepth > b.RunDepth
    end
    return a.Order < b.Order
end

local function Rank(friend)
    return { RunDepth = friend.Peer.RunDepth, Order = friend.Order }
end

-- El que elige entre esos amigos, o nil si no hay ninguno.
local function Leader(friends)
    local best
    for _, friend in ipairs(friends) do
        if not best or Leads(Rank(friend), Rank(best)) then
            best = friend
        end
    end
    return best
end

local function Filter(friends, accept)
    local out = {}
    for _, friend in ipairs(friends) do
        if accept(friend.Peer, friend) then
            table.insert(out, friend)
        end
    end
    return out
end

-- A la sala donde ese amigo ya esta, o a la que esta yendo.
local function ToRoomOf(peer)
    return { Name = peer.Room, Depth = peer.Depth, Flip = peer.Flipped, Fight = peer.Fight, Extras = peer.Extras }
end
local function ToNextOf(peer)
    return { Name = peer.Next, Depth = peer.Depth + 1, Flip = peer.NextFlip, Exit = peer.Exit, Fight = peer.Fight, Extras = peer.Extras }
end

-- Hay amigos mas adelante: los alcanzo. nil sin motivo: estan en su tienda y yo no voy (o al reves).
local function CatchUp(ahead, depth, mine)
    local alive = Filter(ahead, function(peer) return not peer.Dead end)
    ahead = alive[1] and alive or ahead
    local reachable = Filter(ahead, function(peer) return peer.Room ~= CHARON end)
    if not reachable[1] then
        return nil, T("%s está peleando con Caronte", ahead[1].Name)
    end
    local top = 0
    for _, friend in ipairs(reachable) do
        top = math.max(top, friend.Peer.Depth)
    end
    local there = Filter(reachable, function(peer) return peer.Depth == top end)
    local same = Filter(there, function(peer) return not Splits(mine, peer.Room) end)
    if not same[1] and top == depth + 1 then
        return nil
    end
    local plan = ToRoomOf(Leader(same[1] and same or there).Peer)
    if plan.Name and not Extras.RoomUnlocked(RoomData[plan.Name]) then
        return { Depth = plan.Depth }
    end
    if not plan.Name then
        plan.Depth = depth + 1
    end
    return plan
end

-- Devuelve el plan de salida, o nil y el motivo de la espera.
-- Plan: Name = sala (nil: la de mi puerta), Depth = altura a la que llego; Flip, Exit, Fight y Extras si ya estan decididos.
local function Decide(room, door)
    local depth, mine = Depth(room), door.Room.Name
    if IsEnding(mine) then
        return { Depth = depth + 1 }
    end
    for _, friend in ipairs(Friends.All()) do
        if not friend.Peer then
            return nil, T("Conectando con %s", friend.Name)
        elseif not friend.Peer.InRun then
            return nil, depth > 1 and T("%s está en la casa: cuando salga viene a tu sala", friend.Name) or T("%s todavía no empezó su fuga", friend.Name)
        end
    end
    local playing = Filter(Friends.All(), function(peer) return not IsEnding(peer.Room) end)
    local ahead = Filter(playing, function(peer) return peer.Depth > depth end)
    if ahead[1] then
        local plan, reason = CatchUp(ahead, depth, mine)
        if plan or reason then
            return plan, reason
        end
    end
    -- Los que murieron vienen detras de quien miran: no se los espera.
    local alive = Filter(playing, function(peer) return not peer.Dead end)
    local behind = Filter(alive, function(peer) return peer.Depth < depth end)
    if behind[1] then
        return nil, T("%s viene más atrás", behind[1].Name)
    end
    local here = Filter(alive, function(peer) return peer.Depth == depth end)
    local gone = Leader(Filter(here, function(peer) return peer.Leaving and not Splits(mine, peer.Next) end))
    if gone then
        return ToNextOf(gone.Peer)
    end
    for _, friend in ipairs(here) do
        if not friend.Peer.Ready and not friend.Peer.Leaving then
            return nil, friend.Peer.Silent and T("%s está en pausa o cargando", friend.Name) or T("Esperando a que %s elija su puerta", friend.Name)
        end
    end
    local group = Filter(here, function(peer) return not peer.Leaving and not Splits(mine, peer.Next) end)
    local leader = Leader(group)
    if leader and Leads(Rank(leader), { RunDepth = CurrentRun.RunDepthCache or 1, Order = Friends.MyOrder }) then
        return nil, T("Saliendo con %s", leader.Name)
    end
    -- La puerta de Hades solo se abre para quien encontro la llave: esa gana siempre.
    local hades = Filter(group, function(peer) return peer.Next == HADES end)
    return { Name = hades[1] and HADES or nil, Depth = depth + 1 }
end

------------------------------------------------------------------- Salir

-- En un menu, un dialogo o una animacion no se puede sacar al personaje de la sala.
local function CanLeaveNow()
    if HcoTime() < presentingUntil then
        return false
    end
    if Window.IsOpen() then
        Window.Dismiss() -- los nuestros no hacen falta cerrarlos a mano
    end
    return IsEmpty(ActiveScreens) and IsInputAllowed({})
end

local function StartTrip(room, plan)
    local ok, message = pcall(function()
        ChooseFight(room, plan.Fight)
        if not room.Encounter then
            room.Encounter = ChooseEncounter(CurrentRun, room)
            RecordEncounter(CurrentRun, room.Encounter)
        end
    end)
    if not ok then
        HcoLog("ERROR: no se pudo elegir la pelea de " .. room.Name .. ": " .. tostring(message))
    end
    ok, message = pcall(function()
        Extras.Apply(room, (plan.Extras or 0) ~= 0 and plan.Extras or Extras.Choose(room))
    end)
    if not ok then
        HcoLog("ERROR: no se pudo elegir lo que hay en " .. room.Name .. ": " .. tostring(message))
    end
    local trip = { From = CurrentRun.CurrentRoom, Room = room, Depth = plan.Depth, Flip = plan.Flip, Exit = plan.Exit }
    leaving, pending, notice = trip, nil, nil
    HcoLog(string.format("Salida: %s -> %s altura=%d premio=%s pelea=%s extras=%d", trip.From.Name, room.Name, trip.Depth,
        tostring(room.ChosenRewardType), tostring(room.Encounter and room.Encounter.Name), Extras.Of(room)))
    return trip
end

local function Go(door, plan)
    local mine = door.Room
    if plan.Name and not Extras.RoomUnlocked(RoomData[plan.Name]) then
        plan = { Depth = plan.Depth }
    end
    if plan.Name and plan.Name ~= mine.Name then
        local ok, result = pcall(BuildRoom, plan.Name, mine)
        if ok then
            door.Room = result
            -- El precio era por la sala de esa puerta, y no voy ahi.
            door.Cost, door.HealthCost, door.DoorDepthSkip, door.DoorBiomeSkip = nil, nil, nil, nil
        else
            HcoLog("ERROR: no se pudo preparar la sala " .. plan.Name .. ": " .. tostring(result))
            plan.Flip, plan.Exit = nil, nil
        end
    end
    if plan.Flip == nil then
        local ok, exit = pcall(ExitDirection, door)
        plan.Exit = ok and exit or nil
        plan.Flip = ChooseFlip(door.Room, plan.Exit)
    end
    local trip = StartTrip(door.Room, plan)
    thread(function()
        original.AttemptUseDoor(door)
        if leaving == trip and not trip.Started then
            leaving = nil -- el juego no dejo salir
        end
    end)
end

-- Por que todavia no puedo empezar mi fuga, o nil si ya puedo. Si alguien ya esta en una, lo alcanzo.
local function WhyWait()
    if stopped then
        return nil
    end
    local reason
    for _, friend in ipairs(Friends.All()) do
        local peer, name = friend.Peer, friend.Name
        if peer and peer.InRun then
            return nil
        elseif not (peer and peer.Home and peer.Ready) then
            reason = reason or not peer and T("Conectando con %s", name) or peer.Silent and T("%s está en pausa o cargando", name)
                or peer.Home and T("Esperando a que %s salga contigo", name) or T("Esperando a que %s llegue a la casa", name)
        end
    end
    return reason
end

-- La salida de la casa, o el boton que empieza la fuga en el pacto de castigo.
local function LeaveHouse()
    if stopped or not Friends.Any() or not CurrentDeathAreaRoom then
        return original.StartOver()
    elseif start then
        return
    end
    start = { From = CurrentDeathAreaRoom, Since = HcoTime() }
    HcoLog("Listo para empezar la fuga")
    PlaySound({ Name = "/Leftovers/Menu Sounds/TextReveal2" })
end

local function CanWatch(peer)
    return peer ~= nil and peer.InRun and not peer.Dead
end

-- El amigo al que miro mientras estoy muerto: siempre el mismo, hasta que se vaya o muera.
function SameRoom.Watched()
    if not watched or Friends.Get(watched.Number) ~= watched or not CanWatch(watched.Peer) then
        watched = Friends.Best(function(friend) return CanWatch(friend.Peer) and friend.Here end)
            or Friends.Best(function(friend) return CanWatch(friend.Peer) end)
    end
    return watched
end

-- Muerto no hay puerta que usar: me lleva el amigo que miro.
local function FollowFriend(room)
    local friend = SameRoom.Watched()
    if not friend then
        return
    end
    local peer, depth, plan = friend.Peer, Depth(room), nil
    if peer.Depth > depth then
        plan = ToRoomOf(peer)
    elseif peer.Depth == depth and peer.Leaving then
        plan = ToNextOf(peer)
    end
    if not plan or not plan.Name or plan.Name == CHARON or IsEnding(plan.Name) or not CanLeaveNow()
        or not Extras.RoomUnlocked(RoomData[plan.Name]) then
        return
    end
    local target = BuildRoom(plan.Name, {})
    if Extras.HasShop(plan.Extras) then
        target.ChosenRewardType = "Shop" -- la sala antes de cada jefe puede ser tienda o no: si me reviven ahi, que este
    elseif target.ChosenRewardType == "Devotion" then
        target.ChosenRewardType = "Boon" -- no hay quien elija entre los dos dioses
    end
    local door = { Room = target }
    for id in pairs(OfferedExitDoors or {}) do
        door.ObjectId = id
    end
    if not door.ObjectId then
        room.CloseDoorsOnUse = nil
    end
    room.ExitFunctionName = "HcoWatchingExit"
    StartTrip(target, plan)
    thread(LeaveRoom, CurrentRun, door)
end

-- Salida sin caminar hasta la puerta. El juego la busca por su nombre.
function HcoWatchingExit(run)
    AddInputBlock({ Name = "LeaveRoomPresentation" })
    HideCombatUI()
    LeaveRoomAudio(run, { ExitVoiceLines = {} })
    FullScreenFadeOutAnimation(run.CurrentRoom.FadeOutAnimation)
    ShowInterMapComponents()
    AllowShout = false
    RemoveInputBlock({ Name = "LeaveRoomPresentation" })
end

-- Se conserva el equipo y la historia local. Alcanzar al anfitrion es una
-- transicion del juego, nunca cargar ni copiar su partida.
local function RejoinRoom(room)
    if not Friends.Any() and lastHost then
        meetup, attemptedMeetup, missedHost = true, nil, true
    end
    if stopped or leaving or OwnRun.Spectating or Friends.MyOrder == 0 then
        return
    end
    local host = Friends.Best(function(friend) return friend.Order == 0 end)
    if not host or not host.Connected or not host.Peer or host.Peer.Silent then
        if lastHost and not missedHost then meetup, attemptedMeetup, missedHost = true, nil, true end
        return
    end
    if lastHost ~= host then
        meetup, attemptedMeetup = lastHost ~= nil or hadParty or (room ~= nil and Depth(room) > 1), nil
        lastHost = host
    end
    if missedHost then meetup, missedHost = true, nil end
    hadParty = true
    local peer = host.Peer
    if not room or not meetup or not peer.InRun or peer.Leaving or peer.Dead or not peer.Room
        or IsEnding(peer.Room) or IsEnding(room.Name) or peer.Room == CHARON or room.Name == CHARON
        or not Extras.RoomUnlocked(RoomData[peer.Room])
        or (peer.Room == HADES and peer.Fight == "BossHadesPeaceful") or peer.Depth < Depth(room) then
        return
    end
    if peer.Room == room.Name and peer.Depth == Depth(room) and peer.Flipped == (room.Flipped == true) then
        meetup = false
        return
    end
    if not CanLeaveNow() or not (peer.Depth > Depth(room) or peer.Owner) then return end
    local attempt = peer.Room .. ":" .. peer.Depth .. ":" .. tostring(peer.Flipped)
    if attemptedMeetup == attempt then return end
    attemptedMeetup = attempt
    local ok, target = pcall(BuildRoom, peer.Room, {})
    if not ok then
        HcoLog("ERROR reconexion: " .. tostring(target))
        return
    end
    local door = { Room = target, ExitFunctionName = "HcoWatchingExit" }
    local trip = StartTrip(target, ToRoomOf(peer))
    meetup = false
    thread(function()
        local closeDoors, exit = room.CloseDoorsOnUse, room.ExitFunctionName
        room.CloseDoorsOnUse, room.ExitFunctionName = nil, "HcoWatchingExit"
        local success, message = pcall(LeaveRoom, CurrentRun, door)
        room.CloseDoorsOnUse, room.ExitFunctionName = closeDoors, exit
        if not success then
            HcoLog("ERROR reconexion: " .. tostring(message))
            if leaving == trip then leaving = nil end
        elseif leaving == trip and not trip.Started then
            leaving = nil
        end
    end)
end

local function Update()
    local room = MyRoom()
    if leaving and (not room or leaving.From ~= room) then
        leaving = nil -- ya llegue
    end
    if pending and (not room or OwnRun.Spectating or pending.From ~= room or not pending.Door.ReadyToUse) then
        pending = nil
    end
    if start and (room or (CurrentDeathAreaRoom and CurrentDeathAreaRoom ~= start.From)) then
        start = nil -- ya empezo, o me fui a otra parte de la casa
    end
    notice = nil
    if start and not start.Going then
        notice = WhyWait()
        if not notice and CanLeaveNow() then
            HcoLog("Empieza la fuga")
            start.Going = true
            thread(original.StartOver)
        elseif not notice then
            notice = not IsEmpty(ActiveScreens) and T("Cierra el menú para salir") or T("Saliendo")
        end
    end
    RejoinRoom(room)
    if OwnRun.Spectating and room and not leaving and not stopped then
        FollowFriend(room)
    end
    if pending and not leaving then
        local plan, reason = Decide(room, pending.Door)
        if plan and CanLeaveNow() then
            Go(pending.Door, plan)
        elseif plan then
            notice = not IsEmpty(ActiveScreens) and T("Cierra el menú para salir") or T("Saliendo")
        else
            notice = reason
        end
    end
    return room
end

local function UseDoor(door)
    local room = MyRoom()
    if (leaving or OwnRun.Spectating) and not stopped then
        return
    end
    -- Lo que el juego no dejaria usar, que lo explique el juego.
    if stopped or not room or not Friends.Any() or not IsShared(room) or not door or not door.Room or IsEnding(door.Room.Name) or not door.ReadyToUse
        or not CheckRoomExitsReady(room) or CheckSpecialDoorRequirement(door) ~= nil
        or (room.SellTraitShrineUpgrade and room.SellTraitShop ~= nil and GetNumMetaUpgrades("ForceSellShrineUpgrade") > 0
            and not room.SoldTrait and not IsEmpty(room.SellOptions)) then
        return original.AttemptUseDoor(door)
    end
    if pending and pending.Door == door then
        return -- ya esta elegida: se sale de a todos
    end
    pending = { Door = door, From = room, Since = pending and pending.Since or HcoTime() }
    PlaySound({ Name = "/Leftovers/Menu Sounds/TextReveal2" })
    ReadPeers()
    Update()
end

-- El juego decide el espejo de la sala siguiente segun mi puerta. Aqui se cambia por el acordado.
local function AgreeOnFlip()
    local trip = leaving
    if not trip or not trip.Started or trip.From ~= CurrentRun.CurrentRoom then
        return
    end
    local from, to = trip.From, trip.Room
    from.ExitDirection = trip.Exit
    if from.ExitDirection and HasSide(to) and (to.EntranceDirection ~= from.ExitDirection) ~= trip.Flip then
        from.ExitDirection = nil
    end
    if from.ExitDirection == nil or not HasSide(to) then
        to.FlipHorizontalChance = trip.Flip and 2 or -1 -- siempre o nunca
    end
end

------------------------------------------------------------------- Para los demas archivos

-- En cada cuadro, antes de enviar.
local function SyncChallengeSwitch(room)
    if not room or stopped or leaving or OwnRun.Spectating or room.StartedChallengeEncounter or room.HcoChallengeTriggered then
        return
    end
    local sw = room.ChallengeSwitch
    if not sw or not sw.ObjectId or not StartChallengeEncounter then
        return
    end
    local depth = Depth(room)
    for _, friend in ipairs(Friends.All()) do
        local peer = friend.Peer
        if peer and peer.InRun and peer.Challenge and peer.Room == room.Name and peer.Depth == depth then
            room.HcoChallengeTriggered = true
            thread(StartChallengeEncounter, sw)
            return
        end
    end
end

function SameRoom.Frame()
    ReadPeers()
    RefreshHostPact()
    local room = Update()
    SyncChallengeSwitch(room)
    SendSession(room)
end

-- El mismo mapa en espejo es otro lugar: las posiciones no coinciden.
function SameRoom.Place(map)
    local room = CurrentRun and CurrentRun.CurrentRoom
    return room and room.Name == map and room.Flipped and map .. "/espejo" or map
end

-- Donde se comparten los enemigos, para SharedEnemies.lua. false: aqui no (Caronte y el final son de
-- cada uno). nil: todavia no se sabe.
function SameRoom.IsEnding(name)
    local target = name or (CurrentRun and CurrentRun.CurrentRoom and CurrentRun.CurrentRoom.Name) or tostring(GetMapName({}))
    return IsEnding(target)
end

function SameRoom.Reset()
    hostPact, pactHost = nil, nil
    presentingUntil = 0
end

function SameRoom.Fight(place)
    local room = MyRoom()
    if not Friends.Any() or stopped or (room and (room.Name == CHARON or IsEnding(room.Name)
        or (room.Encounter and room.Encounter.Name == "BossHadesPeaceful"))) then
        return false
    elseif not room then
        return nil
    end
    return { Place = place, Depth = Depth(room) }
end

function SameRoom.Depth(room)
    return Depth(room)
end

-- Mi sala, si estoy vivo en una fuga y no me estoy yendo.
function SameRoom.Room()
    return not stopped and not leaving and not OwnRun.Spectating and MyRoom() or nil
end

function SameRoom.InRoom()
    return MyRoom() ~= nil
end

function SameRoom.IsLeaving()
    return leaving ~= nil
end

-- Si muero ahora, algun amigo puede seguir y yo mirarlo.
function SameRoom.FriendGoesOn()
    local room = MyRoom()
    return room ~= nil and not stopped and room.Name ~= CHARON and not IsEnding(room.Name)
        and Friends.Best(function(friend) return friend.Connected and CanWatch(friend.Peer) and not IsEnding(friend.Peer.Room) end) ~= nil
end

-- La sala con la fuente, despues del jefe de cada zona.
function SameRoom.IsAfterBoss(name)
    return name ~= nil and string.find(name, "_PostBoss", 1, true) ~= nil
end

-- El amigo que lleva mas tiempo muerto, o nil.
function SameRoom.DeadFriend()
    local first
    for _, friend in ipairs(Friends.All()) do
        if friend.Peer and friend.Peer.InRun and friend.Peer.Dead and (not first or friend.DeadSince < first.DeadSince) then
            first = friend
        end
    end
    return first
end

-- Le llega con mis mensajes, y revive.
function SameRoom.Revive(friend)
    revives[friend.Number] = (revives[friend.Number] or 0) % 200 + 1
    HcoRevives(friend.Number, revives[friend.Number])
end

-- Texto grande y su aclaracion mientras espero en una puerta.
function SameRoom.Notice()
    local waiting = start or pending
    return notice, notice and waiting and HcoTime() - waiting.Since > ALONE_AFTER and T(ALONE) or nil
end

-- Donde esta ese amigo respecto de mi, en pocas palabras.
function SameRoom.Where(friend)
    local peer = friend.Peer
    if not friend.Connected or not peer then
        return nil
    end
    local room = MyRoom()
    if not room and not start and peer.Home and peer.Ready then
        return T("te espera en la salida para empezar")
    elseif peer.Silent then
        return T("en pausa o cargando")
    elseif not peer.InRun then
        return room and T("en la casa") or nil
    elseif not room then
        return T("en una fuga")
    elseif peer.Dead and SameRoom.IsAfterBoss(room.Name) then
        return T("murió: toma de la fuente y revive")
    elseif peer.Dead then
        return T("murió: revívelo con la bendición de un dios")
    elseif peer.Depth > Depth(room) then
        return T("más adelante: tu próxima puerta te lleva ahí")
    elseif peer.Depth < Depth(room) then
        return T("viene más atrás")
    elseif peer.Room ~= room.Name then
        return SHOPS[peer.Room] and T("está en la tienda: se juntan en la próxima puerta") or T("está en otra sala: se juntan en la próxima puerta")
    elseif peer.Ready and not pending then
        return T("te espera en la salida")
    end
    return nil
end

-- Las puertas vuelven a funcionar como en el juego original.
function SameRoom.Stop()
    if start and not start.Going then
        thread(original.StartOver) -- estaba esperando: que no se quede en la puerta
    end
    stopped, pending, leaving, notice, start, hostPact, pactHost = true, nil, nil, nil, nil, nil, nil
    meetup, lastHost, attemptedMeetup, missedHost, hadParty = nil, nil, nil, nil, nil
end

-- Limita solo la espera dentro de las dos entradas: el juego conserva sus voces,
-- sus bloqueos y su limpieza normal. No se toca ningun otro waitUntil.
local function InstallSurfaceRecovery()
    local notifyDistance, waitEvent = NotifyWithinDistance, waitUntil
    if not notifyDistance or not waitEvent then return end
    local arrivals = setmetatable({}, { __mode = "k" })
    local function Wrap(entrance)
        return function(run, room, ...)
            local co = coroutine.running()
            if not co or not room or not room.HeroEndPoint or not run.Hero then
                return entrance(run, room, ...)
            end
            local endId, hero = room.HeroEndPoint, run.Hero
            arrivals[co] = { Run = run, Room = room, Hero = hero, EndId = endId, Event = "WithinDistance" .. endId }
            local result = table.pack(pcall(entrance, run, room, ...))
            arrivals[co] = nil
            if not result[1] then error(result[2]) end
            return table.unpack(result, 2, result.n)
        end
    end
    NotifyWithinDistance = function(args)
        local entry = arrivals[coroutine.running()]
        if entry and args.Id == entry.Hero.ObjectId and args.DestinationId == entry.EndId and args.Notify == entry.Event then
            local distance = GetDistance(args) or 0
            args.Timeout = math.max(12, math.min(60, distance / 100 + 8))
            entry.DistanceNotifier = true
        end
        return notifyDistance(args)
    end
    waitUntil = function(event, ...)
        local entry = arrivals[coroutine.running()]
        local result = table.pack(waitEvent(event, ...))
        if entry and entry.DistanceNotifier and event == entry.Event and CurrentRun == entry.Run
            and CurrentRun.CurrentRoom == entry.Room and CurrentRun.Hero == entry.Hero and not entry.Hero.IsDead then
            local args = { Id = entry.Hero.ObjectId, DestinationId = entry.EndId }
            local distance = GetDistance(args)
            if distance and distance > 30 and GetLocation({ Id = entry.EndId }) then
                Stop({ Id = args.Id })
                Teleport(args)
            end
        end
        return table.unpack(result, 1, result.n)
    end
    if RoomEntranceE_Intro then RoomEntranceE_Intro = Wrap(RoomEntranceE_Intro) end
    if RoomEntranceSurface then RoomEntranceSurface = Wrap(RoomEntranceSurface) end
end


function SameRoom.Install()
    InstallSurfaceRecovery()
    Extras.Install(SharedEnemies.WithDice)
    original.AttemptUseDoor = AttemptUseDoor
    AttemptUseDoor = UseDoor
    original.StartOver = StartOver
    StartOver = LeaveHouse
    if GetNumMetaUpgrades then
        original.GetNumMetaUpgrades = GetNumMetaUpgrades
        GetNumMetaUpgrades = function(upgradeName, ...)
            if hostPact and pactHost and Friends.Get(pactHost.Number) == pactHost and pactHost.Order == 0
                and pactHost.Connected and Friends.MyOrder ~= 0 and not OwnRun.Spectating and Look.Has("SyncPact")
                and PACT_BY_NAME[upgradeName] and MyRoom() ~= nil then
                return hostPact[upgradeName]
            end
            return original.GetNumMetaUpgrades(upgradeName, ...)
        end
    end

    local leaveRoom = LeaveRoom
    LeaveRoom = function(run, door, ...)
        local room = run and run.CurrentRoom
        if room and door and door.Room then
            local trip = leaving and leaving.Room == door.Room and leaving or nil
            door.Room.HcoDepth = trip and trip.Depth or Depth(room) + 1
            if trip then
                trip.Started = true
            end
        end
        return leaveRoom(run, door, ...)
    end

    if UpgradeAcquiredPresentation then
        local upgradePresentation = UpgradeAcquiredPresentation
        UpgradeAcquiredPresentation = function(...)
            presentingUntil = HcoTime() + 0.6
            local ok, result = pcall(upgradePresentation, ...)
            presentingUntil = 0
            if not ok then
                error(result)
            end
            return result
        end
    end

    local teardownRoomArt = TeardownRoomArt
    TeardownRoomArt = function(...)
        teardownRoomArt(...)
        AgreeOnFlip()
    end
end

return SameRoom
