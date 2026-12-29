-- Hades co-op online. Licencia MIT.
-- Ataques, dash y arma de cada amigo. Aqui solo se ven: no hacen dano, no activan bendiciones y no
-- sueltan nada. Lo que de verdad golpea lo decide el PC de cada jugador.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"
local HeroEx = ModRequire "../TN_CoopMod/HeroEx.lua"
local Friends = ModRequire "Friends.lua"
local FriendEffects = ModRequire "FriendEffects.lua"
local Dash = ModRequire "Dash.lua"

-- Los mismos numeros que ActionKind en protocol.h
local CHARGE, FIRE, CANCEL, DASH, EFFECT, EFFECT_AT = 1, 2, 3, 4, 5, 6

-- Por la red viaja la posicion en esta lista, nunca un nombre. Cambiarla obliga a subir
-- kLobbyVersion en steam_net.h.
local GROUPS = {
    { Main = "SwordWeapon", "SwordWeapon", "SwordWeapon2", "SwordWeapon3", "SwordParry", "SwordWeaponDash" },
    { Main = "SpearWeapon", "SpearWeapon", "SpearWeapon2", "SpearWeapon3", "SpearWeaponSpin", "SpearWeaponSpin2",
        "SpearWeaponSpin3", "SpearWeaponThrow", "SpearWeaponDash", "SpearWeaponThrowReturn", "SpearRushWeapon" },
    { Main = "ShieldWeapon", "ShieldWeapon", "ShieldWeaponRush", "ShieldThrow", "ShieldWeaponDash", "ShieldThrowDash" },
    { Main = "BowWeapon", "BowWeapon", "BowSplitShot", "BowWeaponDash", "BowWeapon2" },
    { Main = "FistWeapon", "FistWeapon", "FistWeapon2", "FistWeapon3", "FistWeapon4", "FistWeapon5",
        "FistWeaponSpecial", "FistWeaponDash", "FistWeaponSpecialDash" },
    { Main = "GunWeapon", "GunWeapon", "GunGrenadeToss", "GunWeaponDash", "SniperGunWeapon", "SniperGunWeaponDash" },
    { "RangedWeapon", "RushWeapon", "RamWeapon" },
}
local WEAPONS, NUMBER, OWNER = {}, {}, {}
for _, group in ipairs(GROUPS) do
    for _, name in ipairs(group) do
        table.insert(WEAPONS, name)
        NUMBER[name] = #WEAPONS
        OWNER[name] = group.Main
    end
end
local EFFECTS = {} -- las que se disparan solas
for _, name in ipairs(FriendEffects.Weapons) do
    if not NUMBER[name] then
        table.insert(WEAPONS, name)
        NUMBER[name] = #WEAPONS
        EFFECTS[name] = true
    end
end

-- Mueven al personaje: la posicion ya llega por la red, asi que solo se muestra la animacion.
local DASHES = { RushWeapon = true, RamWeapon = true, SpearRushWeapon = true }
local USES_AMMO = { RangedWeapon = true, GunWeapon = true, GunWeaponDash = true, SniperGunWeapon = true, SniperGunWeaponDash = true }

-- Caen donde se apunto. Las demas salen derecho.
local THROWN = { RangedWeapon = true, GunGrenadeToss = true }

-- El amigo ya cargo, apunto y recargo en su PC: aqui el ataque sale en el acto y derecho.
local WEAPON_CHANGES = {
    ChargeTime = 0, MinChargeToFire = 0, FireOnRelease = false, Cooldown = 0, ReloadTime = 0,
    SelfVelocity = 0, AutoLock = false, ShowFreeAimLine = false, IgnoreOwnerAttackDisabled = true,
}
local PROJECTILE_CHANGES = { AffectsEnemies = false, DamageLow = 0, DamageHigh = 0, ImpactVelocity = 0 }

local CHARGE_TIME, FIRE_TIME, DASH_TIME = 1.5, 0.35, 0.22 -- cuanto manda la animacion sobre caminar
local HOLD_ANGLE_TIME = 0.06
local NATIVE_WAIT = 0.1
local AIM_DISTANCE, FARTHEST_AIM = 400, 2000
local EFFECT_TIME, EFFECT_LIMIT = 0.1, 4 -- cuantos efectos de la misma arma se cuentan en ese tiempo
local LASTING_EVERY, LASTING_TIME, BLAST_EVERY = 0.2, 0.5, 0.25
local RUNNING_SPEED = 450
local MAX_ERRORS = 5

local Puppet = {}

local errors = 0
-- Por numero de jugador. Se vacia con cada personaje nuevo:
--   Ready       ya tiene las armas preparadas      Shown     arma y aspecto que tiene puestos
--   Aim         punto invisible hacia donde ataca   Pending   ataque pedido, a la espera de que el juego lo haga
--   Busy        { Kind, From, Until, Angle }        Sound     ultima arma que sono: puede tener un sonido continuo
--   DashColor   el color de su dash, o nil si lo veo como en el juego
--   Boons       la lista de sus bendiciones si se ven sus efectos, o nil
--   Applied     las que ya estan puestas en sus armas   Changes   lo que le hacen a cada arma
--   Equipped    armas de efectos ya preparadas          Lasting   { Weapon, Until, Blast } del llamado que esta usando
local puppets = {}
local failures = {}
local myWeapon, myAspect, nextWeaponCheck = 0, 0, nil
local recent = {} -- por arma de efecto, { Since, Count }
local lasting -- el llamado que estoy usando: { Weapon, Next }

function Puppet.ResetStats()
    Puppet.Stats = { Actions = 0, Native = 0, Drawn = 0, Ignored = 0, Effects = 0 }
end
Puppet.ResetStats()

-- Un error del mod no debe cerrar el juego.
local function Safe(fun, ...)
    if errors >= MAX_ERRORS then
        return
    end
    local ok, message = pcall(fun, ...)
    if not ok then
        errors = errors + 1
        HcoLog("ERROR: " .. tostring(message))
    end
end

local function Of(number)
    puppets[number] = puppets[number] or {}
    return puppets[number]
end

local function IsFriend(hero)
    return Friends.NumberOf(hero) ~= nil
end

local function IsFriendUnit(id)
    return Friends.NumberOfUnit(id) ~= nil
end

------------------------------------------------------------------- Lo que hago yo

local function Record(kind, args)
    local me, owner = CoopPlayers.GetHero(1), args.OwnerTable
    local number = NUMBER[args.name]
    if not number or not me or not owner or IsFriend(owner) or owner.ObjectId ~= me.ObjectId then
        return
    end
    if DASHES[args.name] then
        if kind ~= FIRE then
            return
        end
        kind = DASH
    end
    local at = GetLocation({ Id = me.ObjectId })
    if at and at.X then
        HcoAction(kind, number, GetAngle({ Id = me.ObjectId }) or 0, tonumber(args.TargetX) or at.X, tonumber(args.TargetY) or at.Y)
    end
end

-- Un arma que disparo una bendicion mia. Con muchos golpes a la vez se mandan solo los primeros.
local function RecordEffect(args)
    local me, name = CoopPlayers.GetHero(1), args.Weapon
    if not EFFECTS[name] or not me or not me.ObjectId or args.Id ~= me.ObjectId then
        return
    end
    local now, burst = HcoTime(), recent[name]
    if not burst or now - burst.Since > EFFECT_TIME then
        burst = { Since = now, Count = 0 }
        recent[name] = burst
    end
    burst.Count = burst.Count + 1
    local at = burst.Count <= EFFECT_LIMIT and GetLocation({ Id = args.DestinationId or me.ObjectId })
    if at and at.X then
        HcoAction(args.FireFromTarget and EFFECT_AT or EFFECT, NUMBER[name], GetAngle({ Id = me.ObjectId }) or 0, at.X, at.Y)
        if FriendEffects.Lasting[name] then
            lasting = { Weapon = name, Next = now + LASTING_EVERY }
        end
    end
end

-- Mientras dura el llamado se repite el aviso: cuando deja de llegar, termino.
local function KeepLasting(hero)
    local now = HcoTime()
    if not hero.SuperActive then
        lasting = nil
    elseif now >= lasting.Next then
        lasting.Next = now + LASTING_EVERY
        local at = GetLocation({ Id = hero.ObjectId })
        HcoAction(EFFECT, NUMBER[lasting.Weapon], GetAngle({ Id = hero.ObjectId }) or 0, at.X, at.Y)
    end
end

-- Numero de mi arma principal y de su aspecto. No hace falta mirarlo en cada cuadro.
function Puppet.MyWeapon(hero, time)
    if lasting then
        KeepLasting(hero)
    end
    if nextWeaponCheck and time < nextWeaponCheck and time > nextWeaponCheck - 5 then
        return myWeapon, myAspect
    end
    nextWeaponCheck = time + 0.25
    myWeapon, myAspect = 0, 0
    local name = hero.Weapons and HeroEx.GetWeapon(hero)
    if name then
        for number, weapon in ipairs(WeaponSets.HeroMeleeWeapons) do
            if weapon == name then
                myWeapon = number
            end
        end
        if hero.TraitDictionary and WeaponUpgradeData[name] then
            local _, aspect = HeroEx.GetHeroWeaponFull(hero)
            myAspect = aspect or 0
        end
    end
    return myWeapon, myAspect
end

------------------------------------------------------------------- Lo que hace cada amigo

local function Value(unit, weapon, property)
    local value = GetWeaponDataValue({ Id = unit, WeaponName = weapon, Property = property })
    if type(value) == "string" and value ~= "" and value ~= "null" then
        return value
    end
end

local function PlaySounds(puppet, friend, weapon, kind)
    local data = GetWeaponData(friend, weapon)
    if not data or not data.Sounds then
        return
    end
    puppet.Sound = weapon
    if kind == CHARGE then
        DoWeaponSounds(data.Sounds.ChargeSounds, friend, data)
        return
    end
    local sounds = data.Sounds.FireSounds
    if sounds then
        DoWeaponSounds(sounds.ImperfectChargeSounds, friend, data)
        DoWeaponSounds(sounds, friend, data)
    end
    StopWeaponSounds("Fired", data.Sounds, friend)
end

-- No llega el aviso de que solto el boton: al terminar la accion se cortan los sonidos
-- continuos, como el del arco al tensarse.
local function StopSounds(puppet, friend)
    local data = puppet.Sound and GetWeaponData(friend, puppet.Sound)
    puppet.Sound = nil
    if data and data.Sounds then
        StopWeaponSounds("ChargeCancel", data.Sounds, friend)
        StopWeaponSounds("TriggerRelease", data.Sounds, friend)
    end
end

-- Aqui no golpea, no empuja y sale en el acto. Lo que suelta al caer, tampoco.
local function MakeHarmless(unit, weapon)
    for property, value in pairs(WEAPON_CHANGES) do
        SetWeaponProperty({ WeaponName = weapon, DestinationId = unit, Property = property, Value = value })
    end
    for property, value in pairs(PROJECTILE_CHANGES) do
        SetProjectileProperty({ WeaponName = weapon, DestinationId = unit, Property = property, Value = value })
    end
end

-- Dispara un arma de efectos desde el personaje, o desde el lugar mismo.
local function Launch(puppet, friend, weapon, x, y, fromTarget, projectile)
    local unit = friend.ObjectId
    puppet.Equipped = puppet.Equipped or {}
    if not puppet.Equipped[weapon] then
        puppet.Equipped[weapon] = true
        EquipWeapon({ Name = weapon, DestinationId = unit })
        if WeaponData[weapon] and WeaponData[weapon].Binks then
            PreLoadBinks({ Names = WeaponData[weapon].Binks })
        end
        FriendEffects.Apply(puppet.Changes, unit, weapon)
        MakeHarmless(unit, weapon)
    end
    if projectile then
        SetWeaponProperty({ WeaponName = weapon, DestinationId = unit, Property = "Projectile", Value = projectile, ValueChangeType = "Absolute" })
        for _, change in ipairs(puppet.Changes and puppet.Changes.RushWeapon or {}) do
            if change.ProjectileProperty then
                SetProjectileProperty({ WeaponName = weapon, ProjectileName = change.ProjectileName, DestinationId = unit,
                    Property = change.ProjectileProperty, Value = change.ChangeValue, ValueChangeType = change.ChangeType })
            end
        end
        MakeHarmless(unit, weapon)
    end
    Teleport({ Id = puppet.Aim, OffsetX = x, OffsetY = y })
    FireWeaponFromUnit({ Weapon = weapon, Id = unit, DestinationId = puppet.Aim, FireFromTarget = fromTarget, AutoEquip = true })
    Puppet.Stats.Effects = Puppet.Stats.Effects + 1
end

local function Draw(puppet, friend, weapon, angle)
    local unit = friend.ObjectId
    local animation, effect = Value(unit, weapon, "FireGraphic"), Value(unit, weapon, "FireFx")
    if weapon == "RushWeapon" and puppet.DashColor then
        animation = Dash.Colored(animation, puppet.DashColor) or animation
        effect = Dash.Colored(effect, puppet.DashColor) or effect
    end
    if animation then
        SetAnimation({ DestinationId = unit, Name = animation })
    end
    if effect then
        CreateAnimation({ DestinationId = unit, Name = effect, Angle = angle })
    end
    if weapon == "RushWeapon" and puppet.Changes and puppet.Aim then
        local left = Value(unit, weapon, "Projectile")
        if left and left ~= weapon then
            local at, offset = GetLocation({ Id = unit }), CalcOffset(math.rad(angle), AIM_DISTANCE)
            Launch(puppet, friend, FriendEffects.CARRIER, at.X + offset.X, at.Y + offset.Y, false, left)
        end
    end
    PlaySounds(puppet, friend, weapon, FIRE)
    Puppet.Stats.Drawn = Puppet.Stats.Drawn + 1
end

local function WeaponNames(friend)
    local names = { "RangedWeapon" }
    for _, group in ipairs(GROUPS) do
        if group.Main and friend.Weapons[group.Main] then
            for _, name in ipairs(group) do
                table.insert(names, name)
            end
        end
    end
    return names
end

local function Prepare(puppet, friend)
    local unit = friend.ObjectId
    for _, name in ipairs(WeaponNames(friend)) do
        MakeHarmless(unit, name)
    end
    -- En su PC ya choco con lo que tenia que chocar.
    SetUnitProperty({ DestinationId = unit, Property = "CollideWithUnits", Value = false })
    SetUnitProperty({ DestinationId = unit, Property = "CollideWithObstacles", Value = false })
    if not puppet.Aim then
        puppet.Aim = SpawnObstacle({ Name = "BlankObstacle", Group = "FX_Terrain", DestinationId = unit })
    end
end

-- Como EquipPlayerWeapon, pero sin marcar el arma como usada o desbloqueada en tu partida.
local function Equip(friend, name)
    local unit = friend.ObjectId
    EquipWeapon({ Name = name, DestinationId = unit, LoadPackages = not GameData.MissingPackages[name] })
    for _, linked in ipairs(WeaponSets.HeroWeaponSets[name] or {}) do
        EquipWeapon({ Name = linked, DestinationId = unit })
    end
    local remove = {}
    for _, other in ipairs(WeaponSets.HeroMeleeWeapons) do
        if other ~= name and friend.Weapons[other] then
            friend.Weapons[other] = nil
            if WeaponData[other].SecondaryWeapon then
                friend.Weapons[WeaponData[other].SecondaryWeapon] = nil
            end
            table.insert(remove, other)
            for _, linked in ipairs(WeaponSets.HeroWeaponSets[other] or {}) do
                table.insert(remove, linked)
            end
        end
    end
    if #remove > 0 then
        UnequipWeapon({ DestinationId = unit, Names = remove, UnloadPackages = false })
    end
    friend.Weapons[name] = true
    if WeaponData[name].SecondaryWeapon then
        friend.Weapons[WeaponData[name].SecondaryWeapon] = true
    end
    local data = GetWeaponData(friend, name)
    if data and data.WeaponBinks then
        PreLoadBinks({ Names = data.WeaponBinks, Cache = "WeaponCache" })
    end
end

-- Le pone a sus armas lo que cambian sus bendiciones. Algunos cambios no se pueden deshacer: si ya tenia otras, se
-- le dan las armas de nuevo.
local function ShowBoons(puppet, friend, signature)
    local unit = friend.ObjectId
    if puppet.Applied then
        local names = WeaponNames(friend)
        table.insert(names, "RushWeapon")
        for name in pairs(puppet.Equipped or {}) do
            table.insert(names, name)
        end
        UnequipWeapon({ DestinationId = unit, Names = names, UnloadPackages = false })
        puppet.Equipped = nil
        EquipWeapon({ Name = "RangedWeapon", DestinationId = unit })
        EquipWeapon({ Name = "RushWeapon", DestinationId = unit })
        for name in pairs(friend.Weapons) do
            if WeaponSets.HeroWeaponSets[name] then
                Equip(friend, name)
            end
        end
    end
    puppet.Applied = signature ~= "" and signature or nil
    puppet.Changes = FriendEffects.Changes(friend, puppet.Boons or {})
    for weapon in pairs(puppet.Changes) do
        if weapon == "RushWeapon" or weapon == "RangedWeapon" or (NUMBER[weapon] and not EFFECTS[weapon]) then
            FriendEffects.Apply(puppet.Changes, unit, weapon)
        end
    end
end

-- El aspecto cambia como se ve el arma. El mod base les pone a todos el que uso yo.
local function SetAspect(friend, weapon, aspect)
    local options = WeaponUpgradeData[weapon]
    if not options or not options[aspect] then
        return
    end
    local wanted = options[aspect].TraitName
    -- Agregar un aspecto deja anotaciones en la partida, que son solo para lo que elijo yo.
    local room = CurrentRun.CurrentRoom or {}
    local lastPicked, slot, taken = GameState.LastPickedTraitName, room.AcquiredSlot, GameState.TraitsTaken
    local takenBefore = taken and wanted and taken[wanted]
    local quests, achievements = CheckQuestStatus, CheckProgressAchievements
    CheckQuestStatus, CheckProgressAchievements = function() end, function() end
    HeroContext.RunWithHeroContext(friend, function()
        Safe(function()
            UpdateHeroTraitDictionary()
            for _, option in pairs(options) do
                local name = option.TraitName
                if name and name ~= wanted and friend.TraitDictionary[name] then
                    RemoveTrait(friend, name, { SkipUIUpdate = true })
                end
            end
            UpdateHeroTraitDictionary()
            if wanted and not friend.TraitDictionary[wanted] then
                AddTraitToHero({ TraitName = wanted, Rarity = "Common", SkipUIUpdate = true, SkipNewTraitHighlight = true, SkipPriorityTray = true })
                UpdateHeroTraitDictionary()
            end
        end)
    end)
    CheckQuestStatus, CheckProgressAchievements = quests, achievements
    GameState.LastPickedTraitName, room.AcquiredSlot = lastPicked, slot
    if taken and wanted then
        taken[wanted] = takenBefore
    end
    local data = GetWeaponData(friend, weapon)
    if data and data.WeaponBinks then
        PreLoadBinks({ Names = data.WeaponBinks, Cache = "WeaponCache" })
    end
end

-- Se crea un personaje nuevo en cada sala.
function Puppet.Reset(number)
    puppets[number] = nil
end

function Puppet.SetDashColor(number, color)
    Of(number).DashColor = color
end

-- boons: la lista de sus bendiciones, o nil si no se quieren ver sus efectos.
function Puppet.Sync(number, friend, weapon, aspect, boons)
    local puppet, name = Of(number), WeaponSets.HeroMeleeWeapons[weapon]
    if name and friend.Weapons and not friend.Weapons[name] then
        Equip(friend, name)
        puppet.Ready = false
    end
    -- Aspecto 0: el amigo todavia no lo informo.
    local look = name and aspect and aspect > 0 and name .. aspect or nil
    if look and puppet.Shown ~= look then
        puppet.Shown = look
        SetAspect(friend, name, aspect)
        puppet.Ready = false
    end
    if puppet.Boons ~= boons and friend.Weapons then
        puppet.Boons = boons
        local signature = FriendEffects.Signature(boons)
        if signature ~= (puppet.Applied or "") then
            Safe(ShowBoons, puppet, friend, signature)
            puppet.Ready = false
        end
    end
    if not puppet.Ready and friend.Weapons then
        puppet.Ready = true
        Prepare(puppet, friend)
    end
end

-- Un llamado que dura: el aviso se repite mientras sigue.
local function EndLasting(puppet, friend)
    local last = puppet.Lasting
    puppet.Lasting = nil
    local call = FriendEffects.Lasting[last.Weapon]
    if call.Draw then
        SetAnimation({ DestinationId = friend.ObjectId, Name = Value(friend.ObjectId, last.Weapon, "FireEndGraphic") or "ZagreusIdle" })
    end
    for _, effect in ipairs(call.Effects or {}) do
        ClearEffect({ Id = friend.ObjectId, Name = effect })
    end
end

local function ShowLasting(puppet, friend, weapon, x, y, time)
    local unit, call = friend.ObjectId, FriendEffects.Lasting[weapon]
    local last = puppet.Lasting
    if last and last.Weapon ~= weapon then
        EndLasting(puppet, friend)
        last = nil
    end
    if not last then
        last = { Weapon = weapon }
        puppet.Lasting = last
        if call.Draw then
            EquipWeapon({ Name = weapon, DestinationId = unit })
            local animation = Value(unit, weapon, "FireGraphic")
            if animation then
                SetAnimation({ DestinationId = unit, Name = animation })
            end
        else
            Launch(puppet, friend, weapon, x, y)
        end
    end
    last.Until = time + LASTING_TIME
    if call.Draw then
        puppet.Busy = { Kind = CHARGE, From = time, Until = time + LASTING_TIME, Angle = 0 }
    end
    if call.Blast and time >= (last.Blast or 0) then
        last.Blast = time + BLAST_EVERY
        Launch(puppet, friend, FriendEffects.CARRIER, x, y, false, call.Blast)
    end
end

local function Perform(puppet, friend, kind, weapon, angle, time, x, y)
    local unit = friend.ObjectId
    local function Busy(duration)
        puppet.Busy = { Kind = kind, From = time, Until = time + duration, Angle = angle }
    end
    if OWNER[weapon] and not friend.Weapons[OWNER[weapon]] then
        Puppet.Stats.Ignored = Puppet.Stats.Ignored + 1
        return
    end
    Puppet.Stats.Actions = Puppet.Stats.Actions + 1
    if kind == EFFECT or kind == EFFECT_AT then
        if not puppet.Boons or not puppet.Aim or not EFFECTS[weapon] then
            Puppet.Stats.Ignored = Puppet.Stats.Ignored + 1
        elseif FriendEffects.Lasting[weapon] then
            ShowLasting(puppet, friend, weapon, x, y, time)
        else
            Launch(puppet, friend, weapon, x, y, kind == EFFECT_AT)
        end
        return
    end
    if kind == CANCEL then
        puppet.Busy = nil
        StopSounds(puppet, friend)
        SetAnimation({ DestinationId = unit, Name = Value(unit, weapon, "ChargeCancelGraphic") or "ZagreusIdle" })
        return
    end
    SetAngle({ Id = unit, Angle = angle })
    if kind == CHARGE then
        Busy(CHARGE_TIME)
        local animation = Value(unit, weapon, "ChargeStartAnimation")
        if animation then
            SetAnimation({ DestinationId = unit, Name = animation })
        end
        PlaySounds(puppet, friend, weapon, CHARGE)
    elseif kind == DASH then
        Busy(DASH_TIME)
        Draw(puppet, friend, weapon, angle)
    elseif kind == FIRE then
        Busy(FIRE_TIME)
        if DASHES[weapon] or not puppet.Aim or (failures[weapon] or 0) >= 3 then
            Draw(puppet, friend, weapon, angle)
            return
        end
        if USES_AMMO[weapon] then
            RunWeaponMethod({ Id = unit, Weapon = weapon, Method = "RefillAmmo" })
        end
        local distance, at = AIM_DISTANCE, THROWN[weapon] and GetLocation({ Id = unit })
        if at and at.X then
            local far = math.sqrt((x - at.X) ^ 2 + (y - at.Y) ^ 2)
            distance = far > 1 and math.min(far, FARTHEST_AIM) or distance
        end
        local offset = CalcOffset(math.rad(angle), distance)
        Teleport({ Id = puppet.Aim, DestinationId = unit, OffsetX = offset.X, OffsetY = offset.Y })
        puppet.Pending = { Weapon = weapon, Angle = angle, Time = time }
        FireWeaponFromUnit({ Weapon = weapon, Id = unit, DestinationId = puppet.Aim, ClearAllFireRequests = true })
    end
end

function Puppet.Act(number, friend, time)
    local puppet = Of(number)
    -- Si el juego no quiso disparar esa arma, se muestra al menos la animacion.
    local late = puppet.Pending
    if late and time - late.Time > NATIVE_WAIT then
        puppet.Pending = nil
        failures[late.Weapon] = (failures[late.Weapon] or 0) + 1
        if failures[late.Weapon] == 3 then
            HcoLog("Arma sin disparo propio, solo animacion: " .. late.Weapon)
        end
        Draw(puppet, friend, late.Weapon, late.Angle)
    end
    if puppet.Lasting and time > puppet.Lasting.Until then
        EndLasting(puppet, friend)
    end
    while true do
        local kind, weapon, angle, x, y = HcoNextAction(number, friend.ObjectId)
        if not kind then
            return
        end
        if WEAPONS[weapon] then
            Perform(puppet, friend, kind, WEAPONS[weapon], angle, time, x, y)
        end
    end
end

-- Mientras dura un ataque o un dash se copia la posicion: caminar cortaria la animacion.
function Puppet.IsBusy(number, friend, time, speed)
    local puppet = Of(number)
    local busy = puppet.Busy
    if busy and (time < busy.From or time >= busy.Until
        or (busy.Kind == FIRE and time - busy.From > 0.15 and speed > RUNNING_SPEED)) then
        busy = nil -- termino, o ya salio corriendo
    end
    if not busy then
        puppet.Busy = nil
        StopSounds(puppet, friend)
        return false
    end
    return true
end

-- Justo despues de la accion manda su angulo; luego, el que llega con la posicion.
function Puppet.Angle(number, time, angle)
    local busy = Of(number).Busy
    if busy and busy.Kind ~= CHARGE and time - busy.From < HOLD_ANGLE_TIME then
        return busy.Angle
    end
    return angle
end

------------------------------------------------------------------- Avisos del juego

-- Los avisos sobre los amigos no llegan a los scripts del juego: activarian bendiciones,
-- temblores de camara, estadisticas o cristales que no son tuyos.
local function Filter(name, isAboutFriend, instead)
    local register = _G[name]
    if not register then
        HcoLog("AVISO: el juego no tiene " .. name)
        return
    end
    _G[name] = function(args)
        local names = type(args[1]) ~= "function" and args[1] or nil
        local at = names and 2 or 1
        local handler = args[at]
        args[at] = function(event)
            if isAboutFriend(event) and not (instead and instead(event)) then
                return
            end
            return handler(event)
        end
        return register(args)
    end
end

-- Al quitar el personaje de un amigo (termino mi fuga, o se fue) lo que ya habia tirado sigue volando sin dueno, y el
-- juego se cierra al buscarlo. El mio nunca falta: un arma de Zagreus sin dueno es de un amigo.
local function LostOwner(owner, weapon)
    if owner ~= nil or not weapon then
        return false
    end
    local data = WeaponData[weapon]
    return (NUMBER[weapon] and not EFFECTS[weapon]) or (data ~= nil and data.StoreAmmoOnHit ~= nil)
end

local function OwnedByFriend(event) return IsFriend(event.OwnerTable) end
local function ReleasedByFriend(event) return OwnedByFriend(event) or LostOwner(event.OwnerTable, event.name) end
local function AttackByFriend(event)
    return IsFriend(event.AttackerTable) or LostOwner(event.AttackerTable, event.WeaponName or event.SourceWeapon)
end
local function HappensToFriend(event)
    return IsFriend(event.TriggeredByTable) or IsFriendUnit(event.triggeredById)
end
local function UsedByFriend(event) return IsFriendUnit(event.UserId) end

-- Dinero, cristales y curaciones se juntan con solo tocarlos: si los toca el aliado, son tuyos.
-- Lo que cuesta dinero nunca, para que no pueda comprar con el tuyo.
local function GiveToMe(event)
    local me, item = CoopPlayers.GetHero(1), event.AttachedTable
    local isMoney = MoneyObjects ~= nil and MoneyObjects[event.triggeredById] ~= nil
    local isFree = item ~= nil and ConsumableData[item.Name] ~= nil and (item.Cost or 0) <= 0
    if not me or not me.ObjectId or me.IsDead or not (isMoney or isFree) then
        return false
    end
    event.UserId = me.ObjectId
    event.TriggeredByTable = me
    return true
end

-- El juego confirma que el ataque del amigo salio: con eso ya se ve, solo falta el sonido.
local function NativeFire(event)
    local puppet = Of(Friends.NumberOf(event.OwnerTable))
    if puppet.Pending and not EFFECTS[event.name] and event.name ~= FriendEffects.CARRIER then
        local weapon = puppet.Pending.Weapon
        puppet.Pending = nil
        failures[weapon] = 0
        Puppet.Stats.Native = Puppet.Stats.Native + 1
        PlaySounds(puppet, event.OwnerTable, weapon, FIRE)
    end
end

function Puppet.Install()
    for name, kind in pairs({ OnWeaponCharging = CHARGE, OnWeaponFired = FIRE, OnWeaponChargeCanceled = CANCEL }) do
        _G[name] { function(event) Safe(Record, kind, event) end }
    end
    OnWeaponFired { function(event)
        if OwnedByFriend(event) then
            Safe(NativeFire, event)
        end
    end }

    local fireWeapon = FireWeaponFromUnit
    FireWeaponFromUnit = function(args)
        Safe(RecordEffect, args)
        return fireWeapon(args)
    end

    Filter("OnWeaponFired", OwnedByFriend)
    Filter("OnWeaponCharging", OwnedByFriend)
    Filter("OnWeaponChargeCanceled", OwnedByFriend)
    Filter("OnWeaponTriggerRelease", ReleasedByFriend)
    Filter("OnPerfectChargeWindowEntered", OwnedByFriend)
    Filter("OnWeaponFailedToFire", HappensToFriend)
    if OnRamWeaponComplete then
        Filter("OnRamWeaponComplete", OwnedByFriend)
    end
    Filter("OnHit", AttackByFriend)
    Filter("OnProjectileDeath", AttackByFriend)
    Filter("OnDodge", HappensToFriend)
    Filter("OnEffectApply", HappensToFriend)
    Filter("OnEffectCleared", HappensToFriend)
    Filter("OnEffectStackDecrease", HappensToFriend)
    Filter("OnEffectDelayedKnockbackForce", HappensToFriend)
    Filter("OnUsed", UsedByFriend, GiveToMe)
    Filter("OnActiveUseTarget", UsedByFriend)
    Filter("OnActiveUseTargetLost", UsedByFriend)

    local initCoopUnit = CoopPlayers.InitCoopUnit
    function CoopPlayers.InitCoopUnit(number, ...)
        local hero = initCoopUnit(number, ...)
        Puppet.Reset(number)
        return hero
    end
end

return Puppet
