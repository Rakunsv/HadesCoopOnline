-- Hades co-op online. Licencia MIT.
-- Los menus del mod. Usan los botones y el sistema de pantallas del propio juego, igual que la tienda o el
-- espejo: con el mouse, el mando o el teclado se elige, se pulsa y se cierra de la misma forma.
--
-- Una ventana es una tabla con Components, como las del juego. Todo lo que se dibuja tiene un nombre: pedirlo
-- otra vez lo actualiza, y al cerrar se borra solo.

local GROUP = "Combat_Menu"
local FLAT_WIDTH, FLAT_HEIGHT = 480, 270 -- medida de "HcoPlano"

-- Los marcos de los menus del juego. Las piezas "Hco..." salen de colores.ps1. Width y Height: el panel, sin la
-- calavera ni los laureles; OffsetX y OffsetY: donde queda su centro respecto del de la imagen.
local FRAMES = {
    Half = { Art = "HcoMarcoMedio", Width = 831, Height = 951, OffsetX = 8, OffsetY = 23 },
    Full = { Art = "HcoMarcoEntero", Width = 1294, Height = 951, OffsetX = 26, OffsetY = 23 },
    Low = { Art = "HcoMarcoBajo", Width = 977, Height = 424, OffsetX = 4, OffsetY = -2 },
}
local LINE_WIDTH, LINE_OFFSET = 996, 47 -- la linea dorada tampoco esta centrada en su imagen
local KEY_LEFT, KEY_RIGHT, KEY_A, KEY_D = 0x25, 0x27, 0x41, 0x44
local REPEAT_DELAY, PER_SECOND = 0.3, 0.45 -- mantener la palanca recorre una barra en unos dos segundos

-- Los tonos de los menus del juego: piedra oscura, letras claras y dorado para lo elegido.
local Window = {
    Colors = {
        Edge = { 150, 118, 62, 255 }, Button = { 28, 26, 27, 255 }, ButtonOn = { 70, 58, 38, 255 }, Line = { 92, 86, 80, 255 },
        Gold = { 255, 206, 110, 255 }, Text = { 240, 232, 214, 255 }, Soft = { 184, 176, 166, 255 }, Off = { 128, 122, 116, 255 },
        Card = { 24, 22, 23, 255 }, Clear = { 255, 206, 110, 4 }, Glow = { 255, 206, 110, 46 }, -- con 0 el motor no deja elegirlo
    },
}
local Colors = Window.Colors

local current
local opening -- desde cuando se esta abriendo una

local function Key(color)
    return table.concat(color, ",")
end

function Window.Current()
    return current
end

function Window.IsOpen(name)
    return current ~= nil and (name == nil or current.Id == name)
end

-- Al cargar un mapa el motor ya borro todo.
function Window.Reset()
    if current then
        current.KeepOpen, current.Closing = false, true
        current = nil
    end
end

------------------------------------------------------------------- Dibujar

local function Add(window, key, args)
    local component = CreateScreenComponent({ Name = args.Name, Group = window.Group or GROUP, X = args.X, Y = args.Y, Scale = args.Scale })
    component.X, component.Y = args.X, args.Y
    window.Components[key] = component
    return component
end

local function Paint(component, color)
    local look = Key(color)
    if component.Look ~= look then
        component.Look = look
        SetColor({ Id = component.Id, Color = color })
    end
end

-- X, Y: el centro
function Window.Rectangle(window, key, x, y, width, height, color)
    local piece = window.Components[key]
    if not piece then
        piece = Add(window, key, { Name = "BlankObstacle", X = x, Y = y })
        SetAnimation({ DestinationId = piece.Id, Name = "HcoPlano" })
        SetScaleX({ Id = piece.Id, Fraction = width / FLAT_WIDTH })
        SetScaleY({ Id = piece.Id, Fraction = height / FLAT_HEIGHT })
    elseif piece.X ~= x or piece.Y ~= y then
        Teleport({ Id = piece.Id, OffsetX = x, OffsetY = y })
        piece.X, piece.Y = x, y
    end
    Paint(piece, color)
    return piece
end

-- args: X, Y, Size, Color, Align ("Left", "Center", "Right"), Font; Data: los numeros de una bendicion
function Window.Text(window, key, text, args)
    local piece = window.Components[key]
    local color = args.Color or Colors.Text
    local font = GetLanguage and GetLanguage({}) == "ko" and "Default" or args.Font or "AlegreyaSansSCBold"
    text = text or " "
    if piece and piece.Font ~= font then
        Destroy({ Id = piece.Id })
        piece = nil
    end
    if not piece then
        piece = Add(window, key, { Name = "BlankObstacle", X = args.X, Y = args.Y })
        CreateTextBox({
            Id = piece.Id, Text = text, FontSize = args.Size or 22, Font = font, Color = color,
            Justification = args.Align or "Left", LuaKey = args.Data and "TooltipData", LuaValue = args.Data, ShadowColor = { 0, 0, 0, 255 }, ShadowOffset = { 0, 2 }, ShadowBlur = 0,
        })
    elseif piece.Text ~= text or piece.Look ~= Key(color) then
        ModifyTextBox({ Id = piece.Id, Text = text, ColorTarget = color, ColorDuration = 0 })
    end
    piece.Text, piece.Look, piece.Font = text, Key(color), font
    return piece
end

-- La explicacion de una bendicion, con los iconos y colores del juego. x, y: la esquina de arriba a la izquierda.
function Window.Description(window, key, text, data, x, y, width)
    local piece = Add(window, key, { Name = "BlankObstacle", X = x, Y = y })
    CreateTextBoxWithFormat({
        Id = piece.Id, Text = text, UseDescription = true, LuaKey = "TooltipData", LuaValue = data, Width = width, Format = "BaseFormat",
        VariableAutoFormat = "BoldFormatGraft", Justification = "Left", VerticalJustification = "Top", LineSpacingBottom = 8, TextSymbolScale = 0.8,
    })
    return piece
end

function Window.Image(window, key, name, x, y, scale)
    local piece = Add(window, key, { Name = "BlankObstacle", X = x, Y = y, Scale = scale })
    SetAnimation({ DestinationId = piece.Id, Name = name })
    return piece
end

-- Quita todo lo que empieza con ese nombre.
function Window.Clear(window, prefix)
    local ids = {}
    for key, piece in pairs(window.Components) do
        if type(key) == "string" and string.sub(key, 1, #prefix) == prefix then
            table.insert(ids, piece.Id)
            window.Components[key] = nil
            if window.Over == piece then
                window.Over = nil
            end
        end
    end
    if #ids > 0 then
        Destroy({ Ids = ids })
    end
end

-- Con el mando, el juego busca el boton siguiente desde el cursor y mide hasta el centro de cada uno: a uno ancho no
-- llegaria, o saltaria de columna. Por eso los anchos se ofrecen a la altura de donde esta el cursor.
local function Align(window, x)
    for _, piece in pairs(window.Components) do
        if piece.Reach then
            local offset = math.max(-piece.Reach, math.min(piece.Reach, x - piece.X))
            if piece.Offset ~= offset then
                piece.Offset = offset
                SetInteractProperty({ DestinationId = piece.Id, Property = "FreeFormSelectOffsetX", Value = offset })
            end
        end
    end
end

-- Una ventana nuestra abierta, o los botones que se agregan a la lista de bendiciones del juego (TrayButtons.lua).
local function IsLive(window)
    local tray = ScreenAnchors.TraitTrayScreen
    return not window.Closing and (window == current or (tray ~= nil and tray.Components == window.Components))
end

-- El juego llama a estas por su nombre.
function HcoButtonPressed(_, button)
    local window = button.Window
    if not IsLive(window) then
        return
    end
    if button.Disabled then
        PlaySound({ Name = "/Leftovers/SFX/OutOfAmmo2" })
        return
    end
    if button.Press then
        button.Press(window, button)
    end
end

function HcoButtonOver(button)
    local window = button.Window
    if not IsLive(window) or not button.Hover then
        return
    end
    if window.Over and window.Over ~= button and window.Over.Leave then
        window.Over.Leave(window.Over)
    end
    window.Over = button
    Align(window, button.X + (button.Offset or 0))
    if not button.Silent then
        PlaySound({ Name = "/SFX/Menu Sounds/MirrorMenuToggle" })
    end
    button.Hover(button)
end

function HcoButtonOff(button)
    local window = button.Window
    if window.Over == button then
        window.Over = nil
        if button.Leave and IsLive(window) then
            button.Leave(button)
        end
    end
end

-- La zona donde se puede pulsar es la medida de la imagen y no cambia al estirarla: cada medida que se use tiene que
-- estar en colores.ps1.
-- args: X, Y, Width, Height, Art (el comienzo del nombre: "HcoPlano" si no se dice), Color, Press(window, button),
-- Hover(button), Leave(button), Hotkey, Disabled, Silent; o Name y Scale para usar un boton del juego
function Window.Button(window, key, args)
    local button = Add(window, key, { Name = args.Name or "BaseInteractableButton", X = args.X, Y = args.Y, Scale = args.Scale })
    if not args.Name then
        button.Size = args.Width .. "x" .. args.Height
        button.Reach = args.Width > 100 and args.Width / 2 - 20 or nil
        SetAnimation({ DestinationId = button.Id, Name = (args.Art or "HcoPlano") .. button.Size })
    end
    if args.Color then
        Paint(button, args.Color)
    end
    button.Window, button.OnPressedFunctionName = window, "HcoButtonPressed"
    button.OnMouseOverFunctionName, button.OnMouseOffFunctionName = "HcoButtonOver", "HcoButtonOff"
    button.Press, button.Hover, button.Leave = args.Press, args.Hover, args.Leave
    button.ControlHotkey, button.Disabled, button.Silent = args.Hotkey, args.Disabled, args.Silent
    AttachLua({ Id = button.Id, Table = button })
    window.First = window.First or not args.Name and button or nil
    return button
end

local function SetTextColor(piece, color)
    if piece.Look ~= Key(color) then
        piece.Look = Key(color)
        ModifyTextBox({ Id = piece.Id, ColorTarget = color, ColorDuration = 0 })
    end
end

-- Un nombre de Steam puede ser muy largo: se corta. Cuenta letras enteras, no bytes: puede tener acentos.
function Window.Short(name, most)
    local letters = {}
    for letter in string.gmatch(name, "[^\128-\191][\128-\191]*") do
        table.insert(letters, letter)
    end
    return #letters <= most and name or table.concat(letters, "", 1, most - 2) .. "..."
end

-- El tamano de letra con que entra en ese ancho: los nombres de Steam pueden ser largos.
local function Fit(text, size, width)
    local _, length = string.gsub(text, "[^\128-\191]", "")
    -- Los caracteres hangul ocupan un em entero, no el ancho medio de una letra latina.
    local _, wide = string.gsub(text, "[\225-\239][\128-\191][\128-\191]", "")
    return math.min(size, width / math.max(1, 0.6 * length + 0.4 * wide))
end

-- Un boton de piedra con su texto: se enciende en dorado al elegirlo.
-- args: X, Y, Width, Height, Text, Size, Press, Disabled, Hotkey
function Window.Row(window, key, args)
    local row, text
    row = Window.Button(window, key, {
        X = args.X, Y = args.Y, Width = args.Width, Height = args.Height, Art = "HcoBoton", Press = args.Press, Disabled = args.Disabled, Hotkey = args.Hotkey,
        Hover = function()
            SetAnimation({ DestinationId = row.Id, Name = "HcoBotonSobre" .. row.Size })
            if not row.Disabled then
                SetTextColor(text, Colors.Gold)
            end
        end,
        Leave = function()
            SetAnimation({ DestinationId = row.Id, Name = "HcoBoton" .. row.Size })
            SetTextColor(text, row.Disabled and Colors.Off or Colors.Text)
        end,
    })
    text = Window.Text(window, key .. "/texto", args.Text, { X = args.X, Y = args.Y, Size = Fit(args.Text, args.Size or 21, args.Width - 24), Align = "Center",
        Color = args.Disabled and Colors.Off or Colors.Text })
    return row
end

-- Una opcion que se prende y se apaga, con la casilla de los menus del juego.
-- args: X, Y, Width, Height, Text, On, Press
function Window.Toggle(window, key, args)
    local toggle, text
    local left = args.X - args.Width / 2 -- la casilla y despues el texto
    toggle = Window.Button(window, key, {
        X = args.X, Y = args.Y, Width = args.Width, Height = args.Height, Color = Colors.Clear, Press = args.Press,
        Hover = function()
            Paint(toggle, Colors.Glow)
            SetTextColor(text, Colors.Gold)
        end,
        Leave = function()
            Paint(toggle, Colors.Clear)
            SetTextColor(text, Colors.Text)
        end,
    })
    text = Window.Text(window, key .. "/texto", args.Text, { X = left + 54, Y = args.Y, Size = Fit(args.Text, 20, args.Width - 56) })
    toggle.Box, toggle.On = Window.Image(window, key .. "/casilla", args.On and "HcoSi" or "HcoNo", left + 26, args.Y, 0.72), args.On
    return toggle
end

function Window.SetToggle(window, key, on)
    local toggle = window.Components[key]
    if toggle.On ~= on then
        toggle.On = on
        SetAnimation({ DestinationId = toggle.Box.Id, Name = on and "HcoSi" or "HcoNo" })
    end
end

------------------------------------------------------------------- Barras

-- Un renglon con una barra que se mueve con el mouse, la palanca o las flechas. Lo que va adentro lo dibuja quien la
-- pide, y tiene que llamar a Window.MoveBars en cada cuadro.
-- args: X, Y, Width (el renglon entero), BarX (donde empieza), BarWidth, BarHeight, Text, Value (de 0 a 1), Tap (lo que mueve
-- un toque), Change(value)
function Window.Bar(window, key, args)
    local bar, frame
    bar = Window.Button(window, key, {
        X = args.X, Y = args.Y, Width = args.Width, Height = 40, Color = Colors.Clear,
        Hover = function()
            window.OverBar, window.PushSince = bar, nil
            Paint(bar, Colors.Glow)
            Paint(frame, Colors.Gold)
        end,
        Leave = function()
            window.OverBar = window.OverBar ~= bar and window.OverBar or nil
            Paint(bar, Colors.Clear)
            Paint(frame, Colors.Line)
        end,
    })
    frame = Window.Rectangle(window, key .. "/marco", args.BarX + args.BarWidth / 2, args.Y, args.BarWidth + 8, args.BarHeight + 8, Colors.Line)
    bar.IsBar, bar.Value, bar.Tap, bar.Args = true, args.Value, args.Tap, args
    SetInteractProperty({ DestinationId = bar.Id, Property = "FreeFormSelectInputMultiplierX", Value = 0 })
    Window.Text(window, key .. "/nombre", args.Text, { X = args.X - args.Width / 2 + 14, Y = args.Y, Size = 21 })
    window.Bars = window.Bars or {}
    table.insert(window.Bars, bar)
    return bar
end

local function MoveBar(bar, value)
    value = math.max(0, math.min(1, value))
    if bar.Value ~= value then
        bar.Value = value
        bar.Args.Change(value)
    end
end

-- Con el mouse: se aprieta sobre la barra y se arrastra, aunque el puntero se salga.
local function Drag(window)
    local x, y, down = HcoMouse()
    if not x then
        window.Dragging = nil
        return
    end
    if down and window.WasDown == false then -- el clic con que se abrio no cuenta
        for _, bar in ipairs(window.Bars) do
            local args = bar.Args
            if x >= args.BarX - 12 and x <= args.BarX + args.BarWidth + 12 and math.abs(y - args.Y) <= args.BarHeight / 2 + 9 then
                window.Dragging = bar
            end
        end
    end
    window.WasDown = down
    if not down then
        window.Dragging = nil
    elseif window.Dragging then
        local args = window.Dragging.Args
        MoveBar(window.Dragging, (x - args.BarX) / args.BarWidth)
    end
end

-- Con el mando o el teclado: un toque mueve un paso y mantenerlo la recorre.
local function Push(window, now, dt)
    local bar = not window.Dragging and window.OverBar or nil
    local push = bar and HcoStick() or 0
    if bar and push == 0 then
        push = ((HcoHeld(KEY_RIGHT) or HcoHeld(KEY_D)) and 1 or 0) - ((HcoHeld(KEY_LEFT) or HcoHeld(KEY_A)) and 1 or 0)
    end
    if push == 0 then
        window.PushSince = nil
    elseif not window.PushSince then
        window.PushSince = now
        MoveBar(bar, bar.Value + (push > 0 and bar.Tap or -bar.Tap))
    elseif now - window.PushSince > REPEAT_DELAY then
        MoveBar(bar, bar.Value + push * PER_SECOND * dt)
    end
end

function Window.MoveBars(window, now)
    local dt = window.LastMove and math.min(0.1, now - window.LastMove) or 0
    window.LastMove = now
    Drag(window)
    Push(window, now, dt)
end

-- El tramo lleno de una barra: desde x, la parte que se pida del ancho.
function Window.Fill(window, key, x, y, width, height, part, color)
    local size = math.max(1, width * part)
    local before = window.Components[key]
    local piece = Window.Rectangle(window, key, x + size / 2, y, size, height, color)
    if before and piece.Filled ~= size then
        SetScaleX({ Id = piece.Id, Fraction = size / FLAT_WIDTH })
    end
    piece.Filled = size
    return piece
end

-- Un punto de luz sobre algo ya dibujado, por ejemplo un color de la paleta.
function Window.Paint(piece, color)
    Paint(piece, color)
end

------------------------------------------------------------------- Abrir y cerrar

local OPTIONS = {
    { "FreeFormSelectWrapY", false, false }, { "FreeFormSelectStepDistance", 12, 16 }, { "FreeFormSelectSuccessDistanceStep", 8, 8 },
    { "FreeFormSelectRepeatDelay", 0.4, 0 }, { "FreeFormSelectRepeatInterval", 0.09, 0 },
}

-- Se puede abrir si no hay otro menu, dialogo ni animacion.
function Window.CanOpen()
    return current == nil and IsEmpty(ActiveScreens) and IsInputAllowed({}) and CurrentRun ~= nil and CurrentRun.Hero ~= nil
        and CurrentRun.Hero.FreezeInputKeys ~= nil
end

-- El marco, el titulo y el boton de cerrar. X, Y: el centro del panel. Dim: cuanto se oscurece el juego detras.
-- args: Frame ("Half", "Full", "Low"), X, Y, Scale, Title, Subtitle, Dim
function Window.Frame(window, args)
    local x, y, scale, frame = args.X, args.Y, args.Scale or 1, FRAMES[args.Frame]
    local top, bottom = y - frame.Height * scale / 2, y + frame.Height * scale / 2
    local dim = Window.Rectangle(window, "fondo/sombra", 960, 540, 2400, 1400, { 0, 0, 0, 255 })
    SetAlpha({ Id = dim.Id, Fraction = 0, Duration = 0 })
    SetAlpha({ Id = dim.Id, Fraction = args.Dim or 0.6, Duration = 0.2 })
    Window.Image(window, "fondo/marco", frame.Art, x - frame.OffsetX * scale, y - frame.OffsetY * scale, scale)
    Window.Text(window, "fondo/titulo", args.Title, { X = x, Y = top + 88, Size = 34, Align = "Center", Font = "SpectralSCLightTitling" })
    if args.Subtitle then
        Window.Text(window, "fondo/subtitulo", args.Subtitle, { X = x, Y = top + 130, Size = 20, Align = "Center", Color = Colors.Soft })
    end
    if args.Frame ~= "Low" then -- ese ya trae la suya
        local size = frame.Width * scale * 0.72 / LINE_WIDTH
        Window.Image(window, "fondo/linea", "HcoLinea", x - LINE_OFFSET * size, top + (args.Subtitle and 156 or 120), size)
    end
    window.CloseButton = Window.Button(window, "cerrar", { Name = "ButtonClose", X = x, Y = bottom - 4, Scale = 0.7, Hotkey = "Cancel",
        Press = function() Window.Close(window) end })
end

-- La lista de bendiciones del juego se abre con el mismo boton que nuestro menu: primero se cierra.
local function CloseTray()
    for _ = 1, 40 do
        local tray = ScreenAnchors.TraitTrayScreen
        if not tray then
            return
        elseif tray.CanClose then
            CloseAdvancedTooltipScreen()
        else
            wait(0.05)
        end
    end
end

-- Cuando el juego no encuentra ninguno en esa direccion, el mas cercano hacia ese lado. dx, dy: -1, 0 o 1.
local function SelectToward(window, dx, dy)
    local from = window.Over
    if not from then
        return Window.Select(window, window.First)
    elseif from.IsBar and dx ~= 0 then
        return
    end
    local fromX, best, bestCost = from.X + (from.Offset or 0), nil, nil
    for _, piece in pairs(window.Components) do
        if piece.Size and piece ~= from then
            local reach = piece.Reach or 0
            local x = math.max(piece.X - reach, math.min(piece.X + reach, fromX)) - fromX
            local y = piece.Y - from.Y
            local ahead, aside = x * dx + y * dy, math.abs(x * dy) + math.abs(y * dx)
            local cost = ahead + 2 * aside
            if ahead > 20 and (dy ~= 0 or ahead > aside) and (not best or cost < bestCost) then
                best, bestCost = piece, cost
            end
        end
    end
    Window.Select(window, best)
end

-- El juego llama a FreeFormSelectFailed. Se cambia al abrir la primera ventana: cuando carga el mod todavia no existe.
local selectFailed
local function CatchSelectFailed()
    if selectFailed then
        return
    end
    selectFailed = FreeFormSelectFailed or function() end
    function FreeFormSelectFailed(dx, dy)
        if current and current.Ready and not current.Closing then
            return SelectToward(current, dx, dy)
        end
        return selectFailed(dx, dy)
    end
end
-- build(window) la dibuja. options: OnFrame(window, now) en cada cuadro; OnClose(window); Next() despues de cerrar.
function Window.Open(name, build, options)
    if current or (opening and HcoTime() - opening < 4) then
        return
    end
    opening = HcoTime()
    thread(function()
        CloseTray()
        opening = nil
        if not Window.CanOpen() then
            return
        end
        local window = { Id = name, Name = "Hco" .. name, Components = {} }
        for key, value in pairs(options or {}) do
            window[key] = value
        end
        current = window
        OnScreenOpened({ Flag = window.Name, PersistCombatUI = true })
        FreezePlayerUnit(window.Name)
        CatchSelectFailed()
        EnableShopGamepadCursor(window.Name)
        SetConfigOption({ Name = "ExclusiveInteractGroup", Value = nil })
        for _, option in ipairs(OPTIONS) do
            SetConfigOption({ Name = option[1], Value = option[2] })
        end
        PlaySound({ Name = "/SFX/Menu Sounds/GeneralWhooshMENULoud" })
        window.KeepOpen = true
        build(window)
        window.Ready = true
        Window.Select(window, window.First)
        thread(HandleWASDInput, window)
        HandleScreenInput(window)
    end)
end

-- Deja elegido ese boton para el mando y el teclado.
function Window.Select(window, button)
    if button and window == current then
        TeleportCursor({ OffsetX = button.X + (button.Offset or 0), OffsetY = button.Y, ForceUseCheck = true })
    end
end

-- Dentro de un boton se cierra en el acto. Desde afuera, con Window.Dismiss.
function Window.Close(window)
    if window ~= current or window.Closing then
        return
    end
    window.Closing, window.Over = true, nil
    if window.OnClose then
        window.OnClose(window)
    end
    DisableShopGamepadCursor(window.Name)
    for _, option in ipairs(OPTIONS) do
        SetConfigOption({ Name = option[1], Value = option[3] })
    end
    PlaySound({ Name = "/SFX/Menu Sounds/GeneralWhooshMENULoudLow" })
    CloseScreen(GetAllIds(window.Components), 0.05)
    UnfreezePlayerUnit(window.Name)
    window.KeepOpen = false
    OnScreenClosed({ Flag = window.Name })
    if current == window then
        current = nil
        if window.Next then
            window.Next()
        end
    end
end

-- El juego espera un boton de los que habia: si cambiaron, tiene que mirar otra vez. No debe encontrar el
-- ultimo que se pulso.
function Window.Wake(window)
    NotifyResultsTable["ScreenInput" .. window.Name] = nil
    notifyExistingWaiters("ScreenInput" .. window.Name)
end

-- Cierra la ventana abierta sin que nadie haya pulsado nada: hay que salir de la sala, empezo una pelea...
function Window.Dismiss()
    local window = current
    if not window or window.Closing or not window.Ready then
        return
    end
    window.Next = nil
    thread(function()
        Window.Close(window)
        Window.Wake(window)
    end)
end

function Window.Frames(now)
    if current and current.Ready and not current.Closing and current.OnFrame then
        current.OnFrame(current, now)
    end
end

return Window
