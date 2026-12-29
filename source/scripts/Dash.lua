-- Hades co-op online. Licencia MIT.
-- El dash del color de cada uno. Los efectos son los del juego con otro color: los arma colores.ps1 y el
-- instalador los deja en Content\Game\Animations. Los claros son luz, como los del juego: 48 tonos con cuatro
-- intensidades. Los apagados son pintura, porque la luz no puede oscurecer: 36 tonos con dos intensidades y cuatro
-- brillos.

local HUES, DARK_HUES = 48, 36
local WEAPON = "RushWeapon"
local CHECK_EVERY = 0.2
local ORIGINAL = { FireFx = "BlinkTrailVerticalB", FireGraphic = "ZagreusDashNoCollide" }

-- Del nombre del efecto del juego al nuestro, el primero que coincida. Los de cada dios pasan a ser del color
-- elegido; Atenea conserva su escudo y Artemisa sus hojas.
local FAMILIES = {
    { "BlinkTrail-AthenaDark", "HcoTrailAthena_" },
    { "BlinkTrailVerticalB-Artemis", "HcoTrailArtemis_" },
    { "BlinkTrailVerticalB", "HcoTrail_" },
    { "ZagreusDashNoCollide_Athena", "HcoDashAthena_" },
    { "ZagreusDashNoCollide", "HcoDash_" },
}

local Dash = {}

local hasArt
local original = {} -- lo que puso el juego antes de cambiarlo
local lastUnit, nextCheck, lastKey

-- Los mismos cortes que en colores.ps1: 5 es luz, de 4 a 1 cada vez mas oscuro, y 0 negro.
local LIGHT = 5
local function Brightness(value)
    return value >= 0.9 and LIGHT or value >= 0.68 and 4 or value >= 0.48 and 3 or value >= 0.29 and 2 or value >= 0.1 and 1 or 0
end

function Dash.Key(color)
    local r, g, b = color[1] / 255, color[2] / 255, color[3] / 255
    local high, low = math.max(r, g, b), math.min(r, g, b)
    local range = high - low
    local saturation = high > 0 and range / high or 0
    local bright = Brightness(high)
    if saturation < 0.13 or bright == 0 then
        return bright == LIGHT and "blanco" or bright == 0 and "negro" or "gris" .. bright
    end
    local sector
    if high == r then sector = (g - b) / range % 6
    elseif high == g then sector = (b - r) / range + 2
    else sector = (r - g) / range + 4
    end
    if bright < LIGHT then
        return math.floor(sector / 6 * DARK_HUES + 0.5) % DARK_HUES .. (saturation < 0.62 and "-1-" or "-2-") .. bright
    end
    local hue = math.floor(sector / 6 * HUES + 0.5) % HUES
    return hue .. "-" .. (saturation < 0.38 and 1 or saturation < 0.62 and 2 or saturation < 0.87 and 3 or 4)
end

-- El mismo efecto en ese color, o nil si no es uno del dash.
function Dash.Colored(name, color)
    if hasArt == nil then
        hasArt = HcoHasArt()
        if not hasArt then
            HcoLog("AVISO: faltan los colores del dash (ZHcoOnline.sjson)")
        end
    end
    if not hasArt or not name then
        return nil
    end
    for _, family in ipairs(FAMILIES) do
        if string.sub(name, 1, #family[1]) == family[1] then
            return family[2] .. Dash.Key(color)
        end
    end
    return nil
end

-- Mi propio dash. color nil: como lo trae el juego. Se mira seguido porque cada bendicion lo cambia.
function Dash.Apply(unit, color, time)
    local key = color and Dash.Key(color) or ""
    if unit == lastUnit and key == lastKey and nextCheck and time < nextCheck and time > nextCheck - 5 then
        return
    end
    if unit ~= lastUnit then
        original = {}
    end
    lastUnit, lastKey, nextCheck = unit, key, time + CHECK_EVERY
    for property, default in pairs(ORIGINAL) do
        local now = GetWeaponDataValue({ Id = unit, WeaponName = WEAPON, Property = property })
        if type(now) == "string" and now ~= "" then
            local isOurs = string.sub(now, 1, 3) == "Hco"
            if not isOurs then
                original[property] = now
            end
            local base = original[property] or default
            local wanted = color and Dash.Colored(base, color) or base
            if wanted ~= now then
                SetWeaponProperty({ WeaponName = WEAPON, DestinationId = unit, Property = property, Value = wanted, ValueChangeType = "Absolute" })
            end
        end
    end
end

return Dash
