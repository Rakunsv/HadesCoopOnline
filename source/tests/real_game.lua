-- Un Hades sin graficos: los scripts REALES del juego (solo se leen) con este mod y el mod base
-- encima. Las funciones del motor no hacen nada, salvo las que hacen falta aqui.
-- test_rooms.cpp crea uno por jugador, y los conecta. Define SCRIPTS_DIR, MOD_DIR, TN_DIR y PLAYER.

local ME, FRIEND = 40000, 39999
function IsFriendUnit(id) return type(id) == "number" and id <= FRIEND and id > FRIEND - 3 end
local function FriendUnit(number) return 40001 - (number or 2) end
Map = "RoomPreRun"
Hero = { X = 1000, Y = 500, Angle = 0 }
Keys, Held, Texts, TextColors, Rectangles, Outlines, Alpha = {}, {}, {}, {}, {}, {}, {}
Problems = {} -- avisos del propio juego: DebugAssert que no se cumple
Arrivals = 0

------------------------------------------------------------ Motor

local function ReadFile(name, dir)
    local file = assert(io.open((dir or SCRIPTS_DIR) .. "/" .. name, "rb"), name)
    local text = file:read("*a")
    file:close()
    return text
end

local files, seen = {}, {}
local function Collect(name)
    if seen[name] then return end
    seen[name] = true
    local text = ReadFile(name)
    files[#files + 1] = text
    for other in text:gmatch('\n?%s*Import%s*"([^"]+)"') do Collect(other) end
end
Collect("Main.lua")
Collect("RoomManager.lua")

-- Lo que los scripts llaman y nadie define es del motor.
local defined = {}
for _, text in ipairs(files) do
    for name in text:gmatch("function%s+([%a_][%w_]*)%s*%(") do defined[name] = true end
end
EngineFunctions = {}
local function AddEngineFunctions(text)
    for name in text:gmatch("([%a_][%w_]*)%s*[%({]") do
        if not defined[name] and _G[name] == nil and name:match("^%u") then
            _G[name] = function() end
            EngineFunctions[name] = true
        end
    end
end
for _, text in ipairs(files) do AddEngineFunctions(text) end

local imported = {}
function Import(name)
    if not imported[name] then
        imported[name] = true
        assert(loadfile(SCRIPTS_DIR .. "/" .. name))()
    end
end
function Using() end
local none = function() return {} end
for _, name in ipairs({ "GetIdsByType", "GetIds", "GetInactiveIds", "GetInactiveIdsByType", "GetClosestIds", "GetMapThings",
    "GetAttachmentIds", "GetConfigOptionNames" }) do
    _G[name] = none
end
local options = { UseMouse = true, DebugRNGSeed = 0 }
function GetConfigOptionValue(args) return options[args.Name] or false end
Language = "es"
function GetLanguage() return Language end
function GetConfigDataValue() return 0 end
function IsInputAllowed() return true end
function GetMapName() return Map end
function GetTime() return _worldTime + PLAYER * 0.7 + 0.123 + (tonumber(os.getenv("HCO_AZAR")) or 0) end
-- El azar del juego: un generador por numero, que repite lo mismo con la misma semilla.
local seeds = {}
function randomseed(seed, id)
    id = id or 1
    seeds[id] = seed % 2147483647
    return id
end
function random(id)
    seeds[id] = (seeds[id] * 48271 + 11) % 2147483647
    return seeds[id] / 2147483647
end
function randomint(low, high, id) return low + math.floor(random(id) * (high - low + 1)) end
function randomgaussian(id) return random(id) + random(id) - 1 end
function DebugAssert(args)
    if not args.Condition then table.insert(Problems, tostring(args.Text)) end
end
DebugException = DebugAssert

Import "Main.lua"

------------------------------------------------------------ Cargador de mods

local temp, loaded, handlers, afterLoad, Gamemodes = {}, {}, {}, {}, {}
function SetTempRuntimeData(key, value) temp[key] = value end
function GetTempRuntimeData(key)
    if temp[key] == nil then return false end
    return true, temp[key]
end
function MainMenuAPIAddGamemode(name, handler) Gamemodes[name] = handler end
function MainMenuOpenProfiles() end
function OnActivationFinished(args) ActivationHandler = args[1] end
function OnSpawn(args) SpawnHandler = args[1] end
local projectileDeathHandlers = {}
function OnProjectileDeath(args) table.insert(projectileDeathHandlers, args[2] or args[1]) end
function SimulateProjectileDeath(projectile, weapon, x, y, source)
    local players = loaded[TN_DIR .. "/CoopPlayers.lua"]
    local attacker = source ~= 0 and players.GetHero(source or 1) or nil
    local args = { name = projectile, WeaponName = weapon, AttackerTable = attacker, LocationX = x, LocationY = y }
    for _, handler in ipairs(projectileDeathHandlers) do handler(args) end
end
EffectApplyHandlers, EffectClearedHandlers, EffectStackDecreaseHandlers = {}, {}, {}
local lateStatusRegistrations = 0
local function RegisterStatusHandler(handlers, args)
    local _, main = coroutine.running()
    if not main then lateStatusRegistrations = lateStatusRegistrations + 1 end
    table.insert(handlers, args[2] or args[1])
end
function OnEffectApply(args) RegisterStatusHandler(EffectApplyHandlers, args) end
function OnEffectCleared(args) RegisterStatusHandler(EffectClearedHandlers, args) end
function OnEffectStackDecrease(args) RegisterStatusHandler(EffectStackDecreaseHandlers, args) end
function StatusHandlerCount()
    return string.format("%d,%d,%d/%d", #EffectApplyHandlers, #EffectClearedHandlers, #EffectStackDecreaseHandlers, lateStatusRegistrations)
end
function OnPreThingCreation(args)
    local handler = args[1]
    table.insert(handlers, function(...)
        local ok, reason = coroutine.resume(coroutine.create(handler), ...)
        if not ok then error(reason, 0) end
    end)
end
function OnAnyLoad(args)
    local handler = args[2] or args[1]
    -- El de RoomManager es StartRoom entero, que necesita al motor. Arrive hace la parte que importa.
    if not args[2] and not debug.getinfo(handler, "S").source:find("RoomManager", 1, true) then table.insert(afterLoad, handler) end
end

function FakeModRequire(source, name)
    local dir = source:gsub("^@", ""):gsub("\\", "/"):match("^(.*)/")
    local path = dir .. "/" .. name
    repeat
        local count
        path, count = path:gsub("[^/%.]+/%.%./", "", 1)
    until count == 0
    local tn = path:match(".*/TN_CoopMod/(.*)$")
    if tn then
        -- Codigo del juego modificado: crea al personaje en la sala.
        if tn == "GameModifed.lua" then
            return { SetupAdditional = function(_, _, hero, unit)
                hero.ObjectId = unit
                UpdateHeroTraitDictionary()
            end }
        end
        path = TN_DIR .. "/" .. tn
        -- El mod base usa alguna mas. A este mod no se le regala ninguna: si pide algo que no existe, falla.
        if not loaded[path] then AddEngineFunctions(ReadFile(tn, TN_DIR)) end
    end
    if not loaded[path] then
        loaded[path] = assert(loadfile(path))() or true
    end
    return loaded[path]
end
local function Base(name) return loaded[TN_DIR .. "/" .. name] or error("no se cargo " .. name) end

HcoKey = function(code)
    local pressed = Keys[code]
    Keys[code] = nil
    return pressed or false
end
HcoHeld = function(code) return Held[code] or false end
Stick, Mouse, Controls = 0, nil, {}
HcoStick = function() return Stick end
HcoMouse = function() if not Mouse then return false end return Mouse[1], Mouse[2], Mouse[3] or false end
function IsControlDown(args) return Controls[args.Names[1]] or false end

-- El mod lo envuelve: lo que hace el motor de verdad esta en combat.lua.
function FireWeaponFromUnit(args) return EngineFire(args) end

-- Primero los mods, despues los scripts del juego: como el cargador real.
assert(loadfile(MOD_DIR .. "/init.lua"))()
Gamemodes["Online: con amigos"]()
loaded, handlers = {}, {}
assert(loadfile(MOD_DIR .. "/init.lua"))()
for _, file in ipairs({ "HookUtils.lua", "hooks/RunHooks.lua", "hooks/LootHooks.lua", "hooks/FreezeHooks.lua", "hooks/EnemyAiHooks.lua" }) do
    loaded[TN_DIR .. "/" .. file] = loaded[TN_DIR .. "/" .. file] or assert(loadfile(TN_DIR .. "/" .. file))() or true
end
local modHandlers = #handlers
Import "RoomManager.lua"

------------------------------------------------------------ Lo que se dibuja y lo que se mide

local nextId, screen = 500000, {}
function SpawnObstacle(args)
    nextId = nextId + 1
    if args.UseScreenLocation then screen[nextId] = args end
    return nextId
end
function Destroy(args)
    for _, id in ipairs(args.Ids or { args.Id }) do
        screen[id], Texts[id], Rectangles[id] = nil, nil, nil
        if Hovered == id then Hovered = nil end
    end
end
function CreateTextBox(args)
    if not args.Id then return end
    -- Un objeto puede tener varios textos.
    local before = Texts[args.Id]
    Texts[args.Id] = before and args.Text and #before < 200 and before .. " + " .. args.Text or args.Text
    TextColors[args.Id] = args.Color
end
function DestroyTextBox(args) Texts[args.Id or 0] = nil end
function ModifyTextBox(args)
    if not args.Id then return end -- el juego lo hace al pegarle a mi personaje
    if args.Text then Texts[args.Id] = args.Text end
    if args.ColorTarget then TextColors[args.Id] = args.ColorTarget end
end
function SetColor(args)
    if IsFriendUnit(args.Id) then Alpha[args.Id] = args.Color[4] / 255 end
    if screen[args.Id] then Rectangles[args.Id] = args.Color end
end
function AddOutline(args) Outlines[args.Id] = args end
function RemoveOutline(args) if args.Id then Outlines[args.Id] = nil end end
function GetLocation(args)
    if args.Id == ME then return { X = Hero.X, Y = Hero.Y } end
    local x, y = FakeGetGhost(IsFriendUnit(args.Id) and args.Id or FRIEND)
    return { X = x, Y = y }
end
function Teleport(args)
    if not IsFriendUnit(args.Id) or not args.OffsetX then return end
    local x, y = 0, 0
    if args.DestinationId == args.Id then x, y = FakeGetGhost(args.Id) end
    FakeSetGhost(x + args.OffsetX, y + (args.OffsetY or 0), args.Id)
end
function GetAngle() return Hero.Angle end
function GetDistance() return 100 end

-- Los botones de una pantalla: quien espera que se pulse uno, y donde esta el cursor.
local waitingFor, luaTables = {}, {}
function NotifyOnInteract(args) waitingFor[args.Notify] = waitingFor[args.Notify] or {} waitingFor[args.Notify].Ids = args.Ids end
function NotifyOnControlPressed(args) waitingFor[args.Notify] = waitingFor[args.Notify] or {} waitingFor[args.Notify].Names = args.Names end
function AttachLua(args) luaTables[args.Id] = args.Table end
function Hover(id)
    if Hovered == id then return end
    local before, after = luaTables[Hovered or 0], luaTables[id or 0]
    Hovered = id
    if before and before.OnMouseOffFunctionName then _G[before.OnMouseOffFunctionName](before) end
    if after and after.OnMouseOverFunctionName then _G[after.OnMouseOverFunctionName](after) end
end
function TeleportCursor(args)
    if not args.OffsetX then return end
    for id, button in pairs(luaTables) do
        if screen[id] and button.X and math.abs(button.X + (button.Offset or 0) - args.OffsetX) < 0.01 and button.Y == args.OffsetY then Hover(id) end
    end
end
local function Answer(list, value)
    for notify, waiting in pairs(waitingFor) do
        for _, one in pairs(waiting[list] or {}) do
            if one == value and _eventListeners[notify] then
                NotifyResultsTable[notify], waitingFor[notify] = value, nil
                notifyExistingWaiters(notify)
                return true
            end
        end
    end
    return false
end
-- Lo que hay en la ventana del mod. Press: con el cursor encima, como el juego.
function Piece(key)
    local window = Mod("Window").Current()
    return window and window.Components[key]
end
function Press(key)
    local piece = Piece(key)
    if not piece or not screen[piece.Id] then return false end
    Hover(piece.Id)
    return Answer("Ids", piece.Id)
end
function PressControl(name) return Answer("Names", name) end
function PressFocusedButton() return Hovered and Answer("Ids", Hovered) end
function PressId(id) return Answer("Ids", id) end
function TextOf(key) local piece = Piece(key) return piece and Texts[piece.Id] end
function HoveredKey()
    local window = Mod("Window").Current()
    for key, piece in pairs(window and window.Components or {}) do if piece.Id == Hovered then return key end end
    return "nada"
end
function WindowName() local window = Mod("Window").Current() return window and (window.Ready and not window.Closing and window.Id or "cambiando") or "nada" end

-- Lo que las bendiciones le cambian a un arma.
local weaponValues = {}
function GetWeaponDataValue(args)
    local mine = weaponValues[args.Id] and weaponValues[args.Id][args.WeaponName .. "." .. args.Property]
    if mine or args.WeaponName ~= "RushWeapon" then return mine end
    return ({ FireFx = "BlinkTrailVerticalB", FireGraphic = "ZagreusDashNoCollide" })[args.Property]
end
function SetWeaponProperty(args)
    if not args.DestinationId or not args.WeaponName or type(args.Value) ~= "string" then return end
    weaponValues[args.DestinationId] = weaponValues[args.DestinationId] or {}
    weaponValues[args.DestinationId][args.WeaponName .. "." .. args.Property] = args.Value
end
local projectileValues = {}
function SetProjectileProperty(args)
    if args.DestinationId and args.WeaponName then
        projectileValues[args.DestinationId .. args.WeaponName .. args.Property] = args.Value
    end
end
-- Lo que dispararon los personajes de los amigos: "arma" si no hace dano, "arma!" si hiciera.
FriendShots = {}
function FriendFired(args)
    local key = args.Id .. args.Weapon
    local harmless = projectileValues[key .. "DamageLow"] == 0 and projectileValues[key .. "DamageHigh"] == 0 and projectileValues[key .. "AffectsEnemies"] == false
    local at = GetLocation({ Id = args.DestinationId })
    table.insert(FriendShots, string.format("%s%s@%.0f,%.0f", args.Weapon, harmless and "" or "!", at.X, at.Y))
end
-- Los cambios de cada bendicion de un dios se tienen que poder leer sin errores.
function BoonChanges()
    local count, looks, bad = 0, 0, {}
    local hero, effects = Base("CoopPlayers.lua").GetHero(2), Mod("FriendEffects")
    for name, data in pairs(TraitData) do
        if IsGodTrait(name) and data.PropertyChanges then
            count = count + 1
            local ok, message = pcall(function()
                return Base("HeroContext.lua").RunWithHeroContext(hero, function() return GetProcessedTraitData({ Unit = hero, TraitName = name, Rarity = "Common" }) end)
            end)
            if not ok then table.insert(bad, name .. ": " .. tostring(message)) end
            if not IsEmpty(effects.Changes(hero, { { Name = name, Rarity = "Common", Level = 1 } })) then looks = looks + 1 end
        end
    end
    return count .. " bendiciones, " .. looks .. " cambian como se ve un arma, fallan " .. #bad .. " " .. table.concat(bad, " | ")
end
function DashOf(who, property) return GetWeaponDataValue({ Id = who == "yo" and ME or FRIEND, WeaponName = "RushWeapon", Property = property }) end
-- Las imagenes nuestras que se usaron: cada una tiene que existir en ZHcoOnline.sjson.
Arts = {}
function SetAnimation(args) if type(args.Name) == "string" and args.Name:find("^Hco") then Arts[args.Name] = true end end
Effects = {}
ImpactAnimations = {}
function CreateAnimation(args)
    if IsFriendUnit(args.DestinationId) and args.Name then Effects[args.Name] = true end
    if args.Name == "DionysusCloudB" or args.Name == "DionysusCloudBEnd" or args.Name == "DemeterSpinIn" or args.Name == "GuanYuFirecrackers" then
        local at = GetLocation({ Id = args.DestinationId })
        if at then table.insert(ImpactAnimations, string.format("%s@%.0f,%.0f", args.Name, at.X, at.Y)) end
    end
end

function CoopGetPlayersCount() return 2 end
function CoopCreatePlayerUnit() FakeSetUnit(true) return FRIEND end
function CoopRemovePlayerUnit() FakeSetUnit(false) end
function HcoMakePlayer(number) FakeSetUnit(true, FriendUnit(number)) return FriendUnit(number) end
function HcoRemovePlayer(number) FakeSetUnit(false, FriendUnit(number)) end
local function NoUnits() for number = 2, 4 do FakeSetUnit(false, FriendUnit(number)) end end

-- Cada puerta mira para un lado. La boca de salida esta al lado de la puerta.
local EXIT = 77001
-- Con WithExtras, en cada sala hay tres lugares donde el juego puede poner la fuente, el pozo o el cofre.
function GetIdsByType(args)
    return args.Name == "HeroExit" and { EXIT } or args.Name == "ChallengeSwitchBase" and WithExtras and { 79001, 79002, 79003 } or {}
end
function GetClosest(args) return args.Id or 0 end
function GetAngleBetween(args) return args.Id % 2 == 0 and 10 or 190 end

------------------------------------------------------------ Entrar y salir de una sala

-- El cartel de lo que se puede usar es el del juego. Estar al lado de algo lo avisa el motor.
local realRefreshUseButton, useTargets = RefreshUseButton, {}
function OnActiveUseTarget(args) table.insert(useTargets, args[1]) end
-- El juego tarda en sacar al personaje por la puerta. Lo unico que decide ahi es el lado.
local function ExitPresentation(run, door)
    wait(0.15)
    run.CurrentRoom.ExitDirection = math.random() < 0.5 and "Left" or "Right"
end
for name, room in pairs(RoomData) do
    if room.ExitFunctionName then _G[room.ExitFunctionName] = ExitPresentation end
end
LeaveRoomPresentation = ExitPresentation
RunRoomEvents = RunUnthreadedEvents
for _, name in ipairs({ "SecretDoorUsedPresentation", "ShrinePointDoorUsedPresentation", "ExitDoorUnlockedPresentation",
    "CreateDoorRewardPreview", "CannotUseDoorPresentation", "RefreshUseButton", "TeardownRoomArt", "CleanupEnemies", "ResetObjectives",
    "RunUnthreadedEvents", "SaveCheckpoint", "StartTriggers", "PlayVoiceLines", "PreLoadBinks", "UpdateHealthUI" }) do
    _G[name] = function() end
end
RefreshUseButton = realRefreshUseButton

local loading
function LoadMap(args) loading = args.Name end

local saved
local function Arrive()
    Map, loading = CurrentRun.CurrentRoom.Name, nil
    Arrivals = Arrivals + 1
    screen, Texts, Rectangles, Outlines, Alpha = {}, {}, {}, {}, {}
    waitingFor, luaTables, Hovered = {}, {}, nil
    _threads, _eventListeners = {}, {}
    ActivatedObjects = {}
    ResetCombat()
    for _, handler in ipairs(handlers) do handler({}) end -- los del mod y los del juego
    for _, handler in ipairs(afterLoad) do handler({ name = Map }) end

    -- La parte de StartRoom que cuenta para elegir salas.
    local run, room = CurrentRun, CurrentRun.CurrentRoom
    if room.EncounterSpecificDataOverwrites and room.EncounterSpecificDataOverwrites[room.Encounter.Name] then
        OverwriteTableKeys(room, room.EncounterSpecificDataOverwrites[room.Encounter.Name])
    end
    run.RunDepthCache = run.RunDepthCache or GetRunDepth(run)
    run.BiomeDepthCache = run.BiomeDepthCache or GetBiomeDepth(run)
    run.WingDepth = room.WingRoom and (run.WingDepth or 0) + 1 or 0
    if room.WingEndRoom then run.CompletedStyxWings = run.CompletedStyxWings + 1 end
    NoUnits()
    run.Hero.ObjectId = ME
    run.Hero.FreezeInputKeys, run.Hero.InvulnerableFlags, run.InvulnerableFlags = {}, {}, {}
    LifeOnKillRecord, DamageRecord, SpawnRecord, HealthRecord = {}, {}, {}, {}
    Base("CoopPlayers.lua").InitCoopUnit(2)
    ChooseNextRewardStore(run)

    if WithExtras then HandleSecretSpawns(run) end
    room.Encounter.Completed = not Combat
    local count = room.Name == "D_Hub" and 5 or 2
    for i = 1, count do
        local id = Arrivals * 100 + i * 3 + PLAYER
        OfferedExitDoors[id] = { ObjectId = id, Name = "Puerta" .. i, IsDefaultDoor = true,
            ForceRoomName = room.Name == "D_Hub" and i == 1 and run.CompletedStyxWings >= 2 and "D_Boss01" or nil }
    end
    if ForceDoor then -- la proxima puerta 1, a pedido de la prueba
        local id = Arrivals * 100 + 3 + PLAYER
        OfferedExitDoors[id].Room = CreateRoom(RoomData[ForceDoor], { SkipChooseReward = true, SkipChooseEncounter = true })
        OfferedExitDoors[id].Room.NeedsReward = true
        ForceDoor = nil
    end
    if Combat then
        StartCombat(run, room)
        return
    end
    thread(function()
        DoUnlockRoomExits(CurrentRun, room)
        saved = nil
    end)
end

local function Door(number)
    local id = Arrivals * 100 + number * 3 + PLAYER
    return OfferedExitDoors[id]
end

-- La puerta 1 de esta sala lleva ahi.
function SetDoor(name, reward)
    -- Una partida avanzada: el juego ya presento a todos los enemigos.
    for encounter in pairs(EncounterData) do
        GameState.EncountersCompletedCache[encounter] = GameState.EncountersCompletedCache[encounter] or 1
    end
    local room = CreateRoom(RoomData[name], { SkipChooseReward = true, SkipChooseEncounter = true })
    local door = Door(1)
    for _, key in ipairs({ "ChosenRewardType", "ForceLootName", "RewardStoreName" }) do room[key] = door.Room[key] end
    if reward == "Devotion" then
        CurrentRun.LootTypeHistory.ZeusUpgrade, CurrentRun.LootTypeHistory.AresUpgrade = 1, 1
        CurrentRun.BiomeDepthCache = 8 -- sus enemigos no salen en las primeras salas
        room.ChosenRewardType, room.ForceLootName = reward, nil
        SetupRoomReward(CurrentRun, room, {})
    end
    door.Room = room
end

function StartFakeRun(weapon, aspect)
    if not GameState then
        ScreenAnchors, ActiveEnemies = {}, {}
        Map = "RoomOpening"
        for i = modHandlers + 1, #handlers do handlers[i]({}) end -- partida nueva, como la crea el juego
        Base("hooks/EnemyAiHooks.lua").InitHooks() -- el mod base va primero
        for i = 1, modHandlers do handlers[i]({}) end
    end
    GameState.WeaponUnlocks = GameState.WeaponUnlocks or {}
    Map = "RoomPreRun"
    CurrentRun = StartNewRun(CurrentRun, { WeaponName = weapon or "SwordWeapon" })
    CurrentRun.Hero.Weapons = { [weapon or "SwordWeapon"] = true }
    CurrentRun.Hero.ObjectId = ME
    if aspect then
        local option = WeaponUpgradeData[weapon][aspect]
        AddTraitToHero({ TraitName = option.TraitName or option.RequiredInvestmentTraitName, Rarity = "Common", SkipUIUpdate = true, SkipPriorityTray = true })
        UpdateHeroTraitDictionary()
    end
    CurrentDeathAreaRoom = nil
    if not Installed then
        Installed = true
        Base("HeroContext.lua").InitRunHook()
        local players = Base("CoopPlayers.lua")
        players.CoopHeroes = { CurrentRun.Hero, nil }
        Base("hooks/FreezeHooks.lua").InitHooks()
        Base("hooks/RunHooks.lua").InitHooks()
        Base("hooks/LootHooks.lua").InitHooks()
        Base("loot/LootInterface.lua").InitHooks()
    end
    Arrive()
end

------------------------------------------------------------ Para test_rooms.cpp

local function Pass(event, ...) return event(...) end

function Use(number)
    local door = assert(Door(number), "no hay puerta " .. number)
    thread(function() Pass(AttemptUseDoor, door) end)
end
function DoorsReady()
    if loading then return false end
    local ready = 0
    for _, door in pairs(OfferedExitDoors) do
        if not door.ReadyToUse then return false end
        ready = ready + 1
    end
    return ready > 0
end
local function Reward(room)
    return tostring(room.ChosenRewardType) .. (room.ForceLootName and "/" .. room.ForceLootName or "")
end
function Mod(name) return loaded[MOD_PATH .. name .. ".lua"] end
function DoorRoom(number) return Door(number).Room.Name end
function DoorReward(number) return Reward(Door(number).Room) end
function RoomInfo()
    local room = CurrentRun.CurrentRoom
    return string.format("%s|%s|%s|%d|%s", room.Name, tostring(room.Flipped), Reward(room), room.HcoDepth or 1,
        room.Encounter and room.Encounter.Name or "SIN ENCUENTRO")
end
function StartsAt()
    local before = CurrentRun.RoomHistory[#CurrentRun.RoomHistory]
    return tostring(before and before.ExitDirection)
end
function Shown(text)
    for _, value in pairs(Texts) do
        if value and value:find(text, 1, true) then return true end
    end
    return false
end
function AllTexts()
    local list = {}
    for _, value in pairs(Texts) do table.insert(list, value) end
    return table.concat(list, " | ")
end
-- Lo que quedo en castellano entre lo que se ve, o "".
function SpanishLeft()
    local list = {}
    for _, value in pairs(Texts) do
        local words = value and " " .. value:gsub("[%.,:%?!]", " ") .. " " or ""
        for _, word in ipairs({ "á", "é", "í", "ó", "ú", "ñ", "¿", "¡", " de ", " la ", " el ", " tu ", " su ", " en ", " con ", " que ", " una ", " para " }) do
            if words:find(word, 1, true) then
                table.insert(list, value)
                break
            end
        end
    end
    return table.concat(list, " | ")
end
function ProblemList() return table.concat(Problems, "\n    ") end
function OutlineOf(who, number)
    local o = Outlines[who == "yo" and ME or FriendUnit(number)]
    return o and string.format("%d,%d,%d", o.R, o.G, o.B) or "nada"
end
function OutlineStrength(who)
    local o = Outlines[who == "yo" and ME or FRIEND]
    return o and string.format("%.2f/%.2f", o.Thickness, o.Opacity) or "nada"
end
function FriendVisible(number) return (Alpha[FriendUnit(number)] or 1) > 0 and FakeUnitExists(FriendUnit(number)) end
function WithMissingHealthUi()
    local anchors, pending = EnemyHealthDisplayAnchors, CombatPresentationDeferredHealthBars
    EnemyHealthDisplayAnchors = nil
    CombatPresentationDeferredHealthBars = { { { ObjectId = 123 }, 1 } }
    local updated = pcall(UpdateHealthBar, { ObjectId = 123 }, 0, { Force = true })
    local flushed = pcall(DeferredCombatPresentation)
    HealthUiSafe = updated and flushed and next(CombatPresentationDeferredHealthBars) == nil
    EnemyHealthDisplayAnchors, CombatPresentationDeferredHealthBars = anchors, pending
end
function FriendLook(number)
    local hero, names = Base("CoopPlayers.lua").GetHero(number or 2), {}
    for name in pairs(hero.TraitDictionary) do table.insert(names, name) end
    table.sort(names)
    return Base("HeroEx.lua").GetWeapon(hero) .. " " .. table.concat(names, ",")
end
function MyTraits()
    local names = {}
    for name in pairs(Base("CoopPlayers.lua").GetHero(1).TraitDictionary) do table.insert(names, name) end
    table.sort(names)
    return table.concat(names, ",") .. " " .. tostring(GameState.LastPickedTraitName)
end
function GiveBoon(name, rarity, level)
    AddTraitToHero({ TraitName = name, Rarity = rarity })
    for _ = 2, level or 1 do AddTraitToHero({ TraitName = name }) end
end
-- Mis bendiciones con rareza y nivel, y si guardan los mismos numeros que una recien tomada.
function MyBoons()
    local list = {}
    for _, boon in ipairs(Mod("Boons").Mine()) do
        if boon.Rarity and IsGodTrait(boon.Name) then table.insert(list, string.format("%s %s %d", boon.Name, boon.Rarity, boon.Level)) end
    end
    return table.concat(list, ", ")
end
local CHARON = 78001
function AddCharon()
    local charon = DeepCopyTable(EnemyData.NPC_Charon_01)
    charon.ObjectId = CHARON
    ActiveEnemies[CHARON] = charon
end
function CharonText()
    local charon = ActiveEnemies[CHARON]
    return charon and charon.AlwaysShowDefaultUseText and GetUseText(charon) or "nada"
end
function TalkToCharon()
    local charon = ActiveEnemies[CHARON]
    if charon.OnUsedFunctionName then thread(_G[charon.OnUsedFunctionName], charon, charon.OnUsedFunctionArgs, CurrentRun.Hero) end
end
-- Mi personaje se acerca a Caronte, y lo que dice el cartel.
function NearCharon()
    ConfigOptionCache.ShowUIAnimations = true
    for _, handler in ipairs(useTargets) do handler({ triggeredById = CHARON, AttachedTable = ActiveEnemies[CHARON] }) end
    ShowUseButton(CHARON, ActiveEnemies[CHARON])
end
function CharonPrompt()
    local id = (ScreenAnchors.UsePrompts or {})[CHARON]
    return id and Texts[id] or "sin cartel"
end
-- Lo que hay de mas en la sala, y donde.
function DynamicWeaponNumbers(descending)
    -- Cada llamada carga el catalogo y la tabla numerica en un entorno nuevo. Forzamos
    -- dos ordenes de iteracion aunque Lua repita la semilla de sus tablas en la prueba.
    local function OrderedPairs(t)
        local keys = {}
        for k in pairs(t) do table.insert(keys, k) end
        table.sort(keys, function(a, b)
            if descending then return tostring(a) > tostring(b) end
            return tostring(a) < tostring(b)
        end)
        local i = 0
        return function()
            i = i + 1
            local k = keys[i]
            if k ~= nil then return k, t[k] end
        end
    end
    local weapons = { "TestA", "Test_", "Testa", "Testab", "Testz" }
    local env = setmetatable({ WeaponData = {}, WeaponSets = {}, EnemyData = {}, TraitData = {}, pairs = OrderedPairs }, { __index = _G })
    env._G = env
    for _, name in ipairs(weapons) do
        env.WeaponData[name] = {}
        env.TraitData[name] = { PropertyChanges = { { WeaponNames = { name, name } } } }
    end
    env.WeaponData.SwordTestEnemy = { IsEnemyWeapon = true }
    env.TraitData.Enemy = { WeaponName = "SwordTestEnemy" }
    env.ModRequire = function() return {} end
    local effects = assert(loadfile(MOD_DIR .. "/FriendEffects.lua", "t", env))()
    assert(table.concat(effects.DynamicWeapons(), ",") == table.concat(weapons, ","), "orden de bytes y sin armas enemigas o duplicadas")
    local function Ignore() end
    local ids = {}
    local hero = { ObjectId = 1 }
    env.ModRequire = function(name)
        if name == "FriendEffects.lua" then return effects end
        if name:find("CoopPlayers", 1, true) then return { GetHero = function() return hero end, InitCoopUnit = Ignore } end
        return {}
    end
    for _, event in ipairs({ "OnWeaponCharging", "OnWeaponFired", "OnWeaponChargeCanceled" }) do env[event] = Ignore end
    env.FireWeaponFromUnit, env.PrintUtil = Ignore, Ignore
    env.HcoTime = function() return 1 end
    env.GetLocation = function() return { X = 0, Y = 0 } end
    env.GetAngle = function() return 0 end
    env.HcoAction = function(kind, id) assert(kind == 5) ids[#ids + 1] = id end
    assert(loadfile(MOD_DIR .. "/Puppet.lua", "t", env))().Install()
    for _, name in ipairs(weapons) do env.FireWeaponFromUnit({ Weapon = name, Id = 1 }) end
    assert(#ids == #weapons and ids[1] > 0 and ids[#ids] <= 2000)
    for i = 2, #ids do assert(ids[i] == ids[i - 1] + 1) end
    return table.concat(ids, ",")
end

function LocalExtraUnlocks(unlocked)
    local room = {
        WellShopRequirements = { RequiredCosmetics = { "HcoTestWell" } },
        ChallengeSwitchRequirements = { RequiredCosmetics = { "HcoTestTrove" } },
        FishingPointRequirements = { RequiredCosmetics = { "FishingUnlockItem" } },
        WellShopChanceSuccess = true, ChallengeChanceSuccess = true, FishingPointChanceSuccess = true,
    }
    local cosmetics = GameState.Cosmetics
    GameState.Cosmetics = unlocked and { HcoTestWell = true, HcoTestTrove = true, ChallengeSwitches1 = true, FishingUnlockItem = true } or {}
    local ok, result = pcall(function()
        Mod("Extras").Apply(room, 1 + 4 + 16 + 128)
        return table.concat({ tostring(room.ForceWellShop == true), tostring(room.ForceChallengeSwitch == true), tostring(room.ForceFishing == true) }, ",")
    end)
    GameState.Cosmetics = cosmetics
    if not ok then error(result) end
    return result
end

function StoryMetaReward(amount)
    local room = CurrentRun.CurrentRoom
    assert(room.Name == "A_Story01")
    local source = { ObjectId = 40000, MetaPointMin = amount, MetaPointMax = amount }
    local create = CreateConsumableItem
    local reward
    CreateConsumableItem = function(...)
        reward = create(...)
        return reward
    end
    local ok, problem = pcall(SisyphusMetaPoints, source, {})
    CreateConsumableItem = create
    assert(ok, problem)
    assert(reward and reward.AddResources.MetaPoints > 0)
    reward.IgnorePurchase = true
    thread(PurchaseConsumableItem, CurrentRun, reward, {})
    return reward.AddResources.MetaPoints
end

function StoryFightReward()
    local room = CurrentRun.CurrentRoom
    local a, b, c, d = EurydicePreBuffPresentation, EurydicePostBuffPresentation, PatroclusPreBuffPresentation, PatroclusPostBuffPresentation
    local function Quiet() end
    EurydicePreBuffPresentation, EurydicePostBuffPresentation, PatroclusPreBuffPresentation, PatroclusPostBuffPresentation = Quiet, Quiet, Quiet, Quiet
    local ok, result = pcall(function()
        if room.Name == "B_Story01" then
            local boost, count = AddSuperRarityBoost, 0
            AddSuperRarityBoost = function() count = count + 1 end
            local applied, problem = pcall(EurydiceBuff, {}, { BuffFutureRarity = true })
            AddSuperRarityBoost = boost
            assert(applied, problem)
            return count == 1
        elseif room.Name == "C_Story01" then
            local add, count = AddLastStand, 0
            AddLastStand = function() count = count + 1 end
            local applied, problem = pcall(PatroclusBuff, {}, { LastStand = {} })
            AddLastStand = add
            assert(applied, problem)
            return count == 1
        end
        return false
    end)
    EurydicePreBuffPresentation, EurydicePostBuffPresentation, PatroclusPreBuffPresentation, PatroclusPostBuffPresentation = a, b, c, d
    assert(ok, result)
    return result
end

function StyxSackAvailable()
    local lines = EnemyData.NPC_Cerberus_Field_01.InteractTextLineSets.CerberusBossDoorUnlock01
    return IsGameStateEligible(CurrentRun, lines), lines[1].PostLineFunctionArgs
end

function SetStoryDoor(name)
    SetDoor(name)
    local room = Door(1).Room
    if room.ForcedReward then
        room.ChosenRewardType, room.ForceLootName = room.ForcedReward, nil
    elseif room.ForcedRewardStore then
        room.RewardStoreName = room.ForcedRewardStore
        room.ChosenRewardType = room.ForcedRewardStore == "Secrets" and "TrialUpgrade" or room.ChosenRewardType
        room.ForceLootName = nil
    end
end

function PickUpStyxSack()
    local room = CurrentRun.CurrentRoom
    assert(room.Name == "D_Reprieve01")
    local item
    for _, event in ipairs(room.StartUnthreadedEvents or {}) do
        if event.FunctionName == "SpawnConsumables" then SpawnConsumables(room, event.Args) end
    end
    for id, consumable in pairs(ActivatedObjects) do
        if consumable.Name == "CerberusKey" then
            item = consumable
            ActivatedObjects[id] = nil
            break
        end
    end
    assert(item, "no hay saco en el rincon")
    item.IgnorePurchase = true
    thread(PurchaseConsumableItem, CurrentRun, item, {})
end

function UnlockStyxExit()
    local eligible, args = StyxSackAvailable()
    assert(eligible and CurrentRun.CurrentRoom.Name == "D_Hub")
    local door = { ObjectId = args.DoorId, Name = "PuertaHades", ForceRoomName = "D_Boss01", IsDefaultDoor = true }
    MapState.ActiveObstacles[door.ObjectId] = door
    UnlockDoor(nil, args)
    return door.ReadyToUse and door.Room.Name == "D_Boss01"
end

function ExtrasHere()
    local room, out = CurrentRun.CurrentRoom, {}
    for _, key in ipairs({ "WellShop", "SellTraitShop", "ChallengeSwitch" }) do
        if room[key] then table.insert(out, key .. "@" .. room[key].ObjectId) end
    end
    return table.concat(out, " ")
end
-- Cuantos dialogos se ven al regalar algo cuando hay tres que tocan: con el mod base solo, y con este.
function GiftDialogs()
    local lines, sets, count = PlayTextLines, { A = { {} }, B = { {} }, C = { {} } }, 0
    local function Count()
        count = 0
        thread(PlayFirstEligibleTextLines, { ObjectId = 1, TextLinesIgnoreQuests = true }, sets)
        return count
    end
    PlayTextLines = function() count = count + 1 UnfreezePlayerUnit("PlayTextLines") return true end
    local own, control = Count(), Base("CoopControl.lua")
    local switch, off = control.SwitchControlForMenu, control.DisableMenuMode
    control.SwitchControlForMenu, control.DisableMenuMode = function() end, function() end
    -- Como en el juego: el mod base la envuelve despues de que se instalo todo lo nuestro.
    Base("hooks/MenuHooks.lua").HookUiControl("PlayTextLines")
    local wrapped = Count()
    PlayTextLines, control.SwitchControlForMenu, control.DisableMenuMode = lines, switch, off
    return own .. " " .. wrapped
end
function GoHome(place)
    CurrentRun.EndingMoney = 0
    CurrentDeathAreaRoom = { Name = place or "DeathArea" }
    Map = place or "DeathArea"
    screen, Texts, Rectangles, Alpha = {}, {}, {}, {}
    ResetCombat()
    NoUnits()
    for i = 1, modHandlers do handlers[i]({}) end
end

-- La puerta de la casa: al final llama a StartOver, que tambien es la del juego.
function StartNewRunPresentation() wait(0.2) end
function LeaveHouse() thread(function() Pass(StartOver) end) end

-- Una partida guardada al morir trae a mi personaje dos veces: el mod base usaba una copia y el juego la otra.
function LoadsOneHero()
    local run, hero = CurrentRun, {}
    CurrentRun = { Hero = {}, CoopWorkaroundMainHero = hero }
    Mod("OwnRun").FixLoadedHero()
    local fixed = CurrentRun.Hero == hero
    local other = {}
    CurrentRun = { Hero = other }
    Mod("OwnRun").FixLoadedHero()
    fixed = fixed and CurrentRun.Hero == other
    CurrentRun = nil
    Mod("OwnRun").FixLoadedHero()
    CurrentRun = run
    return fixed
end

function Tick(time)
    if not Still then
        Hero.X, Hero.Y = (CenterX or 1000) + math.cos(time) * 300, (CenterY or 500) + math.sin(time) * 300
    end
    if Paused then time = lastTick end
    CombatTick(time, time - (lastTick or time))
    lastTick = time
    update(time, time)
    if loading then Arrive() end
end

-- Empezar de nuevo y alcanzar al amigo en cada sala del juego, conozca yo o no lo que hay adentro.
-- El reloj es de mentira: no hace falta esperar. Devuelve cuantas salas y la lista de las que fallaron.
function SetPactLevel(level)
    local name = "BossDifficultyShrineUpgrade"
    GameState.MetaUpgrades[name] = level
    CurrentRun.MetaUpgradeCache = CurrentRun.MetaUpgradeCache or {}
    CurrentRun.MetaUpgradeCache[name] = level
end
function SavedPactLevel() return GameState.MetaUpgrades.BossDifficultyShrineUpgrade end
function PactLevel() return GetNumMetaUpgrades("BossDifficultyShrineUpgrade", { UnModified = true }) end

function SetJoinTestRoom(name, depth)
    local room = CreateRoom(RoomData[name], {})
    room.HcoDepth, room.Flipped = depth, false
    CurrentRun.CurrentRoom = room
    Arrive()
end

function SaveJoinTestRoom()
    local function copy(name)
        local f = assert(io.open(MOD_DIR .. "/" .. name, "rb"))
        local contents = f:read("*a"); f:close()
        local target = MOD_DIR:gsub("2[/\\\\]HcoOnline$", "2-restart/HcoOnline")
        local out = assert(io.open(target .. "/" .. name, "wb")); out:write(contents); out:close()
    end
    copy("hco-reconnect.txt")
    local f = assert(io.open(MOD_DIR:gsub("2[/\\\\]HcoOnline$", "2-restart/HcoOnline") .. "/test-checkpoint.txt", "w"))
    f:write("A_Combat10\n2"); f:close()
end
function LoadJoinTestRoom()
    local f = assert(io.open(MOD_DIR .. "/test-checkpoint.txt", "r"))
    local name, depth = f:read("*l", "*n"); f:close()
    Combat = true
    SetJoinTestRoom(name, depth)
end

function TestSurfaceWalk()
    local oldRun, oldWait, oldStop, oldDistance, oldTeleport = CurrentRun, wait, Stop, GetDistance, Teleport
    local oldLocation, oldBlock, oldUnblock, oldNotify = GetLocation, AddInputBlock, RemoveInputBlock, NotifyWithinDistance
    local oldHide, oldFade, oldThread = HideCombatUI, FullScreenFadeInAnimation, thread
    local result = true
    for _, entrance in ipairs({ RoomEntranceE_Intro, RoomEntranceSurface }) do
        for _, distance in ipairs({ 15, 1000 }) do
            local room = { HeroEndPoint = 123450, CameraEndPoint = 123451, IntroSequenceDuration = 3 }
            local run = { CurrentRoom = room, Hero = { ObjectId = ME } }
            CurrentRun = run
            local moved, unblocked, timed = false, false, false
            HideCombatUI, FullScreenFadeInAnimation, thread = function() end, function() end, function() end
            wait = function() end
            Stop = function() end
            GetDistance = function() return distance end
            GetLocation = function() return { X = 10, Y = 10 } end
            Teleport = function(args) moved = args.Id == ME and args.DestinationId == room.HeroEndPoint end
            AddInputBlock = function() end
            RemoveInputBlock = function(args) unblocked = args.Name == "MoveHeroToRoomPosition" end
            local co = coroutine.create(function() entrance(run, room) end)
            local ok, yielded = coroutine.resume(co)
            if ok and type(yielded) == "table" and yielded.event == "WithinDistance123450" then
                timed = true
                ok, yielded = coroutine.resume(co)
            end
            if not ok then print(tostring(yielded)) end
            result = result and ok and timed and unblocked and (moved == (distance > 30))
        end
    end
    CurrentRun, wait, Stop, GetDistance, Teleport = oldRun, oldWait, oldStop, oldDistance, oldTeleport
    GetLocation, AddInputBlock, RemoveInputBlock, NotifyWithinDistance = oldLocation, oldBlock, oldUnblock, oldNotify
    HideCombatUI, FullScreenFadeInAnimation, thread = oldHide, oldFade, oldThread
    return result
end

function FollowEverywhere(from)
    local realPeer, time, failed, count, own, names = HcoPeer, from, {}, 0, 0, {}
    local cosmetics = GameState.Cosmetics
    GameState.Cosmetics = DeepCopyTable(cosmetics or {})
    GameState.Cosmetics.TartarusReprieve, GameState.Cosmetics.AsphodelReprieve, GameState.Cosmetics.ElysiumReprieve = true, true, true
    for name, data in pairs(RoomData) do
        local set = data.RoomSetName
        if data.Name == name and (set == "Tartarus" or set == "Asphodel" or set == "Elysium" or set == "Styx" or set == "Secrets")
            and not data.DebugOnly and name ~= "RoomOpening" and name ~= "CharonFight01" then
            table.insert(names, name)
        end
    end
    table.sort(names)
    local function Advance(done)
        for _ = 1, 400 do
            time = time + 0.05
            local ok, message = pcall(Tick, time)
            if not ok then return false, tostring(message):match("[^/\\]+$") end
            if done() then return true end
        end
        return false, "nunca"
    end
    for _, name in ipairs(names) do
        count = count + 1
        HcoPeer = function() return false end
        StartFakeRun("BowWeapon", 3)
        local ok, reason = Advance(DoorsReady)
        local mine = ok and DoorReward(2)
        local flip = count % 2 == 1
        local problems = #Problems
        HcoPeer = function() return HcoHash(name), 0, 20, 9000, flip and 64 or 0, 10, 20, 30, 5, 0 end
        Use(2)
        if not ok then
            table.insert(failed, name .. ": no empieza, " .. reason)
        else
            ok, reason = Advance(function() return CurrentRun.CurrentRoom.Name == name end)
            local room = CurrentRun.CurrentRoom
            if not ok then
                table.insert(failed, name .. ": no entra, " .. reason .. " [" .. AllTexts() .. "]")
            elseif room.Flipped ~= flip or not room.Encounter or not room.Encounter.Name or room.HcoDepth ~= 20 then
                table.insert(failed, name .. ": " .. RoomInfo())
            elseif name ~= "D_Boss01" then
                ok, reason = Advance(DoorsReady)
                if not ok then table.insert(failed, name .. ": sin salidas, " .. reason) end
            end
            -- Al saltar salas el juego avisa que no encuentra enemigos de relleno para algunos jefes
            -- menores. Importa si alguna oleada quedo sin nadie.
            while #Problems > problems and Problems[#Problems]:find("No eligible enemies", 1, true) do table.remove(Problems) end
            for number, wave in pairs(room.Encounter.SpawnWaves or {}) do
                local somebody = IsEmpty(wave.Spawns)
                for _, spawn in pairs(wave.Spawns) do somebody = somebody or spawn.Name ~= nil end
                if not somebody or (IsEmpty(wave.Spawns) and number == 1) then table.insert(failed, name .. ": oleada " .. number .. " vacia") end
            end
            if Reward(room) == mine then own = own + 1 end
        end
    end
    HcoPeer = realPeer
    GameState.Cosmetics = cosmetics
    return count .. " salas, " .. own .. " con la recompensa de mi puerta, fallaron " .. #failed .. ":\n    " .. table.concat(failed, "\n    ")
end

MOD_PATH = MOD_DIR:gsub("\\", "/") .. "/"
assert(loadfile(TESTS_DIR .. "/combat.lua"))()