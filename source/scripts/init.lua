-- Hades co-op online. Licencia MIT.
-- Se carga antes que TN_CoopMod (Priority 10 contra 0) para poder leer el modo elegido.

if not HcoSend then
    -- La DLL no encontro alguna funcion del juego. El motivo queda en hco.log.
    return
end

ModRequire "Menu.lua"

local _, gamemode = GetTempRuntimeData("Gamemode")
local _, mode = GetTempRuntimeData("HCO:Mode")
SetTempRuntimeData("HCO:Mode", nil)

if gamemode == "Coop" and mode == "Online" then
    ModRequire "Online.lua"
elseif gamemode == "Coop" and mode == "Ghost" then
    ModRequire "Ghost.lua"
end
