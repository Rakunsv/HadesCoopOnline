-- Hades co-op online. Licencia MIT.
-- El menu online: color, contorno, dash, efectos de los amigos, invitar y salir de la sala. Se abre manteniendo
-- apretado el boton de las bendiciones (B, o el que tenga el mando), que funciona en todos lados. F6 tambien lo abre
-- y lo cierra.
-- No detiene el juego, y los cambios se ven en el acto en el personaje, que queda a la izquierda.

local Boons = ModRequire "Boons.lua"
local Look = ModRequire "Look.lua"
local OwnRun = ModRequire "OwnRun.lua"
local T = ModRequire "Texts.lua"
local Window = ModRequire "Window.lua"

local NAME = "Menu"
local KEY_F6 = 0x75
local HOLD = 0.55 -- segundos con el boton apretado para abrirlo

local X, Y, SCALE, INNER = 1440, 540, 0.92, 624
local LEFT = X - INNER / 2
local SAMPLE_Y = 258
local HUES, SWATCH, SWATCH_HEIGHT, ROWS_SPACING, SWATCH_Y = 18, 28, 26, 30, 296
local SPACING = INNER / (HUES + 1)
-- Intensidad y brillo de cada fila de la paleta. La ultima columna va del blanco al negro.
local TONES, GREYS = { { 0.3, 1 }, { 0.58, 1 }, { 0.95, 1 }, { 0.9, 0.78 }, { 0.92, 0.55 }, { 0.72, 0.36 } }, { 1, 0.82, 0.64, 0.46, 0.28, 0.06 }
local BAR_X, BAR_WIDTH, BAR_HEIGHT, BAR_Y, BAR_SPACING = LEFT + 150, INNER - 150, 22, 478, 42
local STEPS = 44 -- cuadros de color de cada barra
local ROW_Y, ROW_SPACING, HALF = 662, 48, INNER / 2 - 8
local BUTTONS_Y, BUTTON_SPACING = 816, 56
local AWAY = -900 -- fuera de la pantalla

-- Value de 0 a 1; Tap es lo que mueve una pulsacion corta
local BARS = {
    { Name = "Color", Value = 0, Tap = 1 / 72 },
    { Name = "Intensidad", Value = 1, Tap = 0.04 },
    { Name = "Brillo", Value = 1, Tap = 0.04 },
    { Name = "Contorno", Value = 0.5, Tap = 0.05 }, -- que tan fuerte se ven los contornos en mi pantalla
}
local OUTLINE_BAR = 4

local Settings = {}

local driver
local people = {} -- los que se ven ademas de mi: { Number, Name, Color }
local holdSince, holdDone
local shownButtons
local notice, noticeUntil

local function ToColor(hue, saturation, value)
    local sector = (hue % 1) * 6
    local x = 1 - math.abs(sector % 2 - 1)
    local r, g, b = 1, 0, x
    if sector < 1 then r, g, b = 1, x, 0
    elseif sector < 2 then r, g, b = x, 1, 0
    elseif sector < 3 then r, g, b = 0, 1, x
    elseif sector < 4 then r, g, b = 0, x, 1
    elseif sector < 5 then r, g, b = x, 0, 1
    end
    local function Channel(c)
        return math.floor(value * (1 - saturation + saturation * c) * 255 + 0.5)
    end
    return { Channel(r), Channel(g), Channel(b), 255 }
end

local function ReadColor(color)
    local r, g, b = color[1] / 255, color[2] / 255, color[3] / 255
    local high, low = math.max(r, g, b), math.min(r, g, b)
    local range = high - low
    if range > 0 then
        local sector
        if high == r then sector = (g - b) / range % 6
        elseif high == g then sector = (b - r) / range + 2
        else sector = (r - g) / range + 4
        end
        BARS[1].Value = sector / 6
    end
    BARS[2].Value = high > 0 and range / high or 0
    BARS[3].Value = high
    BARS[OUTLINE_BAR].Value = Look.Level()
end

local function StepColor(bar, at)
    local hue, saturation, value = BARS[1].Value, BARS[2].Value, BARS[3].Value
    if bar == 1 then return ToColor(at, 1, 1)
    elseif bar == 2 then return ToColor(hue, at, math.max(value, 0.35))
    elseif bar == OUTLINE_BAR then
        local mine, out = Look.Mine(), { 0, 0, 0, 255 }
        for i = 1, 3 do
            out[i] = math.floor(36 + (mine[i] - 36) * at)
        end
        return out
    end
    return ToColor(hue, saturation, at)
end

local function Opaque(color)
    return { color[1], color[2], color[3], 255 }
end

local function SwatchColor(tone, column)
    if column > HUES then
        return ToColor(0, 0, GREYS[tone])
    end
    return ToColor((column - 1) / HUES, TONES[tone][1], TONES[tone][2])
end

------------------------------------------------------------------- Lo que se ve

-- Todo lo que depende del color elegido.
local function ShowColor(window)
    local mine = Look.Mine()
    for number, bar in ipairs(BARS) do
        local y = BAR_Y + (number - 1) * BAR_SPACING
        local width = BAR_WIDTH / STEPS
        for step = 1, STEPS do
            Window.Rectangle(window, "barra" .. number .. "." .. step, BAR_X + (step - 0.5) * width, y, width + 1, BAR_HEIGHT,
                StepColor(number, (step - 1) / (STEPS - 1)))
        end
        window.Components["barra" .. number].Value = bar.Value
        local at = BAR_X + bar.Value * BAR_WIDTH
        Window.Rectangle(window, "marcaborde" .. number, at, y, 16, BAR_HEIGHT + 16, { 10, 8, 18, 255 })
        Window.Rectangle(window, "marca" .. number, at, y, 10, BAR_HEIGHT + 10, { 255, 255, 255, 255 })
    end
    Window.Rectangle(window, "muestra/yo", LEFT + 22, SAMPLE_Y, 40, 28, Opaque(mine))
    Window.Text(window, "muestra/yotexto", T("Tú"), { X = LEFT + 54, Y = SAMPLE_Y, Size = 22, Color = Look.ForText(mine) })

    -- El cuadro de la paleta que coincide queda marcado.
    local x, y = AWAY, AWAY
    if Look.HasChosen() then
        for tone = 1, #TONES do
            for column = 1, HUES + 1 do
                if Look.ToHex(SwatchColor(tone, column)) == Look.ToHex(mine) then
                    x, y = LEFT + (column - 0.5) * SPACING, SWATCH_Y + (tone - 1) * ROWS_SPACING
                end
            end
        end
    end
    Window.Rectangle(window, "paleta/elegido", x, y, SWATCH + 6, SWATCH_HEIGHT + 6, { 255, 255, 255, 255 })
    Window.SetToggle(window, "automatico", not Look.HasChosen())
end

-- Como me veo yo y como se ve cada uno de los demas, en un renglon.
local function ShowPeople(window)
    if window.People ~= #people then
        window.People = #people
        Window.Clear(window, "muestra/amigo")
    end
    local width = INNER / (#people + 1)
    for number, person in ipairs(people) do
        local x = LEFT + 22 + number * width
        Window.Rectangle(window, "muestra/amigo" .. number, x, SAMPLE_Y, 40, 28, Opaque(person.Color))
        Window.Text(window, "muestra/amigotexto" .. number, Window.Short(person.Name, ({ 17, 11, 7 })[#people] or 7),
            { X = x + 32, Y = SAMPLE_Y, Size = #people > 1 and 19 or 22, Color = Look.ForText(person.Color) })
    end
end

local function Choose(window, color)
    Look.Choose(color)
    ReadColor(color)
    ShowColor(window)
end

local function SetBar(window, number, value)
    BARS[number].Value = value
    if number == OUTLINE_BAR then
        Look.SetLevel(value)
    else
        -- Sin releer el color: en gris o en negro se perderian el tono y la intensidad elegidos.
        Look.Choose(ToColor(BARS[1].Value, BARS[2].Value, BARS[3].Value))
    end
    ShowColor(window)
end

local function BuildPalette(window)
    -- Los dos marcos van primero: quedan detras de los colores.
    local function Over(x, y)
        Window.Rectangle(window, "paleta/sobre", x, y, SWATCH + 8, SWATCH_HEIGHT + 8, Window.Colors.Gold)
    end
    Over(AWAY, AWAY)
    Window.Rectangle(window, "paleta/elegido", AWAY, AWAY, SWATCH + 6, SWATCH_HEIGHT + 6, { 255, 255, 255, 255 })
    for tone = 1, #TONES do
        for column = 1, HUES + 1 do
            local color = SwatchColor(tone, column)
            local x, y = LEFT + (column - 0.5) * SPACING, SWATCH_Y + (tone - 1) * ROWS_SPACING
            Window.Button(window, "paleta" .. tone .. "." .. column, {
                X = x, Y = y, Width = SWATCH, Height = SWATCH_HEIGHT, Color = color,
                Press = function()
                    PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
                    Choose(window, color)
                end,
                Hover = function() Over(x, y) end,
                Leave = function() Over(AWAY, AWAY) end,
            })
        end
    end
end

local function BuildBars(window)
    for number, bar in ipairs(BARS) do
        Window.Bar(window, "barra" .. number, {
            X = X, Y = BAR_Y + (number - 1) * BAR_SPACING, Width = INNER + 16, BarX = BAR_X, BarWidth = BAR_WIDTH, BarHeight = BAR_HEIGHT,
            Text = T(bar.Name), Value = bar.Value, Tap = bar.Tap, Change = function(value) SetBar(window, number, value) end,
        })
    end
end

local function Toggle(window, key, text, option, column, row)
    Window.Toggle(window, key, {
        X = LEFT + HALF / 2 + (column - 1) * (HALF + 16), Y = ROW_Y + (row - 1) * ROW_SPACING, Width = HALF, Height = 44, Text = text,
        On = Look.Has(option),
        Press = function()
            Look.Set(option, not Look.Has(option))
            PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
            Window.SetToggle(window, key, Look.Has(option))
        end,
    })
end

local function BuildToggles(window)
    Toggle(window, "contorno", T("Mi contorno"), "Outline", 1, 1)
    local one = #people == 1 and Window.Short(people[1].Name, 13)
    Toggle(window, "contornoamigo", one and T("Contorno de %s", one) or T("Contorno de mis amigos"), "FriendOutline", 2, 1)
    Toggle(window, "dash", T("Mi dash de este color"), "Dash", 1, 2)
    Window.Toggle(window, "automatico", {
        X = LEFT + HALF / 2 + HALF + 16, Y = ROW_Y + ROW_SPACING, Width = HALF, Height = 44, Text = T("Color automático"), On = false,
        Press = function()
            PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
            if Look.HasChosen() then
                Look.Choose(nil)
                ReadColor(Look.Mine())
            else
                Look.Choose(Look.Mine())
            end
            ShowColor(window)
        end,
    })
    Toggle(window, "efectos", one and T("Efectos de %s", one) or T("Efectos de mis amigos"), "FriendEffects", 1, 3)
    Toggle(window, "pacto", T("Pacto del anfitrión"), "SyncPact", 2, 3)
end

-- Lo de la conexion cambia con el menu abierto: por ejemplo, al entrar mi amigo.
local function ShowButtons(window)
    local buttons = {}
    for _, button in ipairs(driver.Buttons and driver.Buttons() or {}) do
        table.insert(buttons, button)
    end
    local known = Boons.Known()
    if known[1] then
        local text = known[2] and T("Bendiciones de tus amigos") or T("Bendiciones de %s", Window.Short(known[1].Name, 15))
        table.insert(buttons, { Text = text, Press = function()
            window.Next = function() Boons.Open(known[1], Settings.Open) end
            Window.Close(window)
        end })
    end
    local names = {}
    for _, button in ipairs(buttons) do
        table.insert(names, button.Text)
    end
    local key = table.concat(names, "|")
    if shownButtons == key then
        return
    end
    local wasShown = shownButtons ~= nil
    shownButtons = key
    Window.Clear(window, "accion")
    for number, button in ipairs(buttons) do
        local column, row = (number - 1) % 2, math.floor((number - 1) / 2)
        local isLast = number == #buttons and column == 0
        -- Solo en su renglon, es ancho: asi se llega con el mando desde las dos columnas.
        Window.Row(window, "accion" .. number, {
            X = isLast and X or LEFT + HALF / 2 + column * (HALF + 16), Y = BUTTONS_Y + row * BUTTON_SPACING,
            Width = isLast and 460 or HALF, Height = isLast and 56 or 50,
            Text = button.Text, Size = 19,
            Press = function()
                PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
                button.Press()
            end,
        })
    end
    if wasShown then
        Window.Wake(window)
    end
end

local function Build(window)
    shownButtons = nil
    ReadColor(Look.Mine())
    Window.Frame(window, { Frame = "Half", X = X, Y = Y, Scale = SCALE, Title = T("Menú online"), Dim = 0.25 })
    BuildPalette(window)
    BuildBars(window)
    BuildToggles(window)
    ShowColor(window)
    ShowPeople(window)
    ShowButtons(window)
    window.First = window.Components["paleta3.1"]
end

local function OnFrame(window, now)
    Window.MoveBars(window, now)
    ShowPeople(window)
    ShowButtons(window)
end

------------------------------------------------------------------- Abrir

function Settings.Open()
    if OwnRun.IsFighting() then
        notice, noticeUntil = T("Termina la pelea para abrir el menú online"), HcoTime() + 2
        return
    end
    Window.Open(NAME, Build, { OnFrame = OnFrame, OnClose = Look.Save })
end

local function IsHeld(now)
    if not IsControlDown({ Names = { "AdvancedTooltip" } }) then
        holdSince, holdDone = nil, false
        return false
    end
    holdSince = holdSince or now
    if holdDone or now - holdSince < HOLD then
        return false
    end
    holdDone = true
    return true
end

-- En cada cuadro. newDriver: el modo, con Buttons(). newPeople: { Number, Name, Color } de cada uno de los demas.
function Settings.Frame(now, newDriver, newPeople)
    driver, people = newDriver, newPeople
    local isHeld, pressed = IsHeld(now), HcoKey(KEY_F6)
    if Window.IsOpen(NAME) then
        if pressed or OwnRun.IsFighting() then
            Window.Dismiss()
        end
    elseif not Window.IsOpen() and (isHeld or pressed) then
        Settings.Open()
    end
    Window.Frames(now)
end

function Settings.Notice(now)
    if notice and now >= noticeUntil then
        notice = nil
    end
    return notice
end

return Settings
