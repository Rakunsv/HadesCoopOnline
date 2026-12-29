-- Hades co-op online. Licencia MIT.
-- Envia tu movimiento y mueve a los demas jugadores (2, 3 y 4) con lo que llega de cada uno.
-- El modo (Ghost.lua u Online.lua) decide de donde vienen los datos y que texto se muestra:
--   Start()        una vez, al empezar
--   Frame(now)     en cada cuadro, para teclas y estado. Online.lua mantiene al dia la lista de Friends.lua
--   Label()        solo el fantasma: su nombre
--   Status()       linea de estado, arriba a la izquierda, o nil
--   Buttons()      { Text, Press } de cada cosa que se puede hacer desde el menu online
--   Describe()     como esta la conexion, para el registro

local OwnRun = ModRequire "OwnRun.lua" -- primero: cambia la configuracion que leen los demas
local Boons = ModRequire "Boons.lua"
local Config = ModRequire "../TN_CoopMod/config.lua"
local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local Dash = ModRequire "Dash.lua"
local Dialogs = ModRequire "Dialogs.lua"
local FriendBar = ModRequire "FriendBar.lua"
local Friends = ModRequire "Friends.lua"
local LocalView = ModRequire "LocalView.lua"
local Look = ModRequire "Look.lua"
local MorePlayers = ModRequire "MorePlayers.lua"
local Puppet = ModRequire "Puppet.lua"
local ReviveOption = ModRequire "ReviveOption.lua"
local SameRoom = ModRequire "SameRoom.lua"
local Screen = ModRequire "Screen.lua"
local Settings = ModRequire "Settings.lua"
local SharedEnemies = ModRequire "SharedEnemies.lua"
local Spectator = ModRequire "Spectator.lua"
local T = ModRequire "Texts.lua"
local Trade = ModRequire "Trade.lua"
local TrayButtons = ModRequire "TrayButtons.lua"
local Window = ModRequire "Window.lua"

local SEND_INTERVAL = 1 / 30
local LOG_INTERVAL = 2
local MAX_ERRORS = 5 -- seguidos: si pasa un minuto sin errores se vuelve a contar
local ERROR_MEMORY = 60
local WALK, TELEPORT, DASH = 1, 2, 3
local NAME_OFFSET_Y = -168 -- debajo va su barra de vida
local MAX_TRIES = 3 -- veces que se intenta crear a un amigo en cada mapa
local GHOST = 2 -- el jugador que hace de fantasma

local RemotePlayer = {}

local driver
local lastTime, nextSend, lastLog
local lastX, lastY
local movedSinceSend = false
local version
-- Como se ve cada uno, por numero de jugador. Se vacia en cada mapa:
--   LabelUnit, LabelText, LabelColor   el nombre que tiene dibujado
--   Hidden, Fixed                      el personaje que ya esta escondido, y el que ya no atrae recompensas
--   SampleX, SampleY, Walking, Tries   el ultimo lugar que mando, si camina, y las veces que se intento crear
local views = {}
local errors, lastError = 0, 0
local stats

function RemotePlayer.ResetStats()
    stats = { Frames = 0, ErrorSum = 0, ErrorMax = 0, Teleports = 0, Dashes = 0 }
    lastLog = nil
    Puppet.ResetStats()
    SharedEnemies.ResetStats()
end

local function ViewOf(number)
    views[number] = views[number] or { Tries = 0, Walking = false }
    return views[number]
end

-- Su color, y si lleva contorno y dash de ese color.
local function LookOf(friend)
    if not friend then
        return Look.Ghost(), Look.ReadStyle(Look.Style())
    end
    local room, _, _, _, _, r, g, b, _, style = HcoPeer(friend.Number)
    if room then
        return { r, g, b }, Look.ReadStyle(style)
    end
    return Look.DefaultFriend(friend.Order), Look.ReadStyle(Look.Style())
end

-- Los que se ven ademas de mi, para el menu online.
local function People()
    local people = {}
    for _, friend in ipairs(Friends.All()) do
        table.insert(people, { Number = friend.Number, Name = friend.Name, Color = LookOf(friend) })
    end
    if driver.Label then
        table.insert(people, { Number = GHOST, Name = driver.Label(), Color = LookOf(nil) })
    end
    return people
end

-- De verde (bueno) a rojo (malo), pasando por el amarillo.
local PING_COLORS = { { 40, 90, 235, 110 }, { 130, 255, 220, 70 }, { 250, 255, 75, 60 } } -- ms, rojo, verde, azul
local function PingColor(ms)
    local last = PING_COLORS[1]
    for _, stop in ipairs(PING_COLORS) do
        if ms <= stop[1] then
            local part = stop[1] > last[1] and math.max(0, ms - last[1]) / (stop[1] - last[1]) or 0
            local color = { 0, 0, 0, 255 }
            for i = 1, 3 do
                color[i] = math.floor(last[i + 1] + (stop[i + 1] - last[i + 1]) * part + 0.5)
            end
            return color
        end
        last = stop
    end
    return { last[2], last[3], last[4], 255 }
end

local function UpdateLabel(view, unit, name, color, absent)
    local text, look = name .. (absent and T(" (en pausa)") or ""), Look.ToHex(color)
    local font = GetLanguage and GetLanguage({}) == "ko" and "Default" or Config.TextAbovePlayersParams.Font
    if view.LabelUnit == unit and view.LabelText == text and view.LabelColor == look and view.LabelFont == font then
        return
    end
    DestroyTextBox({ Id = unit })
    CreateTextBox(MergeTables(Config.TextAbovePlayersParams,
        { Id = unit, Text = text, Font = font, Color = Look.ForText(color), OffsetY = NAME_OFFSET_Y }))
    view.LabelUnit, view.LabelText, view.LabelColor, view.LabelFont = unit, text, look, font
end

-- El segundo personaje existe en todas las salas, pero solo se muestra si ese amigo esta ahi.
local function Show(number, view, unit)
    Friends.SetHere(number, true)
    if view.Hidden == unit then
        view.Hidden = nil
        SetColor({ Id = unit, Color = { 255, 255, 255, 255 } })
    end
end

local function Hide(number, view, unit)
    Friends.SetHere(number, false)
    Puppet.ClearImpacts(number)
    if view.Hidden ~= unit then
        view.Hidden = unit
        view.LabelUnit = nil
        SetColor({ Id = unit, Color = { 255, 255, 255, 0 } })
        -- Como el mod base con un jugador muerto: lejos no activa trampas ni recoge nada.
        Teleport({ Id = unit, DestinationId = unit, OffsetX = -10000 })
        DestroyTextBox({ Id = unit })
        FriendBar.Remove(number)
        Look.Remove(number, unit)
    end
end

local function WriteStats(now)
    lastLog = lastLog or now
    if now - lastLog < LOG_INTERVAL or stats.Frames == 0 then
        return
    end
    local actions = Puppet.Stats
    HcoLog(string.format(
        "mapa=%s %s cuadros/s=%.0f error_medio=%.1f error_max=%.1f teletransportes=%d dash=%d "
            .. "acciones=%d disparos=%d dibujadas=%d ignoradas=%d efectos=%d",
        tostring(GetMapName({})), driver.Describe(), stats.Frames / (now - lastLog),
        stats.ErrorSum / stats.Frames, stats.ErrorMax, stats.Teleports, stats.Dashes,
        actions.Actions, actions.Native, actions.Drawn, actions.Ignored, actions.Effects))
    if Friends.Any() then
        HcoLog(SharedEnemies.Describe())
    end
    RemotePlayer.ResetStats()
    lastLog = now
end

local function SendMine(now, time, place, hero, from)
    if lastX and (math.abs(from.X - lastX) > 0.5 or math.abs(from.Y - lastY) > 0.5) then
        movedSinceSend = true
    end
    lastX, lastY = from.X, from.Y
    -- El envio que toca se cuenta desde el anterior previsto, no desde el real: si no, a 60 cuadros por segundo se
    -- escapaba por un pelo al cuadro siguiente y salian 20 por segundo en lugar de 30.
    if not nextSend or now >= nextSend then
        nextSend = math.max((nextSend or now) + SEND_INTERVAL, now)
        HcoSend(from.X, from.Y, GetAngle({ Id = hero.ObjectId }) or 0, movedSinceSend, place, Puppet.MyWeapon(hero, time))
        movedSinceSend = false
    end
end

-- Un renglon por amigo, arriba a la izquierda. Con el ping adelante, los nombres quedan siempre en el mismo lugar.
local HUD_X, HUD_TOP, HUD_ROW = 24, 52, 28

local function DrawFriends()
    local rows, inMenu = {}, not IsEmpty(ActiveScreens) -- los menus del juego no se tapan
    local status = driver.Status()
    if status and not inMenu then
        table.insert(rows, { Text = status, Color = { 220, 220, 220, 255 } })
    end
    for _, friend in ipairs(Friends.All()) do
        local where = SameRoom.Where(friend)
        if friend.Connected and (where or not inMenu) then
            table.insert(rows, { Text = friend.Name .. (where and "  -  " .. where or ""), Ping = friend.Ping, Color = Look.ForText((LookOf(friend))) })
        end
    end
    if not inMenu then
        table.insert(rows, { Text = Trade.Hint(), Color = { 220, 220, 220, 255 } })
    end
    for number = 1, Friends.Last do
        local row = rows[number] or {}
        local y, ping = HUD_TOP + (number - 1) * HUD_ROW, row.Ping
        Screen.Text("ping" .. number, ping and string.format("%d ms", ping), { X = HUD_X, Y = y, Size = 19, Color = ping and PingColor(ping) })
        Screen.Text("estado" .. number, not ping and row.Text, { X = HUD_X, Y = y, Size = 19, Color = row.Color })
        Screen.Text("conectado" .. number, ping and row.Text, { X = HUD_X + 80, Y = y, Size = 19, Color = row.Color })
    end
end

local function DrawInterface(now)
    Settings.Frame(now, driver, People())
    DrawFriends()
    -- Abajo a la derecha van las monedas del juego.
    version = version or "Hades Co-op Online " .. (HcoVersion() or "")
    Screen.Text("version", IsEmpty(ActiveScreens) and version or nil,
        { X = 1896, Y = 20, Size = 16, Align = "Right", Color = { 200, 200, 200, 170 } })
    local notice, detail = Spectator.Notice()
    if not notice then
        notice, detail = SameRoom.Notice()
    end
    if not notice then
        notice, detail = Trade.Notice(now)
    end
    notice = notice or SharedEnemies.Notice() or Settings.Notice(now)
    if Window.IsOpen() then
        notice, detail = nil, nil -- la ventana ocupa ese lugar
    end
    Screen.Text("aviso", notice, { X = 960, Y = 205, Size = 34, Align = "Center", Color = Look.ForText((LookOf(Friends.Best()))) })
    Screen.Text("avisodetalle", detail, { X = 960, Y = 245, Size = 22, Align = "Center", Color = { 220, 220, 220, 255 } })
end

-- El mod base crea al segundo personaje en cada sala, pero no en la casa; al tercero y al cuarto no los conoce. Se
-- crean cuando ese amigo esta en el mismo lugar que yo.
local function CreateHere(number, view, friend)
    local hero = CoopPlayers.GetHero(number)
    if hero and hero.ObjectId and HcoHasUnit(hero.ObjectId) then
        return hero
    elseif not friend or view.Tries >= MAX_TRIES or not IsInputAllowed({}) or (number == GHOST and not CurrentDeathAreaRoom) then
        return hero
    end
    view.Tries = view.Tries + 1
    -- Prepararlo borra estas marcas, que son mias: por ejemplo, la de no recibir dano al revivir.
    local invulnerable, phasing = CurrentRun.InvulnerableFlags, CurrentRun.PhasingFlags
    CoopPlayers.InitCoopUnit(number)
    CurrentRun.InvulnerableFlags, CurrentRun.PhasingFlags = invulnerable, phasing
    HcoLog("El jugador " .. number .. " esta conmigo")
    return CoopPlayers.GetHero(number)
end

-- El juego acerca las recompensas al jugador que no puede llegar a ellas. Con un amigo escondido lejos, se
-- iban deslizando hacia el hasta el borde del mapa.
local function StopMagnet(view, unit)
    if view.Fixed ~= unit then
        view.Fixed = unit
        SetUnitProperty({ DestinationId = unit, Property = "Magnetism", Value = 0 })
    end
end

-- Dejaron de llegar novedades, pero sigue conectado y no se iba a otra sala: abrio el menu de pausa, u
-- opciones, y su Hades esta detenido. Se queda donde estaba, en la fuga y tambien en la casa.
local function IsAbsent(friend)
    return friend ~= nil and friend.Connected and friend.Peer ~= nil and not friend.Peer.Leaving
end

-- El personaje de ese jugador. friend: nil si es el fantasma, o si ahi no hay nadie. dt es tiempo del juego: 0 en pausa.
local function MoveFriend(number, friend, time, dt, place)
    local x, y, angle, _, stale, weapon, aspect = HcoSample(number, place)
    if SameRoom.IsEnding() or (not friend and not (driver.Label and number == GHOST)) then
        x = nil -- en el final de la historia cada uno va solo; o todavia no figura en la lista
    end
    local view = ViewOf(number)
    local epoch = friend and friend.Epoch
    if view.Epoch ~= epoch then
        local old = CoopPlayers.GetHero(number)
        if old and old.ObjectId and HcoHasUnit(old.ObjectId) then
            Puppet.IsBusy(number, old, time, 0)
        end
        Puppet.Reset(number)
        view.Epoch, view.SampleX, view.SampleY, view.Walking = epoch, nil, nil, false
    end
    local hero = x and not stale and CreateHere(number, view, friend) or CoopPlayers.GetHero(number)
    if not hero or not hero.ObjectId or not HcoHasUnit(hero.ObjectId) then
        view.LabelUnit, view.Walking, view.SampleX = nil, false, nil
        Friends.SetHere(number, false)
        return
    end
    local unit = hero.ObjectId
    local current = GetLocation({ Id = unit })
    if not current or not current.X then
        return
    end
    StopMagnet(view, unit)
    local peer = friend and friend.Peer
    local absent = stale and IsAbsent(friend)
    if not x or (stale and not absent) or (peer and peer.Dead) then
        view.SampleX = nil
        Puppet.IsBusy(number, hero, time, 0) -- que no quede nada sonando si se corta la conexion
        if view.Walking then
            HcoWalk(number, unit, current.X, current.Y, dt) -- sin datos: lo detiene
            view.Walking = false
        end
        Hide(number, view, unit)
        if number > GHOST and not friend then
            MorePlayers.RemoveUnit(number)
        end
        return
    end
    local color, outline, dash = LookOf(friend)
    Show(number, view, unit)
    Look.Apply(number, unit, color, place, outline)
    UpdateLabel(view, unit, friend and friend.Name or driver.Label(), color, absent)
    FriendBar.Update(number, unit, peer and peer.Health, peer and peer.MaxHealth or 0, color)
    Puppet.SetDashColor(number, dash and color or nil)
    Puppet.Sync(number, hero, weapon, aspect, Look.Has("FriendEffects") and Boons.Of(number) or nil)

    local here = SameRoom.Fight(place)
    Puppet.Act(number, hero, time, here and peer and peer.Depth == here.Depth and not peer.Leaving and not SameRoom.IsLeaving() and SharedEnemies.PlayRoomObject)
    local dx, dy = x - current.X, y - current.Y
    local distance = math.sqrt(dx * dx + dy * dy)
    local speed = view.SampleX and math.sqrt((x - view.SampleX) ^ 2 + (y - view.SampleY) ^ 2) / dt or 0
    view.SampleX, view.SampleY = x, y

    local action
    if Puppet.IsBusy(number, hero, time, speed) then
        if distance > 1 then
            Teleport({ Id = unit, OffsetX = x, OffsetY = y })
        end
        SetAngle({ Id = unit, Angle = Puppet.Angle(number, time, angle) })
    else
        action = HcoWalk(number, unit, current.X, current.Y, dt)
    end
    if action == TELEPORT or action == DASH then
        Teleport({ Id = unit, OffsetX = x, OffsetY = y })
        SetAngle({ Id = unit, Angle = angle })
        local kind = action == DASH and "Dashes" or "Teleports"
        stats[kind] = stats[kind] + 1
    elseif action and action ~= WALK and view.Walking then
        SetGoalAngle({ Id = unit, Angle = angle })
    end
    view.Walking = action == WALK

    stats.Frames = stats.Frames + 1
    stats.ErrorSum = stats.ErrorSum + distance
    stats.ErrorMax = math.max(stats.ErrorMax, distance)
end

local function Frame(time)
    local now = HcoTime()
    local dt = lastTime and time - lastTime or 0
    lastTime = time
    driver.Frame(now)
    -- Con un amigo, minimizar o cambiar de ventana no detiene la partida: si no, me veria desaparecer.
    HcoKeepRunning(Friends.AnyConnected())
    HcoReceive()

    local hero = CoopPlayers.GetHero(1)
    if not hero or not hero.ObjectId then
        return
    end
    local from = GetLocation({ Id = hero.ObjectId })
    if not from or not from.X then
        return
    end

    SameRoom.Frame()
    local map = tostring(GetMapName({}))
    local place = SameRoom.Place(map)
    local mine = Look.Mine()
    HcoColor(mine[1], mine[2], mine[3], Look.Style())
    -- En la casa el juego me cuenta como muerto, pero ahi estoy y me muevo.
    if (not hero.IsDead or CurrentDeathAreaRoom) and not OwnRun.Spectating then
        Look.Apply(1, hero.ObjectId, mine, place, Look.Has("Outline"))
        Dash.Apply(hero.ObjectId, Look.Has("Dash") and mine or nil, time)
    end
    Boons.Frame(now)
    -- Se envia tambien en pausa: tus amigos tienen que saber que sigues ahi.
    SendMine(now, time, place, hero, from)

    if dt < 0 or dt > 0.5 then
        dt = 0 -- mapa nuevo o el juego estuvo detenido
    end
    SharedEnemies.Frame(now, dt, SameRoom.Fight(place), OwnRun.Spectating)
    Trade.Frame(now)
    DrawInterface(now)
    if dt > 0 then
        for number = Friends.First, Friends.Last do
            MoveFriend(number, Friends.Get(number), time, dt, place)
        end
        WriteStats(now)
    end
    Spectator.Frame(now, dt, hero)
end

local protectedCall = pcall or function(f, ...) return true, f(...) end

function RemotePlayer.Install(newDriver)
    driver = newDriver
    Puppet.Install()
    MorePlayers.Install()
    Trade.Install()
    SharedEnemies.RegisterStatusCallbacks()
    local installed = false
    OnPreThingCreation {
        function()
            -- Mapa nuevo: no queda nada de lo dibujado ni de los personajes de antes.
            Screen.Reset()
            Look.Reset()
            FriendBar.Reset()
            Window.Reset()
            Boons.Reset()
            Trade.Reset()
            SameRoom.Reset()
            Spectator.Reset()
            SharedEnemies.Reset()
            views = {}
            Friends.NobodyHere()
            if installed then
                return
            end
            installed = true
            OwnRun.FixLoadedHero()
            RemotePlayer.ResetStats()
            Look.Load()
            LocalView.InitHooks()
            SharedEnemies.Install(SameRoom.IsLeaving)
            Spectator.Install()
            ReviveOption.Install()
            TrayButtons.Install()
            SameRoom.Install()
            Dialogs.Install()
            driver.Start()

            local originalDraw = draw
            draw = function(time, screenTime)
                originalDraw(time, screenTime)
                if errors >= MAX_ERRORS then
                    return
                end
                -- Un error del mod no debe cerrar el juego.
                local ok, message = protectedCall(Frame, time)
                if not ok then
                    local now = HcoTime()
                    errors = now - lastError > ERROR_MEMORY and 1 or errors + 1
                    lastError = now
                    HcoLog("ERROR: " .. tostring(message))
                    if errors >= MAX_ERRORS then
                        HcoLog("Demasiados errores seguidos: el modo online se detiene y el juego sigue solo")
                        SharedEnemies.Stop()
                        SameRoom.Stop()
                        Friends.NobodyHere()
                        HcoKeepRunning(false)
                        protectedCall(Spectator.Stop)
                        protectedCall(function()
                            Screen.Clear("")
                            Screen.Text("estado1", T("El modo online se detuvo por un error. Reinicia Hades para volver a conectarte"),
                                { X = HUD_X, Y = HUD_TOP, Size = 19, Color = { 255, 120, 100, 255 } })
                        end)
                    end
                end
            end
            HcoLog("Modo instalado: " .. driver.Describe())
        end
    }
end

return RemotePlayer
