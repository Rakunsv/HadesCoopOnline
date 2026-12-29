-- Hades co-op online. Licencia MIT.
-- Los amigos que hay en la partida. Cada uno tiene un numero de jugador, de 2 a 4, que no cambia mientras esta en la
-- sala. Ese numero vale solo en este PC: para decidir lo mismo en todos se usa Order, el lugar en una lista que
-- todos arman igual (0 es el anfitrion).
--
-- Un amigo es { Number, Name, Ping, Order, Connected, Epoch, Peer, Here }.
--   Connected: llegan sus datos   Peer: donde esta y como va, o nil (lo lee SameRoom.lua)
--   Here: se lo ve en mi sala (RemotePlayer.lua)   Epoch: cambia si en ese lugar entra otra persona

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"

local FIRST, LAST = 2, 4

local Friends = { First = FIRST, Last = LAST, MyOrder = 0 }

local list = {} -- por numero de jugador, de menor a mayor
local ghostHere = false -- en la prueba con fantasma no hay amigos, pero se ve uno

-- found: { Number, Name, Ping, Order, Connected, Epoch } de cada uno que esta en la sala de Steam.
function Friends.Set(found, myOrder)
    local before = {}
    for _, friend in ipairs(list) do
        before[friend.Number] = friend
    end
    list = {}
    for _, news in ipairs(found) do
        local friend = before[news.Number]
        if not friend or friend.Epoch ~= news.Epoch then
            friend = { Here = false }
        end
        for key, value in pairs(news) do
            friend[key] = value
        end
        table.insert(list, friend)
    end
    Friends.MyOrder = myOrder or 0
end

function Friends.All()
    return list
end

function Friends.Any()
    return list[1] ~= nil
end

function Friends.Get(number)
    for _, friend in ipairs(list) do
        if friend.Number == number then
            return friend
        end
    end
    return nil
end

function Friends.AnyConnected()
    return Friends.Best(function(friend) return friend.Connected end) ~= nil
end

-- El primero de la lista comun que cumple, o nil. Sin condicion, el primero.
function Friends.Best(accept)
    local best
    for _, friend in ipairs(list) do
        if (not accept or accept(friend)) and (not best or friend.Order < best.Order) then
            best = friend
        end
    end
    return best
end

-- "Ana", "Ana y Beto" o "Ana, Beto y Caro", con el "y" de cada idioma.
function Friends.Names(friends, T)
    local out
    for number = #friends, 1, -1 do
        local name = friends[number].Name
        if not out then
            out = name
        elseif number == #friends - 1 then
            out = T("%s y %s", name, out)
        else
            out = name .. ", " .. out
        end
    end
    return out or ""
end

------------------------------------------------------------------- Sus personajes

function Friends.HeroOf(number)
    return CoopPlayers.GetHero(number)
end

-- El numero de jugador de ese personaje si es de un amigo, o nil.
function Friends.NumberOf(hero)
    for number = FIRST, LAST do
        if hero ~= nil and hero == CoopPlayers.GetHero(number) then
            return number
        end
    end
    return nil
end

function Friends.NumberOfUnit(id)
    for number = FIRST, LAST do
        local hero = CoopPlayers.GetHero(number)
        if id and hero and hero.ObjectId == id then
            return number
        end
    end
    return nil
end

function Friends.SetHere(number, here)
    local friend = Friends.Get(number)
    if friend then
        friend.Here = here
    elseif number == FIRST then
        ghostHere = here and list[1] == nil
    end
end

function Friends.IsHere(number)
    local friend = Friends.Get(number)
    return friend ~= nil and friend.Here or (number == FIRST and ghostHere and list[1] == nil)
end

-- Los personajes de los amigos que se ven en mi sala.
function Friends.HeroesHere()
    local out = {}
    for number = FIRST, LAST do
        local hero = CoopPlayers.GetHero(number)
        if hero and hero.ObjectId and Friends.IsHere(number) then
            table.insert(out, hero)
        end
    end
    return out
end

function Friends.AnyHere()
    return Friends.HeroesHere()[1] ~= nil
end

function Friends.NobodyHere()
    for _, friend in ipairs(list) do
        friend.Here = false
    end
    ghostHere = false
end

return Friends