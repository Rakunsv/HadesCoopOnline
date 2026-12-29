-- Hades co-op online. Licencia MIT.
-- La vida de cada amigo: una barra chica debajo de su nombre, con su color. Usa las piezas de la barra de los
-- enemigos, pegadas a su personaje.

local OFFSET_Y = -142
local SCALE = 0.8
local LOW, LOW_COLOR = 0.3, { 235, 50, 40, 255 }

local FriendBar = {}

local bars = {} -- por numero de jugador: { Unit, Back, Fill, Shown, Look }

function FriendBar.Remove(number)
    local bar = bars[number]
    if bar then
        Destroy({ Ids = { bar.Back, bar.Fill } })
        bars[number] = nil
    end
end

-- Al cargar un mapa el motor ya borro las piezas.
function FriendBar.Reset()
    bars = {}
end

local function Create(unit)
    local function Piece(name, group)
        return SpawnObstacle({ Name = name, Group = group, DestinationId = unit, Attach = true, OffsetY = OFFSET_Y,
            TriggerOnSpawn = false })
    end
    local bar = { Unit = unit, Back = Piece("EnemyHealthBar", "Combat_UI_World_Backing"), Fill = Piece("EnemyHealthBarFill", "Combat_UI_World") }
    SetScaleX({ Ids = { bar.Back, bar.Fill }, Fraction = SCALE })
    return bar
end

-- En cada cuadro en que se ve a ese amigo. Sin datos de su vida no hay barra.
function FriendBar.Update(number, unit, health, maxHealth, color)
    if not health or maxHealth <= 0 then
        FriendBar.Remove(number)
        return
    end
    if bars[number] and bars[number].Unit ~= unit then
        FriendBar.Remove(number)
    end
    local bar = bars[number] or Create(unit)
    bars[number] = bar
    local fraction = math.min(1, health / maxHealth)
    if bar.Shown ~= fraction then
        bar.Shown = fraction
        SetAnimationFrameTarget({ Name = "EnemyHealthBarFill", Fraction = 1 - fraction, DestinationId = bar.Fill, Instant = true })
    end
    local shown = fraction <= LOW and LOW_COLOR or color
    local look = table.concat({ shown[1], shown[2], shown[3] }, ",")
    if bar.Look ~= look then
        bar.Look = look
        SetColor({ Id = bar.Fill, Color = { shown[1], shown[2], shown[3], 255 } })
    end
end

return FriendBar
