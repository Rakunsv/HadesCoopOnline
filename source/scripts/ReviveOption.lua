-- Hades co-op online. Licencia MIT.
-- Si un amigo murio, la bendicion de un dios trae una opcion mas: revivirlo en lugar de elegir una mejora. Si hay
-- varios, revive el que lleva mas tiempo muerto.
-- Vale para los dioses del Olimpo y Hermes. No para Caos, el martillo ni las granadas.

local SameRoom = ModRequire "SameRoom.lua"
local T = ModRequire "Texts.lua"

local Y = 1016 -- debajo de las tres mejoras y del boton de cambiar opciones
local BUTTON, NOTE = "HcoRevive", "HcoReviveNote"

local ReviveOption = {}

local function IsGodBoon(name)
    local data = LootData[name]
    return data ~= nil and not data.DebugOnly and (data.GodLoot == true or name == "HermesUpgrade")
end

local function Remove(components)
    for _, key in ipairs({ BUTTON, NOTE }) do
        if components[key] then
            Destroy({ Id = components[key].Id })
            components[key] = nil
        end
    end
end

local function Add(components, lootData, friend)
    local X = ScreenCenterX - 5 -- el mismo eje de seleccion que las bendiciones
    local button = CreateScreenComponent({ Name = "ButtonGhostAdminItem", Group = "Combat_Menu", Scale = 1, X = X, Y = Y })
    components[BUTTON] = button
    SetInteractProperty({ DestinationId = button.Id, Property = "FreeFormSelectable", Value = true })
    SetInteractProperty({ DestinationId = button.Id, Property = "FreeFormSelectOffsetX", Value = 0 })
    SetInteractProperty({ DestinationId = button.Id, Property = "FreeFormSelectInputMultiplierX", Value = 1 })
    button.OnPressedFunctionName = "HcoReviveFriend"
    button.UpgradeName, button.LootData, button.Friend = lootData.Name, lootData, friend
    local style = {
        FontSize = 26, Font = GetLanguage and GetLanguage({}) == "ko" and "Default" or "AlegreyaSansSCBold", ShadowBlur = 0, ShadowColor = { 0, 0, 0, 1 }, ShadowOffset = { 0, 2 },
        OutlineThickness = 2, OutlineColor = { 0, 0, 0, 1 },
    }
    components[NOTE] = CreateScreenComponent({ Name = "BlankObstacle", Group = "Combat_Menu", Scale = 1, X = X, Y = Y })
    CreateTextBox(MergeTables(style, { Id = components[NOTE].Id, Text = T("Revivir a %s", friend.Name), OffsetX = -345,
        Justification = "Left", Color = { 255, 120, 100, 255 } }))
    CreateTextBox(MergeTables(style, { Id = components[NOTE].Id, Text = T("en lugar de una mejora"), OffsetX = 345,
        FontSize = 20, Justification = "Right", Color = { 210, 210, 210, 255 } }))
end

-- El juego la busca por su nombre cuando se pulsa el boton.
function HcoReviveFriend(screen, button)
    local friend = SameRoom.DeadFriend()
    if not friend or friend ~= button.Friend then
        -- Lo revivio otro, o termino, mientras el menu estaba abierto.
        Remove(screen.Components)
        if friend then
            Add(screen.Components, button.LootData, friend)
        end
        PlaySound({ Name = "/Leftovers/SFX/OutOfAmmo2" })
        return
    end
    HcoLog("Revivo a un amigo en lugar de elegir una mejora")
    SameRoom.Revive(friend)
    UseableOff({ Ids = { button.Id }, ForceHighlightOff = true })
    PlaySound({ Name = "/SFX/DeathDefianceActivate" })
    CreateAnimation({ Name = "BoonGet", DestinationId = button.Id, Scale = 1.0, GroupName = "Combat_Menu_Additive",
        Color = { 255, 120, 100, 255 } })
    -- Desde aqui, igual que al elegir una mejora.
    CloseUpgradeChoiceScreen(screen, button)
    wait(0.2, RoomThreadName)
    if CheckRoomExitsReady(CurrentRun.CurrentRoom) then
        UnlockRoomExits(CurrentRun, CurrentRun.CurrentRoom)
    end
    SetLightBarColor({ PlayerIndex = 1, Color = CurrentRun.Hero.LightBarColor or { 0.0, 0.0, 0.0, 0.0 } })
end

function ReviveOption.Install()
    local create, destroy, close = CreateBoonLootButtons, DestroyBoonLootButtons, CloseUpgradeChoiceScreen
    CloseUpgradeChoiceScreen = function(screen, button, ...)
        local revive = screen.Components[BUTTON]
        if revive and revive ~= button then
            UseableOff({ Ids = { revive.Id }, ForceHighlightOff = true })
        end
        return close(screen, button, ...)
    end
    CreateBoonLootButtons = function(lootData, ...)
        create(lootData, ...)
        local screen = ScreenAnchors.ChoiceScreen
        local friend = SameRoom.DeadFriend()
        if screen and friend and IsGodBoon(lootData.Name) then
            Remove(screen.Components)
            Add(screen.Components, lootData, friend)
        end
    end
    -- Al pagar por cambiar las opciones se quitan todas y se vuelven a crear.
    DestroyBoonLootButtons = function(...)
        if ScreenAnchors.ChoiceScreen then
            Remove(ScreenAnchors.ChoiceScreen.Components)
        end
        return destroy(...)
    end
end

return ReviveOption
