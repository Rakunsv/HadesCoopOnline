-- Hades co-op online. Licencia MIT.
-- Dos botones mas en la lista de bendiciones del juego (la que se abre con B o con el mando): ver las de mis
-- amigos y abrir el menu online.

local Boons = ModRequire "Boons.lua"
local Settings = ModRequire "Settings.lua"
local T = ModRequire "Texts.lua"
local Window = ModRequire "Window.lua"

local X, Y, WIDTH, HEIGHT, SPACING = 160, 906, 304, 50, 54
local ICONS_X = 86 -- donde estan las bendiciones: desde ahi se baja con el mando
-- Con el mando, la lista solo deja elegir lo que esta en el grupo que se esta mirando.
local SECTIONS = { "TraitTrayTraits", "TraitTrayShrineUpgrades", "TraitTrayMetaUpgrades" }

local TrayButtons = {}

local function Add(tray)
    local window = { Components = tray.Components, Group = "Combat_Menu_TraitTray" }
    local rows = {}
    local known = Boons.Known()
    if known[1] then
        local text = known[2] and T("Bendiciones de tus amigos") or T("Bendiciones de %s", Window.Short(known[1].Name, 12))
        table.insert(rows, { Key = "hco/amigo", Text = "{CF} " .. text, Hotkey = "Confirm", Press = function() Boons.Open(known[1]) end })
    end
    table.insert(rows, { Key = "hco/menu", Text = T("Menú online"), Press = Settings.Open })
    for number, row in ipairs(rows) do
        local button = Window.Row(window, row.Key, { X = X, Y = Y + (number - 1) * SPACING, Width = WIDTH, Height = HEIGHT, Text = row.Text,
            Hotkey = row.Hotkey, Press = row.Press, Size = 19 })
        SetInteractProperty({ DestinationId = button.Id, Property = "FreeFormSelectOffsetX", Value = ICONS_X - X })
        for _, section in ipairs(SECTIONS) do
            AddToGroup({ Id = button.Id, Name = section })
        end
    end
end

function TrayButtons.Install()
    local original = CreatePrimaryBacking
    CreatePrimaryBacking = function(...)
        original(...)
        local tray = ScreenAnchors.TraitTrayScreen
        -- Sin boton de cerrar es la que acompana al resumen de la fuga: ahi no se toca nada.
        if tray and tray.Components.CloseButton then
            local ok, message = pcall(Add, tray)
            if not ok then
                HcoLog("ERROR en la lista de bendiciones: " .. tostring(message))
            end
        end
    end
end

return TrayButtons
