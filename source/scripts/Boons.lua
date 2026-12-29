-- Hades co-op online. Licencia MIT.
-- Las bendiciones de cada uno: la lista que viaja a tus amigos, y como se dibujan aqui las de ellos.
-- Una bendicion es { Name, Rarity, Level }. Por la red va como numero: solo se aceptan las que existen en este juego.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"
local Friends = ModRequire "Friends.lua"
local T = ModRequire "Texts.lua"
local Window = ModRequire "Window.lua"

-- La posicion es lo que viaja. Cambiarla obliga a subir kLobbyVersion en steam_net.h.
local RARITIES = { "Common", "Rare", "Epic", "Heroic", "Legendary" }
local NO_RARITY = 6
local MAX_BOONS, MAX_LEVEL = 60, 99
local CHECK_EVERY, REPEAT_EVERY = 0.5, 2
local FRESH = 2 -- recien cambiada, se repite en cada revision: si se pierde un mensaje, igual llega enseguida

local SLOTS = { Melee = 1, Secondary = 2, Ranged = 3, Rush = 4, Shout = 5, Keepsake = 90, Assist = 91 }
local LAST = 50 -- las que no ocupan un lugar fijo

local NAME = "BoonList"
local CELL, SPACING, COLUMNS, ROWS = 84, 94, 6, 6
local PICTURE = 68 -- el dibujo de la ficha

local Boons = {}

local rarityNumber = {}
for number, rarity in ipairs(RARITIES) do
    rarityNumber[rarity] = number
end
local byHash
local lastSignature, nextCheck, nextRepeat, freshUntil
local NONE = {}
local lists = {} -- por numero de jugador: { Seq, List }
local described = {}

------------------------------------------------------------------- Las mias

local function Order(a, b)
    local first, second = SLOTS[TraitData[a.Name].Slot] or LAST, SLOTS[TraitData[b.Name].Slot] or LAST
    if first ~= second then
        return first < second
    end
    return a.Name < b.Name
end

-- Cada nivel es una copia mas de la misma bendicion en la lista del juego.
function Boons.Mine()
    local hero = CoopPlayers.GetHero(1)
    local list, found = {}, {}
    for _, trait in pairs(hero and hero.Traits or {}) do
        if trait.Name and TraitData[trait.Name] and not trait.Hidden and trait.Icon then
            local boon = found[trait.Name]
            if not boon then
                boon = { Name = trait.Name, Level = 0 }
                found[trait.Name] = boon
                table.insert(list, boon)
            end
            boon.Level = math.min(MAX_LEVEL, boon.Level + 1)
            if (rarityNumber[trait.Rarity] or 0) > (rarityNumber[boon.Rarity] or 0) then
                boon.Rarity = trait.Rarity
            end
        end
    end
    table.sort(list, Order)
    return list
end

function Boons.RarityNumber(boon)
    return rarityNumber[boon.Rarity] or NO_RARITY
end

-- En cada cuadro: se manda si cambio y, por si se perdio el mensaje, cada tanto.
function Boons.Frame(now)
    if nextCheck and now < nextCheck then
        return
    end
    nextCheck = now + CHECK_EVERY
    local list, parts = Boons.Mine(), {}
    for _, boon in ipairs(list) do
        table.insert(parts, boon.Name .. Boons.RarityNumber(boon) .. "x" .. boon.Level)
    end
    local signature = table.concat(parts, ",")
    if signature == lastSignature and nextRepeat and now < nextRepeat then
        return
    end
    if signature ~= lastSignature then
        freshUntil = now + FRESH
    end
    lastSignature, nextRepeat = signature, now + (freshUntil and now < freshUntil and 0 or REPEAT_EVERY)
    HcoBoonsBegin()
    for number, boon in ipairs(list) do
        if number <= MAX_BOONS then
            HcoBoon(boon.Name, Boons.RarityNumber(boon), boon.Level)
        end
    end
    HcoBoonsSend()
end

------------------------------------------------------------------- Las de cada amigo

-- Una que llego por la red, o nil si este juego no la conoce.
function Boons.Read(hash, rarity, level)
    if not byHash then
        byHash = {}
        for name, data in pairs(TraitData) do
            if type(name) == "string" and type(data) == "table" and data.Icon then
                byHash[HcoHash(name)] = name
            end
        end
    end
    local name = byHash[hash]
    return name and { Name = name, Rarity = RARITIES[rarity], Level = level } or nil
end

-- Los amigos de los que ya se conoce la lista.
function Boons.Known()
    local known = {}
    for _, friend in ipairs(Friends.All()) do
        if HcoPeerBoons(friend.Number) then
            table.insert(known, friend)
        end
    end
    return known
end

-- La lista de ese jugador, y un numero que cambia cada vez que llega otra.
function Boons.Of(number)
    local count, seq = HcoPeerBoons(number)
    if not count then
        lists[number] = nil
        return NONE, nil
    end
    if not lists[number] or lists[number].Seq ~= seq then
        local list = {}
        for i = 1, count do
            local boon = Boons.Read(HcoPeerBoon(number, i))
            if boon then
                table.insert(list, boon)
            end
        end
        table.sort(list, Order)
        lists[number] = { Seq = seq, List = list }
    end
    return lists[number].List, seq
end

function Boons.Same(a, b)
    return a ~= nil and b ~= nil and a.Name == b.Name and a.Rarity == b.Rarity and a.Level == b.Level
end

function Boons.SameLists(a, b)
    if #a ~= #b then
        return false
    end
    for number, boon in ipairs(a) do
        if not Boons.Same(boon, b[number]) then
            return false
        end
    end
    return true
end

function Boons.Find(list, name)
    for _, boon in ipairs(list) do
        if boon.Name == name then
            return boon
        end
    end
    return nil
end

------------------------------------------------------------------- Como se ven

-- Los valores que el juego sortea dentro de un rango se muestran por el medio, sin gastar su azar.
local MIDDLE = {
    Random = function(_, low, high)
        if not low then
            return 0.5
        elseif not high then
            low, high = 1, low
        end
        return math.floor((low + high) / 2)
    end,
    RandomGaussian = function() return 0 end,
}

-- El texto y los numeros salen de las mismas funciones que usa el juego, con un personaje que solo tiene esa
-- bendicion en ese nivel.
local function Process(boon, holder)
    local hero = setmetatable({ Traits = {}, TraitDictionary = {}, HeroTraitValuesCache = {}, RecentTraits = {} }, { __index = holder })
    local getRng = GetGlobalRng
    GetGlobalRng = function() return MIDDLE end
    local info
    local ok, message = pcall(HeroContext.RunWithHeroContext, hero, function()
        local done, problem = pcall(function()
            local copies = {}
            hero.TraitDictionary[boon.Name] = nil
            for level = 1, boon.Level do
                local data = GetProcessedTraitData({ Unit = hero, TraitName = boon.Name, Rarity = level == 1 and boon.Rarity or nil })
                ExtractValues(hero, data, data)
                table.insert(hero.Traits, data)
                table.insert(copies, data)
                hero.TraitDictionary[boon.Name] = copies
            end
            local data = copies[1]
            SetTraitTextData(data, { OldOnly = true })
            info = { Data = data, Title = GetTraitTooltipTitle(data), Text = GetTraitTooltip(data, { ForTraitTray = true }) }
        end)
        if not done then
            HcoLog("AVISO: no se pudo describir " .. boon.Name .. ": " .. tostring(problem))
        end
    end)
    GetGlobalRng = getRng
    if not ok then
        HcoLog("AVISO: no se pudo describir " .. boon.Name .. ": " .. tostring(message))
    end
    return info or { Data = TraitData[boon.Name], Title = boon.Name }
end

local function Describe(boon, number)
    local key = table.concat({ number, boon.Name, tostring(boon.Rarity), boon.Level }, "/")
    if not described[key] then
        described[key] = Process(boon, CoopPlayers.GetHero(number) or CoopPlayers.GetHero(1))
    end
    return described[key]
end

local function RarityColor(boon)
    local data = TraitData[boon.Name]
    return data.CustomRarityColor or (boon.Rarity and Color["BoonPatch" .. boon.Rarity]) or Window.Colors.Text
end

-- El dibujo de la bendicion con el marco de su rareza, como en la lista del juego.
function Boons.Picture(window, key, boon, x, y, size)
    local data = TraitData[boon.Name]
    local look = { Icon = data.Icon, Slot = data.Slot, Frame = data.Frame, Rarity = boon.Rarity }
    return {
        Window.Image(window, key .. "/imagen", GetTraitIcon(look), x, y, size / CELL),
        Window.Image(window, key .. "/marco", GetTraitFrame(look), x, y, size / CELL),
    }
end

-- Lo mismo sobre un cuadro que se puede elegir.
-- args: Press, Hover, Leave, Chosen; Size: el lado del cuadro
function Boons.Icon(window, key, boon, x, y, args)
    local Colors, size = Window.Colors, args.Size or CELL
    local edge = Window.Rectangle(window, key .. "/borde", x, y, size + 6, size + 6, args.Chosen and Colors.Gold or Colors.Line)
    local cell
    cell = Window.Button(window, key, {
        X = x, Y = y, Width = size, Height = size, Color = Colors.Button, Press = args.Press,
        Hover = function()
            Window.Paint(cell, Colors.ButtonOn)
            Window.Paint(edge, Colors.Text)
            args.Hover()
        end,
        Leave = function()
            Window.Paint(cell, Colors.Button)
            Window.Paint(edge, cell.Chosen and Colors.Gold or Colors.Line)
            if args.Leave then
                args.Leave()
            end
        end,
    })
    cell.Edge, cell.Chosen = edge, args.Chosen
    cell.Pieces = Boons.Picture(window, key, boon, x, y, size)
    if boon.Level > 1 then
        Window.Text(window, key .. "/nivel", T("nv. %d", boon.Level), { X = x + size / 2 - 4, Y = y + size / 2 - 10, Size = 17, Align = "Right" })
    end
    return cell
end

function Boons.Mark(cell, chosen, dim)
    cell.Chosen = chosen
    Window.Paint(cell.Edge, chosen and Window.Colors.Gold or Window.Colors.Line)
    for _, piece in ipairs(cell.Pieces) do
        SetAlpha({ Id = piece.Id, Fraction = dim and 0.35 or 1, Duration = 0.1 })
    end
end

-- La ficha con el dibujo, el nombre, la rareza y lo que hace. number: el jugador que la tiene, 1 yo.
-- args: X, Y (la esquina de arriba a la izquierda), Width, Height, Heading (un renglon arriba), Hint y HintColor (sin bendicion),
-- Note (en lugar del nivel)
function Boons.Card(window, key, boon, number, args)
    Window.Clear(window, key)
    local Colors = Window.Colors
    local x, y, width, height = args.X, args.Y, args.Width, args.Height
    Window.Rectangle(window, key .. "/borde", x + width / 2, y + height / 2, width + 4, height + 4, boon and Colors.Edge or Colors.Line)
    Window.Rectangle(window, key .. "/panel", x + width / 2, y + height / 2, width, height, Colors.Card)
    local top = y + 30
    if args.Heading then
        Window.Text(window, key .. "/titulo", args.Heading, { X = x + 22, Y = top, Size = 20, Color = Colors.Soft })
        top = top + 34
    end
    if not boon then
        Window.Text(window, key .. "/pista", args.Hint, { X = x + 22, Y = top, Size = 20, Color = args.HintColor or Colors.Off })
        return
    end
    local info, color = Describe(boon, number), RarityColor(boon)
    Boons.Picture(window, key, boon, x + 22 + PICTURE / 2, top + 15, PICTURE)
    local left = x + 22 + PICTURE + 14
    Window.Text(window, key .. "/nombre", info.Title, { X = left, Y = top, Size = 25, Color = color, Data = info.Data })
    local rarity = info.Data.CustomRarityName or boon.Rarity and "Boon_" .. boon.Rarity
    if rarity then
        Window.Text(window, key .. "/rareza", rarity, { X = left, Y = top + 30, Size = 19, Color = color })
    end
    if args.Note or boon.Level > 1 then
        Window.Text(window, key .. "/nivel", args.Note or T("Nivel %d", boon.Level), { X = x + width - 22, Y = top + 30, Size = 19, Align = "Right", Color = Colors.Gold })
    end
    if info.Text then
        Window.Description(window, key .. "/texto", info.Text, info.Data, x + 22, top + 58, width - 44)
    end
end

------------------------------------------------------------------- La ventana con las de mis amigos

local GRID_X, GRID_Y = 420, 308 -- centro del primer cuadro
local CARD = { X = 980, Y = 266, Width = 562, Height = 420 }
local OTHERS_Y, OTHERS_SPACING = 744, 58 -- los botones para pasar a otro amigo

local function ShowCard(window, boon)
    window.Shown = boon
    Boons.Card(window, "ficha", boon, window.Friend.Number, CARD)
end

local function BuildList(window)
    local list, seq = Boons.Of(window.Friend.Number)
    window.List, window.Seq, window.First = list, seq, nil
    Window.Clear(window, "bendicion")
    Window.Clear(window, "vacio")
    for number, boon in ipairs(list) do
        if number <= COLUMNS * ROWS then
            local column, row = (number - 1) % COLUMNS, math.floor((number - 1) / COLUMNS)
            Boons.Icon(window, "bendicion" .. number, boon, GRID_X + column * SPACING, GRID_Y + row * SPACING, {
                Hover = function() ShowCard(window, boon) end,
            })
        end
    end
    window.First = window.Components["bendicion1"]
    if not window.First then
        window.Shown = nil
        Window.Clear(window, "ficha")
        Window.Text(window, "vacio", T("%s todavía no tiene bendiciones.", window.Friend.Name),
            { X = 960, Y = 520, Size = 26, Align = "Center", Color = Window.Colors.Soft })
    elseif not (window.Shown and Boons.Find(list, window.Shown.Name)) then
        ShowCard(window, list[1])
    end
end

-- Un boton por cada uno de los demas amigos.
local function BuildOthers(window)
    Window.Clear(window, "otro")
    local row = 0
    for _, friend in ipairs(Boons.Known()) do
        if friend ~= window.Friend then
            Window.Row(window, "otro" .. friend.Number, { X = CARD.X + CARD.Width / 2, Y = OTHERS_Y + row * OTHERS_SPACING, Width = 460, Height = 50, Size = 21,
                Text = T("Bendiciones de %s", Window.Short(friend.Name, 15)), Press = function()
                    PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
                    window.Friend, window.Shown = friend, nil
                    Window.Text(window, "fondo/subtitulo", T("de %s", friend.Name), { Color = Window.Colors.Soft })
                    BuildList(window)
                    BuildOthers(window)
                    Window.Wake(window)
                    Window.Select(window, window.First or window.CloseButton)
                end })
            row = row + 1
        end
    end
end

-- friend: de quien, uno de Boons.Known(). back(): que abrir al cerrarla, o nil.
function Boons.Open(friend, back)
    Window.Open(NAME, function(window)
        window.Friend = friend
        Window.Frame(window, { Frame = "Full", X = 960, Y = 540, Title = T("Bendiciones"), Subtitle = T("de %s", friend.Name) })
        BuildOthers(window)
        BuildList(window)
    end, {
        Next = back,
        OnFrame = function(window)
            local list, seq = Boons.Of(window.Friend.Number)
            if window.Seq ~= seq then
                window.Seq = seq
                if not Boons.SameLists(list, window.List) then
                    BuildList(window)
                    Window.Wake(window)
                    Window.Select(window, window.First)
                end
            end
        end,
    })
end

-- Mapa nuevo: el arma y las mejoras pueden haber cambiado.
function Boons.Reset()
    described, nextCheck = {}, nil
end

return Boons
