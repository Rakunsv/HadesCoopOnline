-- Hades co-op online. Licencia MIT.
-- En cada PC solo cuenta la fuga de quien esta sentado ahi: sus puertas, sus recompensas y su
-- vida. Los amigos son personajes que se mueven y pelean, pero no eligen, no recogen y no traban nada.
-- Se ejecuta antes de que TN_CoopMod instale sus cambios, asi que ya toma estas versiones.

local Config = ModRequire "../TN_CoopMod/config.lua"
-- "Shared" es el reparto mas cercano al juego original. Va antes de cargar LootInterface.
Config.LootDelivery = "Shared"
-- El dano que recibe cada amigo se decide en su PC, no en el tuyo.
Config.Debug.P2GodMode = true

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local MorePlayers = ModRequire "MorePlayers.lua" -- antes que los que usan a los jugadores
local Friends = ModRequire "Friends.lua"
local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"
local Loot = ModRequire "../TN_CoopMod/loot/LootInterface.lua"
local RunHooks = ModRequire "../TN_CoopMod/hooks/RunHooks.lua"
local EnemyAiHooks = ModRequire "../TN_CoopMod/hooks/EnemyAiHooks.lua"
local FreezeHooks = ModRequire "../TN_CoopMod/hooks/FreezeHooks.lua"

-- Spectating: mori y algun amigo sigue. Lo mantiene al dia Spectator.lua.
local OwnRun = { Spectating = false }

-- A quien persigue un enemigo: al mas cercano de los que estan peleando en esta sala. Los personajes de los amigos
-- siempre existen, pero no deben perseguir a uno invisible.
function OwnRun.NearestHero(unit)
    local me = CoopPlayers.GetHero(1)
    local heroes = Friends.HeroesHere()
    if me and not me.IsDead and not (OwnRun.Spectating and heroes[1]) then
        table.insert(heroes, 1, me)
    end
    local nearest, best = heroes[1] or me, nil
    if heroes[2] and unit then
        for _, hero in ipairs(heroes) do
            local distance = GetDistance({ Id = hero.ObjectId, DestinationId = unit })
            if distance and (not best or distance < best) then
                nearest, best = hero, distance
            end
        end
    end
    return nearest
end
function EnemyAiHooks.getNearestHero(unit)
    return OwnRun.NearestHero(unit)
end

-- Los personajes que activan cosas por cercania. En la casa, solo el mio.
function CoopPlayers.GetUnits()
    local units = {}
    for number, hero in CoopPlayers.PlayersIterator() do
        local isHere = Friends.IsHere(number) and not CurrentDeathAreaRoom
        if number == 1 then
            isHere = not (OwnRun.Spectating and Friends.AnyHere())
        end
        if hero.ObjectId and isHere then
            table.insert(units, hero.ObjectId)
        end
    end
    return units
end

function CoopPlayers.GetAliveHeroes()
    local me = CoopPlayers.GetHero(1)
    if me and not me.IsDead then
        return { me }
    end
    return {}
end

function CoopPlayers.GetFirstAliveHero()
    return CoopPlayers.GetAliveHeroes()[1]
end

function CoopPlayers.HasAlivePlayers()
    return CoopPlayers.GetFirstAliveHero() ~= nil
end

local function AsMe(fun, ...)
    local me = CoopPlayers.GetHero(1)
    if not me or CurrentRun.Hero == me then
        return fun(...)
    end
    return HeroContext.RunWithHeroContextAwait(me, fun, ...)
end

Loot.OnUnlockedRewardedRoom = AsMe

function Loot.SpawnRoomReward(baseFun, eventSource, args)
    local room = CurrentRun.CurrentRoom
    local reward = room.ChangeReward or room.ChosenRewardType
    if OwnRun.Spectating and reward ~= "Shop" and reward ~= "Story" then
        HcoLog("Estoy muerto: esta sala no me da recompensa")
        return -- aunque me revivan ahora: esta sala la terminaron sin mi
    end
    -- El mod base apaga el iman de las recompensas para que no elijan jugador. Aqui no hace falta.
    local original = RoomData[room.Name]
    room.DisableRewardMagnetisim = original and original.DisableRewardMagnetisim or nil
    return AsMe(baseFun, eventSource, args)
end

function Loot.CanUseHeroLoot(_, hero)
    return Friends.NumberOf(hero) == nil
end

-- true si, en vez de terminar mi fuga, me quedo mirando a un amigo. La completa Spectator.lua.
function OwnRun.StaysWatching()
    return false
end

-- El personaje que sigue la camara mientras miro, o nil. La completa Spectator.lua.
function OwnRun.Watched()
    return nil
end

local originalKillHero = RunHooks.KillHeroHook
function RunHooks.KillHeroHook(baseFun, ...)
    local hero = CurrentRun.Hero
    if Friends.NumberOf(hero) then
        hero.Health = hero.MaxHealth
        return
    end
    if OwnRun.StaysWatching(...) then
        return
    end
    -- Tu muerte termina tu fuga, como en el juego original.
    for number, friend in CoopPlayers.AdditionalHeroesIterator() do
        friend.IsDead = true
        if friend.ObjectId and HcoHasUnit(friend.ObjectId) then
            MorePlayers.RemoveUnit(number)
        end
    end
    return originalKillHero(baseFun, ...)
end

-- Al morir, el mod base guarda a mi personaje dos veces. Al cargar esa partida usaba una copia y el juego la otra:
-- en la casa quedaba quieto, sin poder moverse. Se llama antes de que el mod base elija la suya.
function OwnRun.FixLoadedHero()
    local saved = CurrentRun and CurrentRun.CoopWorkaroundMainHero
    if saved then
        CurrentRun.Hero = saved
        HcoLog("Partida guardada al morir: uso un solo personaje")
    end
end

-- HadesCoopMod 0.4.3 descarta estos ataques cuando no apuntan al jugador 1, y con eso varios
-- enemigos y jefes pierden parte de sus ataques.
function EnemyAiHooks.DumbFireAttackWrapHook(baseFun, ...)
    return baseFun(...)
end

-- IsCombatEncounterActive del juego dice que no mientras haya un menu abierto: para los nuestros hace falta saberlo igual.
function OwnRun.IsFighting()
    local room = CurrentRun and CurrentRun.CurrentRoom
    if CurrentDeathAreaRoom ~= nil or not room or CurrentRun.Hero.IsDead then
        return false
    end
    local encounter, challenge = room.Encounter, room.ChallengeEncounter
    return room.AlwaysInCombat == true or (room.StartedChallengeEncounter and challenge ~= nil and not challenge.Completed) == true
        or (encounter ~= nil and encounter.EncounterType ~= "NonCombat" and encounter.InProgress and not encounter.Completed
            and not (encounter.DelayedStart and not encounter.StartTime)) == true
end

-- Tus menus y dialogos te detienen a ti, no a tus amigos.
function FreezeHooks.InitHooks() end

return OwnRun
