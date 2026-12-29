-- Hades co-op online. Licencia MIT.
-- El color de cada uno: contorno del personaje, dash y nombre sobre la cabeza.
-- El tuyo se guarda en hco-config.txt y viaja a tus amigos; el de cada uno llega con sus mensajes.

local Config = ModRequire "../TN_CoopMod/config.lua"

-- Si alguien no eligio color, depende de su lugar: el anfitrion es azul, y los demas verde, naranja y violeta.
local AUTOMATIC = { [0] = { 40, 110, 255 }, { 40, 220, 70 }, { 255, 140, 20 }, { 175, 70, 255 } }
-- Threshold: que tan opaco tiene que ser algo para llevar contorno. La sombra viene en el mismo dibujo que el
-- personaje y es igual de opaca; la DLL la deja apenas por debajo de este valor (shadow.h).
local THRESHOLD = 0.95
-- De la intensidad 0 a la 1
local MIN_OPACITY, MAX_OPACITY, MIN_THICKNESS, MAX_THICKNESS = 0.25, 0.9, 1, 3

-- Outline: mi personaje lleva contorno, en todos los PC. FriendOutline: en mi pantalla se ve el de mis amigos.
-- FriendEffects: en mi pantalla se ven los efectos de sus bendiciones y mejoras cuando atacan.
-- Dash: el mio se ve de mi color, en todos los PC. El segundo valor es como se guarda.
local OPTIONS = { { "Outline", "contorno", true }, { "FriendOutline", "contorno del amigo", true }, { "Dash", "dash de color", true },
    { "FriendEffects", "efectos del amigo", true }, { "SyncPact", "pacto del anfitrion", false } }
-- Las mismas marcas que Session en protocol.h
local OUTLINE_FLAG, DASH_FLAG = 1, 2

local Look = {}

local chosen -- { rojo, verde, azul } o nil si no elegi
local options = { Outline = true, FriendOutline = true, Dash = true, FriendEffects = true, SyncPact = false }
local level = 0.5 -- la intensidad de los contornos que veo en mi pantalla, el mio y los de mis amigos
local order = 0
local outlined = {} -- por jugador: que contorno tiene puesto ahora
local shown = {} -- por jugador: si lleva contorno

local function Same(a, b)
    return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

function Look.ToHex(color)
    return string.format("%02X%02X%02X", color[1], color[2], color[3])
end

function Look.Load()
    local text = "\n" .. (HcoLoadConfig() or "")
    local r, g, b = string.match(text, "\ncolor%s*=%s*#?(%x%x)(%x%x)(%x%x)")
    chosen = r and { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } or nil
    for _, option in ipairs(OPTIONS) do
        local value = string.match(text, "\n" .. option[2] .. "%s*=%s*(%a+)")
        options[option[1]] = option[3] and (value ~= "no") or (value == "si")
    end
    level = math.min(100, tonumber(string.match(text, "\nintensidad del contorno%s*=%s*(%d+)")) or 50) / 100
    -- Al cargar una partida, el mod base pinta el contorno antes de que yo pueda: que no ponga el suyo.
    Config.Player1HasOutline, Config.Player2HasOutline = false, false
end

function Look.Save()
    local lines = {
        "# Hades co-op online. Todo esto se cambia en el juego, en el menu online.",
        "# Tu color, como en las paginas web: rojo, verde y azul de 00 a FF.",
        "color = " .. (chosen and Look.ToHex(chosen) or "automatico"),
    }
    for _, option in ipairs(OPTIONS) do
        table.insert(lines, option[2] .. " = " .. (options[option[1]] and "si" or "no"))
    end
    table.insert(lines, string.format("intensidad del contorno = %d", math.floor(level * 100 + 0.5)))
    if not HcoSaveConfig(table.concat(lines, "\r\n") .. "\r\n") then
        HcoLog("AVISO: no se pudo guardar hco-config.txt")
    end
end

-- nil vuelve al color automatico.
function Look.Choose(color)
    chosen = color and { color[1], color[2], color[3] } or nil
end

function Look.HasChosen()
    return chosen ~= nil
end

function Look.Has(option)
    return options[option]
end

function Look.Set(option, on)
    options[option] = on
end

function Look.Level()
    return level
end

function Look.SetLevel(value)
    level = math.floor(value * 100 + 0.5) / 100
end

-- Lo que mis amigos tienen que mostrar de mi.
function Look.Style()
    return (options.Outline and OUTLINE_FLAG or 0) + (options.Dash and DASH_FLAG or 0)
end

-- Y lo que yo tengo que mostrar de cada amigo: contorno, dash.
function Look.ReadStyle(style)
    return options.FriendOutline and style % 2 >= OUTLINE_FLAG, style >= DASH_FLAG
end

function Look.SetOrder(number)
    order = number
end

function Look.Mine()
    return chosen or AUTOMATIC[order] or AUTOMATIC[0]
end

-- Color de un amigo mientras no llega el suyo.
function Look.DefaultFriend(friendOrder)
    return AUTOMATIC[friendOrder] or AUTOMATIC[1]
end

-- El del fantasma: siempre distinto del mio.
function Look.Ghost()
    return Same(Look.Mine(), AUTOMATIC[1]) and AUTOMATIC[0] or AUTOMATIC[1]
end

-- Un nombre en azul oscuro no se lee: el texto se aclara.
function Look.ForText(color)
    local out = {}
    for i = 1, 3 do
        out[i] = math.floor(color[i] * 0.6 + 255 * 0.4)
    end
    out[4] = 255
    return out
end

local function Show(number, on)
    shown[number] = on
    HcoShadow(shown[1] or shown[2] or shown[3] or shown[4] or false)
end

local function Outline(color, unit)
    return {
        Id = unit, R = color[1], G = color[2], B = color[3], Threshold = THRESHOLD,
        Opacity = MIN_OPACITY + (MAX_OPACITY - MIN_OPACITY) * level,
        Thickness = MIN_THICKNESS + (MAX_THICKNESS - MIN_THICKNESS) * level,
    }
end

-- number: el jugador, 1 yo. show: con contorno o sin el. place cambia en cada sala: ahi el personaje es nuevo.
function Look.Apply(number, unit, color, place, show)
    -- El mod base pinta el contorno al crear a los dos primeros: que ya use este color.
    local config = Config["Player" .. number .. "Outline"]
    if config then
        for name, value in pairs(Outline(color)) do
            config[name] = value
        end
        Config["Player" .. number .. "HasOutline"] = show == true
    end
    local key = tostring(unit) .. "/" .. (show and Look.ToHex(color) .. level or "sin contorno") .. "/" .. tostring(place)
    if unit and outlined[number] ~= key then
        outlined[number] = key
        RemoveOutline({ Id = unit })
        if show then
            AddOutline(Outline(color, unit))
        end
        Show(number, show == true)
    end
end

function Look.Remove(number, unit)
    if unit and outlined[number] then
        outlined[number] = nil
        RemoveOutline({ Id = unit })
        Show(number, false)
    end
end

function Look.Reset()
    outlined = {}
end

return Look
