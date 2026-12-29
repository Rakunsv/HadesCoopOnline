-- Hades co-op online. Licencia MIT.
-- Textos y rectangulos fijos en la pantalla. Las coordenadas van sobre 1920 x 1080, como en el juego.
-- Cada cosa tiene un nombre: pedirla otra vez la actualiza, y solo toca al motor si cambio.

local GROUP = "Combat_Menu_Overlay"
local RECTANGLE_WIDTH, RECTANGLE_HEIGHT = 480, 270 -- tamano original de "rectangle01"

local Screen = {}

local texts, rectangles = {}, {}

-- Al cargar un mapa el motor borra todo lo que habia en pantalla.
function Screen.Reset()
    texts, rectangles = {}, {}
end

local function Remove(list, name)
    if list[name] then
        Destroy({ Id = list[name].Id })
        list[name] = nil
    end
end

local function Key(color)
    return table.concat(color, ",")
end

-- args: X, Y, Size, Color, Align ("Left", "Center", "Right"), Font
function Screen.Text(name, text, args)
    if not text or text == "" then
        Remove(texts, name)
        return
    end
    local color = args.Color or { 255, 255, 255, 255 }
    local font = GetLanguage and GetLanguage({}) == "ko" and "Default" or args.Font or "AlegreyaSansSCBold"
    if texts[name] and texts[name].Font ~= font then Remove(texts, name) end
    local current, look = texts[name], Key(color)
    if current and current.Text == text and current.Look == look then
        return
    end
    if current then
        -- Se cambia en el lugar: borrarlo y crearlo otra vez parpadea.
        ModifyTextBox({ Id = current.Id, Text = text, ColorTarget = color, ColorDuration = 0 })
    else
        current = { Id = CreateScreenObstacle({ Name = "BlankObstacle", Group = GROUP, X = args.X, Y = args.Y }) }
        texts[name] = current
        CreateTextBox({
            Id = current.Id, Text = text, FontSize = args.Size or 22, Font = font, Color = color,
            Justification = args.Align or "Left", OutlineThickness = 2, OutlineColor = { 0, 0, 0, 1 },
            ShadowColor = { 0, 0, 0, 240 }, ShadowOffset = { 0, 2 }, ShadowBlur = 0,
        })
    end
    current.Text, current.Look, current.Font = text, look, font
end

-- X, Y: el centro
function Screen.Rectangle(name, x, y, width, height, color)
    local current = rectangles[name]
    if not current then
        current = { Id = CreateScreenObstacle({ Name = "rectangle01", Group = GROUP, X = x, Y = y }), X = x, Y = y }
        rectangles[name] = current
        SetScaleX({ Id = current.Id, Fraction = width / RECTANGLE_WIDTH })
        SetScaleY({ Id = current.Id, Fraction = height / RECTANGLE_HEIGHT })
    elseif current.X ~= x or current.Y ~= y then
        Teleport({ Id = current.Id, OffsetX = x, OffsetY = y })
        current.X, current.Y = x, y
    end
    local look = Key(color)
    if current.Look ~= look then
        SetColor({ Id = current.Id, Color = color })
        current.Look = look
    end
end

-- Quita todo lo que empieza con ese nombre.
function Screen.Clear(prefix)
    for _, list in ipairs({ texts, rectangles }) do
        local names = {}
        for name in pairs(list) do
            if string.sub(name, 1, #prefix) == prefix then
                table.insert(names, name)
            end
        end
        for _, name in ipairs(names) do
            Remove(list, name)
        end
    end
end

return Screen
