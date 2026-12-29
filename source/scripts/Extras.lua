-- Hades co-op online. Licencia MIT.
-- Lo que puede haber de mas en una sala: la fuente de Caronte, la que compra bendiciones, el cofre con desafio, las
-- puertas de Caos y de Erebo, y el lugar para pescar. El juego lo sortea, y con cada PC sorteando por su cuenta uno
-- veia la fuente y el otro no. Aca lo sortea quien elige la sala, antes de salir, y los demas lo copian.
-- Viaja como un numero: la suma de las marcas de abajo. Las mismas que Session en protocol.h.

local KNOWN, SHOP = 1, 2
local KINDS = {
    { Bit = 4, Force = "ForceWellShop", Chance = "WellShopChanceSuccess", Eligible = "IsWellShopEligible", Needs = "WellShopRequirements" },
    { Bit = 8, Force = "ForceSellTraitShop", Chance = "SellTraitShopChanceSuccess", Eligible = "IsSellTraitShopEligible", Needs = "SellTraitShopRequirements" },
    { Bit = 16, Force = "ForceChallengeSwitch", Chance = "ChallengeChanceSuccess", Eligible = "IsChallengeSwitchEligible", Needs = "ChallengeSwitchRequirements" },
    { Bit = 32, Force = "ForceSecretDoor", Chance = "SecretChanceSuccess", Eligible = "IsSecretDoorEligible", Needs = "SecretDoorRequirements" },
    { Bit = 64, Force = "ForceShrinePointDoor", Chance = "ShrinePointDoorChanceSuccess", Eligible = "IsShrinePointDoorEligible", Needs = "ShrinePointDoorRequirements" },
    { Bit = 128, Force = "ForceFishing", Chance = "FishingPointChanceSuccess", Eligible = "IsFishingEligible", Needs = "FishingPointRequirements" },
}
-- De lo que pide cada cosa, lo que se desbloquea en la casa: eso es de cada partida y se respeta. El resto (cada
-- cuantas salas aparece, o que no sea la primera fuga) es parte del sorteo: si uno ve la fuente, la ven todos.
local UNLOCKS = { "RequiredCosmetics", "RequiredScreenViewed", "RequiredTextLines" }

local Extras = {}

local function Has(value, bit)
    return math.floor(value / bit) % 2 == 1
end

function Extras.HasShop(value)
    return value ~= nil and Has(value, KNOWN) and Has(value, SHOP)
end

-- fun ve la partida como va a estar al entrar a esa sala. No puede tener esperas adentro.
local function AsIfInside(room, fun)
    local run = CurrentRun
    local from, history, runDepth, biomeDepth = run.CurrentRoom, run.RoomHistory, run.RunDepthCache, run.BiomeDepthCache
    local visited = {}
    for number, before in ipairs(history or {}) do
        visited[number] = before
    end
    table.insert(visited, from)
    run.CurrentRoom, run.RoomHistory = room, visited
    local ok, result = pcall(function()
        run.RunDepthCache, run.BiomeDepthCache = GetRunDepth(run), GetBiomeDepth(run)
        return fun()
    end)
    run.CurrentRoom, run.RoomHistory, run.RunDepthCache, run.BiomeDepthCache = from, history, runDepth, biomeDepth
    if not ok then
        error(result, 0)
    end
    return result
end

-- Lo que va a haber en la sala que elegi.
function Extras.Choose(room)
    return AsIfInside(room, function()
        local value = KNOWN + (room.ChosenRewardType == "Shop" and SHOP or 0)
        for _, kind in ipairs(KINDS) do
            if _G[kind.Eligible](CurrentRun, kind.Bit ~= 16 and room or nil) then
                value = value + kind.Bit
            end
        end
        return value
    end)
end

local function Unlocked(room, kind)
    local needs = {}
    for _, key in ipairs(UNLOCKS) do
        needs[key] = (room[kind.Needs] or {})[key]
    end
    return IsGameStateEligible(CurrentRun, needs)
end

-- La sala queda con eso y nada mas, en todos los PC. Lo que la sala trae siempre no se quita.
function Extras.Apply(room, value)
    room.HcoExtras = value
    for _, kind in ipairs(KINDS) do
        if not Has(value, kind.Bit) then
            room[kind.Chance] = false
        elseif Unlocked(room, kind) then
            room[kind.Force] = true
        end
    end
end

-- Lo que hay en una sala, para contarle a los demas. 0: todavia no se sabe.
function Extras.Of(room)
    return room and room.HcoExtras or 0
end

-- withDice(motivo, fun, ...): corre fun con un azar que es igual en todos los PC, para que queden en el mismo lugar.
function Extras.Install(withDice)
    local spawn = HandleSecretSpawns
    HandleSecretSpawns = function(run, ...)
        withDice("extras", spawn, run, ...)
        local room = run.CurrentRoom
        if not room.HcoExtras then
            local value = KNOWN + (room.ChosenRewardType == "Shop" and SHOP or 0)
            for _, kind in ipairs(KINDS) do
                value = value + (room[kind.Force] and kind.Bit or 0)
            end
            room.HcoExtras = value
        end
    end
end

return Extras