-- Peleas para real_game.lua: unidades con posicion, grupos, movimiento y ataques. Los enemigos, sus
-- oleadas y su inteligencia son los scripts reales del juego; esto hace de motor.
-- Con Combat = true, la proxima sala trae su pelea de verdad.

local ME = 40000
Combat = false
Units, Attacks, Rewards, Deaths, Sounds, FrameTargets = {}, {}, 0, 0, {}, {}

local groups, notifies, moving, places, tables, later = {}, {}, {}, {}, {}, {}
local nextUnit -- el motor numera igual en los dos PC: el mismo numero puede ser otro enemigo
-- Lo que real_game.lua ya resuelve: los dos personajes y lo que se dibuja en pantalla.
local realEngine = { SpawnObstacle = SpawnObstacle, Destroy = Destroy, GetLocation = GetLocation, Teleport = Teleport,
    GetIdsByType = GetIdsByType }

local function Ids(args)
    local ids = {}
    if type(args.Ids) == "table" then
        for _, id in pairs(args.Ids) do table.insert(ids, id) end
    elseif args.Ids then
        table.insert(ids, args.Ids)
    end
    if args.Id then table.insert(ids, args.Id) end
    return ids
end
local function List(name, names)
    local list = {}
    if type(names) == "table" then
        for _, value in pairs(names) do table.insert(list, value) end
    elseif names then
        table.insert(list, names)
    end
    if name then table.insert(list, name) end
    return list
end
-- Ese enemigo, para los dos PC: su numero y su ficha. Solo si se comparte.
local function SharedFoe(id)
    for i = 1, 20 do
        local name, state = debug.getupvalue(Mod("SharedEnemies").IsOwner, i)
        if name == "state" then
            for number, record in pairs(state and state.Foes or {}) do
                if record.Enemy.ObjectId == id then return number, record end
            end
            return nil
        end
    end
end
local function After(delay, fun, ...)
    table.insert(later, { At = _worldTime + delay, Fun = fun, Args = table.pack(...) })
end

------------------------------------------------------------ Unidades

local function AddUnit(id, name, x, y, inactive)
    Units[id] = { Id = id, Name = name, X = x, Y = y, Angle = 0, Inactive = inactive }
    FakeSetUnit(true, id)
end
-- Las almas de Eliseo las crea el motor, con un proyectil: hasta que caen cuentan como vivas en sus grupos.
local flying, dropped = {}, {}
local SHOTS = { HeavyRangedSplitterFragment = "HeavyRangedSplitterFragment", HydraSummon = "HydraTooth", HydraSummon2 = "HydraTooth2",
    HydraSummonSpread = "HydraTooth2", HydraSummonSpread2 = "HydraTooth2", HydraSummonSpread3 = "HydraTooth2" }
local function Launch(name, from)
    local at, token = Units[from], -1 - #flying
    flying[-token] = true
    for _, members in pairs(groups) do
        if members[from] then members[token] = true end
    end
    After(0.6, function()
        nextUnit = nextUnit + 1
        flying[-token] = false
        AddUnit(nextUnit, name, at.X + 60, at.Y + 30)
        for _, members in pairs(groups) do
            if members[token] then members[token], members[nextUnit] = nil, true end
        end
        thread(SpawnHandler, { name = name, triggeredById = nextUnit, NeedsLuaInitialization = true, SpawnedById = from })
    end)
end
local function Alive(id)
    if id and id < 0 then return flying[-id] end
    if dropped[id] then return true end
    local unit = Units[id]
    return unit ~= nil and not unit.Inactive and not (tables[id] and tables[id].IsDead)
end

function GetLocation(args)
    if args.Id == ME or IsFriendUnit(args.Id) then return realEngine.GetLocation(args) end
    local at = Units[args.Id] or places[args.Id]
    return at and { X = at.X, Y = at.Y } or nil
end
local function At(id)
    return GetLocation({ Id = id }) or { X = 0, Y = 0 }
end
function Teleport(args)
    if IsFriendUnit(args.Id) then return realEngine.Teleport(args) end
    local x, y = args.OffsetX or 0, args.OffsetY or 0
    if args.DestinationId then
        local to = At(args.DestinationId)
        x, y = x + to.X, y + to.Y
    end
    if args.Id == ME then
        Hero.X, Hero.Y = x, y
    elseif Units[args.Id] then
        Units[args.Id].X, Units[args.Id].Y = x, y
        moving[args.Id] = nil -- el motor pierde el camino que llevaba
    elseif places[args.Id] then
        places[args.Id] = { X = x, Y = y }
    end
end
function GetDistance(args)
    local a, b = At(args.Id), At(args.DestinationId)
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2)
end
function GetAngle(args)
    return args.Id ~= ME and Units[args.Id] and Units[args.Id].Angle or Hero.Angle
end

function SpawnUnit(args)
    nextUnit = nextUnit + 1
    local at = At(args.DestinationId)
    AddUnit(nextUnit, args.Name, at.X + (args.OffsetX or 0), at.Y + (args.OffsetY or 0))
    After(args.DoActivatePresentation == false and 0.02 or 0.4, function(id)
        if tables[id] then thread(ActivationHandler, { TriggeredByTable = tables[id] }) end
    end, nextUnit)
    return nextUnit
end
function Activate(args)
    for _, id in ipairs(Ids(args)) do
        if Units[id] and Units[id].Inactive then
            Units[id].Inactive = nil
            After(0.05, function() if tables[id] then thread(ActivationHandler, { TriggeredByTable = tables[id] }) end end)
        end
    end
end
local attachButton = AttachLua
function AttachLua(args)
    tables[args.Id] = args.Table
    attachButton(args)
end
local bars = {}
function SpawnObstacle(args)
    local id = realEngine.SpawnObstacle(args)
    local at = args.DestinationId and At(args.DestinationId) or { X = 0, Y = 0 }
    places[id] = { X = at.X + (args.OffsetX or 0), Y = at.Y + (args.OffsetY or 0) }
    if ObstacleData[args.Name] and ObstacleData[args.Name].IsEnemyWeapon then
        dropped[id] = args.Name
        thread(SpawnHandler, { name = args.Name, triggeredById = id })
    end
    if args.Attach and IsFriendUnit(args.DestinationId) and args.Name == "EnemyHealthBarFill" then bars[40001 - args.DestinationId] = id end
    return id
end
-- Cuanto muestra la barra de vida del amigo, de 0 a 100.
function FriendBarShows(number)
    local bar = bars[number or 2]
    return bar and places[bar] and math.floor(100 * (1 - (FrameTargets[bar] or 0)) + 0.5)
end
function Destroy(args)
    for _, id in ipairs(Ids(args)) do
        realEngine.Destroy({ Id = id })
        places[id], moving[id], dropped[id] = nil, nil, nil
        if Units[id] then
            Units[id], tables[id] = nil, nil
            FakeSetUnit(false, id)
        end
        for _, members in pairs(groups) do members[id] = nil end
    end
end

------------------------------------------------------------ Grupos y busquedas

function AddToGroup(args)
    for _, name in ipairs(List(args.Name, args.Names)) do
        groups[name] = groups[name] or {}
        for _, id in ipairs(Ids(args)) do groups[name][id] = true end
    end
end
function RemoveFromGroup(args)
    for _, name in ipairs(List(args.Name, args.Names)) do
        for _, id in ipairs(Ids(args)) do
            if groups[name] then groups[name][id] = nil end
        end
    end
end
function GetIds(args)
    local ids = {}
    for _, name in ipairs(List(args.Name, args.Names)) do
        for id in pairs(groups[name] or {}) do
            if id > 0 and not (Units[id] and Units[id].Inactive) then table.insert(ids, id) end
        end
    end
    table.sort(ids)
    return ids
end
local function OfType(wanted, inactive)
    local ids = {}
    for id, unit in pairs(Units) do
        for _, name in ipairs(wanted) do
            if unit.Name == name and (unit.Inactive == true) == inactive then table.insert(ids, id) end
        end
    end
    table.sort(ids)
    return ids
end
function GetIdsByType(args)
    local ids = realEngine.GetIdsByType(args)
    for _, id in ipairs(OfType(List(args.Name, args.Names), false)) do table.insert(ids, id) end
    for id, name in pairs(dropped) do
        for _, wanted in ipairs(List(args.Name, args.Names)) do
            if name == wanted then table.insert(ids, id) end
        end
    end
    return ids
end
function GetInactiveIdsByType(args) return OfType(List(args.Name, args.Names), true) end
function GetName(args) return Units[args.Id] and Units[args.Id].Name end
local originalIdsByType = GetIdsByType
function GetIdsByType(args)
    if args.Name == "TartarusPillarBase04" then
        local ids = {}
        for id, unit in pairs(Units) do
            if unit.Name == args.Name then ids[#ids + 1] = id end
        end
        return ids
    end
    return originalIdsByType(args)
end
local originalIdExists = IdExists
function IdExists(args)
    return Units[args.Id] ~= nil or (originalIdExists and originalIdExists(args)) or false
end
function IsAlive(args) return args.Id == ME or Alive(args.Id) or (ActiveEnemies[args.Id] or {}).Name == "NPC_Charon_01" end
function GetClosestUnitOfType(args)
    local best, distance = 0, args.Distance or 100000
    for _, id in ipairs(OfType(List(args.DestinationName, args.DestinationNames), false)) do
        local away = GetDistance({ Id = args.Id, DestinationId = id })
        if id ~= args.Id and Alive(id) and away < distance then best, distance = id, away end
    end
    return best
end
function CanAttack(args)
    local unit = Units[args.Id]
    return not unit or not unit.StunnedUntil or _worldTime >= unit.StunnedUntil
end
CanMove = CanAttack
local function Stun(unit, seconds, by)
    by = by or "HitStunnedUntil"
    unit[by] = math.max(unit[by] or 0, _worldTime + (seconds or 1))
    unit.StunnedUntil = math.max(unit.HitStunnedUntil or 0, unit.ArmorStunnedUntil or 0)
end
function ApplyEffectFromWeapon(args)
    if Units[args.DestinationId] and args.EffectName == "ArmorBreakStun" then
        Stun(Units[args.DestinationId], args.Duration, "ArmorStunnedUntil")
        local enemy = ActiveEnemies[args.DestinationId]
        if enemy then
            for _, fn in ipairs(EffectApplyHandlers or {}) do
                fn({ TriggeredByTable = enemy, triggeredById = args.DestinationId, EffectName = args.EffectName, Duration = args.Duration })
            end
        end
    elseif Units[args.Id] and args.Id == args.DestinationId and args.WeaponName then -- una embestida
        table.insert(Attacks, { Id = args.Id, Weapon = args.WeaponName, Target = moving[args.Id], Time = _worldTime, Foe = SharedFoe(args.Id) })
    end
end
function ClearEffect(args)
    local unit = Units[args.Id]
    if unit and (args.Name == "ArmorBreakStun" or args.All) then
        unit.ArmorStunnedUntil = 0
        Stun(unit, 0)
    end
end
local angleBetween, closestIds = GetAngleBetween, GetClosestIds
function GetAngleBetween(args)
    if not Units[args.Id] then return angleBetween(args) end
    local from, to = At(args.Id), At(args.DestinationId)
    return math.deg(math.atan2(from.Y - to.Y, to.X - from.X)) % 360
end
function GetClosestIds(args)
    if args.DestinationName ~= "SpawnPoints" then return closestIds(args) end
    local ids = {}
    for _, id in ipairs(MapState.SpawnPoints or {}) do
        if GetDistance({ Id = args.Id, DestinationId = id }) <= (args.Distance or 100000) then table.insert(ids, id) end
    end
    return ids
end
-- Un salto: primero la fuerza, despues cuanto dura.
function ApplyForce(args)
    local unit = Units[args.Id]
    if unit and args.SelfApplied and args.Speed and args.Angle then
        local angle = math.rad(args.Angle)
        unit.Flight = { VX = math.cos(angle) * args.Speed, VY = -math.sin(angle) * args.Speed, Until = _worldTime + 0.3 }
    end
end
function ApplyUpwardForce(args)
    local unit = Units[args.Id]
    if unit and unit.Flight and args.HangTime then unit.Flight.Until = _worldTime + args.HangTime end
end
UnitProperties = {}
function SetUnitProperty(args)
    if args.DestinationId and args.Property then
        UnitProperties[args.DestinationId] = UnitProperties[args.DestinationId] or {}
        UnitProperties[args.DestinationId][args.Property] = args.Value
    end
end
function FriendMagnet() return (UnitProperties[39999] or {}).Magnetism or 1 end
for _, name in ipairs({ "GetUnitDataValue", "GetThingDataValue", "GetBaseDataValue", "GetProjectileProperty" }) do
    _G[name] = function() return 1 end
end
function IsInvulnerable() return false end

------------------------------------------------------------ Avisos

for name in pairs(EngineFunctions) do
    -- Los botones los pulsa la prueba: real_game.lua.
    if name:match("^Notify") and name ~= "NotifyOnInteract" and name ~= "NotifyOnControlPressed" then
        _G[name] = function(args)
            if args and args.Notify then table.insert(notifies, { At = _worldTime + 0.05, Name = args.Notify }) end
        end
    end
end
function NotifyOnAllDead(args)
    table.insert(notifies, { Groups = List(args.Name, args.Names), Name = args.Notify, Limit = args.Timeout and _worldTime + args.Timeout })
end
function NotifyOnCanAttack(args)
    table.insert(notifies, { CanAttack = args.Id, Name = args.Notify, Limit = args.Timeout and _worldTime + args.Timeout })
end
function NotifyWithinDistanceAny(args)
    table.insert(notifies, { Any = args.Ids, To = args.DestinationIds, Distance = args.Distance or 100, Name = args.Notify,
        Limit = args.Timeout and _worldTime + args.Timeout })
end
function NotifyWithinDistance(args)
    table.insert(notifies, { Id = args.Id, To = args.DestinationId, Distance = args.Distance or 100, Name = args.Notify,
        Limit = args.Timeout and _worldTime + args.Timeout })
end

function Move(args)
    for _, id in ipairs(Ids(args)) do moving[id] = args.DestinationId end
end
function Stop(args)
    for _, id in ipairs(Ids(args)) do moving[id] = nil end
end

-- Lo que hizo cada enemigo, para comparar entre los dos PC.
function EngineFire(args)
    if IsFriendUnit(args.Id) then
        FriendFired(args)
    elseif Units[args.Id] then
        table.insert(Attacks, { Id = args.Id, Weapon = args.Weapon, Target = args.DestinationId, Time = _worldTime,
            Foe = SharedFoe(args.Id) })
        if SHOTS[args.Weapon] then Launch(SHOTS[args.Weapon], args.Id) end
        if EnemyDamage and args.DestinationId == ME then
            thread(Damage, CurrentRun.Hero, { AttackerTable = tables[args.Id], AttackerId = args.Id, DamageAmount = EnemyDamage,
                SourceWeapon = args.Weapon, AttackerName = Units[args.Id].Name, triggeredById = ME })
        end
    end
end
function SetAnimationFrameTarget(args) FrameTargets[args.DestinationId or 0] = args.Fraction end
function PlaySound(args) Sounds[args.Name] = (Sounds[args.Name] or 0) + 1 return 0 end

------------------------------------------------------------ La sala

-- Presentaciones: solo tardan.
for _, name in ipairs({ "MultiFuryActivations", "MultiFuryIntro", "BossIntro", "LastKillPresentation", "HarpyKillPresentation", "HydraKillPresentation", "MinotaurKillPresentation",
    "TheseusMinotaurKillPresentation", "HadesKillPresentation", "StartEncounterEffects", "EndEncounterEffects",
    "CreateBossHealthBar", "StartBossRoomMusic", "SurvivalObjectivePresentation", "HadesSpeakingPresentation" }) do
    if _G[name] then
        _G[name] = function() wait(0.3) end
    end
end
function RunUnthreadedEvents(...)
    if InCombat then return RunRoomEvents(...) end
end
function SpawnRoomReward() Rewards = Rewards + 1 end
function PlayRandomRemainingTextLines() return true end
function ProcessTextLines() end
function HandleDeath() Deaths = Deaths + 1 CurrentRun.Hero.IsDead = true end

-- Al saltar de zona, el juego avisa que no encuentra relleno para algun jefe menor.
function ForgetJumps()
    for i = #Problems, 1, -1 do
        if Problems[i]:find("No eligible enemies", 1, true) then table.remove(Problems, i) end
    end
end
function ResetCombat()
    for id in pairs(Units) do FakeSetUnit(false, id) end
    Units, groups, notifies, moving, places, tables, later, Attacks = {}, {}, {}, {}, {}, {}, {}, {}
    flying, dropped, Souls, Jumps = {}, {}, 0, {}
    nextUnit = 600000
    InCombat = false
end
ResetCombat()

-- Los que vienen puestos en el mapa tienen el mismo numero en los dos PC.
local PLACED = { A_Boss01 = { [50002] = "Harpy" }, A_Boss02 = { [50002] = "Harpy2" }, A_Boss03 = { [50002] = "Harpy3" },
    C_MiniBoss01 = { [522244] = "Minotaur" }, C_Boss01 = { [481705] = "Theseus", [481706] = "Minotaur" },
    D_Boss01 = { [510857] = "Hades" }, B_Boss01 = { [480901] = "HydraHeadImmortal", [480902] = "HydraHeadImmortalLavamaker",
        [480903] = "HydraHeadImmortalSummoner", [480904] = "HydraHeadImmortalSlammer", [480905] = "HydraHeadImmortalWavemaker" } }

function StartCombat(run, room)
    InCombat = true
    MapState.SpawnPoints = {}
    for i = 1, 12 do
        local id = 700000 + i
        places[id] = { X = 1000 + 700 * math.cos(i * math.pi / 6), Y = 500 + 700 * math.sin(i * math.pi / 6) }
        table.insert(MapState.SpawnPoints, id)
    end
    for id, name in pairs(PLACED[room.Name] or {}) do AddUnit(id, name, 1000, -100, true) end
    MapState.ActiveObstacles[521115] = { ObjectId = 521115 } -- la puerta por la que se va el minotauro
    room.SpawnPoints, room.SpawnPointsUsed = room.SpawnPoints or {}, {}
    ConfigOptionCache.ShowUIAnimations = true
    thread(function()
        RunRoomEvents(room.Encounter.StartRoomUnthreadedEvents, room)
        wait(0.5 + (SlowEntrance or 0))
        for id in pairs(PLACED[room.Name] or {}) do
            if ActiveEnemies[id] then thread(SetupBoss, ActiveEnemies[id]) end
        end
        StartEncounter(run, room, room.Encounter)
    end)
end

function CombatTick(time, dt)
    for id, unit in pairs(Units) do
        if tables[id] and tables[id].IsDead and not unit.Burst then
            unit.Burst = true
            local rank = unit.Name:match("^Shade%a+Unit(%a*)$")
            if rank and not unit.Name:find("Magic", 1, true) then
                Souls = Souls + 1
                Launch("ShadeNaked" .. rank, id)
            end
        end
    end
    for i = #later, 1, -1 do
        local item = later[i]
        if time >= item.At then
            table.remove(later, i)
            item.Fun(table.unpack(item.Args, 1, item.Args.n))
        end
    end
    for id, unit in pairs(Units) do
        for _, flight in ipairs({ unit.Flight or false, unit.Push or false }) do
            if flight and time < flight.Until then unit.X, unit.Y = unit.X + flight.VX * dt, unit.Y + flight.VY * dt end
        end
        -- Cuanto se corrio en un cuadro: caminando son pocos pasos.
        local flying = (unit.Flight and time < unit.Flight.Until + 0.1) or (unit.Push and time < unit.Push.Until + 0.1)
        local step = unit.LastX and math.sqrt((unit.X - unit.LastX) ^ 2 + (unit.Y - unit.LastY) ^ 2) or 0
        if step > 40 + 900 * dt and not flying then
            table.insert(Jumps, { Name = unit.Name, Step = step, Time = time })
        end
        unit.LastX, unit.LastY = unit.X, unit.Y
    end
    for id, to in pairs(moving) do
        local unit, goal = Units[id], At(to)
        if unit and CanAttack({ Id = id }) then
            local dx, dy = goal.X - unit.X, goal.Y - unit.Y
            local distance = math.sqrt(dx * dx + dy * dy)
            if distance > 40 then
                unit.X, unit.Y = unit.X + dx / distance * 320 * dt, unit.Y + dy / distance * 320 * dt
            end
        end
    end
    local ready = {}
    for i = #notifies, 1, -1 do
        local item = notifies[i]
        local done, late = item.At and time >= item.At, item.Limit and time >= item.Limit
        if item.Groups then
            done = true
            for _, name in ipairs(item.Groups) do
                for id in pairs(groups[name] or {}) do done = done and not Alive(id) end
            end
        elseif item.CanAttack then
            done = CanAttack({ Id = item.CanAttack })
        elseif item.Any then
            for _, id in pairs(item.Any) do
                for _, to in pairs(item.To) do done = done or GetDistance({ Id = id, DestinationId = to }) <= item.Distance end
            end
        elseif item.Id then
            done = GetDistance({ Id = item.Id, DestinationId = item.To }) <= item.Distance
        end
        if done or late then
            table.remove(notifies, i)
            table.insert(ready, { item.Name, not done })
        end
    end
    for _, item in ipairs(ready) do notify(item[1], item[2]) end
end

------------------------------------------------------------ Para test_rooms.cpp

local function Foes()
    local list = {}
    for id in pairs(Units) do
        local enemy = ActiveEnemies[id]
        if enemy and enemy.RequiredKill and not enemy.IsDead then table.insert(list, enemy) end
    end
    table.sort(list, function(a, b)
        if a.Name ~= b.Name then return a.Name < b.Name end
        if math.abs(a.Health - b.Health) > 0.5 then return a.Health < b.Health end
        return Units[a.ObjectId].X < Units[b.ObjectId].X
    end)
    return list
end
function FoeCount() return #Foes() end
function AddTestBreakable(id)
    AddUnit(id, "Breakable", 1700, 900)
    local object = DeepCopyTable(EnemyData.Breakable)
    object.Name, object.ObjectId, object.Health, object.MaxHealth = "Breakable", id, 1, 1
    object.InvulnerableFlags = {}
    object.AmmoDropOnDeath = nil
    ActiveEnemies[id] = object
end
function BreakTestObject(id)
    local object = assert(ActiveEnemies[id])
    Kill(object, { triggeredById = id, AttackerTable = CurrentRun.Hero, AttackerId = ME })
end
function TestObjectGone(id) return ActiveEnemies[id] == nil or ActiveEnemies[id].IsDead == true end
function AddTestPillar(id)
    AddUnit(id, "TartarusPillarBase04", 1800, 900)
    local object = DeepCopyTable(ObstacleData.TartarusPillarBase04)
    object.ObjectId = id
    MapState.ActiveObstacles[id] = object
    AttachLua({ Id = id, Table = object })
end
function BreakTestPillar(id)
    local object = assert(MapState.ActiveObstacles[id])
    DoReaction(object, object.ImpactReaction)
end
function TestPillarStage(id)
    local states = CurrentRun.CurrentRoom.ObjectStates
    return states and states[id] and states[id].SwapData or ""
end

local hitFlashes, remoteNumbers, remoteShakes = {}, {}, {}
function Shake(args)
    if args.Duration == 0.15 and ((args.Distance == 6 and args.Speed == 550) or (args.Distance == 10 and args.Speed == 650)) then
        remoteShakes[args.Id] = (remoteShakes[args.Id] or 0) + 1
    end
end
local displayDamageText = DisplayDamageText
function DisplayDamageText(enemy, args)
    if args.EffectName == "HcoRemoteDamage" then
        assert(not enemy.SkipDamageText and args.IsCrit == false)
        local numbers = remoteNumbers[enemy.ObjectId] or {}
        remoteNumbers[enemy.ObjectId] = numbers
        table.insert(numbers, tostring(args.DamageAmount))
    end
    return displayDamageText(enemy, args)
end
function Flash(args)
    if args.ExpireAfterCycle and args.MaxFraction == 0 and
        ((args.Speed == 0.85 and args.MinFraction == 0.7 and args.Duration == 0.15 and args.Color == Color.White)
        or (args.Speed == 2 and args.MinFraction == 1 and args.Duration == 0.24 and args.Color == Color.ArmorFlashGold)) then
        hitFlashes[args.Id] = (hitFlashes[args.Id] or 0) + 1
    end
end
local watchedFoe
function WatchFoeFlash(number)
    watchedFoe = assert(Foes()[number])
    hitFlashes[watchedFoe.ObjectId], remoteNumbers[watchedFoe.ObjectId], remoteShakes[watchedFoe.ObjectId] = 0, {}, 0
end
function WatchedFlashes() return hitFlashes[watchedFoe.ObjectId] or 0 end
function WatchedShakes() return remoteShakes[watchedFoe.ObjectId] or 0 end
function WatchedDamageNumbers() return table.concat(remoteNumbers[watchedFoe.ObjectId] or {}, ",") end
function ProtectWatchedFoe() SetUnitInvulnerable(watchedFoe, "TestFlash") end
function UnprotectWatchedFoe() SetUnitVulnerable(watchedFoe, "TestFlash") end
function DamageWatchedFoe(amount) watchedFoe.Health = math.max(0, watchedFoe.Health - amount) end
function ArmorWatchedFoe(amount)
    watchedFoe.HealthBuffer = amount
    watchedFoe.MaxHealthBuffer = math.max(watchedFoe.MaxHealthBuffer or 0, amount)
end
function WatchedFoeIsDead() return watchedFoe.IsDead or ActiveEnemies[watchedFoe.ObjectId] == nil end
function WeaponsOnFloor()
    local count = 0
    for _ in pairs(dropped) do count = count + 1 end
    return count
end
-- Nombre, vida y armadura de cada uno.
function FoeList()
    local list = {}
    for _, enemy in ipairs(Foes()) do
        table.insert(list, string.format("%s %.0f/%.0f+%.0f", enemy.Name, enemy.Health, enemy.MaxHealth, enemy.HealthBuffer or 0))
    end
    return table.concat(list, ", ")
end
function FoePlaces()
    local list = {}
    for _, enemy in ipairs(Foes()) do
        table.insert(list, string.format("%.0f,%.0f", Units[enemy.ObjectId].X, Units[enemy.ObjectId].Y))
    end
    return table.concat(list, " ")
end
-- Un golpe mio, como lo avisa el motor.
function Hit(number, amount)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    if enemy then
        -- El golpe aturde y empuja solo aqui.
        local unit = Units[enemy.ObjectId]
        if not enemy.IsBoss and Push then
            local angle = math.rad(GetAngleBetween({ Id = enemy.ObjectId, DestinationId = ME }) + 180)
            Stun(unit, 0.3)
            unit.Push = { VX = math.cos(angle) * 600, VY = -math.sin(angle) * 600, Until = _worldTime + 0.15 }
        end
        thread(Damage, enemy, { AttackerTable = CurrentRun.Hero, AttackerId = ME, DamageAmount = amount, SourceWeapon = "SwordWeapon",
            AttackerWeaponData = WeaponData.SwordWeapon, triggeredById = enemy.ObjectId, TriggeredByTable = enemy })
    end
    return enemy ~= nil
end
function HurtMe(amount)
    thread(Damage, CurrentRun.Hero, { AttackerName = "LightMelee", DamageAmount = amount, triggeredById = ME })
end
function TriggerStatus(number, effectName, stacks, duration)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    if not enemy then return false end
    enemy.ActiveEffects = enemy.ActiveEffects or {}
    local reapplied = enemy.ActiveEffects[effectName] ~= nil
    enemy.ActiveEffects[effectName] = stacks or 1
    if effectName == "DemeterSlow" then
        enemy.Slowed = true
        enemy.SpeedMultiplier = math.max(0.4, 1 - 0.04 * (stacks or 1))
    elseif effectName == "Charm" then
        enemy.Charmed = true
    elseif effectName == "OnHitStun" or effectName == "FreezeStun" or effectName == "ArmorBreakStun" then
        Stun(Units[enemy.ObjectId], duration or 0.5)
    end
    local args = { TriggeredByTable = enemy, triggeredById = enemy.ObjectId, EffectName = effectName, Stacks = stacks or 1, Duration = duration or 4.0, Reapplied = reapplied }
    for _, fn in ipairs(EffectApplyHandlers or {}) do fn(args) end
    return true
end
function ClearStatus(number, effectName)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    if not enemy then return false end
    if enemy.ActiveEffects then enemy.ActiveEffects[effectName] = nil end
    if effectName == "DemeterSlow" then enemy.Slowed = nil enemy.SpeedMultiplier = 1 end
    if effectName == "Charm" then enemy.Charmed = false end
    local args = { TriggeredByTable = enemy, triggeredById = enemy.ObjectId, EffectName = effectName, Exists = true, ElapsedTimeMultiplier = 1 }
    for _, fn in ipairs(EffectClearedHandlers or {}) do fn(args) end
    return true
end
function StatusDamage(number, effectName, amount)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    if not enemy then return false end
    Damage(enemy, { AttackerTable = CurrentRun.Hero, AttackerId = ME, DamageAmount = amount, EffectName = effectName, triggeredById = enemy.ObjectId, TriggeredByTable = enemy })
    return true
end
function FoeStatus(number, effectName)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    return enemy and enemy.ActiveEffects and enemy.ActiveEffects[effectName] or 0
end
function FoeHealth(number)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    return enemy and math.floor(enemy.Health + 0.5) or -1
end
function FoeSpeed(number)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    return enemy and (enemy.SpeedMultiplier or 1) or 1
end
function FoeCharmed(number)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    return enemy and enemy.Charmed == true
end
function RemoteStunDoesNotEcho(number)
    local enemy = Foes()[number]
    local actions = Mod("EnemyActions")
    local record = { Enemy = enemy, StunApplied = HcoTime() - 10 }
    local before = ApplyEffectFromWeapon
    ApplyEffectFromWeapon = function(args)
        actions.OnStunApplied(record, args.Duration)
    end
    actions.Stun(record, 1.5)
    ApplyEffectFromWeapon = before
    return not actions.IsStunned(record, HcoTime())
end
function FoeStunned(number)
    local foes = Foes()
    local enemy = foes[(number - 1) % math.max(1, #foes) + 1]
    return enemy and not CanAttack({ Id = enemy.ObjectId })
end
-- El menu de una bendicion, con las funciones reales del juego.
local loot
function OpenBoons(name)
    loot = DeepCopyTable(LootData[name])
    loot.ObjectId = SpawnObstacle({ Name = name, DestinationId = ME })
    loot.RarityChances = GetRarityChances(loot)
    thread(OpenUpgradeChoiceMenu, loot)
end
function BoonsReady() return ScreenAnchors.ChoiceScreen ~= nil and ScreenAnchors.ChoiceScreen.Components.PurchaseButton1 ~= nil end
function HasRevive()
    local screen = ScreenAnchors.ChoiceScreen
    return screen ~= nil and screen.Components.HcoRevive ~= nil
end
local createChoiceComponent, setChoiceInteract = CreateScreenComponent, SetInteractProperty
local choicePositions = setmetatable({}, { __mode = "k" })
local panelById = setmetatable({}, { __mode = "v" })
function CreateScreenComponent(args)
    local component = createChoiceComponent(args)
    if args.Name == "ButtonGhostAdminItem" or args.Name:match("^BoonSlot%d$") then
        choicePositions[component] = { X = args.X, Y = args.Y,
            FreeFormSelectOffsetX = args.Name == "ButtonGhostAdminItem" and -400 or 0 }
        panelById[component.Id] = component
    end
    return component
end
function SetInteractProperty(args)
    local component = panelById[args.DestinationId]
    if component then choicePositions[component][args.Property] = args.Value end
    return setChoiceInteract(args)
end
function PressReviveWithPad()
    local parts = ScreenAnchors.ChoiceScreen.Components
    local first, revive = parts.PurchaseButton1, parts.HcoRevive
    local row, button = choicePositions[first], choicePositions[revive]
    if not button or button.Y <= row.Y or not button.FreeFormSelectable
        or math.abs(button.X + button.FreeFormSelectOffsetX - row.X) > 1
        or button.FreeFormSelectInputMultiplierX == 0 then return false end
    Hover(revive.Id)
    return PressFocusedButton()
end
function RerollBoons()
    DestroyBoonLootButtons(loot)
    loot.UpgradeOptions = nil
    CreateBoonLootButtons(loot, true)
end
-- La prueba de dos dioses: elijo el primero.
function WantDevotion()
    CurrentRun.BiomeDepthCache = 8 -- sus enemigos no salen en las primeras salas
    CurrentRun.LootTypeHistory.ZeusUpgrade, CurrentRun.LootTypeHistory.AresUpgrade = 1, 1
    for _, door in pairs(OfferedExitDoors) do door.Room.ChosenRewardType, door.Room.ForceLootName = "Devotion", nil end
end
function PickDevotion()
    local encounter = CurrentRun.CurrentRoom.Encounter
    if encounter.EncounterType ~= "Devotion" or not encounter.LootAName then return false end
    for id, object in pairs(ActivatedObjects) do -- ya la levante
        if object.Name == encounter.LootAName then ActivatedObjects[id] = nil end
    end
    NotifyResultsTable[UIData.BoonMenuId] = encounter.LootAName
    notifyExistingWaiters(UIData.BoonMenuId)
    return true
end
-- La prueba de supervivencia, mas corta.
function ShortSurvival(seconds)
    local data = EncounterData.SurvivalTartarus
    data.TimeLimit, data.ManualWaveTemplates[1].AddAtTime = seconds, seconds
    ForceNextEncounter = "SurvivalTartarus"
end
function CloseBoons() CloseUpgradeChoiceScreen(ScreenAnchors.ChoiceScreen, {}) end
-- Donde esta parado cada hilo del juego, para saber que espera una sala trabada.
function Stuck()
    local list = {}
    local function Add(thread, reason)
        local trace, short = debug.traceback(thread), {}
        for file, line, fun in trace:gmatch("[/\\]([%w_]+%.lua):(%d+): in (%C+)") do
            if file ~= "Main.lua" then table.insert(short, file .. ":" .. line) end
        end
        if #short > 0 then table.insert(list, reason .. " <- " .. table.concat(short, " <- ")) end
    end
    for event, listeners in pairs(_eventListeners) do
        for _, listener in pairs(listeners) do Add(listener.Thread, "evento " .. tostring(event)) end
    end
    for _, info in pairs(_threads) do Add(info.thread, "hasta " .. string.format("%.1f", info.resumeTime - _worldTime) .. " s") end
    for id, unit in pairs(Units) do
        local number, record = SharedFoe(id)
        if number and #list < 14 then
            local latest, wait = record.Latest or {}, record.Wait or {}
            table.insert(list, string.format("%s %d: alerta %s, espera %s (%s), arma %s, decision %s, ataques %s/%s; dueno: alerta %s, decision %s, ataques %s, caminos %s/%s",
                unit.Name, number, tostring(record.Enemy.IsAggroed), tostring(record.Enemy.AINotifyName), tostring(wait.Name), tostring(record.Enemy.WeaponName),
                tostring(record.Decision), tostring(record.Attacks), tostring(record.AttacksDone), tostring(latest.Aggroed), tostring(latest.Decision),
                tostring(latest.Attacks), tostring(record.MovesDone), tostring(latest.Moves)))
        end
    end
    table.sort(list)
    local encounter = CurrentRun.CurrentRoom.Encounter
    local spawns = {}
    for key, spawn in pairs(encounter.Spawns or {}) do
        table.insert(spawns, tostring(spawn.Name or key) .. "x" .. tostring(spawn.InfiniteSpawns and "inf" or spawn.RemainingSpawns))
    end
    table.insert(list, 1, string.format("%s oleada %s, tope %s, activos %s, cerca %s, quedan: %s", encounter.Name, tostring(encounter.CurrentWaveNum),
        tostring(encounter.ActiveEnemyCap), tostring(GetActiveEnemyCount()), tostring(encounter.RequireNearPlayerDistance), table.concat(spawns, " ")))
    return "\n    " .. table.concat(list, "\n    ")
end
-- Los ataques de los enemigos que se comparten: numero, arma, cuando y a quien.
function AttackTimes()
    local list = {}
    for _, attack in ipairs(Attacks) do
        if attack.Foe then
            local friend = IsFriendUnit(attack.Target) and Mod("Friends").Get(40001 - attack.Target)
            local who = attack.Target == ME and PLAYER or friend and friend.Order + 1 or 0
            table.insert(list, string.format("%d %s %.3f %d", attack.Foe, attack.Weapon, attack.Time, who))
        end
    end
    return table.concat(list, "\n")
end
-- Donde esta cada enemigo que se comparte.
function SharedPlaces()
    local list = {}
    for id, unit in pairs(Units) do
        local number, record = SharedFoe(id)
        if number and record.Ready and not record.Enemy.IsDead then table.insert(list, string.format("%d %.0f %.0f", number, unit.X, unit.Y)) end
    end
    return table.concat(list, "\n")
end
function JumpList()
    local list = {}
    for _, jump in ipairs(Jumps) do table.insert(list, string.format("%s %.0f (%.2f s)", jump.Name, jump.Step, jump.Time)) end
    return table.concat(list, ", ")
end
-- Los pasos que da el mod con sus copias, con la velocidad del juego.
function FakeWalk(id, x, y, fraction, dt)
    local unit = Units[id]
    if not unit or not CanAttack({ Id = id }) then return end
    local dx, dy = x - unit.X, y - unit.Y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance > 0 then unit.X, unit.Y = unit.X + dx / distance * 320 * fraction * dt, unit.Y + dy / distance * 320 * fraction * dt end
end
function AttackList()
    local list = {}
    for _, attack in ipairs(Attacks) do table.insert(list, attack.Weapon) end
    return table.concat(list, " ")
end
