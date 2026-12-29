-- Hades co-op online. Licencia MIT.
-- Los efectos de los ataques de un amigo: lo que sus bendiciones y mejoras cambian en como se ven sus armas, y las
-- armas que se disparan solas, como los rayos de Zeus o la nube de Dioniso. Se ven, pero no hacen dano (Puppet.lua).
-- Que bendiciones tiene llega con su lista (Boons.lua); los cambios de cada una son los del juego.

local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"

local FriendEffects = {}

-- Van despues de las armas en la lista de Puppet.lua: tambien viajan como un numero.
FriendEffects.Weapons = {
    "LightningStrikeX", "LightningStrikeRetaliate", "LightningStrikeSecondary", "LightningStrikeCrit", "LightningStrikeImpact",
    "LightningDash", "LightningPerfectDash", "ChainLightning", "ZeusAttackBolt", "ZeusLegendaryWeapon", "ZeusAmmoWeapon",
    "ZeusDionysusCloudStrike", "ZeusReflectChainLightning", "ZeusShieldLoadAmmoStrike",
    "AthenaShoutWeapon", "AthenaShieldAuraBlast", "MagicShieldRetaliate", "LastStandMetaUpgradeShield", "LastStandReincarnateShield",
    "PoseidonSurfWeapon", "PoseidonCollisionBlast", "PoseidonAphroditeTouchWeapon", "WaterBlastDash",
    "ArtemisShoutWeapon", "ArtemisMaxShoutWeapon", "ArtemisAmmoWeapon", "ArtemisLegendary", "CritVulnerabilityWeapon",
    "AphroditeShoutWeapon", "AphroditeSuperCharm", "AphroditeMaxSuperCharm", "AreaWeakenAphrodite",
    "AresSurgeWeapon", "AresRetaliate",
    "DionysusShoutWeapon", "DionysusAmmoWeapon", "DionysusPlagueWeapon",
    "DemeterSuper", "DemeterMaxSuper", "DemeterAmmoWind", "DemeterMaxChill", "DemeterWorldChill", "DemeterChillKill", "ChillRetaliate",
    "HadesShoutWeapon", "RushRuptureWeapon", "CollisionTouchWeapon",
    "ConsecrationField", "SwordThrustWave", "SwordNovaWave", "SwordParryRecall", "FistNovaWave", "FistWeaponLandAreaAttack",
    "FistDetonationWeapon", "SpearThrowImmolation", "EmptyClipBlast", "ShieldCatchBlast", "ChaosShieldThrow", "BowAreaRepulse",
    "GunBombWeapon", "GunBombImmolation", "GunSlowWeapon", "GunVulnerabilityWeapon",
    "NPC_Achilles_01_Assist", "NPC_Patroclus_01_Assist", "NPC_Sisyphus_01_Assist",
}

-- Llamados que duran mientras queda energia. Draw: solo su animacion, porque el arma mueve al personaje; Blast es lo que
-- va soltando. Effects: lo que hay que quitarle al terminar.
FriendEffects.Lasting = {
    PoseidonSurfWeapon = { Draw = true, Blast = "WaterBlastRam" },
    AresSurgeWeapon = { Draw = true },
    AthenaShoutWeapon = { Effects = { "MagicShieldShoutInvincible", "MagicShieldShout", "MagicShieldShoutReflection" } },
    HadesShoutWeapon = { Effects = { "HadesShieldShoutInvincible", "HadesShieldShout", "HadesShieldShoutSpeed" } },
}

-- Un arma que el juego trae y no usa: dispara lo que deja el dash de cada dios, sin mover al personaje.
FriendEffects.CARRIER = "AphroditeWalkingRetaliate"

-- Lo que se ve de un arma. Lo demas (cuanto tarda en cargar, municion, controles) aqui no hace falta.
local function IsWeaponLook(name)
    return name == "AddOnFire" or name == "Scatter" or name == "Spread" or name == "BarrelLength"
        or ((name:find("Fx") or name:find("Graphic") or name:find("Animation") or name:find("Projectile"))
            and not name:find("^AimLine") and not name:find("^TargetReticle")) or false
end

local HIDDEN = { AffectsSelf = true, AffectsEnemies = true, AffectsFriends = true, ImpactVelocity = true, ImpactVelocityCap = true,
    CriticalHitChance = true, AddControlOnDeath = true, TriggerEffect = true, ConsumeTriggerEffect = true, VacuumStrength = true }
local function IsProjectileLook(name)
    return not HIDDEN[name] and (not name:find("^Damage") or name:find("^DamageRadius") ~= nil)
end

local function Add(changes, weapon, change)
    if (change.LegalWeapon and change.LegalWeapon ~= weapon) or (change.LegalWeapons and not Contains(change.LegalWeapons, weapon)) then
        return
    end
    changes[weapon] = changes[weapon] or {}
    table.insert(changes[weapon], change)
    if not change.ExcludeLinked then
        for _, linked in pairs(WeaponSets.LinkedWeaponUpgrades[weapon] or {}) do
            Add(changes, linked, change)
        end
    end
end

local function AddAll(changes, list, has)
    for _, change in ipairs(list or {}) do
        local value = change.ChangeValue
        local looks = (change.WeaponProperty and IsWeaponLook(change.WeaponProperty))
            or (change.ProjectileProperty and IsProjectileLook(change.ProjectileProperty))
        if looks and value ~= nil and type(value) ~= "table" and (not change.TraitName or has[change.TraitName]) then
            for _, weapon in pairs(change.WeaponNames or { change.WeaponName }) do
                Add(changes, weapon, change)
            end
        end
    end
end

function FriendEffects.Signature(boons)
    local parts = {}
    for _, boon in ipairs(boons or {}) do
        table.insert(parts, boon.Name .. (boon.Rarity or ""))
    end
    return table.concat(parts, ",")
end

-- Por arma, los cambios que le hacen esas bendiciones y las que ya tiene puestas ese personaje: su aspecto.
function FriendEffects.Changes(friend, boons)
    local changes, has = {}, {}
    for _, trait in pairs(friend.Traits or {}) do
        has[trait.Name] = true
    end
    local new = {}
    for _, boon in ipairs(boons) do
        if not has[boon.Name] then
            has[boon.Name] = true
            table.insert(new, boon)
        end
    end
    for _, trait in pairs(friend.Traits or {}) do
        AddAll(changes, trait.PropertyChanges, has)
    end
    HeroContext.RunWithHeroContext(friend, function()
        for _, boon in ipairs(new) do
            -- Con datos raros de una sola, las demas se ven igual.
            local ok, data = pcall(GetProcessedTraitData, { Unit = friend, TraitName = boon.Name, Rarity = boon.Rarity or "Common" })
            if ok and data then
                AddAll(changes, data.PropertyChanges, has)
            end
        end
    end)
    return changes
end

function FriendEffects.Apply(changes, unit, weapon)
    for _, change in ipairs(changes and changes[weapon] or {}) do
        if change.WeaponProperty then
            SetWeaponProperty({ WeaponName = weapon, DestinationId = unit, Property = change.WeaponProperty,
                Value = change.ChangeValue, ValueChangeType = change.ChangeType })
        else
            SetProjectileProperty({ WeaponName = weapon, ProjectileName = change.ProjectileName, ExcludeProjectileName = change.ExcludeProjectileName,
                DestinationId = unit, Property = change.ProjectileProperty, Value = change.ChangeValue, ValueChangeType = change.ChangeType })
        end
    end
end

return FriendEffects