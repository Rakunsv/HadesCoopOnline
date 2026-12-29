-- Hades simulado: lo minimo para ejecutar los scripts reales de este mod y del mod base
-- fuera del juego. MOD_DIR, TN_DIR, FakeGetGhost, FakeSetGhost y FakeSetUnit los define test_mod.cpp.

local ME, FRIEND, AIM = 40000, 39999, 70001
local temp, loaded = {}, {}
Gamemodes, Handlers, Labels, Keys = {}, {}, {}, {}
Hero = { X = 1000, Y = 500, Angle = 0 }
Map = "RoomPreRun"
TeleportCount, PulseCount = 0, 0

local me, friend
local function NewHeroes()
    me = { Name = "yo", ObjectId = ME, Health = 50, MaxHealth = 50, Traits = {}, TraitDictionary = {}, Weapons = { SwordWeapon = true } }
    friend = { Name = "aliado", ObjectId = FRIEND, Health = 50, MaxHealth = 50, Traits = {}, TraitDictionary = {}, Weapons = { SwordWeapon = true } }
end
NewHeroes()

function SetTempRuntimeData(key, value) temp[key] = value end
function GetTempRuntimeData(key)
    if temp[key] == nil then return false end
    return true, temp[key]
end

------------------------------------------------------------ Motor y scripts del juego

local calls = {} -- cuantas veces se llamo a cada funcion original y con que personaje
local function Count(name) calls[name] = (calls[name] or 0) + 1 end

for _, name in ipairs({ "DebugPrint", "AddOutline", "SetUntargetable", "RemoveOutline", "SetColor", "ClearEffect",
    "StopCurrentStatusAnimation", "CheckDoorHealTrait", "UpdateHealthUI", "UnlockCamera", "RandomSynchronize",
    "RemoveInputBlock", "SetAlpha", "SwitchActiveUnit", "SetConfigOption", "CoopSetPlayerGamepad", "StopAnimation",
    "notifyExistingWaiters", "waitUntil", "wait", "killTaggedThreads", "NotifyWithinDistance", "Stop",
    "SelectTheseusGod", "Harpy3MapTransition", "HadesKillPresentation", "UnwrapRandomLoot", "GetTargetId",
    "DeathAreaRoomTransition", "EndEarlyAccessPresentation", "SetupHeroObject", "CheckDistanceTrigger",
    "EndEncounterEffects", "StartEncounterEffects", "RestoreUnlockRoomExits", "StartNewGame", "CheckForAllEnemiesDead",
    "GiveLoot", "OnEffectCanceled", "AttemptUseDoor", "TeardownRoomArt", "SetScaleX", "SetScaleY", "UpdateHeroTraitDictionary",
    "RemoveTrait", "AddTraitToHero", "CheckQuestStatus", "CheckProgressAchievements", "EquipKeepsake", "EquipAssist", "EquipWeaponUpgrade", "InitHeroLastStands", "UpdateLifePips", "LoadPackages",
    "SpawnUnit", "SetupEnemyObject", "HandleNextSpawn", "HandleEnemySpawns", "HandleTimedSpawns", "StartEncounter",
    "IllusionistSplit", "HandleBossSpawns", "Damage", "DamageEnemy", "Kill", "SelectWeapon", "StagedAI",
    "PickHydraVariant", "SelectHarpySupportAIs", "CreateBoonLootButtons", "DestroyBoonLootButtons" }) do
    _G[name] = function() Count(name) end
end

_threads = {}
function resume(co)
    local ok, message = coroutine.resume(co)
    assert(ok, message)
    return coroutine.status(co) == "dead" and "done" or nil
end
function thread(fun, ...) local args = { ... } resume(coroutine.create(function() fun(table.unpack(args)) end)) end
function IsEmpty(t) return t == nil or next(t) == nil end
function MergeTables(a, b)
    local out = {}
    for k, v in pairs(a) do out[k] = v end
    for k, v in pairs(b) do out[k] = v end
    return out
end
function CollapseTableOrdered(t) return t end
function TableLength(t)
    local count = 0
    for _ in pairs(t) do count = count + 1 end
    return count
end
function IsInputAllowed() return true end
EnemyData, EncounterData, ActiveEnemies, ScreenAnchors = {}, {}, {}, {}
function CalcOffset(angle, distance) return { X = math.cos(angle) * distance, Y = -math.sin(angle) * distance } end

function CoopGetPlayersCount() return 2 end
function CoopCreatePlayerUnit(player) assert(player == 2) Count("unidad nueva") FakeSetUnit(true) return FRIEND end
function CoopRemovePlayerUnit(player) assert(player == 2) Count("unidad quitada") FakeSetUnit(false) end

WeaponSets = {
    HeroMeleeWeapons = { "SwordWeapon", "SpearWeapon", "ShieldWeapon", "BowWeapon", "FistWeapon", "GunWeapon" },
    HeroWeaponSets = { SwordWeapon = { "SwordWeapon2", "SwordWeapon3", "SwordParry", "SwordWeaponDash" }, BowWeapon = { "BowSplitShot", "BowWeaponDash" } },
}
WeaponData = setmetatable({}, { __index = function(t, name)
    t[name] = { Name = name, Sounds = { ChargeSounds = { { Name = "carga " .. name } }, FireSounds = { { Name = "tiro " .. name } } } }
    return t[name]
end })
WeaponData.SwordWeapon.SecondaryWeapon, WeaponData.BowWeapon.SecondaryWeapon = "SwordParry", "BowSplitShot"
WeaponData.BowWeapon.WeaponBinks = { "ZagreusBow_Bink" }
WeaponUpgradeData = { SwordWeapon = { {}, { TraitName = "SwordCriticalParryTrait" } }, BowWeapon = { {} } }
GameData = { MissingPackages = {} }
RoomData = { A_Combat01 = { Name = "A_Combat01" } }
ConsumableData = { HealDropMinor = {}, StoreItem = {} }
MoneyObjects = {}
GameState = { RunHistory = { {} }, TraitsTaken = {} }
ActiveScreens = {}
MetaUpgradeData = { HealthMetaUpgrade = { ChangeValue = 5 } }
function GetNumMetaUpgrades() return 0 end
function CreateNewHero(_, args)
    return { Health = 50, MaxHealth = 50, Traits = {}, TraitDictionary = {}, Weapons = { [args.WeaponName] = true } }
end
function GetWeaponData(_, name) return WeaponData[name] end

Equipped, Animations, Effects, Sounds, Fired, WeaponProps, Obstacles = {}, {}, {}, {}, {}, {}, 0
local refused = {} -- armas que el motor no quiere disparar
function RefuseToFire(name) refused[name] = true end
function EquipWeapon(args)
    assert(args.DestinationId == FRIEND)
    for _, name in ipairs(args.Names or { args.Name }) do Equipped[name] = true end
end
function UnequipWeapon(args)
    assert(args.DestinationId == FRIEND and args.UnloadPackages == false)
    for _, name in ipairs(args.Names) do Equipped[name] = nil end
end
-- El mod base quita "Cache" y "Reset": con ellos el motor soltaria las animaciones de tu arma.
function PreLoadBinks(args) assert(args.Names and not args.Cache and not args.Reset) Count("PreLoadBinks") end
function SetWeaponProperty(args)
    assert(args.DestinationId == FRIEND and args.Value ~= nil, "no se deben tocar tus armas")
    WeaponProps[args.WeaponName .. "." .. args.Property] = args.Value
end
SetProjectileProperty = SetWeaponProperty
function GetWeaponDataValue(args)
    if args.Property == "ChargeCancelGraphic" then return "null" end
    if args.Property == "FireFx" and args.WeaponName ~= "RushWeapon" then return nil end
    return args.Property .. " " .. args.WeaponName
end
function RunWeaponMethod(args) assert(args.Id == FRIEND and args.Method == "RefillAmmo") Count("RefillAmmo") end
function SetAnimation(args) assert(args.DestinationId == FRIEND and args.Name) table.insert(Animations, args.Name) end
function CreateAnimation(args) assert(args.DestinationId == FRIEND and args.Name) table.insert(Effects, args.Name) end
function DoWeaponSounds(sounds, owner) assert(owner == friend) for _, s in ipairs(sounds or {}) do table.insert(Sounds, s.Name) end end
Stopped = {}
function StopWeaponSounds(event, sounds, owner) assert(sounds and owner == friend) Stopped[event] = true end
function SpawnObstacle(args) assert(args.Name == "BlankObstacle" and args.DestinationId == FRIEND) Obstacles = Obstacles + 1 return AIM end

function GetMapName() return Map end
function GetLocation(args)
    if args.Id == ME then return { X = Hero.X, Y = Hero.Y } end
    local x, y = FakeGetGhost()
    return { X = x, Y = y }
end
function GetDistance() return 100 end
function GetAngle(args) assert(args.Id == ME) return Hero.Angle end
function SetAngle(args) assert(args.Id == FRIEND and args.Angle) GhostAngle = args.Angle end
function SetGoalAngle(args) assert(args.Id == FRIEND and args.Angle) end
UnitProps = {}
function SetUnitProperty(args) assert(args.DestinationId == FRIEND) UnitProps[args.Property] = args.Value end
function Teleport(args)
    if args.Id == AIM then
        assert(args.DestinationId == FRIEND and args.OffsetX and args.OffsetY)
        return
    end
    if args.Id == ME and args.DestinationId == ME and not args.OffsetX then
        return -- el mod base lo hace al morir: te deja donde estas
    end
    assert(args.Id == FRIEND, "solo se puede teletransportar al jugador 2")
    if args.DestinationId == FRIEND then
        local x, y = FakeGetGhost()
        FakeSetGhost(x + args.OffsetX, y) -- esconderlo
        return
    end
    TeleportCount = TeleportCount + 1
    FakeSetGhost(args.OffsetX, args.OffsetY)
end
OnScreen = {}
local lastScreenId = 80000
function CreateScreenObstacle(args)
    assert(args.Name and args.Group and args.X and args.Y)
    lastScreenId = lastScreenId + 1
    return lastScreenId
end
function Destroy(args) assert(args.Id > 80000) OnScreen[args.Id] = nil end
function CreateTextBox(args)
    assert(args.Id == FRIEND or args.Id > 80000)
    if args.Id == FRIEND then table.insert(Labels, args.Text) else OnScreen[args.Id] = args.Text end
end
function ModifyTextBox(args) assert(OnScreen[args.Id]) OnScreen[args.Id] = args.Text or OnScreen[args.Id] end
function DestroyTextBox(args) OnScreen[args.Id] = nil end
function IsControlDown(args) assert(args.Names[1] == "AdvancedTooltip") return false end
function IsGodTrait() return false end
TraitData = setmetatable({}, { __index = function(t, name) t[name] = { Name = name } return t[name] end })

------------------------------------------------------------ Avisos del motor (OnHit, OnUsed...)

local listeners, received = {}, {}
local EVENTS = { "OnWeaponFired", "OnWeaponCharging", "OnWeaponChargeCanceled", "OnWeaponTriggerRelease",
    "OnPerfectChargeWindowEntered", "OnWeaponFailedToFire", "OnHit", "OnProjectileDeath", "OnDodge", "OnEffectApply",
    "OnEffectCleared", "OnEffectStackDecrease", "OnEffectDelayedKnockbackForce", "OnUsed", "OnActiveUseTarget",
    "OnActiveUseTargetLost" }
local function ResetEvents()
    listeners, received = {}, {}
    for _, name in ipairs(EVENTS) do
        listeners[name] = {}
        _G[name] = function(args)
            local names = type(args[1]) ~= "function" and args[1] or nil
            local handler = names and args[2] or args[1]
            assert(type(handler) == "function", name .. " sin funcion")
            table.insert(listeners[name], { Names = names, Handler = handler })
        end
    end
end
local function Emit(name, event)
    for _, listener in ipairs(listeners[name]) do
        if not listener.Names or (" " .. listener.Names .. " "):find(" " .. event.name .. " ", 1, true) then
            resume(coroutine.create(function() listener.Handler(event) end))
        end
    end
end

function FireWeaponFromUnit(args)
    assert(args.Id == FRIEND and args.DestinationId == AIM)
    if not refused[args.Weapon] then
        table.insert(Fired, args.Weapon)
        Emit("OnWeaponFired", { name = args.Weapon, OwnerTable = friend })
    end
end

-- Lo que harian los scripts del juego: se registran despues de los mods.
local function LoadGameScripts()
    for _, name in ipairs(EVENTS) do
        _G[name] { function(event)
            table.insert(received, { Name = name, Event = event, Hero = CurrentRun.Hero })
        end }
    end
    OnUsed { "ConsumableItems", function(event)
        table.insert(received, { Name = "recoger", Event = event, Hero = CurrentRun.Hero })
    end }
    OnUsed { "Money MoneySmall MoneyMedium MoneyLarge", function(event)
        assert(MoneyObjects[event.triggeredById], "dinero sin origen")
        MoneyObjects[event.triggeredById] = nil
        table.insert(received, { Name = "dinero", Event = event, Hero = CurrentRun.Hero })
    end }
end
local function Received(name)
    local found = {}
    for _, r in ipairs(received) do
        if r.Name == name then table.insert(found, r) end
    end
    received = {}
    return found
end

------------------------------------------------------------ Cargador de mods

local replaced = {
    -- Codigo del juego modificado: necesita el juego de verdad.
    ["GameModifed.lua"] = { SetupAdditional = function(_, _, hero, unit) hero.ObjectId = unit end },
}

-- Como el cargador real: la ruta es relativa al archivo que llama.
function FakeModRequire(source, name)
    local dir = source:gsub("^@", ""):gsub("\\", "/"):match("^(.*)/")
    local path = dir .. "/" .. name
    repeat
        local count
        path, count = path:gsub("[^/%.]+/%.%./", "", 1)
    until count == 0
    local tn = path:match(".*/TN_CoopMod/(.*)$")
    if tn then
        if replaced[tn] then return replaced[tn] end
        path = TN_DIR .. "/" .. tn
    end
    if not loaded[path] then
        loaded[path] = assert(loadfile(path))() or true
    end
    return loaded[path]
end
local function Base(name) return loaded[TN_DIR .. "/" .. name] or error("no se cargo " .. name) end
local function Mine(name) return loaded[MOD_DIR:gsub("\\", "/") .. "/" .. name] or error("no se cargo " .. name) end

function MainMenuAPIAddGamemode(name, handler) Gamemodes[name] = handler end
function MainMenuOpenProfiles() ProfilesOpened = true end
function GetConfigOptionValue(args) return args.Name == "UseMouse" end
function GetLanguage() return "es" end
function OnPreThingCreation(args) table.insert(Handlers, args[1]) end

local function Load()
    loaded, Handlers = {}, {}
    ResetEvents()
    assert(loadfile(MOD_DIR .. "/init.lua"))()
end

-- Arranca el modo elegido como lo hace el juego: nuestro mod, el mod base y los scripts del juego.
local function StartMode()
    draw = function() end
    PulseText = function() PulseCount = PulseCount + 1 end
    TraitUIAdd = function() Count("TraitUIAdd") end
    HadesScripts()
    Load()
    assert(#Handlers == 1, "no se activo el modo")
    for _, file in ipairs({ "HookUtils.lua", "hooks/DamageHooks.lua", "hooks/UseHooks.lua", "hooks/WeaponHooks.lua", "hooks/LootHooks.lua" }) do
        loaded[TN_DIR .. "/" .. file] = loaded[TN_DIR .. "/" .. file] or assert(loadfile(TN_DIR .. "/" .. file))() or true
    end
    LoadGameScripts()

    NewHeroes()
    CurrentRun = { Hero = me, CurrentRoom = { Name = "A_Combat01" }, LootTypeHistory = {} }
    Base("HeroContext.lua").InitRunHook()
    Base("CoopPlayers.lua").CoopHeroes = { me, friend }
    Handlers[1]()
    Handlers[1]() -- el juego lo llama en cada mapa; debe instalarse una sola vez
    Base("hooks/FreezeHooks.lua").InitHooks()
    Base("hooks/EnemyAiHooks.lua").InitHooks()
    Base("hooks/RunHooks.lua").InitHooks()
    Base("hooks/LootHooks.lua").InitHooks()
    Base("loot/LootInterface.lua").InitHooks()
    Base("CoopPlayers.lua").InitCoopUnit(2)
end

-- Funciones del juego que el mod base reemplaza. Anotan quien las llamo.
function HadesScripts()
    calls = {}
    local function Original(name, body)
        _G[name] = function(...)
            Count(name)
            assert(CurrentRun.Hero == me, name .. " debe ejecutarse para ti")
            if body then return body(...) end
        end
    end
    Original("LeaveRoom")
    Original("KillHero")
    Original("DoUnlockRoomExits", function() for _, door in ipairs(OfferedExitDoors) do door.ReadyToUse = true end end)
    Original("SpawnRoomReward", function() CurrentRun.CurrentRoom.Magnet = not CurrentRun.CurrentRoom.DisableRewardMagnetisim end)
    Original("CheckRoomExitsReady", function() return true end)
    Original("StartRoom", function() RoomEntranceStandard() end)
    Original("StartNewRun", function()
        me = CreateNewHero(nil, { WeaponName = "SwordWeapon" })
        me.ObjectId = ME
        CurrentRun = { Hero = me, CurrentRoom = { Name = "A_Combat01" }, LootTypeHistory = {} }
        return CurrentRun
    end)
    CreateConsumableItem = function() return {} end
    RoomEntranceStandard = function() end
    DumbFireAttack = function() Count("DumbFireAttack") end
    IsAIActive = function() return true end
    FreezePlayerUnit = function() Count("FreezePlayerUnit " .. CurrentRun.Hero.Name) end
    UnfreezePlayerUnit = FreezePlayerUnit
    GetPreviousRoom = function() end
    ChooseNextRoomData = function() return { Name = "A_Combat02" } end
    CreateRoom = function(data) return { Name = data.Name } end
end

------------------------------------------------------------ Pruebas

-- 0) Al abrir, el juego carga los mods dos veces: en la primera, sus propias funciones todavia no existen.
do
    local language, option = GetLanguage, GetConfigOptionValue
    GetLanguage, GetConfigOptionValue = nil, nil
    Load()
    GetLanguage, GetConfigOptionValue = language, option
end

-- 1) Menu principal: los modos aparecen y no se activa nada mas.
Load()
assert(Gamemodes["Online: fantasma"] and Gamemodes["Online: con amigos"], "faltan modos en el menu")
assert(#Handlers == 0, "no debe activarse sin elegir el modo")

local updates = 0
HcoUpdate = function() updates = updates + 1 end
Gamemodes["Online: actualizar el mod"]()
assert(updates == 1 and not ProfilesOpened, "actualizar no debe empezar una partida")

-- 2) Elegir otro modo despues de este no debe activar nada.
Gamemodes["Online: fantasma"]()
assert(ProfilesOpened)
SetTempRuntimeData("Gamemode", nil)
Load()
assert(#Handlers == 0, "se activo con el modo normal")
SetTempRuntimeData("Gamemode", "Coop")
Load()
assert(#Handlers == 0, "se activo con el modo cooperativo local")
assert(#listeners.OnHit == 0, "el modo local no debe cambiar")

-- El boton "Jugar online" del menu principal, y arrepentirse en la lista de partidas.
ProfilesOpened = false
HcoMenuPlay()
local _, mode = GetTempRuntimeData("HCO:Mode")
local _, gamemode = GetTempRuntimeData("Gamemode")
assert(ProfilesOpened and mode == "Online" and gamemode == "Coop", "el boton no abre las partidas")
HcoMenuBack()
Load()
assert(#Handlers == 0, "despues de volver, Jugar debe ser el juego normal")

-- 3) Elegirlo de verdad.
Gamemodes["Online: fantasma"]()
local _, control = GetTempRuntimeData("TN_Coop:control")
assert(control[1].Device == "Keyboard" and control[2].ControllerId == -1)
StartMode()

HcoKey = function(code)
    local pressed = Keys[code]
    Keys[code] = nil
    return pressed or false
end

local function AsFriend(fun, ...) Base("HeroContext.lua").RunWithHeroContext(friend, fun, ...) end

-- HUD y camara de una sola persona.
function CheckLocalView()
    local ui, camera = Base("SecondPlayerUI.lua"), Base("CoopCamera.lua")
    local count = 0
    for name, value in pairs(ui) do
        if type(value) == "function" then
            value({}, true) -- si no estuviera apagada fallaria: aqui no existe el HUD del juego
            count = count + 1
        end
    end
    assert(count >= 20, "faltan partes del HUD del aliado: " .. count)
    assert(next(ui.ScreenAnchors) == nil, "se creo algo del HUD del aliado")

    local focus
    camera.LockCameraOrig = function(args) focus = args.Ids end
    camera.SetHeroIgnored(me, true)
    camera.Update()
    assert(#focus == 1 and focus[1] == ME, "la camara debe seguir solo a tu personaje")
    local own = Mine("OwnRun.lua")
    local watched = own.Watched
    own.Spectating, own.Watched = true, function() return friend end
    camera.Update()
    assert(#focus == 1 and focus[1] == FRIEND, "si moriste, la camara sigue al aliado")
    own.Watched = function() return nil end
    camera.Update()
    assert(#focus == 1 and focus[1] == ME, "sin nadie a quien mirar, la camara queda contigo")
    own.Spectating, own.Watched = false, watched
    assert(camera.CreateRoomWrapHook(function(name) return { Name = name } end, "A").ZoomFraction == nil, "zoom alterado")

    PulseCount = 0
    PulseText({ ScreenAnchorReference = "HealthBack" })
    AsFriend(PulseText, { ScreenAnchorReference = "HealthBack" })
    assert(PulseCount == 1, "tu HUD reacciona a lo que le pasa al aliado")

    TraitUIAdd({})
    AsFriend(TraitUIAdd, {})
    assert(calls.TraitUIAdd == 1, "tu lista de bendiciones muestra las del aliado")
    AsFriend(Base("CombinedTraitsUI.lua").ChangeHeroInTraitsMenu)
    assert(Base("CombinedTraitsUI.lua").GetCurrentTraitHero() == me, "la lista cambio al aliado")
end

-- Puertas, recompensas, cambio de sala y muerte: solo cuentas tu.
function CheckOwnRun()
    calls = {}
    local room = CurrentRun.CurrentRoom
    OfferedExitDoors = { {}, {} }
    AsFriend(DoUnlockRoomExits, CurrentRun, room)
    assert(calls.DoUnlockRoomExits == 1 and OfferedExitDoors[1].ReadyToUse and OfferedExitDoors[2].ReadyToUse, "puertas cerradas")

    AsFriend(SpawnRoomReward, {}, {})
    assert(calls.SpawnRoomReward == 1, "debe salir una sola recompensa")
    assert(room.Magnet, "la recompensa debe tener su iman original")
    assert(CheckRoomExitsReady(room), "la salida no responde")

    LeaveRoom(CurrentRun, OfferedExitDoors[1])
    assert(calls.LeaveRoom == 1 and not room.SkipLoadNextMap, "la primera puerta debe llevarte a la sala siguiente")

    local units = calls["unidad nueva"] or 0
    StartRoom(CurrentRun, room)
    assert(calls.StartRoom == 1 and calls["unidad nueva"] == units + 1, "el aliado debe aparecer en la sala nueva")

    DumbFireAttack({}, CurrentRun, { TargetId = 123 })
    assert(calls.DumbFireAttack == 1, "ataque de enemigo perdido")
    FreezePlayerUnit("menu")
    assert(calls["FreezePlayerUnit yo"] == 1 and not calls["FreezePlayerUnit aliado"], "tu menu detuvo al aliado")

    friend.Health = 0
    AsFriend(KillHero, friend, {})
    assert(not calls.KillHero and not friend.IsDead and friend.Health == 50, "el aliado no muere en tu PC")
    KillHero(me, {})
    assert(calls.KillHero == 1 and me.IsDead and calls["unidad quitada"] == 1, "tu muerte debe terminar la fuga")

    -- Fuga nueva: el juego sigue en marcha, el mod base crea de nuevo a los dos personajes.
    local before = friend
    CurrentRun.EndingMoney = 0
    StartNewRun(CurrentRun, {})
    friend = Base("CoopPlayers.lua").GetHero(2)
    assert(friend ~= before and not friend.IsDead and not me.IsDead, "en la fuga nueva el aliado debe volver")
    StartRoom(CurrentRun, CurrentRun.CurrentRoom)
    assert(friend.ObjectId == FRIEND and calls.StartRoom == 2, "el aliado debe aparecer en la fuga nueva")
end

-- El aliado no golpea, no recoge y no activa nada tuyo.
function CheckEvents()
    received = {}
    Emit("OnHit", { AttackerTable = friend, TriggeredByTable = {} })
    Emit("OnHit", { AttackerTable = {}, TriggeredByTable = friend })
    Emit("OnProjectileDeath", { AttackerTable = friend, name = "RangedWeapon" })
    -- Su personaje ya no esta, y su cristal o su ataque seguian en el aire: el juego se cerraba.
    Emit("OnProjectileDeath", { name = "AresProjectile", WeaponName = "RangedWeapon" })
    Emit("OnHit", { SourceWeapon = "BowWeapon", TriggeredByTable = {} })
    Emit("OnWeaponTriggerRelease", { name = "GunWeapon", Ammo = 0 })
    Emit("OnEffectApply", { TriggeredByTable = friend })
    Emit("OnUsed", { name = "Door", UserId = FRIEND })
    Emit("OnActiveUseTarget", { UserId = FRIEND })
    assert(#received == 0, "el aliado activo " .. (received[1] and received[1].Name or ""))

    -- Lo que no es de un amigo tiene que llegar aunque no tenga dueno: trampas, o un enemigo que ya murio.
    Emit("OnProjectileDeath", { name = "Trampa", WeaponName = "SpikeTrapWeapon" })
    Emit("OnHit", { SourceWeapon = "SpikeTrapWeapon", TriggeredByTable = me })
    Emit("OnProjectileDeath", { AttackerTable = me, name = "RangedWeapon", WeaponName = "RangedWeapon" })
    local names = {}
    for _, one in ipairs(received) do
        table.insert(names, one.Name)
    end
    received = {}
    names = table.concat(names, " ")
    assert(names == "OnProjectileDeath OnHit OnProjectileDeath", "las trampas y mi cristal deben funcionar igual: " .. names)

    local enemy = {}
    Emit("OnHit", { AttackerTable = me, TriggeredByTable = enemy })
    Emit("OnHit", { AttackerTable = enemy, TriggeredByTable = me })
    local hits = Received("OnHit")
    assert(#hits == 2 and hits[1].Hero == me and hits[2].Hero == me, "tus golpes deben funcionar igual")

    Emit("OnUsed", { name = "ConsumableItems", UserId = FRIEND, TriggeredByTable = friend, AttachedTable = { Name = "HealDropMinor" } })
    local picked = Received("recoger")
    assert(#picked == 1 and picked[1].Hero == me and picked[1].Event.UserId == ME, "lo que toca el aliado lo recoges tu")
    assert(picked[1].Event.TriggeredByTable == me)
    Emit("OnUsed", { name = "ConsumableItems", UserId = FRIEND, AttachedTable = { Name = "StoreItem", Cost = 150 } })
    assert(#Received("recoger") == 0, "el aliado no puede comprar con tu dinero")
    Emit("OnUsed", { name = "ConsumableItems", UserId = ME, AttachedTable = { Name = "StoreItem", Cost = 150 } })
    assert(#Received("recoger") == 1, "tu si debes poder comprar")
    MoneyObjects[555] = { Amount = 10 }
    Emit("OnUsed", { name = "MoneySmall", UserId = FRIEND, triggeredById = 555 })
    local money = Received("dinero")
    assert(#money == 1 and money[1].Hero == me, "el dinero que toca el aliado es tuyo")
end

-- Mis ataques, para que el aliado los repita.
MyAttacks = {}
function Attack(name, angle)
    Hero.Angle = angle or Hero.Angle
    table.insert(MyAttacks, name)
    Emit("OnWeaponCharging", { name = name, OwnerTable = me })
    Emit("OnWeaponFired", { name = name, OwnerTable = me })
end

function ClearAttacks()
    MyAttacks, Fired, Animations, Effects, Sounds, received, Stopped = {}, {}, {}, {}, {}, {}, {}
end

function CheckAttacks()
    assert(#MyAttacks > 0 and #Fired == #MyAttacks, #MyAttacks .. " ataques, el aliado repitio " .. #Fired)
    for i, name in ipairs(MyAttacks) do
        assert(Fired[i] == name, "ataque " .. i .. ": " .. Fired[i] .. " en vez de " .. name)
    end
    for _, r in ipairs(received) do
        assert(r.Event.OwnerTable ~= friend, "un ataque del aliado llego a los scripts del juego")
    end
    local mine = Received("OnWeaponFired")
    assert(#mine == #MyAttacks, "tus propios ataques deben funcionar igual")
    assert(WeaponProps["SwordWeapon2.ChargeTime"] == 0 and WeaponProps["SwordWeapon.AffectsEnemies"] == false)
    assert(UnitProps.CollideWithUnits == false and Obstacles > 0)
    assert(Stopped.Fired and Stopped.TriggerRelease, "un sonido del ataque quedo sonando")
end

local function CountOf(list, value)
    local count = 0
    for _, v in ipairs(list) do
        if v == value then count = count + 1 end
    end
    return count
end

function CheckDash()
    assert(#Fired == 0, "el dash no debe mover al aliado por su cuenta")
    assert(CountOf(Animations, "FireGraphic RushWeapon") == 1 and CountOf(Effects, "FireFx RushWeapon") == 1, "falta la animacion del dash")
    assert(CountOf(Sounds, "tiro RushWeapon") == 1, "falta el sonido del dash")
end

function CheckRefused(times)
    assert(#Fired == 0 and CountOf(Animations, "FireGraphic SwordParry") == times, "falta la animacion de repuesto: " .. CountOf(Animations, "FireGraphic SwordParry"))
end

function ChangeWeapon()
    me.Weapons = { BowWeapon = true, BowSplitShot = true }
end
function CheckWeapon()
    assert(friend.Weapons.BowWeapon and friend.Weapons.BowSplitShot and not friend.Weapons.SwordWeapon and not friend.Weapons.SwordParry, "el aliado no cambio de arma")
    assert(Equipped.BowWeapon and Equipped.BowWeaponDash and WeaponProps["BowWeapon.ChargeTime"] == 0)
end

function CancelCharge()
    ClearAttacks()
    Emit("OnWeaponCharging", { name = "BowWeapon", OwnerTable = me })
    Emit("OnWeaponChargeCanceled", { name = "BowWeapon", OwnerTable = me })
end
function CheckCancel()
    assert(Animations[1] == "ChargeStartAnimation BowWeapon" and Animations[2] == "ZagreusIdle" and #Fired == 0, "carga cancelada")
    assert(Stopped.ChargeCancel, "el sonido del arco quedo sonando")
end

function StartOnline()
    Labels, TeleportCount = {}, 0
    Gamemodes["Online: con amigos"]()
    StartMode()
end

function Shown(expected)
    local all = {}
    for _, text in pairs(OnScreen) do
        if text:find(expected, 1, true) then return end
        table.insert(all, text)
    end
    error("en pantalla: " .. table.concat(all, " | "))
end

function LastLabel(expected)
    assert(Labels[#Labels] == expected, "texto: " .. tostring(Labels[#Labels]))
end

-- Lo llama test_mod.cpp en cada cuadro. dash: 400 unidades en 0,2 s.
function Tick(time)
    local cycle = time % 2.7
    if not Still and cycle < 2 then
        local a = time / 0.9
        local speed = cycle > 1 and cycle < 1.2 and 2000 or 540
        Hero.X = Hero.X + math.cos(a) * speed / 60
        Hero.Y = Hero.Y + math.sin(a) * speed / 60
        Hero.Angle = math.deg(a) % 360
    end
    draw(time, time)
end
