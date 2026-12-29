-- Hades co-op online. Licencia MIT.
-- Los demas jugadores son tus amigos, conectados por Steam: hasta tres.
--   F8: crea la sala e invita   F9: sale de la sala   F6: menu online (Settings.lua), donde tambien se puede con el mando

local Friends = ModRequire "Friends.lua"
local Look = ModRequire "Look.lua"
local RemotePlayer = ModRequire "RemotePlayer.lua"
local T = ModRequire "Texts.lua"

local KEY_F8, KEY_F9 = 0x77, 0x78
local RENDER_DELAY_MS = 120
local STATUS_INTERVAL = 0.5
local CREATING, WAITING, JOINING, LINKING, CONNECTED, ERROR = 1, 2, 3, 4, 5, 6

local MENU = "Mantén {AT}: menú online"

local usingSteam = false
local nextStatus
local state, isHost, message = nil, false, ""

-- El nombre lo elige otra persona: solo pasan las letras que tienen las fuentes del juego, y no los
-- simbolos que el juego interpreta dentro de un texto.
local LETTERS = {}
for letter in string.gmatch("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 !$%&'()*+,-./:;<=>?[]^_|~"
    .. "ÀÁÂÃÄÆÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜßàáâãäæçèéêëìíîïñòóôõöùúûü", "[%z\1-\127\194-\244][\128-\191]*") do
    LETTERS[letter] = true
end
local MAX_LETTERS = 20

local function CleanName(name)
    local letters = {}
    for letter in string.gmatch(name or "", "[%z\1-\127\194-\244][\128-\191]*") do
        if LETTERS[letter] and #letters < MAX_LETTERS then
            table.insert(letters, letter)
        end
    end
    name = string.match(table.concat(letters), "^%s*(.-)%s*$")
    return name ~= "" and name or T("Un amigo")
end

local function ReadStatus()
    if not usingSteam then
        usingSteam = HcoUseSteam(RENDER_DELAY_MS)
    end
    local newState, newHost, newMessage, myOrder = HcoStatus()
    if not newState then
        state = nil
        Friends.Set({})
        return
    end
    state, isHost, message = newState, newHost, newMessage
    local found = {}
    for number = Friends.First, Friends.Last do
        local name, ping, order, connected, epoch = HcoFriend(number)
        if name then
            table.insert(found, { Number = number, Name = CleanName(name), Ping = ping >= 0 and ping or nil, Order = order,
                Connected = connected, Epoch = epoch })
        end
    end
    Friends.Set(found, myOrder)
    Look.SetOrder(myOrder)
end

local Online = {}

function Online.Start()
    ReadStatus()
end

function Online.Frame(now)
    local changed = false
    if HcoKey(KEY_F8) then
        HcoHost()
        changed = true
    end
    if HcoKey(KEY_F9) then
        HcoLeave()
        changed = true
    end
    if changed or not nextStatus or now >= nextStatus then
        nextStatus = now + STATUS_INTERVAL
        ReadStatus()
    end
end

local function Change(action)
    return function()
        action()
        ReadStatus()
    end
end

-- Lo que se puede hacer ahora, para el menu online.
function Online.Buttons()
    local invite, leave = Change(HcoHost), Change(HcoLeave)
    if not state then
        return {}
    elseif state == WAITING then
        return { { Text = T("Invitar otra vez"), Press = invite }, { Text = T("Cancelar la invitación"), Press = leave } }
    elseif state == JOINING then
        return { { Text = T("Salir de la sala"), Press = leave } }
    elseif state == LINKING or state == CONNECTED then
        local buttons = { { Text = T("Salir de la sala"), Press = leave } }
        if #Friends.All() < Friends.Last - 1 then
            table.insert(buttons, 1, { Text = T("Invitar a otro amigo"), Press = invite })
        end
        return buttons
    elseif state == CREATING then
        return {}
    end
    return { { Text = T("Invitar a un amigo por Steam"), Press = invite } }
end

function Online.Status()
    if not state then
        return T("Steam no disponible: abre Hades desde Steam")
    elseif state == CREATING or state == JOINING then
        return T(message)
    elseif state == WAITING then
        return T("Esperando a tus amigos   F8 invitar   F9 cancelar   ") .. T(MENU)
    elseif state == LINKING then
        return T("Conectando con %s   F9 salir", Friends.Names(Friends.All(), T))
    elseif state == CONNECTED then
        return nil -- se ve la lista de amigos
    elseif state == ERROR then
        return T(message) .. T("   F8 invitar   ") .. T(MENU)
    end
    return T("F8 invitar a un amigo   ") .. T(MENU)
end

function Online.Describe()
    -- Sin los nombres: el registro se puede compartir para pedir ayuda.
    local pings = {}
    for _, friend in ipairs(Friends.All()) do
        table.insert(pings, tostring(friend.Connected and friend.Ping or "-"))
    end
    return string.format("red=steam estado=%s anfitrion=%s lugar=%d amigos=%d ping=%s",
        tostring(state), tostring(isHost), Friends.MyOrder, #pings, table.concat(pings, "/"))
end

RemotePlayer.Install(Online)
