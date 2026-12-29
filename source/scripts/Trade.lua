-- Hades co-op online. Licencia MIT.
-- El trueque: en la tienda, hablar con Caronte permite darle algo a un amigo, pedirle algo, o las dos cosas:
-- una bendicion, plata o vida. No hace falta que el otro este en la tienda.
--
-- La regla: cada persona hace un solo trueque por tienda, proponga o acepte. Entre tres, uno se queda sin; entre
-- cuatro pueden hacerse dos.
--
-- Uno arma la oferta. Al otro le sale un aviso; si quiere verla, se abre la oferta y ahi acepta o no. Con la
-- respuesta, primero cumple quien propuso y despues el otro, cuando ve que el primero ya cumplio: si algo se corta en
-- el medio, nadie pierde nada. Todo se repite hasta que llega, y cada PC revisa por su cuenta que se pueda.
--
-- Si dos se proponen a la vez, o me proponen mientras espero una respuesta, vale primero lo del que esta antes en la
-- lista comun (Friends.lua). Lo demas espera su turno.

local Boons = ModRequire "Boons.lua"
local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local Friends = ModRequire "Friends.lua"
local OwnRun = ModRequire "OwnRun.lua"
local SameRoom = ModRequire "SameRoom.lua"
local T = ModRequire "Texts.lua"
local Window = ModRequire "Window.lua"

local CHARON = "NPC_Charon_01"
local ACCEPTED, REJECTED, IMPOSSIBLE, BUSY = 1, 2, 3, 4 -- como Trade en boons.h
local MAX_GOLD = 60000 -- igual que kMaxGold
local SOURCE = "HcoTrade" -- con que nombre anota el juego la plata y la vida
local SEND_EVERY = 0.2
local MESSAGE_TIME = 4
local GRACE = 0.7 -- las ventanas aparecen de golpe: lo que se pulse enseguida no cuenta

local MENU, WHO, QUESTION, OFFER = "Trade", "TradeWho", "TradeQuestion", "TradeOffer"
local GOLD_ICON, LIFE_ICON = "{!Icons.Currency_Small} ", "{!Icons.Health_Small} "

local Trade = {}

-- Un lado de la oferta es { Boon, Gold, Health }: lo que entrega esa persona. Boon puede faltar.
-- Nada de esto cambia al pasar de sala: lo que falta cumplir no se pierde.
local offer -- la que hice y espera respuesta: { Id, To (el amigo), Shop, Give, Want }
local lastOffer
local question -- la que me toca contestar: { Id, From (el amigo), Shop, Get, Lose, Seen }
-- Por amigo: Peer es lo que llega de el; Answer, AnswerTo y Done, lo que le mando; Agreed, la oferta suya que acepte y
-- todavia no se cumplio; Busy, la tienda en la que dijo que ya habia hecho su trueque.
local channels = setmetatable({}, { __mode = "k" })
local lastSend
local message, messageUntil
local nearId -- a quien puedo hablarle ahora
local function Channel(friend)
    channels[friend] = channels[friend] or { Answer = 0, AnswerTo = 0, Done = 0 }
    return channels[friend]
end

local function Say(text)
    message, messageUntil = text, HcoTime() + MESSAGE_TIME
end

------------------------------------------------------------------- Que se puede cambiar

-- Las de los dioses, como en el pozo que las compra. Ni el martillo, ni Caos, ni los recuerdos.
local function IsTradeable(boon)
    local levels = TraitData[boon.Name].RarityLevels
    return boon.Rarity ~= nil and levels ~= nil and levels[boon.Rarity] ~= nil and IsGodTrait(boon.Name, { ForShop = true }) == true
end

local function Tradeable(list)
    local out = {}
    for _, boon in ipairs(list) do
        if IsTradeable(boon) then
            table.insert(out, boon)
        end
    end
    return out
end

-- Como con la granada: hay mejoras que solo se pueden tener una vez, sin niveles.
local function HasLevels(name)
    local data = TraitData[name]
    return data.RemainingUses == nil and data.RequiredFalseTrait ~= name and not Contains(data.RequiredFalseTraits or {}, name)
end

local function Me()
    return { List = Boons.Mine(), Weapons = CoopPlayers.GetHero(1).Weapons or {} }
end

-- Su arma solo se conoce si esta en mi sala. Si no puede quedarse con algo, lo dice su PC.
local function Partner(friend)
    local hero = friend.Here and CoopPlayers.GetHero(friend.Number)
    return { List = Boons.Of(friend.Number), Weapons = hero and hero.Weapons or nil, Name = friend.Name }
end

local function AnyOf(names, has)
    for _, name in pairs(names) do
        if has[name] then
            return true
        end
    end
    return false
end

-- Por que esa persona no puede quedarse con "get", o nil si puede. lose es la que entrega, o nil.
-- final: la oferta ya esta armada. Si no, falta elegir lose, que puede dejar el lugar libre.
local function Problem(who, lose, get, final)
    if not get then
        return nil
    end
    local data, has, slots = TraitData[get.Name], {}, {}
    for _, boon in ipairs(who.List) do
        if not lose or boon.Name ~= lose.Name then
            has[boon.Name] = true
            local other = TraitData[boon.Name]
            slots[other.Slot or ""], slots[other.AltSlot or ""] = true, true
        end
    end
    local weapons = data.RequiredWeapons or (data.RequiredWeapon and { data.RequiredWeapon })
    if has[get.Name] then
        if HasLevels(get.Name) then
            return nil -- la que tiene sube un nivel
        end
        return who.Name and T("%s ya la tiene, y esa no sube de nivel", who.Name) or T("Ya la tienes, y esa no sube de nivel")
    elseif weapons and who.Weapons and not AnyOf(weapons, who.Weapons) then
        return who.Name and T("No sirve con el arma de %s", who.Name) or T("No sirve con tu arma")
    elseif (lose or final) and data.Slot and slots[data.Slot] then
        return who.Name and T("%s ya tiene otra en ese lugar", who.Name) or T("Ya tienes otra en ese lugar")
    elseif (lose or final) and (has[data.RequiredFalseTrait or ""] or AnyOf(data.RequiredFalseTraits or {}, has)) then
        return who.Name and T("No se puede tener junto con otra de %s", who.Name) or T("No se puede tener junto con otra tuya")
    elseif (data.RequiredTrait and not has[data.RequiredTrait]) or (data.RequiredOneOfTraits and not AnyOf(data.RequiredOneOfTraits, has))
        or (data.RequiredSlottedTrait and not slots[data.RequiredSlottedTrait]) then
        return who.Name and T("Necesita otra mejora que %s no tiene", who.Name) or T("Necesita otra mejora que no tienes")
    end
    return nil
end

local function IsNothing(side)
    return not side.Boon and side.Gold == 0 and side.Health == 0
end

local function Gold()
    return math.max(0, math.min(MAX_GOLD, math.floor(CurrentRun.Money or 0)))
end

-- Lo que doy existe de verdad, y puedo quedarme con lo que me dan.
local function CanDo(lose, get)
    if not lose or not get or (IsNothing(lose) and IsNothing(get)) then
        return false
    end
    local me = Me()
    if lose.Boon and not (Boons.Same(Boons.Find(me.List, lose.Boon.Name), lose.Boon) and IsTradeable(lose.Boon)) then
        return false
    end
    return (not get.Boon or IsTradeable(get.Boon)) and lose.Gold <= Gold() and (lose.Health == 0 or lose.Health < CoopPlayers.GetHero(1).Health)
        and Problem(me, lose.Boon, get.Boon, true) == nil
end

-- "150 de oro y 20 de vida", o nil
local function Extras(side)
    local gold, health = side.Gold > 0 and T("%d de oro", side.Gold), side.Health > 0 and T("%d de vida", side.Health)
    return gold and health and T("%s y %s", gold, health) or gold or health or nil
end

-- Lo mismo, con los dibujos del juego.
local function ExtrasWithIcons(side)
    local parts = {}
    if side.Gold > 0 then
        table.insert(parts, GOLD_ICON .. T("%d de oro", side.Gold))
    end
    if side.Health > 0 then
        table.insert(parts, LIFE_ICON .. T("%d de vida", side.Health))
    end
    return parts[1] and table.concat(parts, "     ") or nil
end

local function Describe(side)
    return (side.Boon and side.Boon.Name .. " nv." .. side.Boon.Level or "sin bendicion") .. (Extras(side) and " + " .. Extras(side) or "")
end

local function Apply(lose, get)
    HcoLog("Trueque: doy " .. Describe(lose) .. ", recibo " .. Describe(get))
    thread(function()
        local me = CoopPlayers.GetHero(1)
        if lose.Boon and HeroHasTrait(lose.Boon.Name) then
            RemoveWeaponTrait(lose.Boon.Name)
        end
        SpendMoney(math.min(lose.Gold, Gold()), SOURCE)
        if lose.Health > 0 then
            me.Health = math.max(1, me.Health - lose.Health)
            CreateAnimation({ Name = "SacrificeHealthFx", DestinationId = me.ObjectId })
            thread(UpdateHealthUI, {})
        end
        if get.Boon and HeroHasTrait(get.Boon.Name) then
            AddTraitToHero({ TraitName = get.Boon.Name }) -- cada nivel es una copia mas
        elseif get.Boon then
            AddTraitToHero({ TraitName = get.Boon.Name, Rarity = get.Boon.Rarity })
            for _ = 2, get.Boon.Level do
                AddTraitToHero({ TraitName = get.Boon.Name })
            end
        end
        AddMoney(get.Gold, SOURCE)
        if get.Health > 0 then
            Heal(me, { HealAmount = get.Health, SourceName = SOURCE })
        end
        PlaySound({ Name = "/SFX/Menu Sounds/SellTraitShopConfirm" })
        CreateAnimation({ Name = "BoonGet", DestinationId = me.ObjectId, Scale = 1.0 })
        thread(InCombatText, me.ObjectId, T("¡Trueque hecho!"), 2.0, { PreDelay = 0.2, ShadowScaleX = 1.4 })
    end)
end

------------------------------------------------------------------- La tienda

-- Caronte, si esa sala es una tienda.
local function Shopkeeper(room)
    if room and room.ChosenRewardType == "Shop" then
        for _, enemy in pairs(ActiveEnemies or {}) do
            if enemy.Name == CHARON and enemy.ObjectId and not enemy.IsDead then
                return enemy
            end
        end
    end
    return nil
end

-- Una tienda es la misma para todos los que estan en ella. Lo anotado va con la fuga, por si se cierra el juego.
local function ShopKey(name, depth)
    return tostring(name) .. "/" .. depth
end

local function MyShop(room)
    return Shopkeeper(room) and ShopKey(room.Name, SameRoom.Depth(room)) or nil
end

local function Used(shop)
    return CurrentRun.HcoTrades ~= nil and CurrentRun.HcoTrades[shop] == true
end

local function Use(shop, isUsed)
    CurrentRun.HcoTrades = CurrentRun.HcoTrades or {}
    CurrentRun.HcoTrades[shop] = isUsed or nil
end

local function CanTradeWith(friend)
    local peer = Friends.Get(friend.Number) == friend and friend.Connected and friend.Peer
    return peer and peer.InRun and not peer.Dead and not peer.Leaving or false
end

-- Con quienes puedo hacer el trueque de esa tienda.
local function Candidates(shop)
    local out = {}
    for _, friend in ipairs(Friends.All()) do
        if shop and not Used(shop) and CanTradeWith(friend) and Channel(friend).Busy ~= shop then
            table.insert(out, friend)
        end
    end
    return out
end

local function CanGift(charon)
    local name = GetGenusName(charon)
    return charon.CanReceiveGift and HasResource(GetNextGiftResource(name), GetNextGiftResourceQuantity(name)) and CanReceiveGift(charon)
end

-- El cartel de Caronte. text nil: el suyo de siempre. Si tiene algo para decir, primero se habla con el.
-- Con una ventana abierta no se toca: el juego borraria el cartel sin volver a dibujarlo, y quedaba invisible.
local function Prompt(charon, text)
    if not IsEmpty(ActiveScreens) then
        return
    end
    if text and charon.NextInteractLines then
        text = nil
    end
    if text and CanGift(charon) then
        text = text .. "\n" .. T("{G} Dar un regalo")
    end
    if charon.HcoPrompt == text then
        -- El juego lo dibuja al acercarse. Si algo lo borro mientras sigo al lado, se dibuja otra vez.
        if text and nearId == charon.ObjectId and not (ScreenAnchors.UsePrompts or {})[nearId] and IsInputAllowed({}) then
            ShowUseButton(nearId, charon)
        end
        return
    end
    charon.HcoPrompt = text
    charon.AlwaysShowDefaultUseText = text and true or nil
    charon.InteractText = text
    charon.OnUsedFunctionName = text and "HcoTalkToCharon" or nil
    SetAvailableUseText(charon)
end

------------------------------------------------------------------- Armar la oferta

local GRID_Y, SPACING, CELL, COLUMNS, ROWS = 297, 78, 70, 7, 4
local WIDTH = 554
local BARS_Y, BARS_SPACING, BAR_LEFT, BAR_WIDTH = 603, 42, 122, 264
local CARD_Y, CARD_HEIGHT = 668, 206
local SIDES = {
    Give = { Key = "doy", Left = 378, Hint = "Elige una bendición tuya, o ninguna" },
    Want = { Key = "quiero", Left = 988, Hint = "Elige una suya, o ninguna" },
}
local AMOUNTS = {
    { Kind = "Gold", Key = "oro", Name = "Oro", Icon = GOLD_ICON, Unit = 5, Color = { 226, 178, 62, 255 } },
    { Kind = "Health", Key = "vida", Name = "Vida", Icon = LIFE_ICON, Unit = 1, Color = { 196, 52, 48, 255 } },
}

-- Cuanto puede entregar ese lado. La vida tiene que entrarle al otro, y nadie puede quedarse sin nada.
local function Most(window, name, kind)
    if kind == "Gold" then
        local peer = Channel(window.Friend).Peer
        return name == "Give" and Gold() or peer and peer.Gold or 0
    end
    local me, peer = CoopPlayers.GetHero(1), window.Friend.Peer or {}
    local mine, most = math.floor(me.Health or 0), math.floor(me.MaxHealth or 0)
    local his, hisMost = peer.Health or 0, peer.MaxHealth or 0
    if name == "Give" then
        return math.max(0, math.min(mine - 1, hisMost - his))
    end
    return math.max(0, math.min(his - 1, most - mine))
end

local function Side(window, name)
    local amounts = window.Amounts[name]
    return { Boon = window[name], Gold = amounts.Gold, Health = amounts.Health }
end

-- Si quien la recibe ya la tiene, que se sepa que pasa. lose: la que entrega a cambio.
local function LevelNote(boon, list, isMine, lose)
    local has = boon and not (lose and lose.Name == boon.Name) and Boons.Find(list, boon.Name)
    return has and HasLevels(boon.Name) and T(isMine and "Tu nivel sube a %d" or "Su nivel sube a %d", has.Level + 1) or nil
end

local function ShowCard(window, name, boon)
    local side = SIDES[name]
    Boons.Card(window, side.Key .. "ficha", boon, name == "Give" and 1 or window.Friend.Number, { X = side.Left, Y = CARD_Y, Width = WIDTH, Height = CARD_HEIGHT, Hint = T(side.Hint),
        Note = LevelNote(boon, name == "Give" and window.FriendList or window.MyList, name == "Want", window[name == "Give" and "Want" or "Give"]) })
end

-- Se marca lo elegido, se apaga lo que no combina y el boton dice que falta.
local function ShowChoice(window)
    local me, friend, give, want = Me(), Partner(window.Friend), window.Give, window.Want
    for _, cell in ipairs(window.Cells) do
        local lose, get = cell.Side == SIDES.Give and cell.Boon or give, cell.Side == SIDES.Want and cell.Boon or want
        cell.Problem = Problem(friend, get, lose) or Problem(me, lose, get)
        Boons.Mark(cell, cell.Boon == give or cell.Boon == want, cell.Problem ~= nil)
    end
    local isGift, problem = IsNothing(Side(window, "Want")), nil
    if isGift and IsNothing(Side(window, "Give")) then
        problem = T("Elige qué das o qué recibes")
    else
        problem = Problem(friend, want, give, true) or Problem(me, give, want, true)
    end
    local button = window.Components["proponer"]
    button.Disabled = problem ~= nil
    Window.Text(window, "proponer/texto", problem or T(isGift and "Regalar a %s" or "Proponer a %s", Window.Short(window.Friend.Name, 20)),
        { Color = problem and Window.Colors.Off or Window.Colors.Gold })
end

local function ShowAmount(window, name, amount)
    local side, value, most = SIDES[name], window.Amounts[name][amount.Kind], Most(window, name, amount.Kind)
    local key, y = amount.Key .. "/" .. side.Key, BARS_Y + (amount.Kind == "Gold" and 0 or BARS_SPACING)
    local x, part = side.Left + BAR_LEFT, most > 0 and value / most or 0
    Window.Rectangle(window, key .. "/fondo", x + BAR_WIDTH / 2, y, BAR_WIDTH, 18, Window.Colors.Card)
    Window.Fill(window, key .. "/lleno", x, y, BAR_WIDTH, 18, part, amount.Color)
    Window.Rectangle(window, key .. "/marcaborde", x + part * BAR_WIDTH, y, 14, 32, { 10, 8, 18, 255 })
    Window.Rectangle(window, key .. "/marca", x + part * BAR_WIDTH, y, 8, 26, { 255, 255, 255, 255 })
    local text = T("%d de %d", value, most)
    if most == 0 and amount.Kind == "Health" then
        local receiver = name == "Give" and window.Friend.Peer or CoopPlayers.GetHero(1)
        text = receiver and receiver.Health and receiver.Health >= (receiver.MaxHealth or 0) and T(name == "Give" and "la tiene llena" or "la tienes llena") or T("no alcanza")
    end
    Window.Text(window, key .. "/cuanto", text, { X = side.Left + WIDTH - 6, Y = y, Size = 19, Align = "Right",
        Color = value > 0 and Window.Colors.Gold or most > 0 and Window.Colors.Text or Window.Colors.Off })
end

local function SetAmount(window, name, amount, part)
    local most = Most(window, name, amount.Kind)
    local value = part >= 1 and most or math.min(most, math.floor(part * most / amount.Unit + 0.5) * amount.Unit)
    if window.Amounts[name][amount.Kind] ~= value then
        window.Amounts[name][amount.Kind] = value
        ShowAmount(window, name, amount)
        ShowChoice(window)
    end
end

local function BuildAmounts(window, name)
    local side = SIDES[name]
    for number, amount in ipairs(AMOUNTS) do
        local bar = Window.Bar(window, amount.Key .. "/" .. side.Key, {
            X = side.Left + WIDTH / 2, Y = BARS_Y + (number - 1) * BARS_SPACING, Width = WIDTH, BarX = side.Left + BAR_LEFT, BarWidth = BAR_WIDTH, BarHeight = 18,
            Text = amount.Icon .. T(amount.Name), Value = 0, Tap = 0, Change = function(part) SetAmount(window, name, amount, part) end,
        })
        bar.Amount, bar.SideName = amount, name
        ShowAmount(window, name, amount)
    end
end

-- La plata y la vida de los dos cambian con la ventana abierta.
local function CheckAmounts(window)
    for _, bar in ipairs(window.Bars) do
        local most, amounts = Most(window, bar.SideName, bar.Amount.Kind), window.Amounts[bar.SideName]
        if bar.Most ~= most then
            bar.Most = most
            bar.Tap = most > 0 and bar.Amount.Unit / most or 0
            local value = math.min(amounts[bar.Amount.Kind], most)
            amounts[bar.Amount.Kind] = value
            bar.Value = most > 0 and value / most or 0
            ShowAmount(window, bar.SideName, bar.Amount)
            ShowChoice(window)
        end
    end
end

local function Choose(window, name, boon)
    PlaySound({ Name = "/SFX/Menu Sounds/GodBoonMenuToggle" })
    window[name] = window[name] ~= boon and boon or nil
    local other = name == "Give" and "Want" or "Give"
    ShowCard(window, other, window[other])
    ShowChoice(window)
end

local function BuildSide(window, name, list)
    local side = SIDES[name]
    for number, boon in ipairs(list) do
        if number <= COLUMNS * ROWS then
            local column, row = (number - 1) % COLUMNS, math.floor((number - 1) / COLUMNS)
            local cell
            cell = Boons.Icon(window, side.Key .. number, boon, side.Left + CELL / 2 + column * SPACING, GRID_Y + row * SPACING, {
                Size = CELL,
                Press = function() Choose(window, name, boon) end,
                Hover = function() ShowCard(window, name, boon) end,
                Leave = function() ShowCard(window, name, window[name]) end,
            })
            cell.Side, cell.Boon = side, boon
            table.insert(window.Cells, cell)
        end
    end
    if #list == 0 then
        Window.Text(window, side.Key .. "nada", name == "Give" and T("No tienes bendiciones para dar") or T("%s no tiene bendiciones para dar", Window.Short(window.Friend.Name, 17)),
            { X = side.Left, Y = GRID_Y, Size = 21, Color = Window.Colors.Off })
    end
    window[name] = window[name] and Boons.Find(list, window[name].Name)
    ShowCard(window, name, window[name])
end

local function BuildLists(window)
    window.MyList, window.FriendList = Tradeable(Boons.Mine()), Tradeable(Boons.Of(window.Friend.Number))
    window.Cells = {}
    Window.Clear(window, SIDES.Give.Key)
    Window.Clear(window, SIDES.Want.Key)
    BuildSide(window, "Give", window.MyList)
    BuildSide(window, "Want", window.FriendList)
    window.First = window.Components[SIDES.Give.Key .. "1"] or window.Components["oro/" .. SIDES.Give.Key]
    ShowChoice(window)
end

local function Propose(window)
    lastOffer = (lastOffer or math.floor(HcoTime() * 1000)) % 250 + 1
    offer = { Id = lastOffer, To = window.Friend, Shop = MyShop(SameRoom.Room()), Give = Side(window, "Give"), Want = Side(window, "Want") }
    lastSend = nil
    HcoLog("Propongo un trueque: doy " .. Describe(offer.Give) .. ", quiero " .. Describe(offer.Want))
    Window.Close(window)
end

local function OpenMenu(friend)
    Window.Open(MENU, function(window)
        window.Friend = friend
        window.Amounts = { Give = { Gold = 0, Health = 0 }, Want = { Gold = 0, Health = 0 } }
        Window.Frame(window, { Frame = "Full", X = 960, Y = 540, Title = T("Trueque"),
            Subtitle = T("Elige qué das y qué recibes. Si no pides nada, es un regalo. Uno por persona en cada tienda.") })
        for name, side in pairs(SIDES) do
            Window.Text(window, "titulo/" .. side.Key, T(name == "Give" and "Le das a %s" or "%s te da", Window.Short(friend.Name, 24)), { X = side.Left, Y = 241, Size = 24, Color = Window.Colors.Gold })
            BuildAmounts(window, name)
        end
        Window.Row(window, "proponer", { X = 960, Y = 918, Width = 460, Height = 56, Text = " ", Size = 21, Press = Propose })
        BuildLists(window)
    end, {
        OnFrame = function(window, now)
            if not Boons.SameLists(window.MyList, Tradeable(Boons.Mine())) or not Boons.SameLists(window.FriendList, Tradeable(Boons.Of(friend.Number))) then
                BuildLists(window)
                Window.Wake(window)
                Window.Select(window, window.First)
            end
            CheckAmounts(window)
            Window.MoveBars(window, now)
        end,
    })
end

-- Con varios amigos, primero se elige con quien.
local function OpenWho(friends)
    Window.Open(WHO, function(window)
        Window.Frame(window, { Frame = "Low", X = 960, Y = 540, Title = T("Trueque"), Subtitle = T("¿Con quién?"), Dim = 0.5 })
        for number, friend in ipairs(friends) do
            Window.Row(window, "amigo" .. number, { X = 960, Y = 516 + (number - 1) * 58, Width = 460, Height = 50, Text = Window.Short(friend.Name, 24), Size = 23,
                Press = function()
                    window.Next = function() OpenMenu(friend) end
                    Window.Close(window)
                end })
        end
    end)
end

-- El juego la llama al usar a Caronte.
function HcoTalkToCharon(charon)
    local room = SameRoom.Room()
    if Shopkeeper(room) ~= charon or charon.NextInteractLines then
        return
    end
    if offer then
        offer, lastSend = nil, nil
        Say(T("Retiraste el trueque"))
        return
    end
    local friends = Candidates(MyShop(room))
    if friends[2] then
        OpenWho(friends)
    elseif friends[1] then
        OpenMenu(friends[1])
    end
end

------------------------------------------------------------------- Contestar

local function Answer(friend, id, answer)
    local channel = Channel(friend)
    channel.AnswerTo, channel.Answer, lastSend = id, answer, nil
end

local function Reply(answer)
    Answer(question.From, question.Id, answer)
    question = nil
end

-- Dos botones. Cerrar la ventana sin elegir es decir que no.
local function Choices(window, y, yes, height)
    window.OpenedAt = HcoTime()
    local function Button(key, text, x, choice)
        return Window.Row(window, key, { X = x, Y = y, Width = 304, Height = height, Text = text, Size = 23, Press = function()
            if HcoTime() - window.OpenedAt > GRACE then
                window.Yes = choice
                Window.Close(window)
            end
        end })
    end
    window.First = Button("aceptar", yes, 760, true)
    Button("rechazar", T("Rechazar"), 1160, false)
end

-- Primero el aviso. La oferta se abre despues, cuando ya no queda esta ventana.
local function OpenQuestion(asked)
    Window.Open(QUESTION, function(window)
        Window.Frame(window, { Frame = "Low", X = 960, Y = 540, Title = T("Trueque"), Subtitle = T("%s quiere hacer un trueque contigo", Window.Short(asked.From.Name, 24)), Dim = 0.5 })
        Window.Text(window, "detalle", T("Mira la oferta, y ahí decides si la aceptas."), { X = 960, Y = 516, Size = 21, Align = "Center", Color = Window.Colors.Soft })
        Choices(window, 604, T("Ver la oferta"), 50)
    end, {
        OnClose = function(window)
            if question ~= asked or window.Keep then
                return
            elseif window.Yes then
                asked.Seen = true
            else
                Reply(REJECTED)
            end
        end,
    })
end

local function OpenOffer(asked)
    Window.Open(OFFER, function(window)
        local isGift = IsNothing(asked.Lose)
        Window.Frame(window, { Frame = "Low", X = 960, Y = 540, Scale = 1.3, Title = T(isGift and "Un regalo" or "Trueque"),
            Subtitle = T("La oferta de %s. Uno por persona en cada tienda.", Window.Short(asked.From.Name, 24)), Dim = 0.75 })
        local function Show(side, key, heading, number, x, nothing)
            local extras = ExtrasWithIcons(side)
            Boons.Card(window, "ficha" .. key, side.Boon, number, { X = x, Y = 448, Width = 554, Height = 228, Heading = heading, Hint = extras or nothing,
                HintColor = extras and Window.Colors.Gold, Note = key == "recibo" and LevelNote(side.Boon, Boons.Mine(), true, asked.Lose.Boon) or nil })
            if side.Boon and extras then
                Window.Text(window, "extra" .. key, T("Y además %s", extras), { X = x + 22, Y = 700, Size = 22, Color = Window.Colors.Gold })
            end
        end
        Show(asked.Get, "recibo", T("Recibes"), asked.From.Number, 392, T("Nada"))
        Show(asked.Lose, "doy", T("Das"), 1, 974, T("Nada: es un regalo"))
        Choices(window, 756, T("Aceptar"), 50)
    end, {
        OnClose = function(window)
            if question ~= asked or window.Keep then
                return
            elseif not window.Yes then
                Reply(REJECTED)
            elseif CanDo(asked.Lose, asked.Get) then
                Channel(asked.From).Agreed = asked
                Use(asked.Shop, true)
                Reply(ACCEPTED)
            else
                Say(T("El trueque ya no se puede hacer"))
                Reply(IMPOSSIBLE)
            end
        end,
    })
end

local function CloseQuestion()
    question = nil
    if Window.IsOpen(QUESTION) or Window.IsOpen(OFFER) then
        Window.Dismiss()
    end
end

------------------------------------------------------------------- Lo que llega

-- La respuesta a mi oferta.
local function ReadAnswer()
    local friend, channel, mine = offer.To, Channel(offer.To), offer
    local peer = channel.Peer
    if not peer or peer.AnswerTo ~= mine.Id then
        return
    end
    offer, lastSend = nil, nil
    if peer.Answer == BUSY then
        channel.Busy = mine.Shop
        Say(T("%s ya hizo su trueque en esta tienda", friend.Name))
    elseif peer.Answer == IMPOSSIBLE then
        Say(T("%s no puede hacer ese trueque", friend.Name))
    elseif peer.Answer ~= ACCEPTED then
        Say(T("%s no aceptó el trueque", friend.Name))
    elseif Used(mine.Shop) or not CanDo(mine.Give, mine.Want) then
        Say(T("El trueque ya no se puede hacer"))
    else
        Use(mine.Shop, true)
        channel.Done = mine.Id
        Apply(mine.Give, mine.Want)
    end
end

-- Lo que acepte se cumple cuando el otro ya cumplio, aunque para entonces este en otra sala.
local function ReadDone(channel)
    local agreed = channel.Agreed
    if channel.Peer.Done == agreed.Id then
        channel.Agreed = nil
        Apply(agreed.Lose, agreed.Get)
    elseif channel.Peer.Offer ~= agreed.Id then
        channel.Agreed = nil
        Use(agreed.Shop, false)
        Say(T("El trueque ya no se puede hacer"))
    end
end

-- Una oferta nueva de ese amigo.
local function ReadOffer(friend, channel)
    local peer = channel.Peer
    if peer.Offer == 0 or peer.Offer == channel.AnswerTo or channel.Agreed then
        return
    end
    local asked = { Id = peer.Offer, From = friend, Shop = ShopKey(friend.Peer.Room, friend.Peer.Depth), Get = peer.Give, Lose = peer.Want }
    if Used(asked.Shop) then
        Answer(friend, asked.Id, BUSY)
    elseif question or (offer and friend.Order > Friends.MyOrder) then
        return -- que espere su turno
    elseif not CanDo(asked.Lose, asked.Get) then
        Answer(friend, asked.Id, IMPOSSIBLE)
    else
        offer, question = nil, asked
        PlaySound({ Name = "/Leftovers/Menu Sounds/TextReveal2" })
    end
end

local function ReadOffers()
    local peer = question and Channel(question.From).Peer
    if peer and peer.Offer ~= question.Id then
        Say(T("%s retiró el trueque", question.From.Name))
        CloseQuestion()
    end
    local friends = ShallowCopyTable(Friends.All())
    table.sort(friends, function(a, b) return a.Order < b.Order end)
    for _, friend in ipairs(friends) do
        local channel = Channel(friend)
        if channel.Peer and CanTradeWith(friend) and not (question and question.From == friend) then
            ReadOffer(friend, channel)
        end
    end
end

-- En plena pelea no se abre nada: espera a que termine.
local function ShowQuestion()
    local isMine, fighting = Window.IsOpen(QUESTION) or Window.IsOpen(OFFER), OwnRun.IsFighting()
    if isMine and fighting then
        Window.Current().Keep = true
        Window.Dismiss()
    elseif Window.IsOpen() and not isMine then
        Window.Dismiss()
    elseif not Window.IsOpen() and not fighting and Window.CanOpen() then
        if question.Seen then
            OpenOffer(question)
        else
            OpenQuestion(question)
        end
    end
end

-- Un lado de la oferta, o nil si nombra una bendicion que este juego no conoce.
local function ReadSide(hash, rarity, level, gold, health)
    local boon = hash ~= 0 and Boons.Read(hash, rarity, level) or nil
    return (hash == 0 or boon) and { Boon = boon, Gold = gold, Health = health } or nil
end

local function ReadPeer(number)
    local all = { HcoPeerTrade(number) }
    if not all[1] then
        return nil
    end
    return { Gold = all[1], Offer = all[2], Answer = all[3], AnswerTo = all[4], Done = all[5],
        Give = ReadSide(all[6], all[7], all[8], all[9], all[10]), Want = ReadSide(all[11], all[12], all[13], all[14], all[15]) }
end

local function Send(now)
    if lastSend and now - lastSend < SEND_EVERY then
        return
    end
    lastSend = now
    local function Pack(side)
        local boon = side.Boon
        return boon and boon.Name or "", boon and Boons.RarityNumber(boon) or 0, boon and boon.Level or 0, side.Gold, side.Health
    end
    for _, friend in ipairs(Friends.All()) do
        local channel = Channel(friend)
        if not friend.Connected then
            -- todavia no hay a quien mandarle
        elseif offer and offer.To == friend then
            local name, rarity, level, gold, health = Pack(offer.Give)
            HcoTrade(friend.Number, Gold(), offer.Id, channel.Answer, channel.AnswerTo, channel.Done, name, rarity, level, gold, health, Pack(offer.Want))
        else
            HcoTrade(friend.Number, Gold(), 0, channel.Answer, channel.AnswerTo, channel.Done)
        end
    end
end

------------------------------------------------------------------- Para los demas archivos

-- En cada cuadro, despues de saber donde esta cada amigo.
function Trade.Frame(now)
    local room = Friends.Any() and SameRoom.Room() or nil
    local charon, shop = Shopkeeper(room), MyShop(room)
    for _, friend in ipairs(Friends.All()) do
        local channel = Channel(friend)
        channel.Peer = friend.Connected and ReadPeer(friend.Number) or nil
        if channel.Peer and channel.Agreed then
            ReadDone(channel)
        end
    end
    if question and not (room and CanTradeWith(question.From)) then
        CloseQuestion()
    end
    if offer and not (offer.Shop == shop and CanTradeWith(offer.To)) then
        offer, lastSend = nil, nil
    end
    if offer then
        ReadAnswer()
    end
    if room then
        ReadOffers()
    end
    if question then
        ShowQuestion()
    end
    local friends = Candidates(shop)
    local window = Window.IsOpen(MENU) and Window.Current()
    if (window and window.Friend and not Contains(friends, window.Friend)) or (Window.IsOpen(WHO) and not friends[1]) then
        Window.Dismiss()
    end
    for _, enemy in pairs(ActiveEnemies or {}) do
        if enemy.Name == CHARON then
            local text
            if enemy == charon and offer then
                text = T("{I} Retirar el trueque")
            elseif enemy == charon and friends[1] then
                text = friends[2] and T("{I} Hacer un trueque") or T("{I} Trueque con %s", friends[1].Name)
            end
            Prompt(enemy, text)
        end
    end
    if SameRoom.InRoom() then
        Send(now)
    end
end

-- Texto grande y su aclaracion.
function Trade.Notice(now)
    if message and now < messageUntil then
        return message
    end
    message = nil
    if offer then
        return T("Esperando a que %s responda", offer.To.Name), T("Si está peleando, le aparece al terminar. Habla con Caronte para retirarlo")
    elseif question and not Window.IsOpen() then
        return T("%s quiere hacer un trueque", question.From.Name), T(OwnRun.IsFighting() and "Lo ves al terminar la pelea" or "Cierra el menú para verlo")
    end
    return nil
end

-- Un renglon debajo de los amigos.
function Trade.Hint()
    local shop = Friends.Any() and not offer and MyShop(SameRoom.Room() or nil)
    return shop and Candidates(shop)[1] and T("Habla con Caronte para hacer un trueque") or nil
end

-- Mapa nuevo: mi oferta era en la tienda, y la ventana ya no esta. Lo acordado sigue.
function Trade.Reset()
    offer, question, lastSend, nearId = nil, nil, nil, nil
end

function Trade.Install()
    OnActiveUseTarget { function(event) nearId = event.triggeredById end }
    OnActiveUseTargetLost { function(event) nearId = nearId ~= event.triggeredById and nearId or nil end }
end

return Trade
