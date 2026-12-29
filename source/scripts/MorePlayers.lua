-- Hades co-op online. Licencia MIT.
-- El tercer y el cuarto personaje. TN_CoopMod esta hecho para dos: estos no entran en su lista ni en la partida
-- guardada, que sigue siendo como la de siempre. Se crean recien cuando ese amigo esta en mi misma sala, y los
-- mueve y dibuja lo mismo que al segundo (RemotePlayer.lua y Puppet.lua).

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local GameModifed = ModRequire "../TN_CoopMod/GameModifed.lua"
local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"
local HeroEx = ModRequire "../TN_CoopMod/HeroEx.lua"

local BASE, LAST = 2, 4 -- los que lleva TN_CoopMod, y el ultimo

local MorePlayers = {}

local heroes = {} -- por numero de jugador: 3 y 4

local baseGetHero, baseIsPlayerHero, basePlayerByHero = CoopPlayers.GetHero, CoopPlayers.IsPlayerHero, CoopPlayers.GetPlayerByHero
local baseInitCoopUnit = CoopPlayers.InitCoopUnit

local function IsExtra(hero)
    return hero ~= nil and (hero == heroes[3] or hero == heroes[4])
end

function CoopPlayers.GetHero(number)
    return heroes[number] or baseGetHero(number)
end

function CoopPlayers.IsPlayerHero(hero)
    return IsExtra(hero) or baseIsPlayerHero(hero)
end

-- El mod base usa este numero para repartir datos entre dos jugadores: los de mas comparten los del segundo, que
-- tampoco son mios. El numero de verdad lo da Friends.NumberOf.
function CoopPlayers.GetPlayerByHero(hero)
    return IsExtra(hero) and BASE or basePlayerByHero(hero)
end

local function Iterate(from)
    local number = from - 1
    return function()
        while number < LAST do
            number = number + 1
            local hero = CoopPlayers.GetHero(number)
            if hero then
                return number, hero
            end
        end
        return nil
    end
end

function CoopPlayers.PlayersIterator()
    return Iterate(1)
end

function CoopPlayers.AdditionalHeroesIterator()
    return Iterate(2)
end

local function InitExtra(number)
    local unit = HcoMakePlayer(number)
    if not unit then
        return false
    end
    local hero = heroes[number] or HeroEx.CreateFreshHero({
        keepsake = GameState.LastAwardTrait, assist = GameState.LastAssistTrait,
        weaponName = WeaponSets.HeroMeleeWeapons[1], weaponVariant = 1,
    })
    heroes[number] = hero
    CoopPlayers.PlayerUnitIdToHero[unit] = hero
    HeroContext.RunWithHeroContext(hero, GameModifed.SetupAdditional, CurrentRun, nil, hero, unit)
    SetUntargetable({ Id = unit })
    SetUnitProperty({ DestinationId = unit, Property = "FriendlyToPlayer", Value = true })
    return hero
end

function CoopPlayers.InitCoopUnit(number)
    if number > BASE then
        return InitExtra(number)
    end
    return baseInitCoopUnit(number)
end

function MorePlayers.RemoveUnit(number)
    if number > BASE then
        return HcoRemovePlayer(number)
    end
    return CoopRemovePlayerUnit(number)
end

-- Cada fuga empieza con personajes nuevos.
function MorePlayers.Install()
    local startNewRun = StartNewRun
    StartNewRun = function(...)
        heroes = {}
        return startNewRun(...)
    end
end

return MorePlayers