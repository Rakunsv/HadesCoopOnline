-- Hades co-op online. Licencia MIT.
-- Que cada enemigo compartido haga lo mismo, al mismo tiempo, en todos los PC.
--
-- En el juego del dueno el enemigo piensa solo, como siempre, y aqui se anota lo que va haciendo: cada
-- decision, cada camino que termina, cada ataque y cada salto. En los otros PC la copia usa la misma
-- inteligencia del juego, pero no da ningun paso por su cuenta: espera a que lo de el del dueno y lo da
-- enseguida. Por donde camina tampoco lo decide ella: va detras del otro, con los pasos del juego.
-- Si el dueno deja de contestar, la copia vuelve a pensar sola.

local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local EnemyAiHooks = ModRequire "../TN_CoopMod/hooks/EnemyAiHooks.lua"
local OwnRun = ModRequire "OwnRun.lua"
local Friends = ModRequire "Friends.lua"

local STALE_NEWS = 1.5 -- sin noticias del dueno la copia piensa sola
local LATE_ATTACK = 0.8 -- un ataque que empezo hace mas que esto ya no se repite
local LATE_HOP = 0.4 -- lo mismo, con un salto
local LATE_DECISION = 0.6 -- cuanto puede quedar la copia terminando lo anterior
local LONG_WAIT = 20
local HIT_MEMORY, CUT_NEWS = 0.15, 0.1
local STUN_TIME = 0.6
local HIT_FREEDOM = 0.35 -- despues de mi golpe no se corrige la posicion: se ve el empujon
local FAR, TOO_FAR, FAR_TIME = 350, 900, 0.35
local LOOSE_WALKING, LOOSE_ATTACKING = 90, 60 -- cuanto puede separarse sin que se la acerque a la fuerza
local FAST = 500 -- a esa velocidad esta embistiendo: no se la toca
local LEAP, TELEPORT = 0, 1
local DODGE = 1 -- en vez de un punto del mapa: se escapo de un golpe
local PLAYERS = 4 -- un "punto" hasta este numero es un jugador, con el numero que tiene en el PC del dueno

local EnemyActions = {}

local aiThreads = setmetatable({}, { __mode = "k" }) -- hilo con el que piensa una copia -> su ficha
local shared -- lo que presta SharedEnemies.lua: ver EnemyActions.Install
local original = {}
local waits = 0

------------------------------------------------------------------- Lo basico

local function RecordOf(enemy)
    local record = enemy and shared and shared.Active() and shared.Records[enemy] or nil
    return record and record.Id and record or nil
end

-- Si esa copia hace lo que diga el dueno.
local function Led(record)
    return shared.Following() and record.Id ~= nil and record.Latest ~= nil
        and HcoTime() - record.Latest.At < STALE_NEWS
end

local function Distance(at, x, y)
    return math.sqrt((at.X - x) ^ 2 + (at.Y - y) ^ 2)
end

local function HeroOf(id)
    for number, hero in CoopPlayers.PlayersIterator() do
        if id and hero.ObjectId == id then
            return hero, number
        end
    end
    return nil
end

-- Si un enemigo puede pelear contra ese personaje: vivo, y a la vista en esta sala.
local function Present(hero)
    if not hero or not hero.ObjectId or hero.IsDead then
        return false
    elseif hero == CoopPlayers.GetHero(1) then
        return not OwnRun.Spectating
    end
    return Friends.IsHere(Friends.NumberOf(hero))
end

-- Los demas contra los que puede pelear, el mas cercano a ese enemigo primero.
local function Others(hero, unit)
    local out, far = {}, {}
    for _, other in CoopPlayers.PlayersIterator() do
        if other ~= hero and Present(other) then
            table.insert(out, other)
            far[other] = GetDistance({ Id = unit, DestinationId = other.ObjectId }) or 0
        end
    end
    table.sort(out, function(a, b) return far[a] < far[b] end)
    return out
end

local function StopWalking(record)
    if record.Walking then
        record.Walking = false
        original.Stop({ Id = record.Enemy.ObjectId })
    end
end

function EnemyActions.NewRecord(record)
    record.Decision, record.Attacks, record.Moves, record.Hops, record.Point = 0, 0, 0, 0, 0
    record.AttacksDone, record.MovesDone, record.HopsDone = 0, 0, nil
    record.Attacking, record.Leaping, record.Approach, record.Retarget, record.Abandon = nil, nil, nil, nil, nil
end

-- Cambio quien maneja a los enemigos: lo que estaba esperando, que siga.
function EnemyActions.ResetRecord(record)
    local wait, decision = record.Wait, record.Decision
    record.Wait, record.MoveArgs, record.FreeUntil, record.PushUntil = nil, nil, nil, nil
    StopWalking(record)
    EnemyActions.WakeUp(record)
    record.Dazed, record.DazedAt, record.StunUntil, record.CutUntil = nil, nil, nil, nil
    EnemyActions.NewRecord(record)
    record.Decision = decision
    if wait then
        notifyExistingWaiters(wait.Name, true)
    end
end

------------------------------------------------------------------- Aturdidos

-- Un golpe aturde al enemigo solo en el PC de quien lo da. El otro avisa cuando empieza y cuando termina, y
-- aqui se lo aturde ese mismo rato. Si se pierde el aviso del final, se le pasa solo.
function EnemyActions.Stun(record, duration)
    local enemy, now = record.Enemy, HcoTime()
    if not enemy or enemy.IsDead or enemy.IsBoss or enemy.InTransition or not HcoHasUnit(enemy.ObjectId) then
        return
    end
    local dur = duration and math.min(5.0, duration) or STUN_TIME
    if dur <= 0 then return end
    local untilAt = now + dur
    if record.StunApplied and untilAt <= (record.RemoteStunUntil or 0) + 0.05 then
        return
    elseif shared.Following() and not record.StunApplied and CanAttack({ Id = enemy.ObjectId }) == false then
        return -- todavia le dura mi golpe
    end
    record.StunApplied, record.RemoteStunUntil = now, untilAt
    record.ApplyingRemoteStun = true
    ApplyEffectFromWeapon({ Id = CurrentRun.Hero.ObjectId, DestinationId = enemy.ObjectId, AutoEquip = true,
        WeaponName = "ArmorBreakAttack", EffectName = "ArmorBreakStun", Duration = dur })
    record.ApplyingRemoteStun = nil
    shared.SendSoon()
end

function EnemyActions.WakeUp(record)
    if record.StunApplied then
        record.StunApplied, record.RemoteStunUntil = nil, nil
        local enemy = record.Enemy
        if enemy and not enemy.IsDead and HcoHasUnit(enemy.ObjectId) then
            ClearEffect({ Id = enemy.ObjectId, Name = "ArmorBreakStun" })
        end
        shared.SendSoon()
    end
end

function EnemyActions.OnStunApplied(record, duration)
    local enemy = record.Enemy
    if record.ApplyingRemoteStun or enemy.IsBoss or enemy.InTransition then
        return
    end
    local now = HcoTime()
    local dur = duration and math.max(0.1, math.min(5.0, duration)) or STUN_TIME
    record.Dazed, record.DazedAt = true, now
    record.StunUntil = math.max(record.StunUntil or 0, now + dur)
    record.DazeChangedAt = now
    shared.SendSoon()
end

local function StunDeadline(record, now)
    local localUntil = record.Dazed and (record.StunUntil or (record.DazedAt + STUN_TIME)) or 0
    local remoteUntil = not shared.Following() and (record.RemoteStunUntil or 0) or 0
    return math.max(localUntil, remoteUntil, record.CutUntil or 0)
end

function EnemyActions.StunMs(record, now)
    return math.floor(math.max(0, math.min(5.0, StunDeadline(record, now) - now)) * 1000 + 0.5)
end

-- La copia no devuelve al dueno el mismo aturdimiento que acaba de recibir.
local function WatchStun(record, now)
    local enemy = record.Enemy
    local before = record.Dazed
    if record.RemoteStunUntil and now >= record.RemoteStunUntil then
        record.StunApplied, record.RemoteStunUntil = nil, nil
        shared.SendSoon()
    end
    if CanAttack({ Id = enemy.ObjectId }) ~= false then
        record.Dazed, record.CouldAttackAt, record.StunUntil = false, now, nil
    elseif record.Dazed then
        record.Dazed = now < (record.StunUntil or record.DazedAt + STUN_TIME)
    elseif not record.RemoteStunUntil and not enemy.IsBoss and not enemy.InTransition and record.MyHitAt and now - record.MyHitAt < HIT_MEMORY
        and record.CouldAttackAt and record.MyHitAt - record.CouldAttackAt < HIT_MEMORY then
        record.Dazed, record.DazedAt, record.StunUntil = true, now, now + STUN_TIME
    end
    if (record.Dazed or false) ~= (before or false) then
        record.DazeChangedAt = now
        shared.SendSoon()
    end
end

function EnemyActions.IsStunned(record, now)
    return StunDeadline(record, now) > now
end


-- Si acaba de pasarsele, hay que avisarlo.
function EnemyActions.JustWokeUp(record, now)
    return record.DazeChangedAt ~= nil and now - record.DazeChangedAt < 0.3
end

-- Le pegue yo, en este PC.
function EnemyActions.MyHit(record, now)
    record.MyHitAt = now
    if shared.Following() then
        record.FreeUntil = now + HIT_FREEDOM
        record.HitX, record.HitY = record.X, record.Y
    end
    shared.SendSoon()
end

------------------------------------------------------------------- Dueno

-- Cuanto dura cada parte de un ataque se sortea igual en todos los PC.
local RANGES = {
    { "PreAttackDuration", "PreAttackDurationMin", "PreAttackDurationMax" },
    { "PostAttackDuration", "PostAttackDurationMin", "PostAttackDurationMax", Always = true },
    { "PostAttackCooldown", "PostAttackCooldownMin", "PostAttackCooldownMax" },
    { "FireCooldown", "FireCooldownMin", "FireCooldownMax", Always = true },
    { "FireTicks", "AIFireTicksMin", "AIFireTicksMax", Always = true, Whole = true },
}
local function SameDurations(record, data, number)
    if not data or data == record.Enemy then
        return
    end
    local dice
    for _, range in ipairs(RANGES) do
        local low, high = data[range[2]], data[range[3]]
        if low and high then
            dice = dice or shared.Dice(table.concat({ "ataque", record.Id, record.Decision, number }, "/"))
            local part = dice:Random()
            local value = range.Whole and low + math.floor(part * (high - low + 1)) or low + part * (high - low)
            if range.Always or data[range[1]] == nil then
                data[range[1]] = value
            end
            data[range[2]], data[range[3]] = nil, nil
        end
    end
end

-- Un enemigo camina hacia alguien hasta tenerlo a cierta distancia. El mod base lo detiene cuando tiene
-- cerca a cualquiera, y entonces ataca al aire. Aqui espera al suyo, y si otro se le pone
-- a tiro cambia de objetivo (WatchApproach).
local function OwnWait(record, base, args)
    waits = waits + 1
    local name = args.Notify .. "_" .. waits -- unico: asi se puede terminar antes de tiempo
    args.Notify, record.Enemy.AINotifyName = name, name
    record.Approach = { Name = name, Args = args, Aggro = name:find("WithinAggroRange", 1, true) ~= nil, Check = 0 }
    return base(args)
end

local function InReach(hero, args)
    if GetDistance({ Id = args.Id, DestinationId = hero.ObjectId }) > (args.Distance or 100) then
        return false
    end
    return not (args.StopsUnits or args.StopsProjectiles)
        or HasLineOfSight({ Id = args.Id, DestinationId = hero.ObjectId, StopsUnits = args.StopsUnits,
            StopsProjectiles = args.StopsProjectiles }) ~= false
end

local function WatchApproach(record, now)
    local approach = record.Approach
    if not approach then
        return
    end
    -- Cuantas veces termino de caminar, y si la ultima no llego.
    local function CountMove(late)
        if not approach.Aggro then
            record.Moves = math.min(127, math.floor(record.Moves / 2) + 1) * 2 + (late and 1 or 0)
            shared.SendSoon()
        end
    end
    if not _eventListeners[approach.Name] then
        record.Approach = nil
        CountMove(_eventTimeoutRecord[approach.Name])
        return
    end
    local hero = HeroOf(approach.Args.DestinationId)
    if not hero or now < approach.Check then
        return
    end
    approach.Check = now + 0.1
    local others = Others(hero, record.Enemy.ObjectId)
    if not others[1] then
        return
    end
    local gone = not Present(hero)
    if gone or not InReach(hero, approach.Args) then
        for _, other in ipairs(others) do
            if InReach(other, approach.Args) then
                record.Approach, record.Retarget = nil, other
                CountMove()
                notifyExistingWaiters(approach.Name, false)
                return
            end
        end
    end
    if gone then
        record.Approach, record.Abandon = nil, true -- lo perseguia y ya no esta: que elija de nuevo
        CountMove(true)
        notifyExistingWaiters(approach.Name, true)
    end
end

local function OwnerAttack(record, enemy, run, targetId, data, animationId)
    local hero, abandon = HeroOf(targetId), record.Abandon
    record.Abandon = nil
    if hero then
        local other = record.Retarget ~= hero and Present(record.Retarget) and record.Retarget or nil
        if not other and not Present(hero) then
            other = Others(hero, enemy.ObjectId)[1]
        end
        if other then
            hero = other
            if abandon and data and data ~= enemy then
                data.ForcedEarlyExit = true
                return true
            end
        end
        record.Target, targetId = hero, hero.ObjectId
    end
    record.Retarget = nil
    record.Attacks = (record.Attacks + 1) % 256
    record.AttackWeapon = data and data.WeaponName or enemy.WeaponName
    shared.SendSoon()
    SameDurations(record, data, record.Attacks)
    record.InAttack = true
    local done = original.AttackOnce(enemy, run, targetId, data, animationId)
    record.InAttack = false
    if not done and not enemy.IsDead then
        record.CutUntil = HcoTime() + CUT_NEWS -- se lo cortaron: que se le corte tambien a la copia
        shared.SendSoon()
    end
    return done
end

-- Saltos y teletransportes hacia un punto del mapa elegido al azar: viaja que punto fue.
local function OwnerHop(record, name, kind, enemy, ...)
    record.Hopping = { Kind = kind }
    original[name](enemy, ...)
    record.Hopping = nil
end

-- Algunos, cuando los aturden, se escapan con otra arma.
local function EscapeWeapon(name)
    local data = name and WeaponData[name] and WeaponData[name].AIData
    return data and data.AttackFailWeapon
end

local function WatchHop(record)
    local hop, enemy = record.Hopping, record.Enemy
    if hop and not hop.Sent then
        hop.Sent = true
        local point = hop.Kind == LEAP and enemy.LeapPointOccupied or enemy.OccupyingSpawnPointId
        if point then
            local _, player = HeroOf(point) -- el numero del personaje cambia en cada PC
            point = player or point
            record.Hops, record.Point = (record.Hops + 1) % 256, point * 2 + hop.Kind
            shared.SendSoon()
        end
    end
end

-- En cada cuadro, con cada enemigo que manejo.
function EnemyActions.Own(record, now)
    WatchStun(record, now)
    WatchHop(record)
    WatchApproach(record, now)
end

-- Despues de moverlo a la fuerza deja de caminar hasta la proxima esquina: se le repite la orden.
function EnemyActions.KeepWalking(record)
    local args = record.MoveArgs
    if args and args.DestinationId and (record.Approach or HcoHasUnit(args.DestinationId)) then
        original.Move(ShallowCopyTable(args))
    end
end

------------------------------------------------------------------- Copia: esperar al dueno

local function PendingAttack(record)
    local latest = record.Latest
    if latest.Decision ~= record.Decision then
        return false
    end
    local count = (latest.Attacks - record.AttacksDone) % 256
    if count == 0 or count > 127 then
        return false
    elseif HcoTime() - latest.AttackAt > LATE_ATTACK then
        record.AttacksDone = latest.Attacks
        shared.Stats().Missed = shared.Stats().Missed + 1
        return false
    end
    return true
end

local function OwnerWeapon(record)
    local enemy = record.Enemy
    record.Attacking = nil
    while Led(record) and not enemy.IsDead and not ReachedAIStageEnd(enemy) do
        local latest = record.Latest
        if latest.Decision ~= record.Decision then
            record.Decision, record.MovesDone, record.AttacksDone = latest.Decision, 0, 0
            return shared.WeaponName(latest.Weapon)
        elseif PendingAttack(record) then
            return shared.WeaponName(latest.AttackWeapon) -- otra vez, sin haber decidido de nuevo
        end
        wait(0.01, enemy.AIThreadName)
    end
    return nil
end

-- Si arranca tarde, el aviso del ataque dura menos, para que el golpe salga a la vez en los dos PC.
local function CatchUp(record, data)
    local late = Led(record) and record.Latest.AttackAt and HcoTime() - record.Latest.AttackAt or 0
    local duration = data and data ~= record.Enemy and data.PreAttackDuration
    if duration and late > 0.05 then
        data.PreAttackDuration = math.max(duration * 0.5, duration - late)
    end
end

local function Attack(record, enemy, run, targetId, data, animationId)
    local token = { Moves = data ~= nil and data.SkipStopBeforeAttack == true }
    record.Attacking = token
    local target = HeroOf(targetId)
    if target and Led(record) and record.Latest.Target > 0 then
        targetId = OwnRun.NearestHero(enemy.ObjectId).ObjectId
    end
    SameDurations(record, data, record.AttacksDone)
    CatchUp(record, data)
    shared.Stats().Attacks = shared.Stats().Attacks + 1
    local done = original.AttackOnce(enemy, run, targetId, data, animationId)
    if record.Attacking == token then
        record.Attacking = nil
    end
    return done
end

-- Ataca cuando ataca el del dueno, no antes, y con lo mismo.
local function FollowAttack(record, enemy, run, targetId, data, animationId)
    local start = HcoTime()
    while Led(record) do
        local latest = record.Latest
        if enemy.IsDead or ReachedAIStageEnd(enemy) or run.CurrentRoom.InStageTransition then
            data.ForcedEarlyExit = true
            return true
        elseif PendingAttack(record) and CanAttack({ Id = enemy.ObjectId }) == false then
            wait(0.01, enemy.AIThreadName) -- todavia aturdida: ataca apenas se le pase
        elseif PendingAttack(record) then
            local wanted, mine = shared.WeaponName(latest.AttackWeapon), data.WeaponName
            if wanted and mine and wanted ~= mine then
                if wanted == shared.WeaponName(latest.Weapon) then
                    return true -- el dueno no hizo este ataque previo: directo al principal
                end
                record.AttacksDone = latest.Attacks
                local before = enemy.WeaponName
                enemy.WeaponName = wanted
                Attack(record, enemy, run, targetId, GetWeaponAIData(enemy))
                enemy.WeaponName = before
            else
                record.AttacksDone = latest.Attacks
                return Attack(record, enemy, run, targetId, data, animationId)
            end
        elseif latest.Decision ~= record.Decision or HcoTime() - start > LONG_WAIT then
            data.ForcedEarlyExit = true -- el dueno ya esta en otra cosa
            return true
        else
            wait(0.01, enemy.AIThreadName)
        end
    end
    return Attack(record, enemy, run, targetId, data, animationId)
end

-- De las manos se mueve solo la que esta mas cerca: la copia hace caso a cual se movio en el otro PC.
local function WaitForTurn(record)
    local enemy = record.Enemy
    while Led(record) and not enemy.IsDead and not ReachedAIStageEnd(enemy) do
        local latest = record.Latest
        if latest.Decision ~= record.Decision then
            if shared.WeaponName(latest.Weapon) ~= enemy.WeaponName then
                return nil
            end
            record.Decision, record.MovesDone, record.AttacksDone = latest.Decision, 0, 0
        end
        local _, _, _, vx, vy = HcoFoeAt(record.Id)
        if latest.Moves > 0 or PendingAttack(record) or (vx and vx * vx + vy * vy > 400) then
            return enemy.ObjectId
        end
        wait(0.01, enemy.AIThreadName)
    end
    return nil
end

-- La copia no mide distancias: termina de caminar cuando termina el del dueno.
local function FollowWait(record, args)
    local before = record.Wait
    record.Wait = { Name = args.Notify, Since = HcoTime(), Limit = (args.Timeout or LONG_WAIT) + 0.5,
        Aggro = args.Notify:find("WithinAggroRange", 1, true) ~= nil }
    if before and before.Name ~= args.Notify then
        notifyExistingWaiters(before.Name, true)
    end
end

local function FinishWait(record, now)
    local wait, enemy = record.Wait, record.Enemy
    if not wait then
        return
    end
    local timeout
    if not Led(record) or enemy.IsDead or ReachedAIStageEnd(enemy) or now - wait.Since > wait.Limit then
        timeout = true
    elseif wait.Aggro then
        return -- despierta cuando despierta el del dueno
    elseif record.Latest.Decision ~= record.Decision then
        timeout = true
    elseif math.floor(record.Latest.Moves / 2) > record.MovesDone then
        record.MovesDone = record.MovesDone + 1
        timeout = record.Latest.Moves == record.MovesDone * 2 + 1
    elseif PendingAttack(record) then
        timeout = false
    else
        return
    end
    record.Wait = nil
    notifyExistingWaiters(wait.Name, timeout)
end

local function IsLeaping(record, now)
    return record.Leaping ~= nil and now < record.Leaping.Until
end

local function WaitHop(record, enemy)
    while Led(record) and IsLeaping(record, HcoTime()) and not enemy.IsDead do
        wait(0.01, enemy.AIThreadName)
    end
end

local function StartHop(record, latest, now)
    if record.HopsDone == nil or record.HopsDone == latest.Hops then
        record.HopsDone = latest.Hops
        return
    end
    local enemy, kind, point = record.Enemy, latest.Point % 2, math.floor(latest.Point / 2)
    if latest.Point ~= DODGE and now - (latest.HopAt or now) < LATE_HOP and CanAttack({ Id = enemy.ObjectId }) == false then
        return -- todavia aturdida: salta apenas se le pase
    end
    record.HopsDone = latest.Hops
    if latest.Point == DODGE then
        local weapon = EscapeWeapon(shared.WeaponName(latest.Weapon))
        if weapon then
            StopWalking(record)
            record.Leaping = { Until = now + 0.2 }
            original.FireWeaponFromUnit({ Weapon = weapon, Id = enemy.ObjectId, AutoEquip = true,
                DestinationId = OwnRun.NearestHero(enemy.ObjectId).ObjectId })
        end
        return
    end
    if point <= PLAYERS then
        local hero = CoopPlayers.GetHero(HcoFoesPlayer(point))
        point = hero and hero.ObjectId or 0
    end
    local at = GetLocation({ Id = point })
    if not at or not at.X or CanAttack({ Id = enemy.ObjectId }) == false then
        return -- se lo ve llegar por su posicion
    end
    local weapon = enemy.WeaponName
    enemy.WeaponName = shared.WeaponName(latest.Weapon) or weapon
    local data = GetWeaponAIData(enemy)
    enemy.WeaponName = weapon
    if kind == LEAP and not data.LeapSpeed then
        return
    end
    local token = { Until = now + 4 }
    record.Leaping = token
    thread(function()
        if kind == LEAP then
            original.Leap(enemy, data, point, nil, point)
        else
            enemy.LastTeleportTime, data.TeleportationInterval = -1000, 0
            local choose = SelectSpawnPoint
            SelectSpawnPoint = function()
                SelectSpawnPoint = choose
                return point
            end
            original.HandleEnemyTeleportation(enemy, data, CurrentRun, point)
        end
        if record.Leaping == token then
            record.Leaping = nil
        end
    end)
end

------------------------------------------------------------------- Copia: por donde camina

local function Drag(record, at, x, y, part)
    at.X, at.Y = at.X + (x - at.X) * part, at.Y + (y - at.Y) * part
    Teleport({ Id = record.Enemy.ObjectId, OffsetX = at.X, OffsetY = at.Y })
end

-- La empuje con mi golpe: aqui se la ve volar, y el dueno la lleva al mismo lugar.
local function IsFlying(record, at, now)
    if not record.FreeUntil then
        return false
    end
    local stunned = record.Dazed or (record.DazedAt and record.DazedAt >= record.MyHitAt)
    local moved = record.HitX and Distance(at, record.HitX, record.HitY) or 0
    if stunned and moved > 25 and not record.Enemy.IsBoss then
        record.PushX, record.PushY, record.PushUntil = at.X, at.Y, now + 0.1
    end
    if now >= record.FreeUntil or (not stunned and now - record.MyHitAt > 0.05) then
        record.FreeUntil = nil
        return false
    end
    return true
end

local function Walk(record, now, dt)
    local enemy, latest = record.Enemy, record.Latest
    local at = GetLocation({ Id = enemy.ObjectId })
    local x, y, angle, vx, vy = HcoFoeAt(record.Id)
    if not at or not at.X or not x then
        return
    end
    local mySpeed = record.X and Distance(at, record.X, record.Y) / dt or 0
    local speed = math.sqrt(vx * vx + vy * vy)
    record.X, record.Y = at.X, at.Y
    if IsFlying(record, at, now) then
        return
    end

    local distance = Distance(at, x, y)
    if distance > FAR then
        record.FarSince = record.FarSince or now
        if distance > TOO_FAR or now - record.FarSince > FAR_TIME or (latest.JumpedAt and now - latest.JumpedAt < 0.5) then
            record.FarSince = nil
            shared.Stats().Snaps = shared.Stats().Snaps + 1
            StopWalking(record)
            Drag(record, at, x, y, 1)
            return
        end
    else
        record.FarSince = nil
    end

    local attacking = record.Attacking ~= nil
    local canWalk = not attacking or (record.Attacking.Moves and speed > 20)
    local loose = attacking and LOOSE_ATTACKING or LOOSE_WALKING
    if distance > loose and not (attacking and (speed > FAST or mySpeed > FAST)) then
        Drag(record, at, x, y, (1 - math.exp(-6 * dt)) * (distance - loose) / distance)
        record.X, record.Y = at.X, at.Y
    end
    if not canWalk then
        StopWalking(record)
        return
    end
    record.Walking = HcoFoeWalk(record.Id, enemy.ObjectId, at.X, at.Y, dt, record.Walking == true) == true
    if record.Walking or attacking then
        record.Facing = nil
    elseif not record.Facing or math.abs((angle - record.Facing + 180) % 360 - 180) > 10 then
        record.Facing = angle
        SetGoalAngle({ Id = enemy.ObjectId, Angle = angle })
    end
end

-- En cada cuadro, con cada copia.
function EnemyActions.Follow(record, now, dt)
    local enemy = record.Enemy
    if not record.Ready or enemy.IsDead or not HcoHasUnit(enemy.ObjectId) then
        return
    end
    WatchStun(record, now)
    FinishWait(record, now)
    if not Led(record) or enemy.InTransition or record.Latest.Changing then
        StopWalking(record)
        return
    end
    StartHop(record, record.Latest, now)
    if IsLeaping(record, now) then
        record.Walking = false
        return
    elseif record.Latest.Decision ~= record.Decision and now - (record.Latest.DecisionAt or now) > LATE_DECISION then
        SetThreadWait(enemy.AIThreadName, 0) -- quedo atras: que termine ya
    end
    Walk(record, now, dt)
end

-- Llego un mensaje del dueno: que esta haciendo.
function EnemyActions.Read(latest, id, decision, now)
    local attacks, moves, hops, attackWeapon, point = HcoFoeDoing(id)
    if not attacks then
        return
    end
    if latest.Decision ~= decision then
        latest.DecisionAt = now
    end
    if latest.Decision ~= decision or latest.Attacks ~= attacks then
        latest.AttackAt = now
    end
    if latest.Hops ~= hops then
        latest.HopAt = now
    end
    latest.Decision, latest.Attacks, latest.Moves, latest.Hops = decision, attacks, moves, hops
    latest.AttackWeapon, latest.Point = attackWeapon, point
end

------------------------------------------------------------------- Lo que se cambia del juego

local function Hook(name, fun)
    original[name] = _G[name]
    if not original[name] then
        HcoLog("AVISO: el juego no tiene " .. name)
        return
    end
    _G[name] = fun
end

-- Los nombres de los avisos terminan con el numero del enemigo.
local function Waiting(args)
    if type(args) ~= "table" or type(args.Notify) ~= "string" then
        return nil
    end
    local name = args.Notify:match("^(.*%d)_%d+$") or args.Notify
    local enemy = ActiveEnemies and ActiveEnemies[tonumber(name:match("(%d+)$") or "") or 0]
    local record = RecordOf(enemy)
    if not record or enemy.AINotifyName ~= args.Notify then
        return nil
    end
    args.Notify = name
    return record
end

local whenAnyIsNear = EnemyAiHooks.NotifyWithinDistanceHook
function EnemyAiHooks.NotifyWithinDistanceHook(base, args)
    local record = Waiting(args)
    if not record then
        return whenAnyIsNear(base, args)
    elseif Led(record) then
        record.Enemy.AINotifyName = args.Notify
        return FollowWait(record, args)
    end
    return OwnWait(record, base, args)
end

local function HookDecisions()
    -- Elegir un ataque puede llevar a elegir otro adentro: cuenta como una sola decision.
    local choosing = false
    local function Choose(enemy, ...)
        choosing = true
        local ok, weapon = pcall(original.SelectWeapon, enemy, ...)
        choosing = false
        if not ok then
            error(weapon, 0)
        end
        return weapon
    end

    Hook("SelectWeapon", function(enemy, ...)
        local record = RecordOf(enemy)
        -- Mientras se la crea no puede esperar a nadie: el juego no llegaria a encenderle la inteligencia.
        if not record or choosing or not record.Ready then
            return original.SelectWeapon(enemy, ...)
        end
        local stats = shared.Stats()
        enemy.ForcedEarlyExit = nil -- pudo quedar de un ataque anterior
        if shared.Following() then
            aiThreads[coroutine.running()] = record
            local weapon = OwnerWeapon(record)
            if weapon then
                stats.Decisions = stats.Decisions + 1
                enemy.ForcedWeaponInterrupt, enemy.ChainedWeapon, enemy.ActiveWeaponCombo = nil, nil, nil
                enemy.WeaponName = weapon
                return weapon
            end
            stats.Fallbacks = stats.Fallbacks + 1
            return Choose(enemy, ...)
        end
        local weapon = Choose(enemy, ...)
        record.Decision, record.Weapon = record.Decision % 255 + 1, weapon
        record.Attacks, record.Moves, record.Approach, record.Abandon, record.Retarget = 0, 0, nil, nil, nil
        record.InAttack = false
        shared.SendSoon()
        return weapon
    end)

    Hook("AttackOnce", function(enemy, run, targetId, data, animationId)
        local record = RecordOf(enemy)
        if not record or not data then
            return original.AttackOnce(enemy, run, targetId, data, animationId)
        elseif shared.Following() then
            return FollowAttack(record, enemy, run, targetId, data, animationId)
        end
        return OwnerAttack(record, enemy, run, targetId, data, animationId)
    end)

    Hook("GetClosestUnitOfType", function(args)
        local record = args.DestinationNames and aiThreads[coroutine.running()]
        if record and Led(record) then
            return WaitForTurn(record)
        end
        return original.GetClosestUnitOfType(args)
    end)

    -- La copia no se venga por su cuenta: si el del dueno lo hace, llega como un ataque mas.
    Hook("RetaliateAttack", function(enemy, ...)
        local record = RecordOf(enemy)
        if record and Led(record) then
            return
        end
        return original.RetaliateAttack(enemy, ...)
    end)

    Hook("FireWeaponFromUnit", function(args)
        local record = args and args.Id and RecordOf(ActiveEnemies and ActiveEnemies[args.Id])
        if record and args.Weapon and not record.InAttack and not record.Attacking
            and args.Weapon == EscapeWeapon(record.Enemy.WeaponName) then
            if Led(record) then
                return -- se escapa cuando se escapa el del dueno
            elseif not shared.Following() then
                record.Hops, record.Point = (record.Hops + 1) % 256, DODGE
                shared.SendSoon()
            end
        end
        return original.FireWeaponFromUnit(args)
    end)

    local nearest = OwnRun.NearestHero
    function OwnRun.NearestHero(unit)
        local record = RecordOf(unit and ActiveEnemies[unit])
        if not record then
            return nearest(unit)
        end
        if record.Enemy.Charmed then
            local best, bestDist = nil, 100000
            for _, other in pairs(ActiveEnemies or {}) do
                if other ~= record.Enemy and not other.IsDead and other.RequiredKill and other.ObjectId then
                    local d = GetDistance({ Id = unit, DestinationId = other.ObjectId }) or bestDist
                    if d < bestDist then
                        best, bestDist = other, d
                    end
                end
            end
            if best then
                record.Target = nil
                return best
            end
        end
        if shared.Following() and record.Latest and record.Latest.Target > 0 then
            local target = record.Latest.Target
            local hero = CoopPlayers.GetHero(target)
            if hero and not hero.IsDead and (target == 1 or Friends.IsHere(target)) then
                return hero
            end
        end
        record.Target = nearest(unit)
        return record.Target
    end
end

local function HookMoves()
    Hook("Move", function(args)
        local record = args and args.Id and RecordOf(ActiveEnemies and ActiveEnemies[args.Id])
        if record then
            if Led(record) and not record.Enemy.InTransition then
                return -- la lleva Walk
            end
            record.MoveArgs = ShallowCopyTable(args)
        end
        return original.Move(args)
    end)
    Hook("Stop", function(args)
        local record = args and args.Id and RecordOf(ActiveEnemies and ActiveEnemies[args.Id])
        if record then
            record.MoveArgs, record.Walking = nil, false
        end
        return original.Stop(args)
    end)
    for name, kind in pairs({ Leap = LEAP, HandleEnemyTeleportation = TELEPORT }) do
        Hook(name, function(enemy, ...)
            local record = RecordOf(enemy)
            if not record then
                return original[name](enemy, ...)
            elseif Led(record) then
                return WaitHop(record, enemy)
            end
            return OwnerHop(record, name, kind, enemy, ...)
        end)
    end
end

-- newShared: { Records = enemigo -> ficha, Active(), Following(), Dice(motivo), WeaponName(hash), Stats(),
-- SendSoon() = que el proximo mensaje salga ya }
function EnemyActions.Install(newShared)
    shared = newShared
    HookDecisions()
    HookMoves()
end

return EnemyActions
