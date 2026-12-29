-- Hades co-op online. Licencia MIT.
-- Todos pelean contra los mismos enemigos.
--
-- En cada sala, el juego de uno es el "dueno": crea a los enemigos, decide que hacen y lleva su vida. Los
-- demas son "seguidores": no crean ninguno por su cuenta, tienen una copia de cada uno y le mandan al dueno
-- los golpes que dan. Aqui se cuida quienes estan y cuanta vida les queda; que hacen y por donde caminan lo
-- lleva EnemyActions.lua.
-- El dano que recibe cada jugador lo decide siempre su propio PC, con los ataques que ve.
-- Si el dueno se va, un seguidor pasa a ser dueno y la pelea sigue.
--
-- Trampas, objetos rotos, personajes y la pelea del cofre opcional quedan en cada PC.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local EnemyActions = ModRequire "EnemyActions.lua"
local Friends = ModRequire "Friends.lua"
local T = ModRequire "Texts.lua"

local OWNER, FOLLOWER = "Owner", "Follower"
-- Marcas de cada enemigo y de cada mensaje: Foe y FoeSnapshot en foes.h
local AGGROED, CHANGING, CLONE, FRESH, STUNNED, INVULNERABLE = 1, 2, 4, 8, 16, 32
local SPAWNED_ALL, CLEARED, PAUSED = 1, 2, 4
local HIT_PUSHED, HIT_STUNNED, HIT_STATUS = 1, 2, 4

local STATUS_EFFECTS = {
    { Name = "DamageOverTime",              Bit = 1,    Shift = 1,    Damaging = true,  Vuln = true },
    { Name = "DemeterSlow",                 Bit = 2,    Shift = 16,   Damaging = false, Vuln = true },
    { Name = "DamageOverDistance",          Bit = 4,    Shift = nil,  Damaging = true,  Vuln = true },
    { Name = "ReduceDamageOutput",          Bit = 8,    Shift = nil,  Damaging = false, Vuln = true },
    { Name = "Charm",                       Bit = 16,   Shift = nil,  Damaging = false, Vuln = true },
    { Name = "DelayedDamage",               Bit = 32,   Shift = 256,  Damaging = true,  Vuln = true },
    { Name = "CritVulnerability",           Bit = 64,   Shift = nil,  Damaging = false, Vuln = false },
    { Name = "AthenaBackstabVulnerability", Bit = 128,  Shift = nil,  Damaging = false, Vuln = true },
    { Name = "ZeusAttackPenalty",           Bit = 256,  Shift = nil,  Damaging = true,  Vuln = true },
    { Name = "MarkBondTarget",              Bit = 512,  Shift = nil,  Damaging = false, Vuln = false },
    { Name = "MarkRuptureTarget",           Bit = 1024, Shift = nil,  Damaging = true,  Vuln = true },
    { Name = "MarkTarget",                  Bit = 2048, Shift = 4096, Damaging = false, Vuln = false },
}
local STATUS_BY_NAME = {}
for _, info in ipairs(STATUS_EFFECTS) do
    STATUS_BY_NAME[info.Name] = info
end
local STUN_EFFECTS = { OnHitStun = true, FreezeStun = true, ArmorBreakStun = true }

-- Dificultad segun cuantos pelean: por cuanto se multiplica la vida de los enemigos, la de los jefes y el dano.
local DIFFICULTY = {
    { Health = 1, Boss = 1, Damage = 1 }, { Health = 1.75, Boss = 1.9, Damage = 1.1 },
    { Health = 2.5, Boss = 2.8, Damage = 1.2 }, { Health = 3.25, Boss = 3.7, Damage = 1.3 },
}

local SEND_INTERVAL = 1 / 30
local SOON = 0.012 -- lo que pasa de golpe (un ataque, una decision) no espera a su turno
local OWNER_WAIT = 25 -- cuanto se espera a que llegue a la sala el que tiene que manejarlos
local BOSS_WAIT = 45 -- cuanto espera el jefe a que todos terminen de ver su presentacion
local STAGE_WAIT = 12
local LOST_TIME = 6 -- sin noticias del dueno: sigo yo con los enemigos
local LEFT_TIME = 1.5
local TURN_TIME = 0.5 -- entre un seguidor y otro, para que no sigan dos a la vez
local LOOSE_TIME = 4
local PUSH_NEWS = 250 -- ms: un golpe que llego hace mas ya no empuja ni aturde
local MAX_ERRORS = 10

local SharedEnemies = {}

local original = {}
local recordOf = setmetatable({}, { __mode = "k" }) -- enemigo del juego -> lo que se sabe de el
local localThreads = setmetatable({}, { __mode = "k" }) -- hilos que crean enemigos de este PC solamente
local dummies = {}
local state
local stopped, errors = false, 0
local mySeed = 1
local spawning = false
local applyingSync = false
local notice

function SharedEnemies.ResetStats()
    SharedEnemies.Stats = { Spawned = 0, Killed = 0, Hits = 0, Snaps = 0, Fallbacks = 0, Decisions = 0, Applied = 0,
        Attacks = 0, Missed = 0 }
end
SharedEnemies.ResetStats()

local function NewState()
    return {
        Role = nil, Since = HcoTime(),
        Foes = {}, -- por numero, el mismo en todos los PC
        Loose = {}, -- los que todavia no tienen numero
        LastId = 0,
        Latest = {}, -- por numero: lo ultimo que mando el dueno
        Done = {}, Order = {}, -- cuantas veces termino de aparecer cada grupo
        Started = {},
        Loaded = {},
        EncounterNames = {},
        Owner = nil, -- el amigo que los maneja, si no soy yo
        Near = {}, -- los amigos que estan en esta sala o entrando
        Missing = nil, -- uno que todavia no termino de ver la presentacion del jefe
        Fighters = 1, -- cuantos pelean, conmigo
        Fighting = false,
    }
end

-- Un error aqui no debe cerrar el juego ni trabar la pelea.
local function Safe(fun, ...)
    local results = table.pack(pcall(fun, ...))
    if results[1] then
        return table.unpack(results, 2, results.n)
    end
    errors = errors + 1
    if errors <= MAX_ERRORS then
        HcoLog("ERROR enemigos: " .. tostring(results[2]))
    end
    if errors == MAX_ERRORS then
        HcoLog("Demasiados errores: cada uno sigue con sus propios enemigos")
        SharedEnemies.Stop()
    end
    return nil
end

local function HasFlag(flags, flag)
    return math.floor(flags / flag) % 2 == 1
end

------------------------------------------------------------------- Nombres y numeros

-- Por la red viajan numeros. Solo se aceptan los de cosas que existen en este juego.
local names = {}
local function NameOf(kind, data, hash, accept)
    if not names[kind] then
        names[kind] = {}
        for name, value in pairs(data) do
            if type(name) == "string" and (not accept or accept(name, value)) then
                names[kind][HcoHash(name)] = name
            end
        end
    end
    return names[kind][hash]
end

-- Los que hay que matar para seguir. Lo demas (trampas, vasijas, ayudantes, personajes) no se comparte.
local function IsShared(name)
    local data = name and EnemyData[name]
    return data ~= nil and data.RequiredKill == true and data.MaxHealth ~= nil
end

local function FoeName(hash) return NameOf("Foes", EnemyData, hash, IsShared) end
local function WeaponName(hash) return NameOf("Weapons", WeaponData, hash) end
local function EncounterName(hash) return NameOf("Encounters", EncounterData, hash) end

------------------------------------------------------------------- Azar igual en todos los PC

local function Seed()
    -- La del primero de la lista comun.
    local first = Friends.MyOrder > 0 and Friends.Best()
    local seed = first and first.Order < Friends.MyOrder and select(5, HcoPeerVitals(first.Number)) or 0
    return seed ~= 0 and seed or mySeed
end

function SharedEnemies.MySeed()
    return mySeed
end

-- Da siempre la misma serie para el mismo motivo en la misma sala.
local function Dice(reason)
    local room = CurrentRun and CurrentRun.CurrentRoom or {}
    local depth = state and state.Here and state.Here.Depth or room.HcoDepth or 1
    local value = HcoHash(table.concat({ Seed(), depth, tostring(room.Name), reason }, "/")) % 2147483646 + 1
    local dice = {}
    function dice:Random(low, high)
        value = value * 16807 % 2147483647
        local fraction = (value - 1) / 2147483646
        if not low then
            return fraction
        elseif not high then
            low, high = 1, low
        end
        return low + math.floor(fraction * (high - low + 1))
    end
    function dice:RandomGaussian()
        return self:Random() + self:Random() - 1
    end
    for _ = 1, 3 do
        dice:Random()
    end
    return dice
end

-- fun no puede tener esperas adentro.
function SharedEnemies.WithDice(reason, fun, ...)
    local getRng, dice = GetGlobalRng, Dice(reason)
    GetGlobalRng = function() return dice end
    local results = table.pack(pcall(fun, ...))
    GetGlobalRng = getRng
    if not results[1] then
        error(results[2], 0)
    end
    return table.unpack(results, 2, results.n)
end

-- Una opcion de la lista, sin importar en que orden la recorra cada PC.
local function PickKey(list, reason)
    local keys = {}
    for key in pairs(list) do
        table.insert(keys, key)
    end
    if #keys == 0 then
        return nil
    end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then
            return a < b
        end
        return type(a) == "number"
    end)
    return keys[Dice(reason):Random(#keys)]
end

------------------------------------------------------------------- Los enemigos de esta sala

local function Active()
    return state ~= nil and not stopped
end

local function Following()
    return state ~= nil and state.Role == FOLLOWER and not stopped
end

local function IsLocalThread()
    return localThreads[coroutine.running()] == true
end

-- Lo que se cree mientras corre fun es solo de este PC.
local function AsLocal(fun, ...)
    local thread = coroutine.running()
    local before = localThreads[thread]
    localThreads[thread] = true
    local results = table.pack(fun(...))
    localThreads[thread] = before or false -- nunca nil: ver HeroContext.lua
    return table.unpack(results, 1, results.n)
end

local function Alive(record)
    local enemy = record.Enemy
    return not enemy.IsDead and ActiveEnemies[enemy.ObjectId] == enemy and HcoHasUnit(enemy.ObjectId)
end

local function GiveNumber(record)
    state.LastId = state.LastId + 1
    record.Id = state.LastId
    state.Foes[record.Id] = record
end

local function PackStatus(effects)
    local mask, stacks = 0, 0
    for _, info in ipairs(STATUS_EFFECTS) do
        local count = effects and effects[info.Name]
        if count and count > 0 then
            mask = mask + info.Bit
            if info.Shift then
                local clamped = math.max(1, math.min(15, math.floor(count)))
                stacks = stacks + clamped * info.Shift
            end
        end
    end
    return mask, stacks
end

local function UnpackStatus(mask, stacks)
    local out = {}
    if not mask or mask == 0 then
        return out
    end
    for _, info in ipairs(STATUS_EFFECTS) do
        if HasFlag(mask, info.Bit) then
            local count = 1
            if info.Shift then
                count = math.max(1, math.floor((stacks or 0) / info.Shift) % 16)
            end
            out[info.Name] = count
        end
    end
    return out
end

local isLeaving
local function CanPresentEnemy(enemy)
    return EnemyHealthDisplayAnchors ~= nil and CurrentDeathAreaRoom == nil and not (isLeaving and isLeaving()) and enemy and not enemy.IsDead
        and not enemy.InTransition and enemy.ObjectId and HcoHasUnit(enemy.ObjectId)
end

local function ApplySyncedOne(enemy, name, stacks, wasActive)
    local present = CanPresentEnemy(enemy)
    enemy.ActiveEffects = enemy.ActiveEffects or {}
    enemy.ActiveEffects[name] = stacks
    local info = STATUS_BY_NAME[name]
    if info and info.Vuln then
        enemy.VulnerabilityEffects = enemy.VulnerabilityEffects or {}
        enemy.VulnerabilityEffects[name] = true
        local minReq = MetaUpgradeData and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade
            and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade.AddOutgoingDamageModifiers
            and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade.AddOutgoingDamageModifiers.MinRequiredVulnerabilityEffects or 2
        if TableLength(enemy.VulnerabilityEffects) >= minReq and present and AddVulnerabilityIndicator then
            pcall(AddVulnerabilityIndicator, enemy)
        end
    end
    local triggerArgs = { TriggeredByTable = enemy, triggeredById = enemy.ObjectId, EffectName = name, Stacks = stacks, Reapplied = wasActive }
    if name == "DamageOverTime" and present and UpdatePoisonEffectStacks then
        pcall(UpdatePoisonEffectStacks, triggerArgs)
    elseif name == "DemeterSlow" then
        enemy.Slowed = true
        enemy.SpeedMultiplier = math.max(0.4, 1 - 0.04 * stacks)
        if present and ChillApplyPresentation then
            pcall(ChillApplyPresentation, enemy, enemy.ObjectId, stacks)
        end
    elseif name == "ReduceDamageOutput" and not wasActive and AddOutgoingDamageModifier then
        pcall(AddOutgoingDamageModifier, enemy, { Name = name, GlobalMultiplier = 0.7, Temporary = true })
    elseif name == "Charm" and not wasActive then
        enemy.Charmed = true
        if CharmApply then
            pcall(CharmApply, triggerArgs)
        end
        if CurrentRun and CurrentRun.Hero and CurrentRun.Hero.ObjectId then
            pcall(ApplyEffectFromWeapon, { Id = CurrentRun.Hero.ObjectId, DestinationId = enemy.ObjectId,
                AutoEquip = true, WeaponName = "AphroditeCharmWeapon", EffectName = "Charm", Duration = 4.0 })
        end
    elseif name == "AthenaBackstabVulnerability" and not wasActive and AthenaBackstabVulnerabilityApply then
        triggerArgs.Modifier = 0.5
        pcall(AthenaBackstabVulnerabilityApply, triggerArgs)
    elseif name == "MarkRuptureTarget" and present and UpdateRuptureEffectStacks then
        pcall(UpdateRuptureEffectStacks, triggerArgs)
    elseif name == "MarkBondTarget" and not wasActive and MarkBondTargetApply then
        pcall(MarkBondTargetApply, triggerArgs)
    end
    if enemy.HasHealthBar and present and UpdateHealthBar then
        pcall(UpdateHealthBar, enemy, 0, { Force = true })
    end
end

local function ClearSyncedOne(enemy, name)
    local present = CanPresentEnemy(enemy)
    if enemy.ActiveEffects then
        enemy.ActiveEffects[name] = nil
    end
    local info = STATUS_BY_NAME[name]
    if info and info.Vuln and enemy.VulnerabilityEffects then
        enemy.VulnerabilityEffects[name] = nil
        local minReq = MetaUpgradeData and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade
            and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade.AddOutgoingDamageModifiers
            and MetaUpgradeData.VulnerabilityEffectBonusMetaUpgrade.AddOutgoingDamageModifiers.MinRequiredVulnerabilityEffects or 2
        if TableLength(enemy.VulnerabilityEffects) < minReq and present and RemoveVulnerabilityIndicator then
            pcall(RemoveVulnerabilityIndicator, enemy)
        end
    end
    local triggerArgs = { TriggeredByTable = enemy, triggeredById = enemy.ObjectId, EffectName = name, Exists = true }
    if name == "DamageOverTime" and present and ClearPoisonEffectStacks then
        pcall(ClearPoisonEffectStacks, triggerArgs)
    elseif name == "DemeterSlow" then
        if enemy.Slowed and present and ChillClearPresentation then
            pcall(ChillClearPresentation, enemy, enemy.ObjectId)
        end
        enemy.Slowed = nil
        enemy.SpeedMultiplier = 1
    elseif name == "ReduceDamageOutput" and enemy.OutgoingDamageModifiers then
        for i, data in pairs(enemy.OutgoingDamageModifiers) do
            if data.Name == name then
                enemy.OutgoingDamageModifiers[i] = nil
                break
            end
        end
    elseif name == "Charm" then
        enemy.Charmed = false
        if CharmClear then
            pcall(CharmClear, triggerArgs)
        end
        pcall(ClearEffect, { Id = enemy.ObjectId, Name = "Charm" })
    elseif name == "AthenaBackstabVulnerability" and AthenaBackstabVulnerabilityClear then
        pcall(AthenaBackstabVulnerabilityClear, triggerArgs)
    elseif name == "MarkRuptureTarget" and present and MarkRuptureTargetClear then
        pcall(MarkRuptureTargetClear, triggerArgs)
    elseif name == "MarkBondTarget" and MarkBondTargetClear then
        pcall(MarkBondTargetClear, triggerArgs)
    end
    if enemy.HasHealthBar and present and UpdateHealthBar then
        pcall(UpdateHealthBar, enemy, 0, { Force = true })
    end
end

local function SyncEnemyStatuses(record, wanted)
    local enemy = record.Enemy
    if not enemy or enemy.IsDead then
        return
    end
    local prev = applyingSync
    applyingSync = true
    for name, stacks in pairs(wanted) do
        local localStacks = record.LocalEffects[name] or 0
        local syncedStacks = record.SyncedEffects[name]
        if stacks > localStacks and syncedStacks ~= stacks then
            ApplySyncedOne(enemy, name, stacks, syncedStacks ~= nil or localStacks > 0)
            record.SyncedEffects[name] = stacks
        elseif stacks <= localStacks and syncedStacks then
            record.SyncedEffects[name] = nil
        end
    end
    for name in pairs(record.SyncedEffects) do
        if not wanted[name] then
            record.SyncedEffects[name] = nil
            if not record.LocalEffects[name] then
                ClearSyncedOne(enemy, name)
            end
        end
    end
    applyingSync = prev
end

local function MergedOwnerEffects(record)
    local merged = {}
    for name, stacks in pairs(record.LocalEffects) do
        merged[name] = stacks
    end
    for _, peerState in pairs(record.PeerEffects) do
        for name, stacks in pairs(UnpackStatus(peerState.Mask, peerState.Stacks)) do
            merged[name] = math.max(merged[name] or 0, stacks)
        end
    end
    return merged
end

local function NewRecord(enemy)
    local record = { Enemy = enemy, Ready = true, Scale = 1, Total = 0, Applied = {}, Born = HcoTime(),
        LocalEffects = {}, SyncedEffects = {}, PeerEffects = {}, StatusSeq = 0, StatusDirtyUntil = 0 }
    EnemyActions.NewRecord(record)
    recordOf[enemy] = record
    return record
end

local function WantedScale(enemy)
    local difficulty = DIFFICULTY[state.Fighters]
    return enemy.IsBoss and difficulty.Boss or difficulty.Health
end

-- La dificultad acompana a cuantos pelean. La barra de vida no cambia de lugar.
local function Rescale(record)
    local enemy = record.Enemy
    local wanted = WantedScale(enemy)
    if wanted == record.Scale or not enemy.Health or (enemy.MaxHealth or 0) <= 1 then
        return
    end
    local change = wanted / record.Scale
    record.Scale = wanted
    enemy.MaxHealth, enemy.Health = enemy.MaxHealth * change, enemy.Health * change
    if enemy.HealthBuffer then
        enemy.HealthBuffer = enemy.HealthBuffer * change
    end
    if enemy.MaxHealthBuffer then
        enemy.MaxHealthBuffer = enemy.MaxHealthBuffer * change
    end
end

local function Register(enemy)
    if not Active() or not enemy.ObjectId or recordOf[enemy] or CurrentDeathAreaRoom or not IsShared(enemy.Name)
        or IsLocalThread() then
        return
    end
    local record = NewRecord(enemy)
    record.Fresh = spawning
    if enemy.MaxHealth > 0 and enemy.Health and enemy.Health < enemy.MaxHealth and not enemy.PreDamageIfEncounterCompleted then
        record.PreDamage = 1 - enemy.Health / enemy.MaxHealth -- por una mejora mia
    end
    if state.Role == OWNER then
        GiveNumber(record)
        Rescale(record)
    else
        state.Loose[record] = true
    end
end

local function BecomeOwner()
    local wasFollower = state.Role == FOLLOWER
    state.Role, state.Owner = OWNER, nil
    HcoFoesReset()
    for id, record in pairs(state.Foes) do
        record.Applied, record.Total, record.Latest, record.RemoteHealth = {}, 0, nil, nil
        EnemyActions.ResetRecord(record)
        state.LastId = math.max(state.LastId, id)
    end
    local loose = {}
    for record in pairs(state.Loose) do
        table.insert(loose, record)
    end
    table.sort(loose, function(a, b) return a.Enemy.ObjectId < b.Enemy.ObjectId end)
    for _, record in ipairs(loose) do
        GiveNumber(record)
    end
    state.Loose = {}
    for _, record in pairs(state.Foes) do
        Rescale(record)
    end
    if wasFollower then
        HcoLog("Los enemigos los manejo yo desde ahora")
    end
end

local function BecomeFollower(owner)
    local wasOwner = state.Role == OWNER
    state.Role, state.Owner = FOLLOWER, owner
    HcoFoesReset()
    for _, record in pairs(state.Foes) do
        record.Id = nil
        record.Applied, record.Total, record.Latest, record.RemoteHealth = {}, 0, nil, nil
        EnemyActions.ResetRecord(record)
        record.Decision = 0
        state.Loose[record] = true
    end
    state.Foes, state.Latest, state.LastSeq, state.FirstNews = {}, {}, nil, nil
    state.LastNews = HcoTime()
    if wasOwner then
        -- Dos empezaron a crear enemigos a la vez: manda uno solo.
        local encounter = CurrentRun.CurrentRoom.Encounter
        if encounter then
            encounter.CancelSpawns = true
        end
        notifyExistingWaiters("RequiredEnemyKilled")
    end
end

-- El dueno se fue y sigue otro, que era seguidor como yo: sus enemigos llevan los mismos numeros que mis copias.
local function FollowAnother(owner)
    state.Owner = owner
    HcoFoesReset()
    for _, record in pairs(state.Foes) do
        record.Total, record.Latest, record.RemoteHealth = 0, nil, nil
        EnemyActions.ResetRecord(record)
        record.Decision = 0
    end
    state.Latest, state.LastSeq, state.FirstNews = {}, nil, nil
    state.Done, state.SpawnedAll, state.Cleared, state.OwnerPaused = {}, false, false, false
    HcoLog("Los enemigos los maneja el jugador " .. owner.Number)
end

------------------------------------------------------------------- Quien maneja los enemigos

-- Mejor uno que este peleando; si no, el primero de la lista comun.
local function Before(dead, order, otherDead, otherOrder)
    if dead ~= otherDead then
        return not dead
    end
    return order < otherOrder
end

-- Si ese amigo esta en esta sala, y si esta por entrar.
local function Locate(peer)
    local room, here = CurrentRun.CurrentRoom, state.Here
    if not peer or not peer.InRun then
        return false, false
    end
    local same = peer.Room == room.Name and peer.Depth == here.Depth and (peer.Flipped == true) == (room.Flipped == true)
    return same, not same and peer.Leaving and peer.Next == room.Name and peer.Depth == here.Depth - 1
end

local function ForgetPeerContributions(friend)
    for _, record in pairs(state.Foes) do
        record.Applied[friend] = nil
        if record.PeerEffects[friend] then
            record.PeerEffects[friend] = nil
            SyncEnemyStatuses(record, MergedOwnerEffects(record))
        end
    end
end

local function UpdateRole(now, dead)
    local owner, before, fighters, connecting = nil, 0, dead and 0 or 1, false
    local ownerIsHere = false
    state.Near, state.Missing = {}, nil
    state.PeerEpochs = state.PeerEpochs or {}
    for number, previous in pairs(state.PeerEpochs) do
        if Friends.Get(number) ~= previous then
            ForgetPeerContributions(previous)
            state.PeerEpochs[number] = nil
        end
    end
    for _, friend in ipairs(Friends.All()) do
        state.PeerEpochs[friend.Number] = friend
        local peer = friend.Peer
        local same, coming = Locate(peer)
        connecting = connecting or (friend.Connected and not peer)
        ownerIsHere = ownerIsHere or (same and friend == state.Owner)
        if same or coming then
            table.insert(state.Near, friend)
            if not peer.Dead and not peer.Silent then
                fighters = fighters + 1
                state.Missing = state.Missing or not (same and peer.Fighting) and friend or nil
            end
            if Before(peer.Dead, friend.Order, dead, Friends.MyOrder) then
                before = before + 1
            end
            if same and peer.Owner and not peer.Silent
                and (not owner or Before(peer.Dead, friend.Order, owner.Peer.Dead, owner.Order)) then
                owner = friend
            end
        end
    end
    state.Fighters = math.max(1, fighters)

    if state.Role == FOLLOWER then
        if owner then
            state.LastOwner = now
            if owner ~= state.Owner then
                FollowAnother(owner)
            end
            return
        end
        local silence = now - math.max(state.LastOwner or state.Since, 0)
        if not Friends.Any() or silence > (ownerIsHere and LOST_TIME or LEFT_TIME) + before * TURN_TIME then
            BecomeOwner()
        end
        return
    end
    if owner then
        if not state.Role or Before(owner.Peer.Dead, owner.Order, dead, Friends.MyOrder) then
            state.LastOwner = now
            BecomeFollower(owner)
        end
        return
    end
    if state.Role == OWNER then
        return
    end
    if ((connecting and now - state.Since < 5) or before > 0) and now - state.Since < OWNER_WAIT then
        return -- lo va a manejar otro
    end
    BecomeOwner()
end

------------------------------------------------------------------- Dueno: que mando

local function IsInvulnerable(enemy)
    return (enemy.InvulnerableFlags ~= nil and not IsEmpty(enemy.InvulnerableFlags))
        or (enemy.PersistentInvulnerableFlags ~= nil and not IsEmpty(enemy.PersistentInvulnerableFlags))
end

local function PresentRemoteImpact(record, isArmor, from)
    local enemy = record.Enemy
    if not enemy or enemy.IsDead or (enemy.Health or 0) <= 0 or enemy.InTransition or IsInvulnerable(enemy)
        or not CanPresentEnemy(enemy) then
        return
    end
    local now = HcoTime()
    if record.LastRemoteFlash and now - record.LastRemoteFlash < 0.09 then
        return
    end
    record.LastRemoteFlash = now
    local id = enemy.ObjectId
    local angle = from and HcoHasUnit(from) and GetAngleBetween({ Id = from, DestinationId = id }) or nil
    if Flash then
        Flash({ Id = id, Speed = isArmor and 2 or 0.85, MinFraction = isArmor and 1 or 0.7,
            MaxFraction = 0.0, Color = isArmor and Color.ArmorFlashGold or Color.White,
            Duration = isArmor and 0.24 or 0.15, ExpireAfterCycle = true })
    end
    if Shake then
        Shake({ Id = id, Distance = isArmor and 10 or 6, Speed = isArmor and 650 or 550, Duration = 0.15, Angle = angle })
    end
    local spark = isArmor and "HitSparkArmor" or (GetDamagedFx and GetDamagedFx(enemy, nil))
    if spark then
        CreateAnimation({ DestinationId = id, Name = spark, Angle = angle and (angle + 180) or 0,
            Scale = isArmor and enemy.HitSparkScale or nil, OffsetZ = isArmor and enemy.HitSparkOffsetZ or nil })
    end
end

local function ShowRemoteDamageText(enemy, amount)
    if amount >= 1 and DisplayDamageText and ScreenAnchors and CanPresentEnemy(enemy) and not IsInvulnerable(enemy) then
        -- El juego necesita una clave de agrupacion. Separa estos numeros de los golpes locales.
        thread(DisplayDamageText, enemy, { DamageAmount = math.floor(amount + 0.5), IsCrit = false, EffectName = "HcoRemoteDamage" })
    end
end

local function FoeFlags(record, now)
    local enemy = record.Enemy
    return (enemy.IsAggroed and AGGROED or 0) + (enemy.InTransition and CHANGING or 0) + (enemy.IsClone and CLONE or 0)
        + (record.Fresh and now - record.Born < 1.5 and FRESH or 0) + (EnemyActions.IsStunned(record, now) and STUNNED or 0)
        + (IsInvulnerable(enemy) and INVULNERABLE or 0)
end

local function SendFoes(now)
    local room, here = CurrentRun.CurrentRoom, state.Here
    local encounter = room.Encounter or {}
    local flags = state.SpawnedAll and SPAWNED_ALL or 0
    if encounter.InProgress == false or encounter.Completed then
        flags = flags + CLEARED
    end
    if state.Paused then
        flags = flags + PAUSED
    end
    HcoFoesBegin(here.Place, here.Depth, state.LastId, flags)
    local indexes = {}
    for _, name in ipairs(state.Order) do
        indexes[name] = HcoFoesEncounter(name, state.Done[name] or 0) or 0
    end
    for _, wave in pairs(encounter.SpawnWaves or {}) do
        for _, spawn in pairs(type(wave) == "table" and wave.Spawns or {}) do
            if IsShared(spawn.Name) and not indexes["tipo " .. spawn.Name] then
                indexes["tipo " .. spawn.Name] = 1
                HcoFoesType(spawn.Name)
            end
        end
    end
    local numbers = {}
    for number, hero in CoopPlayers.PlayersIterator() do
        numbers[hero] = number
    end
    for id = math.max(1, state.LastId - 255), state.LastId do
        local record = state.Foes[id]
        if record and Alive(record) then
            local enemy = record.Enemy
            local at = GetLocation({ Id = enemy.ObjectId })
            if at and at.X then
                record.X, record.Y = at.X, at.Y
            end
            local target = numbers[record.Target or ""] or 0
            HcoFoe(id, FoeFlags(record, now), target, record.Encounter and indexes[record.Encounter] or 0, record.Decision,
                math.min(255, math.floor(enemy.HitShields or 0)), enemy.Name, enemy.ObjectId, record.Weapon or "",
                record.X or 0, record.Y or 0, GetAngle({ Id = enemy.ObjectId }) or 0, enemy.Health or 0,
                enemy.MaxHealth or 0, enemy.HealthBuffer or 0, record.Stage or 0, record.Attacks,
                record.Moves, record.Hops, record.AttackWeapon or "", record.Point)
            local mask, stacks = PackStatus(MergedOwnerEffects(record))
            HcoFoeStatus(mask, stacks, EnemyActions.StunMs(record, now))
            for _, friend in ipairs(state.Near) do
                HcoFoeAck(friend.Number, record.Applied[friend] or 0)
            end
        end
    end
    for _, friend in ipairs(state.Near) do
        HcoFoesSend(friend.Number)
    end
end

------------------------------------------------------------------- Dueno: los golpes de los demas

-- Es como el juego reparte el dano entre enemigos unidos: sin atacante, asi que no activa nada mio.
local function DamageQuietly(enemy, amount)
    if enemy.IsDead then
        return
    end
    local skipText = enemy.SkipDamageText
    enemy.SkipDamageText = true -- los numeros de su dano los ve cada uno
    thread(original.Damage, enemy, { EffectName = "DamageShare", DamageAmount = amount, Silent = false, PureDamage = true })
    enemy.SkipDamageText = skipText
end

local function ApplyHit(record, amount, from)
    local enemy = record.Enemy
    if amount <= 0.01 or enemy.IsDead or IsInvulnerable(enemy) or enemy.InTransition or not enemy.Health then
        return
    end
    SharedEnemies.Stats.Applied = SharedEnemies.Stats.Applied + amount
    local health, armor, shields = enemy.Health, enemy.HealthBuffer or 0, enemy.HitShields or 0
    if shields > 0 then
        DamageQuietly(enemy, amount)
    else
        -- La armadura se rompe con un golpe aparte.
        if armor > 0 then
            DamageQuietly(enemy, math.min(armor, amount))
            amount = amount - armor
        end
        if amount > 0.01 then
            if enemy.AIEndHealthThreshold then
                amount = math.min(amount, enemy.Health - enemy.MaxHealth * enemy.AIEndHealthThreshold + 1)
            end
            if amount > 0 then
                DamageQuietly(enemy, amount)
            end
        end
    end
    local armorLoss = armor - (enemy.HealthBuffer or 0)
    local appliedAmount = health - enemy.Health + armorLoss
    if appliedAmount > 0.01 or (enemy.HitShields or 0) < shields then
        PresentRemoteImpact(record, armorLoss > 0 or (enemy.HitShields or 0) < shields, from)
        state.SendSoon = true
        ShowRemoteDamageText(enemy, appliedAmount)
    end
end

local function ReceiveHits(now, friend)
    local here, number = state.Here, friend.Number
    local id, flags, total, x, y, age = HcoHitNext(number, here.Place, here.Depth, 0)
    while id do
        local record = state.Foes[id]
        if record and Alive(record) then
            local amount = total - (record.Applied[friend] or 0)
            if amount > 0.01 then
                record.Applied[friend] = total
                local hero = CoopPlayers.GetHero(number)
                ApplyHit(record, amount, hero and hero.ObjectId)
            end
            local sMask, sStacks, sStunMs, sSeq = HcoHitStatusOf(number, here.Place, here.Depth, id)
            if sMask and HasFlag(flags, HIT_STATUS) then
                local prev = record.PeerEffects[friend]
                if not prev or prev.Seq ~= sSeq or prev.Mask ~= sMask or prev.Stacks ~= sStacks then
                    record.PeerEffects[friend] = { Mask = sMask, Stacks = sStacks, Seq = sSeq }
                    SyncEnemyStatuses(record, MergedOwnerEffects(record))
                    state.SendSoon = true
                end
            end
            if age < PUSH_NEWS then
                if HasFlag(flags, HIT_STUNNED) then
                    record.StunnedBy = friend
                    EnemyActions.Stun(record, sStunMs and sStunMs > 0 and sStunMs / 1000 or nil)
                elseif record.StunnedBy == friend then
                    record.StunnedBy = nil
                    EnemyActions.WakeUp(record)
                end
                if HasFlag(flags, HIT_PUSHED) and not record.Enemy.IsBoss and (record.PushX ~= x or record.PushY ~= y) then
                    record.PushX, record.PushY, record.PushUntil = x, y, now + 0.3
                end
            end
        end
        id, flags, total, x, y, age = HcoHitNext(number, here.Place, here.Depth, id)
    end
end

local function MoveTowards(enemy, at, x, y, part)
    Teleport({ Id = enemy.ObjectId, OffsetX = at.X + (x - at.X) * part, OffsetY = at.Y + (y - at.Y) * part })
end

local function FollowPushes(now, dt)
    for _, record in pairs(state.Foes) do
        if record.PushUntil then
            local at = Alive(record) and GetLocation({ Id = record.Enemy.ObjectId }) or nil
            local distance = at and at.X and math.sqrt((record.PushX - at.X) ^ 2 + (record.PushY - at.Y) ^ 2) or 0
            if now > record.PushUntil or distance < 15 or distance > 600 then
                record.PushUntil = nil
                if at and at.X then
                    EnemyActions.KeepWalking(record)
                end
            else
                MoveTowards(record.Enemy, at, record.PushX, record.PushY, 1 - math.exp(-14 * dt))
            end
        end
    end
end

-- Lo que pasa seguido va cada tanto; lo que pasa de golpe, enseguida.
local function TimeToSend(now)
    local past = now - (state.LastSend or 0)
    if past < SEND_INTERVAL and not (state.SendSoon and past >= SOON) then
        return false
    end
    state.LastSend, state.SendSoon = now, false
    return true
end

local function OwnerFrame(now, dt)
    state.Paused = dt <= 0
    for _, record in pairs(state.Foes) do
        Rescale(record)
        if dt > 0 and Alive(record) then
            EnemyActions.Own(record, now)
        end
    end
    if not state.Near[1] then
        return
    end
    if dt > 0 then
        for _, friend in ipairs(state.Near) do
            ReceiveHits(now, friend)
        end
        FollowPushes(now, dt)
    end
    if TimeToSend(now) then
        SendFoes(now)
    end
end

------------------------------------------------------------------- Seguidor: mis copias

local function Anchor()
    local me, friend = CoopPlayers.GetHero(1), Friends.HeroesHere()[1]
    return me and me.IsDead and friend and friend.ObjectId or me.ObjectId
end

local function JoinGroup(record, latest)
    local name = latest.Encounter > 0 and state.EncounterNames[latest.Encounter]
    if name and record.Encounter ~= name then
        record.Encounter = name
        AddToGroup({ Id = record.Enemy.ObjectId, Name = name .. "Spawns" })
    end
end

local function LoadFoe(name)
    if not state.Loaded[name] then
        state.Loaded[name] = true
        LoadPackages({ Name = name })
        if EnemyData[name].Binks then
            PreLoadBinks({ Names = EnemyData[name].Binks })
        end
    end
end

-- En Eliseo, un alma levanta el arma del suelo y vuelve a ser soldado: esa arma ya no esta.
local function TakeWeapon(name, latest)
    local best, distance = nil, 200
    for id, obstacle in pairs(MapState.ActiveObstacles or {}) do
        if obstacle.SwapToUnitOnPickup and name:sub(1, #obstacle.SwapToUnitOnPickup) == obstacle.SwapToUnitOnPickup then
            local at = GetLocation({ Id = id })
            local away = at and at.X and math.sqrt((at.X - latest.X) ^ 2 + (at.Y - latest.Y) ^ 2) or distance
            if away < distance then
                best, distance = id, away
            end
        end
    end
    if best then
        MapState.ActiveObstacles[best] = nil
        Destroy({ Id = best })
    end
end

local function CreateCopy(id, name, latest)
    LoadFoe(name)
    if not latest.Fresh then
        Safe(TakeWeapon, name, latest)
    end
    local anchor = Anchor()
    local from = GetLocation({ Id = anchor })
    local enemy = DeepCopyTable(EnemyData[name])
    enemy.StartAggroed = latest.Aggroed or enemy.StartAggroed
    enemy.ObjectId = original.SpawnUnit({ Name = name, Group = "Standing", DestinationId = anchor,
        OffsetX = latest.X - from.X, OffsetY = latest.Y - from.Y, DoActivatePresentation = latest.Fresh })
    Teleport({ Id = enemy.ObjectId, OffsetX = latest.X, OffsetY = latest.Y })
    local record = NewRecord(enemy)
    record.Id, record.Ready, record.Latest, record.Copied = id, false, latest, true
    state.Foes[id] = record
    SharedEnemies.Stats.Spawned = SharedEnemies.Stats.Spawned + 1
    thread(function()
        original.SetupEnemyObject(enemy, CurrentRun)
        JoinGroup(record, latest)
        if latest.Clone then
            enemy.IsClone = true
            SetAlpha({ Id = enemy.ObjectId, Fraction = 0.4 })
        end
        record.Ready = true
        if enemy.UseBossHealthBar and CanPresentEnemy(enemy) then
            CreateHealthBar(enemy)
        end
    end)
    return record
end

-- El mismo enemigo puede estar ya en mi mapa: los jefes y otros vienen puestos.
local function Claim(id, latest)
    local name = FoeName(latest.Type)
    if not name then
        return nil
    end
    local found
    for record in pairs(state.Loose) do
        if record.Enemy.Name == name and Alive(record)
            and (record.Enemy.ObjectId == latest.ObjectId or (record.Enemy.IsBoss and not found)) then
            found = record
            if record.Enemy.ObjectId == latest.ObjectId then
                break
            end
        end
    end
    if not found then
        return CreateCopy(id, name, latest)
    end
    state.Loose[found] = nil
    state.Foes[id] = found
    found.Id, found.Latest = id, latest
    if found.PreDamage then
        found.Total = found.PreDamage * latest.MaxHealth
        found.PreDamage = nil
    end
    return found
end

local function Lowest(enemy)
    return math.max(1, enemy.AIEndHealthThreshold and enemy.AIEndHealthThreshold * enemy.MaxHealth + 1 or 0)
end

-- El dueno ya paso a la etapa siguiente de la pelea: termina la mia.
local function EndStage(enemy)
    if enemy.AIEndHealthThreshold then
        enemy.Health = math.min(enemy.Health, enemy.MaxHealth * enemy.AIEndHealthThreshold)
        if not IsInvulnerable(enemy) then
            SetUnitInvulnerable(enemy, "HcoOwnerProt")
        end
    end
    if enemy.AIEndWithSpawnedEncounter and enemy.SpawnedEncounter then
        enemy.SpawnedEncounter.Completed = true
    end
end

local function UpdateArmor(enemy, armor)
    local before = enemy.HealthBuffer or 0
    if armor > 0 then
        enemy.MaxHealthBuffer = math.max(enemy.MaxHealthBuffer or 0, armor) -- la barra de vida lo necesita
    end
    if before > 0 and armor <= 0 then
        enemy.HealthBuffer = 0
        DoEnemyHealthBufferDeplete(enemy)
        if CanPresentEnemy(enemy) and ArmorBreakPresentation then thread(ArmorBreakPresentation, enemy) end
    elseif before <= 0 and armor > 0 then
        enemy.HealthBuffer = armor
        DoEnemyHealthBuffered(enemy)
    elseif enemy.HealthBuffer then
        enemy.HealthBuffer = armor
    end
end

local function UpdateHealth(record, latest, previous)
    local enemy = record.Enemy
    if record.Stage and latest.Stage > record.Stage then
        EndStage(enemy)
        return
    end
    -- Mientras cambia de fase, el juego le devuelve la vida en cada PC.
    if latest.Changing or enemy.InTransition or not enemy.Health or (record.Stage and latest.Stage < record.Stage) then
        return
    end
    local health, armor, shields = enemy.Health, enemy.HealthBuffer or 0, enemy.HitShields or 0
    -- Lo que pegue y el dueno todavia no desconto.
    local pending = math.max(0, record.Total - latest.Ack)
    enemy.MaxHealth = latest.MaxHealth
    if pending < 0.01 or latest.HitShields == 0 then
        enemy.HitShields = latest.HitShields
    end
    if latest.HitShields == 0 then
        UpdateArmor(enemy, math.max(0, latest.Armor - pending))
        pending = math.max(0, pending - latest.Armor)
    else
        UpdateArmor(enemy, latest.Armor)
        pending = 0
    end
    local limit = enemy.AIEndHealthThreshold and enemy.AIEndHealthThreshold * enemy.MaxHealth
    if limit and latest.Health <= limit then
        enemy.Health = latest.Health
        if not IsInvulnerable(enemy) then
            SetUnitInvulnerable(enemy, "HcoOwnerProt")
        end
    elseif latest.Health <= 0 then
        enemy.Health = 0
    else
        enemy.Health = math.min(latest.Health, math.max(Lowest(enemy), latest.Health - pending))
    end
    local healthLoss = health - enemy.Health
    local armorLoss = armor - (enemy.HealthBuffer or 0)
    local shieldLoss = shields - (enemy.HitShields or 0)
    if previous and previous[5] == latest.MaxHealth and previous[6] == latest.Stage
        and not latest.Invulnerable and not IsInvulnerable(enemy) and not enemy.IsDead then
        -- Compara valores confirmados, no la prediccion local. El acuse cuenta
        -- tambien los golpes propios que ya se mostraron entre dos instantaneas.
        local ack = math.max(0, latest.Ack - previous[4])
        local shieldsDown = math.max(0, previous[3] - latest.HitShields)
        local ownShieldHits = math.min(shieldsDown, ack)
        local remoteShield = shieldLoss > 0 and shieldsDown > ownShieldHits
        local confirmedLoss = previous[1] + previous[2] - latest.Health - latest.Armor
        local remoteDamage = math.min(math.max(0, healthLoss + armorLoss), math.max(0, confirmedLoss - (ack - ownShieldHits)))
        if remoteDamage > 0.01 or remoteShield then
            PresentRemoteImpact(record, armorLoss > 0 or remoteShield)
            ShowRemoteDamageText(enemy, remoteDamage)
        end
    end
    if CanPresentEnemy(enemy) and (healthLoss ~= 0 or armorLoss ~= 0 or shieldLoss ~= 0) then
        if not enemy.HasHealthBar and not enemy.UseBossHealthBar and enemy.Health < enemy.MaxHealth and enemy.Health > 0 then
            CreateHealthBar(enemy)
        end
        UpdateHealthBar(enemy, 0, { Force = true })
    end
end

local function SyncProtection(record, latest, now)
    local enemy = record.Enemy
    if latest.Invulnerable then
        record.ProtDesyncSince = nil
        if not (enemy.InvulnerableFlags and enemy.InvulnerableFlags.HcoOwnerProt) then
            SetUnitInvulnerable(enemy, "HcoOwnerProt")
        end
        return
    end
    if enemy.InvulnerableFlags and enemy.InvulnerableFlags.HcoOwnerProt then
        SetUnitVulnerable(enemy, "HcoOwnerProt")
    end
    if record.Stage and latest.Stage > record.Stage and enemy.InTransition and not latest.Changing then
        enemy.InTransition = nil
    end
    if not latest.Changing and not enemy.InTransition and (not record.Stage or latest.Stage == record.Stage) and IsInvulnerable(enemy) then
        record.ProtDesyncSince = record.ProtDesyncSince or now
        if now - record.ProtDesyncSince > 0.6 then
            for flag in pairs(ShallowCopyTable(enemy.InvulnerableFlags or {})) do
                if flag ~= "HcoWait" then
                    SetUnitVulnerable(enemy, flag)
                end
            end
            record.ProtDesyncSince = nil
        end
    else
        record.ProtDesyncSince = nil
    end
end

local function UpdateCopy(record, latest)
    local enemy = record.Enemy
    record.Latest = latest
    record.Scale = WantedScale(enemy) -- la vida que llega ya trae la dificultad
    JoinGroup(record, latest)
    if latest.Aggroed and enemy.IsAggroed == false then
        thread(AggroUnit, enemy)
    end
    if latest.Stunned and not enemy.InTransition then
        EnemyActions.Stun(record, latest.StunMs and latest.StunMs > 0 and latest.StunMs / 1000 or nil)
    else
        EnemyActions.WakeUp(record)
    end
    if latest.StatusMask ~= nil then
        SyncEnemyStatuses(record, UnpackStatus(latest.StatusMask, latest.StatusStacks))
    end
    SyncProtection(record, latest, HcoTime())
    local previous = record.RemoteHealth
    UpdateHealth(record, latest, previous)
    if not previous then
        previous = {}
        record.RemoteHealth = previous
    end
    previous[1], previous[2], previous[3] = latest.Health, latest.Armor, latest.HitShields
    previous[4], previous[5], previous[6] = latest.Ack, latest.MaxHealth, latest.Stage
end

-- Murio en el juego del dueno. Si le pegue hace poco, para mis mejoras lo mate yo.
local function Die(record)
    local enemy = record.Enemy
    record.Dying = true
    state.Foes[record.Id] = nil
    if enemy.IsDead then
        return
    end
    SharedEnemies.Stats.Killed = SharedEnemies.Stats.Killed + 1
    local args = record.LastHit and HcoTime() - record.LastHitTime < 1.5 and record.LastHit or {}
    args.Killed, args.triggeredById = true, enemy.ObjectId
    thread(function()
        enemy.Health = 0
        if enemy.DeathAnimation and not enemy.ManualDeathAnimation then
            SetAnimation({ Name = enemy.DeathAnimation, DestinationId = enemy.ObjectId })
        end
        local before = enemy.PreDeathFunctionName and _G[enemy.PreDeathFunctionName]
        if before then
            before(enemy, enemy.PreDeathFunctionArgs)
        end
        original.Kill(enemy, args)
    end)
end

-- Estaba en mi mapa y en el del dueno no: desaparece sin mas.
local function Remove(record)
    local enemy = record.Enemy
    state.Loose[record] = nil
    if not Alive(record) then
        return
    end
    thread(function()
        local id = enemy.ObjectId
        CleanupEnemy(enemy)
        enemy.IsDead = true
        ActiveEnemies[id], RequiredKillEnemies[id] = nil, nil
        SetUnitProperty({ Property = "OnDeathWeapon", Value = "null", DestinationId = id })
        Destroy({ Id = id })
        notifyExistingWaiters("RequiredKillEnemyKilledOrSpawned")
        notifyExistingWaiters("RequiredEnemyKilled")
    end)
end

local function ReadFoes(now, topId, flags, encounters, types)
    state.SpawnedAll, state.Cleared = HasFlag(flags, SPAWNED_ALL), HasFlag(flags, CLEARED)
    state.OwnerPaused = HasFlag(flags, PAUSED)
    for i = 1, encounters do
        local hash, done = HcoFoesEncounterAt(i)
        local name = hash and EncounterName(hash)
        state.EncounterNames[i] = name
        if name then
            state.Done[name] = done
        end
    end
    for i = 1, types do
        local name = FoeName(HcoFoesTypeAt(i) or 0)
        if name then
            LoadFoe(name)
        end
    end

    local previous = 0
    while true do
        local id, marks, target, encounter, decision, shields, kind, objectId, weapon, x, y, angle, health, maxHealth, armor,
            ack, stage, age = HcoFoeNext(previous)
        if not id then
            break
        end
        previous = id
        local latest = state.Latest[id]
        if not latest then
            latest = {}
            state.Latest[id] = latest
        elseif (x - latest.X) ^ 2 + (y - latest.Y) ^ 2 > 300 ^ 2 then
            latest.JumpedAt = now
        end
        EnemyActions.Read(latest, id, decision, now)
        latest.At = now - age / 1000
        latest.Aggroed, latest.Changing = HasFlag(marks, AGGROED), HasFlag(marks, CHANGING)
        latest.Clone, latest.Fresh, latest.Stunned = HasFlag(marks, CLONE), HasFlag(marks, FRESH), HasFlag(marks, STUNNED)
        latest.Invulnerable = HasFlag(marks, INVULNERABLE)
        latest.Target, latest.Encounter, latest.HitShields = target, encounter, shields
        latest.Type, latest.ObjectId, latest.Weapon = kind, objectId, weapon
        latest.X, latest.Y, latest.Angle = x, y, angle
        latest.Health, latest.MaxHealth, latest.Armor, latest.Ack, latest.Stage = health, maxHealth, armor, ack, stage
        local sMask, sStacks, sStunMs = HcoFoeStatusOf(id)
        if sMask then
            latest.StatusMask, latest.StatusStacks, latest.StunMs = sMask, sStacks, sStunMs
        end
        local record = state.Foes[id]
        if record and kind ~= HcoHash(record.Enemy.Name) then
            state.Foes[id] = nil -- cambio el dueno, y para el ese numero es otro
            Remove(record)
            record = nil
        end
        record = record or Claim(id, latest)
        if record and record.Ready and not record.Enemy.IsDead then
            UpdateCopy(record, latest)
        end
    end

    local dead = {}
    for id, record in pairs(state.Foes) do
        if record.Ready and id <= topId and topId - id < 256 and not HcoFoeAlive(id) then
            table.insert(dead, record)
        end
    end
    for _, record in ipairs(dead) do
        state.Latest[record.Id] = nil
        Die(record)
    end
end

-- Si ya estan aqui todos los que viven en el juego del dueno.
local function AllCopied()
    local here = state.Here
    local seq, _, topId = HcoFoesInfo(state.Owner.Number, here.Place, here.Depth)
    if not seq or seq ~= state.LastSeq then
        return false
    end
    for id = math.max(1, topId - 255), topId do
        if HcoFoeAlive(id) and not (state.Foes[id] and state.Foes[id].Ready) then
            return false
        end
    end
    return true
end

local function SendHits(now)
    local any = false
    for id, record in pairs(state.Foes) do
        local pushing, stunned = record.PushUntil and now < record.PushUntil, EnemyActions.IsStunned(record, now)
        local mask, stacks = PackStatus(record.LocalEffects)
        local hasStatus = mask > 0 or record.StatusDirtyUntil > now
        if record.Latest and (pushing or stunned or EnemyActions.JustWokeUp(record, now) or hasStatus or record.Total > record.Latest.Ack + 0.01) then
            any = true
            local sendStatus = hasStatus or record.StatusSeq > 0
            local flags = (pushing and HIT_PUSHED or 0) + (stunned and HIT_STUNNED or 0) + (sendStatus and HIT_STATUS or 0)
            HcoHit(id, record.Total, flags,
                pushing and record.PushX or record.Latest.X, pushing and record.PushY or record.Latest.Y)
            HcoHitStatus(mask, stacks, EnemyActions.StunMs(record, now), record.StatusSeq)
        end
    end
    if any then
        HcoHitsSend(state.Owner.Number, state.Here.Place, state.Here.Depth)
    end
end

local function FollowerFrame(now, dt)
    local here = state.Here
    local seq, _, topId, flags, encounters, types = HcoFoesInfo(state.Owner.Number, here.Place, here.Depth)
    if dt <= 0 then
        return
    end
    if seq and seq ~= state.LastSeq then
        state.LastSeq = seq
        state.FirstNews = state.FirstNews or now
        ReadFoes(now, topId, flags, encounters, types)
    end
    if state.FirstNews and now - state.FirstNews > LOOSE_TIME and next(state.Loose) then
        for record in pairs(state.Loose) do
            Remove(record)
        end
    end
    for _, record in pairs(state.Foes) do
        EnemyActions.Follow(record, now, dt)
    end
    if TimeToSend(now) then
        SendHits(now)
    end
end

------------------------------------------------------------------- Esperas del seguidor

-- Estas funciones corren en hilos del juego y pueden esperar.
local function WaitWhile(condition, limit, tag)
    local start = HcoTime()
    while condition() do
        if limit and HcoTime() - start > limit then
            return false
        end
        wait(0.1, tag)
    end
    return true
end

local function WaitForRole()
    WaitWhile(function()
        local friend = Active() and not state.Role and (state.Near[1] or Friends.Best())
        notice = friend and T("Esperando a %s", friend.Name) or nil
        return Active() and not state.Role
    end, OWNER_WAIT + 5, RoomThreadName)
    notice = nil
end

-- Hasta que el dueno termine de crear a los de este grupo y yo los tenga a todos.
local function WaitForSpawns(encounter, isMain)
    local round = state.Started[encounter.Name] or 1
    WaitWhile(function()
        if not Following() then
            return false
        end
        local finished = state.Cleared or (isMain and state.SpawnedAll) or (state.Done[encounter.Name] or 0) >= round
        return not finished or not AllCopied()
    end, nil, RoomThreadName)
end

local function WaitForCleared()
    WaitWhile(function() return Following() and not state.Cleared end, nil, RoomThreadName)
end

local function IsMainEncounter(encounter)
    local room = CurrentRun.CurrentRoom
    return encounter ~= nil and encounter == room.Encounter
end

local function IsChallengeEncounter(encounter)
    local room = CurrentRun and CurrentRun.CurrentRoom
    return room ~= nil and encounter ~= nil and encounter ~= room.Encounter and encounter == room.ChallengeEncounter
end

local function IsLocalEncounter(encounter)
    return IsChallengeEncounter(encounter) and not Active()
end

------------------------------------------------------------------- Lo que se cambia del juego

local function Hook(name, fun)
    original[name] = _G[name]
    if not original[name] then
        HcoLog("AVISO: el juego no tiene " .. name)
        return
    end
    _G[name] = fun
end

local function HookSpawns()
    Hook("SpawnUnit", function(args)
        if Following() and IsShared(args.Name) and not IsLocalThread() then
            -- El dueno lo crea en su juego y me llega por la red. Al que lo pidio se le da un punto invisible.
            local id = SpawnObstacle({ Name = "InvisibleTarget", DestinationId = args.DestinationId or Anchor() })
            dummies[id] = true
            thread(function()
                wait(1.0, RoomThreadName)
                Destroy({ Id = id })
            end)
            return id
        end
        spawning = args.DoActivatePresentation ~= false
        return original.SpawnUnit(args)
    end)

    Hook("SetupEnemyObject", function(enemy, ...)
        if enemy.ObjectId and dummies[enemy.ObjectId] then
            return
        end
        local results = table.pack(original.SetupEnemyObject(enemy, ...))
        Safe(Register, enemy)
        spawning = false
        return table.unpack(results, 1, results.n)
    end)

    Hook("HandleNextSpawn", function(encounter, ...)
        if IsLocalEncounter(encounter) then
            return AsLocal(original.HandleNextSpawn, encounter, ...)
        elseif Following() then
            return nil
        end
        local id = original.HandleNextSpawn(encounter, ...)
        local record = id and ActiveEnemies[id] and recordOf[ActiveEnemies[id]]
        if record then
            record.Encounter = encounter.Name
        end
        return id
    end)

    local function Begin(encounter)
        if Active() and encounter.Name then
            state.Started[encounter.Name] = (state.Started[encounter.Name] or 0) + 1
            if not state.Done[encounter.Name] and state.Role ~= FOLLOWER then
                state.Done[encounter.Name] = 0
                table.insert(state.Order, encounter.Name)
            end
        end
    end
    local function Finish(encounter, isMain)
        if Active() and encounter.Name and state.Role ~= FOLLOWER then
            state.Done[encounter.Name] = math.min(255, (state.Done[encounter.Name] or 0) + 1)
            if isMain then
                state.SpawnedAll = true
            end
        end
    end

    Hook("HandleEnemySpawns", function(encounter, ...)
        if not Active() or IsLocalEncounter(encounter) then
            return original.HandleEnemySpawns(encounter, ...)
        end
        local isMain = IsMainEncounter(encounter)
        Begin(encounter)
        if Following() and (encounter.SpawnWaves or encounter.Spawns) then
            encounter.SpawnWaves = {} -- lo demas (peligros, objetivos) es de cada uno
        end
        original.HandleEnemySpawns(encounter, ...)
        if Following() then
            Safe(WaitForSpawns, encounter, isMain)
        end
        Finish(encounter, isMain)
    end)

    Hook("HandleTimedSpawns", function(encounter, ...)
        if not Active() or IsLocalEncounter(encounter) then
            return original.HandleTimedSpawns(encounter, ...)
        end
        local isMain = IsMainEncounter(encounter)
        Begin(encounter)
        local over = false
        if Following() then
            -- Termina cuando se acaba el tiempo del dueno.
            thread(function()
                Safe(WaitForSpawns, encounter, isMain)
                if not over and Active() and (state.SpawnedAll or state.Cleared) then
                    encounter.TimeModifier = -1000000
                end
            end)
        end
        original.HandleTimedSpawns(encounter, ...)
        over = true
        if Following() then
            Safe(WaitForSpawns, encounter, isMain)
        end
        Finish(encounter, isMain)
    end)

    if StartChallengeEncounter then
        Hook("StartChallengeEncounter", function(challengeSwitch, ...)
            if Active() then
                state.SpawnedAll = false
                state.Cleared = false
                state.SendSoon = true
            end
            return original.StartChallengeEncounter(challengeSwitch, ...)
        end)
    end

    if HandleThanatosSpawn then
        Hook("HandleThanatosSpawn", function(eventSource, ...)
            return Dice("thanatos", original.HandleThanatosSpawn, eventSource, ...)
        end)
    end

    Hook("CheckForAllEnemiesDead", function(encounter, ...)
        local isChallenge = IsChallengeEncounter(encounter)
        if Following() and (encounter == nil or IsMainEncounter(encounter) or isChallenge) then
            Safe(WaitForCleared)
        end
        local results = table.pack(original.CheckForAllEnemiesDead(encounter, ...))
        -- Limpieza de bloqueo tras encuentro de Thanatos: evita que queden copias o marcas colgadas.
        if Active() and encounter and (encounter.ThanatosId ~= nil or encounter.EncounterType == "Thanatos") then
            for id, enemy in pairs(RequiredKillEnemies or {}) do
                if enemy and (enemy.IsDead or enemy.Name == "NPC_Thanatos_Field_01") then
                    RequiredKillEnemies[id] = nil
                end
            end
        end
        return table.unpack(results, 1, results.n)
    end)

    Hook("StartEncounter", function(run, room, encounter, ...)
        if Active() and room and encounter == room.Encounter then
            Safe(WaitForRole)
        end
        return original.StartEncounter(run, room, encounter, ...)
    end)

    -- Copias y refuerzos que crean los propios enemigos: llegan por la red.
    Hook("IllusionistSplit", function(enemy, ...)
        if Following() and recordOf[enemy] then
            RemoveEnemyUI(enemy)
            enemy.HasHealthBar = false
            return
        end
        return original.IllusionistSplit(enemy, ...)
    end)
    Hook("HandleBossSpawns", function(enemy, ...)
        if Following() and recordOf[enemy] then
            return
        end
        return original.HandleBossSpawns(enemy, ...)
    end)
end

local ROOM_OBJECT, BREAKABLE, FUSE, PILLAR = 9, 1, 2, 3
local pillarTypes = { "TartarusPillarBase04", "TartarusHalfPillarBase04", "AsphodelPillar06",
    "AsphodelDestructibleStalagmite", "ElysiumPillar06", "ElysiumDestructiblePillar", "StyxDestructiblePillar", "SurfaceDestructiblePillar" }
local function PillarType(name)
    if not name then return end
    for _, base in ipairs(pillarTypes) do
        if name == base or name == base .. "A" or name == base .. "B" or name == base .. "C" then return base end
    end
end
local function PillarReaction(name)
    return PillarType(name) and ObstacleData[name] and ObstacleData[name].ImpactReaction
end
local breaks = { Breakable = true, BreakableAsphodel = true, BreakableElysium = true, BreakableStyx = true, BreakableHighValue = true }
local function ObjectKind(object)
    if breaks[object.Name] then return BREAKABLE end
    if object.Name == "BlastCubeFused" and not object.PostFuseRevive then return FUSE end
end

local function SendObject(kind, at, stage)
    if kind and at and at.X and CurrentDeathAreaRoom == nil and not (isLeaving and isLeaving()) then
        HcoAction(ROOM_OBJECT, kind, (stage or 0) * 60, at.X, at.Y)
    end
end

function SharedEnemies.PlayRoomObject(kind, x, y, age, angle)
    if not Active() or not state.Here or CurrentDeathAreaRoom ~= nil or (isLeaving and isLeaving()) then return end
    if kind == PILLAR then
        local room, target
        room = CurrentRun.CurrentRoom
        for _, base in ipairs(pillarTypes) do
            for _, id in ipairs(GetIdsByType({ Name = base }) or {}) do
                local at = GetLocation({ Id = id })
                if at and math.abs(at.X - x) <= 2 and math.abs(at.Y - y) <= 2 then
                    if target then return end
                    target = id
                end
            end
        end
        if not target then return end
        local saved = room.ObjectStates and room.ObjectStates[target]
        local name = saved and saved.SwapData or GetName({ Id = target })
        local reaction = PillarReaction(name)
        local nextName = reaction and reaction.SwapData
        local data = nextName and ObstacleData[nextName]
        local stage = nextName and ({ A = 1, B = 2, C = 3 })[nextName:sub(-1)]
        if not data or not stage or math.abs(angle - stage * 60) > 0.01 or not IdExists({ Id = target }) then return end
        if reaction.Animation then
            SetAnimation({ DestinationId = target, Name = reaction.Animation })
            RecordObjectState(room, target, "Animation", reaction.Animation)
        end
        if reaction.CausesOcclusion ~= nil then
            SetThingProperty({ Property = "CausesOcclusion", Value = reaction.CausesOcclusion, DestinationId = target })
        end
        local replacement = DeepCopyTable(data)
        replacement.ObjectId = target
        if MapState and MapState.ActiveObstacles then MapState.ActiveObstacles[target] = replacement end
        AttachLua({ Id = target, Table = replacement })
        if replacement.SpawnPropertyChanges then ApplyUnitPropertyChanges(replacement, replacement.SpawnPropertyChanges, true) end
        if replacement.OnSpawnFireFunction == "RegenerateElysiumPillar" and RegenerateElysiumPillar then
            thread(RegenerateElysiumPillar, replacement, CurrentRun)
        end
        RecordObjectState(room, target, "SwapData", nextName)
        return
    end
    if kind ~= BREAKABLE and kind ~= FUSE then return end
    -- El nombre puede variar por el oro local. Exige una unica coincidencia en el mismo punto.
    local target
    for id, object in pairs(ActiveEnemies or {}) do
        if ObjectKind(object) == kind and not object.IsDead and HcoHasUnit(id) then
            local at = GetLocation({ Id = id })
            if at and math.abs(at.X - x) <= 2 and math.abs(at.Y - y) <= 2 then
                if target then return end
                target = object
            end
        end
    end
    if not target or target.HcoRemoteObject or (kind == FUSE and target.FuseActivated) then return end
    target.HcoRemoteObject = true
    HcoLog("Objeto remoto: tipo=" .. kind .. " unidad=" .. target.ObjectId)
    if kind == BREAKABLE then
        -- Sin atacante remoto: el motor conserva la recompensa local de este objeto, una sola vez.
        original.Kill(target, { triggeredById = target.ObjectId, SkipOnDeathFunction = true })
    else
        local room, id = CurrentRun.CurrentRoom, target.ObjectId
        local delay = math.max(0.05, (target.FuseDuration or 1.5) - (age or 0))
        target.FuseActivated, target.CannotDieFromDamage = true, true
        if target.FuseAnimation then SetAnimation({ DestinationId = id, Name = target.FuseAnimation }) end
        thread(function()
            wait(delay, RoomThreadName)
            if CurrentRun.CurrentRoom ~= room or (isLeaving and isLeaving()) or target.IsDead
                or ActiveEnemies[id] ~= target or not HcoHasUnit(id) then return end
            -- La explosion remota es solo visual; no dispara el arma de muerte del mapa.
            SetUnitProperty({ DestinationId = id, Property = "OnDeathWeapon", Value = "null" })
            target.SpawnsEnemyOnDeath, target.OnDeathShakeScreenSpeed = false, nil
            CreateAnimation({ DestinationId = id, Name = "ZagGrenadeExplosionBase" })
            original.Kill(target, { triggeredById = id, SkipOnDeathFunction = true })
        end)
    end
end

local function HookDamage()
    if DoReaction then
        Hook("DoReaction", function(victim, reaction, ...)
            local id = victim and victim.ObjectId
            local name = id and GetName({ Id = id })
            local at = name and PillarType(name) and reaction and reaction.SwapData and GetLocation({ Id = id })
            local result = original.DoReaction(victim, reaction, ...)
            local stage = at and ({ A = 1, B = 2, C = 3 })[reaction.SwapData:sub(-1)]
            if stage then SendObject(PILLAR, at, stage) end
            return result
        end)
    end
    local function IsMine(args)
        local attacker = args.AttackerTable
        if attacker == nil then
            return true -- efectos, choques y dano compartido, siempre a partir de mis golpes
        end
        return attacker == CoopPlayers.GetHero(1)
            or (attacker.Name ~= nil and HeroData.DefaultHero.HeroAlliedUnits[attacker.Name] ~= nil)
    end

    Hook("Damage", function(victim, args)
        if not Active() or not victim or not args then
            return original.Damage(victim, args)
        end
        local record = recordOf[victim]
        if record and record.Id and args.EffectName then
            local info = STATUS_BY_NAME[args.EffectName]
            if info and info.Damaging and record.SyncedEffects[args.EffectName] and not record.LocalEffects[args.EffectName] then
                return -- el dano de un estado remoto lo descuenta quien lo aplico
            end
        end
        if record and record.Id and Following() then
            if not IsMine(args) then
                return
            end
            args.MinHealth = Lowest(victim) -- su vida se termina en el juego del dueno
        elseif state.Fighters > 1 and args.AttackerTable and recordOf[args.AttackerTable] and args.DamageAmount
            and not args.PureDamage and victim == CoopPlayers.GetHero(1) then
            args.DamageAmount = args.DamageAmount * DIFFICULTY[state.Fighters].Damage
        end
        return original.Damage(victim, args)
    end)

    Hook("DamageEnemy", function(victim, args)
        local record = recordOf[victim]
        local shields = victim.HitShields or 0
        local kind = not victim.IsDead and not victim.HcoRemoteObject and ObjectKind(victim)
        local fuseWasLit = victim.FuseActivated
        original.DamageEnemy(victim, args)
        if kind == FUSE and not fuseWasLit and victim.FuseActivated and IsMine(args) and HcoHasUnit(victim.ObjectId) then
            SendObject(kind, GetLocation({ Id = victim.ObjectId }))
        end
        if not record or not record.Id or not Active() or (args.DamageAmount or 0) <= 0 then
            return
        elseif not Following() then
            if args.AttackerTable and IsMine(args) then
                EnemyActions.MyHit(record, HcoTime())
                state.SendSoon = true
            end
        else
            local amount = (victim.HitShields or 0) < shields and 1 or args.DamageAmount
            local now = HcoTime()
            record.Total = record.Total + math.ceil(amount * 16) / 16
            record.LastHit, record.LastHitTime = args, now
            state.SendSoon = true
            EnemyActions.MyHit(record, now)
            SharedEnemies.Stats.Hits = SharedEnemies.Stats.Hits + 1
        end
    end)

    Hook("Kill", function(victim, args)
        local record = victim and recordOf[victim]
        if record then
            if Following() and not record.Dying and record.Id then
                return -- si de verdad murio, lo avisa el dueno
            end
        elseif victim and Active() and IsShared(victim.Name) then
            return AsLocal(original.Kill, victim, args)
        end
        local relay = victim and not victim.IsDead and not victim.HcoRemoteObject and args and IsMine(args)
            and ObjectKind(victim) == BREAKABLE
        local at = relay and victim.ObjectId and HcoHasUnit(victim.ObjectId) and GetLocation({ Id = victim.ObjectId })
        local result = original.Kill(victim, args)
        if relay and victim.IsDead then
            SendObject(BREAKABLE, at)
        end
        return result
    end)
end

local function HookBosses()
    -- La pelea de un jefe va por etapas y algunas se eligen al azar: tienen que ser las mismas.
    local function ChooseStage(enemy, stage, number)
        local reason = enemy.Name .. "/" .. number .. "/"
        local options = stage.SelectRandomAIStage and enemy[stage.SelectRandomAIStage]
        if options then
            local key = PickKey(options, reason .. "etapa")
            stage.SelectRandomAIStage = nil
            if key then
                OverwriteTableKeys(stage, options[key])
                options[key] = nil
            end
        end
        if stage.EquipRandomWeapon then
            local weapons = {}
            for _, weapon in pairs(stage.EquipRandomWeapon) do
                if not Contains(enemy.WeaponOptions, weapon) then
                    table.insert(weapons, weapon)
                end
            end
            table.sort(weapons)
            stage.EquipRandomWeapon = { weapons[PickKey(weapons, reason .. "arma")] }
        end
        if stage.RandomAIFunctionNames and #stage.RandomAIFunctionNames > 1 then
            stage.RandomAIFunctionNames =
                { stage.RandomAIFunctionNames[PickKey(stage.RandomAIFunctionNames, reason .. "plan")] }
        end
    end

    local function WaitForFriends(record)
        local enemy = record.Enemy
        SetUnitInvulnerable(enemy, "HcoWait")
        WaitWhile(function()
            local friend
            if Active() and not enemy.IsDead and state.Near[1] then
                if state.Role == OWNER then
                    friend = state.Missing
                elseif not (record.Latest and record.Latest.Stage >= 1) then
                    friend = state.Missing or state.Owner
                end
            end
            notice = friend and T("Esperando a %s", friend.Name) or nil
            return friend ~= nil
        end, BOSS_WAIT, enemy.AIThreadName)
        notice = nil
        SetUnitVulnerable(enemy, "HcoWait")
    end

    local function EnterStage(record, number)
        local enemy = record.Enemy
        if not Active() then
            return
        end
        if number == 1 and enemy.IsBoss then
            state.Fighting = true
            WaitForFriends(record)
        elseif Following() then
            WaitWhile(function()
                return Following() and not enemy.IsDead and record.Latest and record.Latest.Stage < number
            end, STAGE_WAIT, enemy.AIThreadName)
        end
    end

    -- El juego recorre las etapas con ipairs: asi se puede esperar entre una y otra.
    local function Stages(record, stages)
        return setmetatable({}, { __ipairs = function(proxy)
            local resumeAt = record.Stage
            return function(_, previous)
                local enemy, number = record.Enemy, resumeAt or previous + 1
                local stage = stages[number]
                if not stage then
                    return nil
                end
                if resumeAt then
                    -- El juego reinicio la inteligencia a mitad de una etapa: sigue desde ahi, sin repetir su entrada.
                    resumeAt = nil
                    return number, { RandomAIFunctionNames = stage.RandomAIFunctionNames }
                end
                Safe(EnterStage, record, number)
                Safe(ChooseStage, enemy, stage, number)
                record.Stage = number
                return number, stage
            end, proxy, 0
        end })
    end

    Hook("StagedAI", function(enemy, ...)
        local record = recordOf[enemy]
        if Active() and record and not record.HasStages then
            record.HasStages = true
            enemy.AIStages = Stages(record, enemy.AIStages)
        end
        return original.StagedAI(enemy, ...)
    end)

    for _, name in ipairs({ "PickHydraVariant", "SelectHarpySupportAIs" }) do
        Hook(name, function(...)
            if not Active() then
                return original[name](...)
            end
            return SharedEnemies.WithDice(name, original[name], ...)
        end)
    end

    Hook("SelectTheseusGod", function(enemy, ...)
        if not Active() or not Friends.Any() then
            return original.SelectTheseusGod(enemy, ...)
        end
        local gods = {}
        for name, loot in pairs(LootData) do
            if loot.GodLoot and not loot.DebugOnly and WeaponData["Theseus" .. name .. "Wrath"] then
                table.insert(gods, name)
            end
        end
        table.sort(gods)
        enemy.TheseusGodName = gods[PickKey(gods, "Theseus")] or "ArtemisUpgrade"
        LoadPackages({ Names = enemy.TheseusGodName })
    end)
end

------------------------------------------------------------------- Para los demas archivos

-- Mapa nuevo: no queda ningun enemigo de antes.
function SharedEnemies.Reset()
    state, notice, dummies, spawning = NewState(), nil, {}, false
    HcoFoesReset()
    if not CurrentRun or IsEmpty(CurrentRun.RoomHistory or {}) then
        mySeed = math.floor(HcoTime() * 1000003) % 2147483647 + 1
    end
end

-- En cada cuadro, despues de recibir. here: { Place, Depth }, false si aqui no se comparte nada, o nil si
-- todavia no se sabe. dead: mori y estoy mirando.
function SharedEnemies.Frame(now, dt, here, dead)
    if not Active() then
        return
    end
    if not here then
        state.Here, state.Near, state.Missing, state.Fighters = nil, {}, nil, 1
        if here == false and state.Role ~= OWNER then
            Safe(BecomeOwner)
        end
        return
    end
    state.Here = here
    Safe(function()
        UpdateRole(now, dead)
        if state.Role == OWNER then
            OwnerFrame(now, dt)
        elseif state.Role == FOLLOWER then
            FollowerFrame(now, dt)
        end
    end)
end

function SharedEnemies.IsOwner()
    return Active() and state.Here ~= nil and state.Role == OWNER and Friends.Any()
end

function SharedEnemies.IsFighting()
    return Active() and state.Here ~= nil and state.Fighting
end

function SharedEnemies.Notice()
    if notice then
        return notice
    elseif Following() and state.OwnerPaused and state.Near[1] and next(state.Foes) then
        return T("%s puso pausa", state.Owner.Name)
    end
    return nil
end

function SharedEnemies.Describe()
    local count = 0
    for _, record in pairs(state and state.Foes or {}) do
        if Alive(record) then
            count = count + 1
        end
    end
    local stats = SharedEnemies.Stats
    return string.format("enemigos=%s vivos=%d copiados=%d muertos=%d golpes=%d descontado=%.0f saltos=%d decisiones=%d "
            .. "propias=%d ataques=%d perdidos=%d",
        state and state.Role or "-", count, stats.Spawned, stats.Killed, stats.Hits, stats.Applied, stats.Snaps,
        stats.Decisions, stats.Fallbacks, stats.Attacks, stats.Missed)
end

-- Cada uno sigue con los enemigos que tiene.
function SharedEnemies.Stop()
    stopped, notice = true, nil
end

-- El motor guarda el lua_State que registra cada callback. Una corrutina de carga
-- puede liberarse antes de que el motor llame al callback en otra sala.
function SharedEnemies.RegisterStatusCallbacks()
    local _, main = coroutine.running()
    if not main then
        HcoLog("AVISO: callbacks de estados omitidos fuera del hilo principal de Lua")
        return
    end
    if OnEffectApply then
        OnEffectApply { function(triggerArgs)
            if applyingSync or not Active() or not triggerArgs then
                return
            end
            local victim = triggerArgs.TriggeredByTable
            local record = victim and recordOf[victim]
            if not record or not record.Id then
                return
            end
            local name = triggerArgs.EffectName
            if STUN_EFFECTS[name] then
                EnemyActions.OnStunApplied(record, triggerArgs.Duration)
                record.StatusDirtyUntil = HcoTime() + 0.6
            elseif STATUS_BY_NAME[name] then
                local stacks = math.max(1, math.min(15, math.floor(triggerArgs.Stacks or 1)))
                if record.LocalEffects[name] ~= stacks then
                    record.LocalEffects[name] = stacks
                    record.StatusSeq = (record.StatusSeq + 1) % 65536
                    record.StatusDirtyUntil = HcoTime() + 0.6
                    state.SendSoon = true
                end
            end
        end }
    end
    if OnEffectCleared then
        OnEffectCleared { function(triggerArgs)
            if applyingSync or not Active() or not triggerArgs then
                return
            end
            local victim = triggerArgs.TriggeredByTable
            local record = victim and recordOf[victim]
            local name = triggerArgs.EffectName
            if record and record.Id and name and record.LocalEffects[name] then
                record.LocalEffects[name] = nil
                record.StatusSeq = (record.StatusSeq + 1) % 65536
                record.StatusDirtyUntil = HcoTime() + 0.6
                state.SendSoon = true
                if state.Role == OWNER then
                    SyncEnemyStatuses(record, MergedOwnerEffects(record))
                end
            end
        end }
    end
    if OnEffectStackDecrease then
        OnEffectStackDecrease { function(triggerArgs)
            if applyingSync or not Active() or not triggerArgs then
                return
            end
            local victim = triggerArgs.TriggeredByTable
            local record = victim and recordOf[victim]
            local name = triggerArgs.EffectName
            if record and record.Id and name and record.LocalEffects[name] then
                local stacks = math.floor(triggerArgs.Stacks or 0)
                record.LocalEffects[name] = stacks > 0 and math.min(15, stacks) or nil
                record.StatusSeq = (record.StatusSeq + 1) % 65536
                record.StatusDirtyUntil = HcoTime() + 0.6
                state.SendSoon = true
            end
        end }
    end
end

local function HookHealthPresentation()
    local update, create, deferred = UpdateHealthBar, CreateHealthBar, DeferredCombatPresentation
    if update then
        UpdateHealthBar = function(enemy, ...)
            if CanPresentEnemy(enemy) and CombatPresentationDeferredHealthBars then
                return update(enemy, ...)
            end
        end
    end
    if create then
        CreateHealthBar = function(enemy, ...)
            if CanPresentEnemy(enemy) then
                return create(enemy, ...)
            end
        end
    end
    if deferred then
        DeferredCombatPresentation = function(...)
            if not EnemyHealthDisplayAnchors then
                CombatPresentationDeferredHealthBars = {}
                return
            end
            if CombatPresentationDeferredHealthBars then
                for id, args in pairs(CombatPresentationDeferredHealthBars) do
                    if not CanPresentEnemy(args[1]) or EnemyHealthDisplayAnchors[id] ~= args[2] then
                        CombatPresentationDeferredHealthBars[id] = nil
                    end
                end
                return deferred(...)
            end
        end
    end
end

function SharedEnemies.Install(roomIsLeaving)
    isLeaving = roomIsLeaving
    HookHealthPresentation()
    HookSpawns()
    HookDamage()
    HookBosses()
    EnemyActions.Install({ Records = recordOf, Active = Active, Following = Following, Dice = Dice, WeaponName = WeaponName,
        Stats = function() return SharedEnemies.Stats end,
        SendSoon = function() state.SendSoon = true end })
end

return SharedEnemies
