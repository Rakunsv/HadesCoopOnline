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
    "NPC_Bouldy_01_Assist", "NPC_Dusa_01_Assist", "NPC_Skelly_01_Assist", "NPC_Thanatos_01_Assist", "NPC_FurySister_01_Assist",
    "ArtemisSupportingFireWeapon", "PoseidonShieldLoadAmmoStrike", "AthenaShieldLoadAmmoStrike",
    "ArtemisShieldLoadAmmoStrike", "AphroditeShieldLoadAmmoStrike", "AresShieldLoadAmmoStrike",
    "DionysusShieldLoadAmmoStrike", "DemeterShieldLoadAmmoStrike", "AresCurseRetaliate",
    "DionysusLobWeapon", "DemeterRangedWeapon", "ZeusRangedWeapon", "ArtemisMarkWeapon",
    "ShieldThrowProjectileBonus", "ShieldThrowProjectileReturning",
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
local engineWeapons = { [FriendEffects.CARRIER] = true }
for _, name in ipairs(FriendEffects.Weapons) do engineWeapons[name] = true end
function FriendEffects.HasWeapon(name)
    return WeaponData and WeaponData[name] ~= nil or engineWeapons[name] == true
end

-- Identificadores reservados al final del rango de acciones. Nunca se recibe un nombre de la red.
FriendEffects.Impacts = {
    { Id = 2000, Projectile = "DionysusLobProjectile", Animation = "DionysusCloudB", End = "DionysusCloudBEnd", Duration = 5 },
    { Id = 1999, Projectile = "DionysusProjectile", Animation = "DionysusCloudB", End = "DionysusCloudBEnd", Duration = 5 },
    { Id = 1998, Projectile = "AimedInstantProjectile", Animation = "ZagGrenadeExplosionBase" },
    { Id = 1997, Projectile = "DemeterRushProjectile", Animation = "DemeterSpinIn" },
    { Id = 1996, Projectile = "GuanYuFireworksSpawner", Animation = "GuanYuFirecrackers" },
    { Id = 1995, Projectile = "ShieldThrow", Animation = "MineExplosionFadeDecalGunTrait" },
    { Id = 1994, Projectile = "SpearWeaponThrow", Animation = "SpearReturnPoint", Duration = 8, Key = "spear" },
}
FriendEffects.FirstImpact = 1994

-- Lo que se ve de un arma. Lo demas (cuanto tarda en cargar, municion, controles) aqui no hace falta.
local function IsWeaponLook(name)
    if name:find("^AimLine") or name:find("^TargetReticle") or name:find("^ChargeTime") or name:find("^Cooldown")
        or name:find("^Reload") or name:find("^SelfVelocity") or name:find("^Control") or name:find("^Ammo") then
        return false
    end
    return name == "AddOnFire" or name == "Scatter" or name == "Spread" or name == "BarrelLength"
        or name == "AttachToOwner" or name == "FireFromTarget" or name == "FullyAutomatic"
        or (name:find("Fx") or name:find("Graphic") or name:find("Animation") or name:find("Projectile")
            or name:find("Burst") or name:find("Bounce") or name:find("Radius") or name:find("Scale")
            or name:find("Angle") or name:find("Offset") or name:find("Interval") or name:find("Spacing")
            or name:find("Return") or name:find("Detonate") or name:find("Fuse")) ~= nil
end

local dynamicCache

-- Lua compara cadenas segun la configuracion regional. Los numeros que viajan usan el orden de bytes.
local function WeaponNameBefore(a, b)
    for i = 1, math.min(#a, #b) do
        local x, y = a:byte(i), b:byte(i)
        if x ~= y then
            return x < y
        end
    end
    return #a < #b
end

-- Todas las armas de jugador, bendiciones, duos, martillos, llamados y companeros que existan en WeaponData/TraitData.
function FriendEffects.DynamicWeapons()
    if dynamicCache then
        return dynamicCache
    end
    local seen, enemyWeapons = {}, {}
    for _, set in pairs(WeaponSets or {}) do
        if type(set) == "table" then
            for _, w in pairs(set) do
                if type(w) == "string" and EnemyData and EnemyData[w] then
                    enemyWeapons[w] = true
                end
            end
        end
    end
    for _, data in pairs(EnemyData or {}) do
        if type(data) == "table" and type(data.WeaponOptions) == "table" then
            for _, w in ipairs(data.WeaponOptions) do
                enemyWeapons[w] = true
            end
        end
    end
    local function Consider(name)
        if type(name) == "string" and name ~= "" and not seen[name] and not enemyWeapons[name] then
            local wd = WeaponData and WeaponData[name]
            if wd and not wd.IsEnemyWeapon then
                seen[name] = true
            end
        end
    end
    for _, trait in pairs(TraitData or {}) do
        if type(trait) == "table" then
            Consider(trait.WeaponName)
            for _, change in ipairs(trait.PropertyChanges or {}) do
                Consider(change.WeaponName)
                if type(change.WeaponNames) == "table" then
                    for _, w in pairs(change.WeaponNames) do
                        Consider(w)
                    end
                end
            end
            if type(trait.AddOnFireWeapons) == "table" then
                for _, w in pairs(trait.AddOnFireWeapons) do
                    Consider(w)
                end
            end
        end
    end
    for name, wd in pairs(WeaponData or {}) do
        if type(name) == "string" and type(wd) == "table" and not wd.IsEnemyWeapon and not enemyWeapons[name] then
            if name:find("_Assist$") or name:find("^Sword") or name:find("^Spear") or name:find("^Shield")
                or name:find("^Bow") or name:find("^Fist") or name:find("^Gun") or name:find("^Sniper")
                or name:find("^Zeus") or name:find("^Poseidon") or name:find("^Athena") or name:find("^Aphrodite")
                or name:find("^Artemis") or name:find("^Ares") or name:find("^Dionysus") or name:find("^Demeter")
                or name:find("^Hermes") or name:find("^Hades") or name:find("^Lightning") or name:find("^Ranged") then
                seen[name] = true
            end
        end
    end
    dynamicCache = {}
    for name in pairs(seen) do
        table.insert(dynamicCache, name)
    end
    table.sort(dynamicCache, WeaponNameBefore)
    return dynamicCache
end

local HIDDEN = { AffectsSelf = true, AffectsEnemies = true, AffectsFriends = true, ImpactVelocity = true, ImpactVelocityCap = true,
    CriticalHitChance = true, AddControlOnDeath = true, AddControlOnDeath2 = true, TriggerEffect = true, ConsumeTriggerEffect = true, VacuumStrength = true }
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
        if looks and (type(value) == "string" or type(value) == "boolean" or (type(value) == "number" and value == value and math.abs(value) < math.huge)) and (not change.TraitName or has[change.TraitName]) then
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
            if ok and data and data.PropertyChanges then
                AddAll(changes, data.PropertyChanges, has)
            elseif TraitData and TraitData[boon.Name] and TraitData[boon.Name].PropertyChanges then
                AddAll(changes, TraitData[boon.Name].PropertyChanges, has)
            end
        end
    end)
    return changes
end

function FriendEffects.Apply(changes, unit, weapon)
    if not unit or not HcoHasUnit(unit) or not FriendEffects.HasWeapon(weapon) then return end
    for _, change in ipairs(changes and changes[weapon] or {}) do
        if type(change.WeaponProperty) == "string" then
            SetWeaponProperty({ WeaponName = weapon, DestinationId = unit, Property = change.WeaponProperty,
                Value = change.ChangeValue, ValueChangeType = change.ChangeType })
        elseif type(change.ProjectileProperty) == "string"
            and (change.ProjectileName == nil or type(change.ProjectileName) == "string")
            and (change.ExcludeProjectileName == nil or type(change.ExcludeProjectileName) == "string") then
            SetProjectileProperty({ WeaponName = weapon, ProjectileName = change.ProjectileName, ExcludeProjectileName = change.ExcludeProjectileName,
                DestinationId = unit, Property = change.ProjectileProperty, Value = change.ChangeValue, ValueChangeType = change.ChangeType })
        end
    end
end

return FriendEffects