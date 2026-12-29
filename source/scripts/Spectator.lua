-- Hades co-op online. Licencia MIT.
-- Si muero y algun amigo sigue vivo, me quedo mirandolo hasta que alguno me reviva o mueran todos.
--
-- Para el juego mi personaje no murio: esta invisible, lejos, quieto y no recibe dano. Asi mi partida
-- sigue avanzando sala por sala con la del amigo que miro (SameRoom.lua lo sigue) y puedo volver en cualquiera.
-- Mi fuga termina de verdad, con la muerte normal del juego, cuando ya no queda nadie que siga.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local OwnRun = ModRequire "OwnRun.lua"
local Friends = ModRequire "Friends.lua"
local Look = ModRequire "Look.lua"
local SameRoom = ModRequire "SameRoom.lua"
local T = ModRequire "Texts.lua"

local FLAG = "HcoWatching"
local REVIVE_HEALTH = 0.5
local SAFE_TIME = 2 -- segundos sin recibir dano al revivir
local FRIEND_ENDED, FRIEND_LOST = 1.5, 8 -- cuanto se espera antes de terminar mi fuga
local FAR = 10000

local Spectator = {}

local watching -- nil si estoy vivo. Revives: por amigo, cuantas veces me revivio hasta que mori
local finishing = false

local function Begin(args)
    watching = { Since = HcoTime(), Revives = {}, Killer = args and args.AttackerName,
        Weapon = args and args.SourceWeapon }
    for _, friend in ipairs(Friends.All()) do
        watching.Revives[friend] = friend.Peer and friend.Peer.Revives
    end
    OwnRun.Spectating = true
    -- Si cierro el juego mientras miro, la partida guardada lo recuerda.
    CurrentRun[FLAG] = true
end

local function Clear()
    watching = nil
    OwnRun.Spectating = false
    CurrentRun[FLAG] = nil
end

-- El personaje del amigo que miro, si esta en mi sala.
function OwnRun.Watched()
    local friend = SameRoom.Watched()
    local hero = friend and friend.Here and CoopPlayers.GetHero(friend.Number)
    return hero and hero.ObjectId and hero or nil
end

-- Morir sobre lava o envenenado deja un filtro en la pantalla que se quita al salir de ahi, y el que mira ya no sale.
local function ClearScreen(me)
    if ScreenAnchors.LavaVignette then
        me.LavaPresentationActive, me.OnLava = nil, nil
        thread(EndLavaPresentation)
    end
    if ScreenAnchors.PoisonVignette then
        thread(EndStyxPoisonPresentation)
    end
end

-- Lo llama OwnRun.lua cuando el juego me da por muerto. true: no termines la fuga.
function OwnRun.StaysWatching(_, args)
    if finishing or watching or not SameRoom.FriendGoesOn() then
        return false
    end
    local me = CoopPlayers.GetHero(1)
    Begin(args)
    me.Health = 1
    HcoLog("Mori: miro a un amigo")
    PlaySound({ Name = "/SFX/Player Sounds/PlayerDeath" })
    CreateAnimation({ Name = "DeathDefianceShockwave", DestinationId = me.ObjectId })
    ZeroSuperMeter()
    StopSuper()
    ClearEffect({ Id = me.ObjectId, All = true })
    ClearHealthShroud()
    ClearScreen(me)
    return true
end

-- Mi personaje vuelve a verse y a moverse en ese lugar.
local function Appear(me)
    if watching.X then
        Teleport({ Id = me.ObjectId, OffsetX = watching.X, OffsetY = watching.Y })
    end
    SetColor({ Id = me.ObjectId, Color = { 255, 255, 255, 255 } })
    if watching.Entered then
        UnfreezePlayerUnit(FLAG)
    end
end

local function Finish(me)
    HcoLog("Nadie sigue en la fuga: termina la mia")
    local args = { AttackerName = watching.Killer, SourceWeapon = watching.Weapon }
    Appear(me)
    Clear()
    finishing = true
    me.Health = 0
    thread(KillHero, me, args)
end

-- friend: quien me revivio, o nil si fue el final de la pelea con Hades.
local function Revive(me, health, friend)
    HcoLog("Me revivieron")
    Appear(me)
    Clear()
    me.Health = math.max(1, math.floor(me.MaxHealth * (health or REVIVE_HEALTH)))
    thread(UpdateHealthUI, {})
    PlaySound({ Name = "/SFX/DeathDefianceActivate", Id = me.ObjectId })
    CreateAnimation({ Name = "DeathDefianceShockwave", DestinationId = me.ObjectId })
    SetPlayerInvulnerable("HcoRevive")
    thread(function()
        wait(SAFE_TIME)
        SetPlayerVulnerable("HcoRevive")
    end)
    if friend then
        thread(InCombatText, me.ObjectId, T("%s te revivió", friend.Name), 2.0, { PreDelay = 0.4, ShadowScaleX = 1.6 })
    end
end

-- La camara sigue al amigo que miro; si todavia no llego, se queda donde estaba (LocalView.lua).
local function Place(me)
    local here = GetLocation({ Id = me.ObjectId })
    if not here or not here.X then
        return
    end
    watching.HomeX, watching.HomeY = watching.HomeX or here.X, watching.HomeY or here.Y
    local friend = OwnRun.Watched()
    if friend then
        local at = GetLocation({ Id = friend.ObjectId })
        if at and at.X then
            watching.X, watching.Y = at.X, at.Y
        end
        watching.Away = true
        if math.abs(here.X - (watching.HomeX - FAR)) > 100 or math.abs(here.Y - watching.HomeY) > 100 then
            Teleport({ Id = me.ObjectId, OffsetX = watching.HomeX - FAR, OffsetY = watching.HomeY })
        end
    elseif watching.Away then
        watching.Away = false
        Teleport({ Id = me.ObjectId, OffsetX = watching.X or watching.HomeX, OffsetY = watching.Y or watching.HomeY })
    end
end

local function Hide(me)
    SetColor({ Id = me.ObjectId, Color = { 255, 255, 255, 0 } })
    Look.Remove(1, me.ObjectId)
end

-- Quien me revivio desde que miro, o nil.
local function WhoRevived()
    for _, friend in ipairs(Friends.All()) do
        local count = friend.Peer and friend.Peer.Revives
        if count then
            watching.Revives[friend] = watching.Revives[friend] or count
            if watching.Revives[friend] ~= count then
                return friend
            end
        end
    end
    return nil
end

-- En cada cuadro, despues de mover a los amigos.
function Spectator.Frame(now, dt, me)
    if not watching then
        if not CurrentRun[FLAG] or me.IsDead or finishing or not SameRoom.InRoom() then
            return
        end
        Begin() -- la partida se guardo mientras miraba
    end
    if me.IsDead then
        Clear()
        return
    end
    if dt <= 0 or not SameRoom.InRoom() or SameRoom.IsLeaving() then
        return
    end
    me.Health = 1
    if not watching.Hidden then
        watching.Hidden = true
        Hide(me)
    end
    if not watching.Entered then
        if not IsInputAllowed({}) then
            return -- todavia esta entrando a la sala
        end
        watching.Entered = true
        FreezePlayerUnit(FLAG, { DisableTray = false })
        Hide(me)
    end

    local friend = WhoRevived()
    if friend then
        watching.ReviveSince = watching.ReviveSince or now
        -- La fuente que sigue a cada jefe cura del todo.
        watching.Health = watching.Health or (SameRoom.IsAfterBoss(friend.Peer.Room) and 1 or REVIVE_HEALTH)
        if OwnRun.Watched() or now - watching.ReviveSince > 5 then
            Revive(me, watching.Health, friend)
            return
        end
    elseif SameRoom.Watched() then
        watching.LostSince = nil
    else
        watching.LostSince = watching.LostSince or now
        -- De alguno no se sabe nada: puede ser un corte de unos segundos.
        local lost = not Friends.Any() or Friends.Best(function(one) return not one.Peer end) ~= nil
        if now - watching.LostSince > (lost and FRIEND_LOST or FRIEND_ENDED) then
            Finish(me)
            return
        end
    end
    Place(me)
end

-- Texto grande y su aclaracion mientras miro.
function Spectator.Notice()
    local friend = watching and SameRoom.Watched()
    if not friend then
        return nil
    elseif not friend.Here then
        return T("Moriste. Esperando a %s", friend.Name)
    end
    return T("Moriste. Estás mirando a %s", friend.Name), SameRoom.IsAfterBoss(friend.Peer.Room) and T("Revives cuando tome de la fuente")
        or T("Puede revivirte con la bendición de un dios, o con la fuente después del jefe")
end

-- Mapa nuevo: mi personaje es otro y entra por la puerta.
function Spectator.Reset()
    finishing = false
    if watching then
        watching.Hidden, watching.Entered, watching.Away = false, false, false
        watching.X, watching.Y, watching.HomeX, watching.HomeY, watching.LostSince = nil, nil, nil, nil, nil
    end
end

-- Sin modo online no hay a quien mirar.
function Spectator.Stop()
    local me = CoopPlayers.GetHero(1)
    if watching and me and not me.IsDead then
        Finish(me)
    end
end

function Spectator.Install()
    local damage = Damage
    Damage = function(victim, args)
        if watching and victim == CoopPlayers.GetHero(1) or Friends.NumberOf(victim) then
            return -- el dano de cada uno lo decide su PC
        end
        return damage(victim, args)
    end
    -- Escondido puede quedar sobre lava o en una nube de veneno: no lo dana, pero el juego tenia toda la pantalla.
    for _, name in ipairs({ "CheckLavaPresentation", "CheckLavaSplashPresentation", "StyxPoisonApply" }) do
        local original = _G[name]
        _G[name] = function(...)
            if not watching then
                return original(...)
            end
        end
    end
    -- Mi personaje esta lejos y escondido: para el juego, estoy donde esta el que miro. Si no, no
    -- encuentra donde crear enemigos cerca mio y la pelea se traba.
    for _, name in ipairs({ "GetDistance", "NotifyOutsideDistance" }) do
        local original = _G[name]
        _G[name] = function(args)
            local hero = watching and args and OwnRun.Watched()
            if hero then
                local me, friend = CoopPlayers.GetHero(1).ObjectId, hero.ObjectId
                if me and (args.Id == me or args.DestinationId == me) then
                    args = ShallowCopyTable(args)
                    args.Id = args.Id == me and friend or args.Id
                    args.DestinationId = args.DestinationId == me and friend or args.DestinationId
                end
            end
            return original(args)
        end
    end
    -- Al tomar de la fuente que sigue a cada jefe reviven todos: no hay que elegirlo ni pagarlo.
    local heal = Heal
    Heal = function(victim, args, ...)
        if args and args.SourceName == "HealthFountain" and not watching and victim == CoopPlayers.GetHero(1)
            and SameRoom.IsAfterBoss(CurrentRun.CurrentRoom.Name) then
            for _, friend in ipairs(Friends.All()) do
                if friend.Peer and friend.Peer.InRun and friend.Peer.Dead then
                    HcoLog("Tomo de la fuente: revive el jugador " .. friend.Number)
                    SameRoom.Revive(friend)
                end
            end
        end
        return heal(victim, args, ...)
    end
    -- Si vencen a Hades (o los deja pasar en el 10mo escape), todos llegan al final.
    local hadesKill = HadesKillPresentation
    HadesKillPresentation = function(...)
        if watching then
            Revive(CoopPlayers.GetHero(1))
        end
        return hadesKill(...)
    end
    if BossIntroHades then
        local hadesIntro = BossIntroHades
        BossIntroHades = function(eventSource, args, ...)
            if watching and eventSource and eventSource.Encounter and eventSource.Encounter.Name == "BossHadesPeaceful" then
                Revive(CoopPlayers.GetHero(1))
            end
            return hadesIntro(eventSource, args, ...)
        end
    end
end

return Spectator
