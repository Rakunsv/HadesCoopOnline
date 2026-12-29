-- Hades co-op online. Licencia MIT.
-- Los modos en "Modo de juego", y un boton directo en el menu principal.

local T = ModRequire "Texts.lua"

local function Open(mode)
    local usesKeyboard = GetConfigOptionValue { Name = "UseMouse" }
        or not GetConfigOptionValue { Name = "UseGamepadGlyphs" }

    local player1 = { Device = "Keyboard", ControllerId = -1 }
    if not usesKeyboard then
        player1 = { Device = "Gamepad", ControllerId = CoopGetPlayerGamepad and CoopGetPlayerGamepad(1) or 0 }
    end

    SetTempRuntimeData("Gamemode", "Coop")
    -- El jugador 2 no tiene control: lo mueve el mod.
    SetTempRuntimeData("TN_Coop:control", { player1, { Device = "Gamepad", ControllerId = -1 } })
    SetTempRuntimeData("HCO:Mode", mode)
    MainMenuOpenProfiles()
end

MainMenuAPIAddGamemode(T("Online: con amigos"), function() Open("Online") end)
MainMenuAPIAddGamemode(T("Online: fantasma"), function() Open("Ghost") end)
MainMenuAPIAddGamemode(T("Online: actualizar el mod"), function()
    HcoUpdate() -- se abre en otra ventana y espera a que se cierre Hades
end)

-- Estas dos las llama la DLL. Si no pudo poner el boton, el modo sigue estando en "Modo de juego".
function HcoMenuPlay()
    Open("Online")
end

-- Volvio de la lista de partidas sin entrar a ninguna: "Jugar" tiene que ser el juego normal.
function HcoMenuBack()
    SetTempRuntimeData("Gamemode", nil)
    SetTempRuntimeData("HCO:Mode", nil)
end

HcoMenu(T("Jugar online"), "Hades Co-op Online " .. (HcoVersion() or ""))
