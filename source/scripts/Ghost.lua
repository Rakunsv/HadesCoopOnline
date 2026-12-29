-- Hades co-op online. Licencia MIT.
-- Prueba con un solo PC: el jugador 2 repite tus movimientos pasando por una conexion simulada.
--   F7: cambia la calidad de la conexion simulada   F6: menu online (Settings.lua)

local RemotePlayer = ModRequire "RemotePlayer.lua"
local T = ModRequire "Texts.lua"

local KEY_F7 = 0x76
local TRAIL_MS = 500 -- el fantasma va medio segundo atras para poder verlo

local NETWORKS = {
    { Name = "perfecta", Delay = 20, Jitter = 0, Loss = 0 },
    { Name = "normal", Delay = 60, Jitter = 20, Loss = 1 },
    { Name = "mala", Delay = 150, Jitter = 60, Loss = 5 },
}
local network = 1

local Ghost = {}

function Ghost.Start()
    local n = NETWORKS[network]
    HcoConfigure(n.Delay, n.Jitter, n.Loss, 100 + n.Jitter + TRAIL_MS)
end

function Ghost.Frame()
    if HcoKey(KEY_F7) then
        network = network % #NETWORKS + 1
        Ghost.Start()
        RemotePlayer.ResetStats()
    end
end

-- No hay amigos de verdad (Friends.lua esta vacio): las puertas funcionan como siempre.
function Ghost.Label()
    return T("Fantasma")
end

function Ghost.Status()
    return T("Prueba con fantasma, conexión %s   F7 cambiar conexión   ", T(NETWORKS[network].Name)) .. T("Mantén {AT}: menú online")
end

function Ghost.Buttons()
    return {}
end

function Ghost.Describe()
    local sent, lost, received, rejected = HcoStats()
    return string.format("red=%s enviados=%d perdidos=%d recibidos=%d rechazados=%d",
        NETWORKS[network].Name, sent, lost, received, rejected)
end

RemotePlayer.Install(Ghost)
