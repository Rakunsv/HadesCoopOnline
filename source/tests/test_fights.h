// Peleas de los dos jugadores contra los mismos enemigos. Lo incluye test_rooms.cpp.
//   copias  sin pegarles: que cada enemigo ataque a la vez y al mismo en los dos PC
//   pelea   oleadas, golpes de los dos, y el anfitrion que se va a mitad de una pelea
//   zonas   una sala de cada zona y los jefes menores
//   furias, jefes   los jefes, por etapas
//   muerte  morir, mirar al amigo, revivir con una bendicion y perder los dos
#pragma once

struct Fights {
    Pc &a, &b;
    std::function<bool(bool, const std::string &)> check;
    std::function<bool()> ready;
    std::function<int(Pc &)> arrivals;

    static int Number(Pc &pc, const std::string &expression) { return std::atoi(pc.Get(expression).c_str()); }
    static std::string Names(const std::string &foes) {
        std::string names;
        bool in = true;
        for (char c : foes) {
            if (c == ' ' && in && !names.empty() && names.back() != ' ')
                in = false;
            if (in)
                names += c;
            if (c == ',')
                in = true, names += ' ';
        }
        return names;
    }

    // Los dos entran a esa sala, con su pelea.
    bool Enter(const std::string &room, double delay = 0, const char *before = "") {
        if (!Until(8, ready)) {
            std::printf("  sin puertas: %s / %s\n", a.Get("RoomInfo()").c_str(), b.Get("RoomInfo()").c_str());
            return false;
        }
        // La puerta 1 se cambia en el momento, sin pasar por otra sala.
        a.Do("SetDoor('" + room + "') " + before);
        const int x = arrivals(a), y = arrivals(b);
        a.Do("Combat = true Use(1)");
        if (delay > 0)
            Wait(delay);
        b.Do("Combat = true Use(2)");
        return Until(8, [&] { return arrivals(a) > x && arrivals(b) > y; }) &&
               a.Get("CurrentRun.CurrentRoom.Name") == room && b.Get("CurrentRun.CurrentRoom.Name") == room;
    }

    bool SameFoes() { return a.Get("FoeList()") == b.Get("FoeList()"); }

    // Los dos pegan al azar hasta que se abren las puertas.
    bool Fight(double seconds, int damage, bool aHits = true, bool bHits = true) {
        double next = 0;
        return Until(seconds, [&] {
            if (Now() > next) {
                next = Now() + 0.12;
                if (aHits)
                    a.Do("Hit(math.random(20), " + std::to_string(damage) + ")");
                if (bHits)
                    b.Do("Hit(math.random(20), " + std::to_string(damage) + ")");
            }
            return ready() || g_broken;
        }) && ready() ? true : Explain();
    }
    // Que espera cada juego.
    bool Explain() {
        for (Pc *pc : {&a, &b})
            std::printf("  jugador %d, trabado en:%s\n", pc->user, pc->Get("Stuck()").c_str());
        return false;
    }

    struct Shot {
        int foe = 0, who = 0;
        std::string weapon;
        double at = 0;
        bool used = false;
    };
    static std::vector<Shot> Shots(Pc &pc) {
        std::vector<Shot> list;
        std::istringstream text(pc.Get("AttackTimes()"));
        for (Shot s; text >> s.foe >> s.weapon >> s.at >> s.who;)
            list.push_back(s);
        return list;
    }

    // Cuanto se parecen las dos pantallas mientras los enemigos atacan. "hits": los dos les van pegando, y como asi atacan
    // poco, sigue hasta juntar varios ataques: con tres o cuatro, uno solo decidiria el resultado.
    void Compare(const std::string &room, double seconds, bool hits) {
        a.Do("Attacks, Jumps = {}, {}");
        b.Do("Attacks, Jumps = {}, {}");
        const double from = Now();
        double next = 0, apart = 0, worst = 0;
        int samples = 0;
        std::string away; // cuando se separaron mucho
        Until(hits ? seconds + 18 : seconds, [&] {
            if (Now() < next)
                return false;
            if (hits && Now() - from > seconds && Shots(a).size() >= 16)
                return true;
            next = Now() + 0.1;
            if (hits && std::rand() % 6 == 0)
                (std::rand() % 2 ? a : b).Do("Hit(math.random(20), 1)");
            std::map<int, Vector2> mine;
            std::istringstream x(a.Get("SharedPlaces()")), y(b.Get("SharedPlaces()"));
            int id;
            for (Vector2 v; x >> id >> v.x >> v.y;)
                mine[id] = v;
            for (Vector2 v; y >> id >> v.x >> v.y;)
                if (mine.count(id)) {
                    const double d = std::hypot(v.x - mine[id].x, v.y - mine[id].y);
                    apart += d, worst = std::max(worst, d), ++samples;
                    if (d > 200)
                        away += " " + std::to_string(id) + ":" + std::to_string(int(d)) + "@" + a.Get("string.format('%.2f', _worldTime)");
                }
            return false;
        });
        std::vector<Shot> owner = Shots(a), copy = Shots(b);
        const double until = Now() - 0.6;
        int total = 0, found = 0, sameTarget = 0, extra = 0;
        double late = 0, latest = 0;
        std::string lost;
        for (Shot &s : owner) {
            if (s.at < from + 0.3 || s.at > until)
                continue;
            ++total;
            Shot *best = nullptr;
            for (Shot &c : copy)
                if (!c.used && c.foe == s.foe && c.weapon == s.weapon && std::fabs(c.at - s.at) < 0.6 &&
                    (!best || std::fabs(c.at - s.at) < std::fabs(best->at - s.at)))
                    best = &c;
            if (!best) {
                lost += " " + std::to_string(s.foe) + ":" + s.weapon + "@" + std::to_string(s.at - from).substr(0, 4);
                continue;
            }
            best->used = true;
            ++found, sameTarget += best->who == s.who || !best->who || !s.who;
            late += best->at - s.at, latest = std::max(latest, std::fabs(best->at - s.at));
        }
        for (const Shot &c : copy)
            if (!c.used && c.at > from + 0.6 && c.at < until)
                ++extra, lost += " +" + std::to_string(c.foe) + ":" + c.weapon + "@" + std::to_string(c.at - from).substr(0, 4);
        char line[400];
        std::snprintf(line, sizeof line, "%s%s: %d de %d ataques se ven en los dos, %d de mas, %d al mismo jugador; tarda %.0f ms (maximo %.0f); "
                      "a %.0f de distancia (maxima %.0f); saltos %s/%s",
                      room.c_str(), hits ? " pegandoles" : "", found, total, extra, sameTarget, found ? late * 1000 / found : 0, latest * 1000,
                      samples ? apart / samples : 0, worst, a.Get("#Jumps").c_str(), b.Get("#Jumps").c_str());
        // Pegandoles, el invitado corta alguno antes que el anfitrion, y un salto espera a que la copia no este aturdida.
        // Medido en ocho peleas de cada version: se ven en los dos 4 de cada 5, igual en la 0.6.1 que en la 0.7.0.
        const double lostLimit = std::max(hits ? 2.0 : 0.0, total * (hits ? 0.45 : 0.07)), extraLimit = total * (hits ? 0.15 : 0.05) + 1;
        const bool good = found > (hits ? 0 : 2) && total - found <= lostLimit && extra <= extraLimit && sameTarget >= found * 0.95 &&
                          late / found < 0.15 && samples && apart / samples < (hits ? 100 : 60);
        if (!check(good, line) || !lost.empty())
            std::printf("    distintos:%s\n    lejos:%s\n    saltos: %s // %s\n    %s\n  dueno:%s\n  copia:%s\n", lost.c_str(), away.c_str(), a.Get("JumpList()").c_str(),
                        b.Get("JumpList()").c_str(), State().c_str(), a.Get("Stuck()").c_str(), b.Get("Stuck()").c_str());
    }

    // Un jefe: los mismos ataques en los dos PC.
    void MirrorBoss(const std::string &room) {
        b.Do("CenterX, CenterY = 1900, 900");
        if (!check(Enter(room) && Until(8, [&] { return Number(a, "FoeCount()") > 0 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }), room))
            return;
        Wait(3);
        Compare(room, 16, false);
        Compare(room, 16, true);
    }

    void Mirror(const std::vector<const char *> &rooms) {
        b.Do("CenterX, CenterY, Push = 1900, 900, true"); // cada uno por su lado
        a.Do("Push = true");
        for (const char *room : rooms) {
            if (!check(Enter(room) && Until(8, [&] { return Number(a, "FoeCount()") > 1 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }), room))
                return;
            Wait(1.5);
            Compare(room, 10, false);
            Compare(room, 14, true);
            if (!check(Fight(25, 500), "ganada"))
                return;
        }
        a.Do("ForgetJumps()");
        b.Do("ForgetJumps()");
    }

    // Uno deja de estar: minimizo la ventana y su juego se detuvo. No desaparece, y al volver sigue todo igual.
    void Absent() {
        check(a.Is("Shown('Hades Co-op Online ')") && b.Is("Shown('Hades Co-op Online ')"), "se ve la version en pantalla: " + a.Get("AllTexts()"));
        check(a.Get("FriendMagnet()") == "0" && b.Get("FriendMagnet()") == "0", "las recompensas no van hacia el amigo");
        b.running = false;
        bool seen = true;
        check(Until(5, [&] { seen &= a.Is("FriendVisible()"); return a.Is("Shown('(en pausa)')"); }) && seen, "si su juego se detiene, se lo sigue viendo: " + a.Get("AllTexts()"));
        const auto stays = [&](double seconds) {
            return !Until(seconds, [&] { return !a.Is("Shown('(en pausa)')") || !a.Is("FriendVisible()"); });
        };
        check(stays(20), "y sigue ahi 20 segundos despues");
        b.running = true;
        const double back = Now();
        check(Until(4, [&] { return !a.Is("Shown('(en pausa)')") && a.Is("Shown('42 ms')") && b.Is("Shown('42 ms')") && a.Is("FriendVisible()") && b.Is("FriendVisible()"); }),
              "vuelve en " + std::to_string(Now() - back).substr(0, 3) + " s sin invitarlo de nuevo: " + a.Get("AllTexts()") + "  //  " + b.Get("AllTexts()"));
        if (!check(Enter("A_Combat10") && Until(6, [&] { return Number(a, "FoeCount()") > 0 && SameFoes(); }), "pelean juntos"))
            return;
        a.running = false; // el que maneja a los enemigos
        Wait(4);
        check(b.Is("Shown('(en pausa)')") && Number(b, "FoeCount()") > 0, "si se detiene el del anfitrion, los enemigos no desaparecen: " + State());
        a.running = true;
        check(Fight(25, 60), "vuelve y terminan juntos: " + State());
    }

    void StatusEffects() {
        // El motor conserva el estado Lua que registro el callback incluso despues de salir de casa.
        const std::string expected = "2,2,2/0"; // un callback del juego y uno del mod por efecto
        check(a.Get("StatusHandlerCount()") == expected && b.Get("StatusHandlerCount()") == expected,
              "los callbacks persistentes se registran una vez en el hilo principal, no al cargar una sala: " +
                  a.Get("StatusHandlerCount()") + " / " + b.Get("StatusHandlerCount()"));
        a.Do("collectgarbage('collect')");
        b.Do("collectgarbage('collect')");
        // Invitado aplica veneno (3) y hielo (4): el anfitrion los recibe y ralentiza.
        b.Do("TriggerStatus(1, 'DamageOverTime', 3)");
        b.Do("TriggerStatus(1, 'DemeterSlow', 4)");
        check(Until(2, [&] { return Number(a, "FoeStatus(1, 'DamageOverTime')") == 3 && Number(a, "FoeStatus(1, 'DemeterSlow')") == 4; }),
              "estado del invitado sincronizado al anfitrion: DoT=" + a.Get("FoeStatus(1, 'DamageOverTime')") + " Slow=" + a.Get("FoeStatus(1, 'DemeterSlow')"));
        check(a.Is("FoeSpeed(1) < 1"), "DemeterSlow reduce velocidad en anfitrion: " + a.Get("FoeSpeed(1)"));

        // Anfitrion aplica Charm: el invitado lo recibe.
        a.Do("TriggerStatus(1, 'Charm', 1)");
        check(Until(2, [&] { return Number(b, "FoeStatus(1, 'Charm')") >= 1 && b.Is("FoeCharmed(1)"); }),
              "Charm del anfitrion sincronizado al invitado: " + b.Get("FoeStatus(1, 'Charm')"));

        // Sin doble dano: el dano del efecto sincronizado en el anfitrion no se aplica dos veces.
        const int hpBefore = Number(a, "FoeHealth(1)");
        a.Do("StatusDamage(1, 'DamageOverTime', 12)");
        Wait(0.3);
        const int hpAfterOwner = Number(a, "FoeHealth(1)");
        check(hpAfterOwner == hpBefore, "efecto remoto no duplica dano en anfitrion: " + std::to_string(hpBefore) + " -> " + std::to_string(hpAfterOwner));

        // El dueno real del efecto (invitado) si aplica dano una sola vez.
        b.Do("StatusDamage(1, 'DamageOverTime', 12)");
        check(Until(2, [&] { return Number(a, "FoeHealth(1)") == hpBefore - 12 && Number(b, "FoeHealth(1)") == hpBefore - 12; }),
              "dano de estado aplicado una vez: " + a.Get("FoeHealth(1)") + " / " + b.Get("FoeHealth(1)"));

        check(b.Is("RemoteStunDoesNotEcho(1)"), "un aturdimiento reproducido por la copia no vuelve como golpe local");
        // Aturdimiento (OnHitStun) sincronizado del invitado al anfitrion.
        b.Do("TriggerStatus(1, 'OnHitStun', 1, 1.5)");
        check(Until(2, [&] { return a.Is("FoeStunned(1)"); }),
              "OnHitStun del invitado aturde en el anfitrion");
        Wait(3.5);
        check(!a.Is("FoeStunned(1)") && !b.Is("FoeStunned(1)"),
              "el aturdimiento remoto termina sin devolverse indefinidamente entre los dos");

        // Limpieza de estados se propaga a ambos.
        a.Do("ClearStatus(1, 'Charm')");
        b.Do("ClearStatus(1, 'DamageOverTime') ClearStatus(1, 'DemeterSlow')");
        check(Until(2, [&] {
                  return Number(b, "FoeStatus(1, 'Charm')") == 0 && !b.Is("FoeCharmed(1)") &&
                         Number(a, "FoeStatus(1, 'DamageOverTime')") == 0 && Number(a, "FoeStatus(1, 'DemeterSlow')") == 0;
              }),
              "limpieza de estados sincronizada");
    }

    void Rooms() {
        if (!check(Enter("A_Combat10"), "entran juntos a una sala con enemigos"))
            return;
        check(Until(6, [&] { return Number(a, "FoeCount()") > 0 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }) &&
                  Names(a.Get("FoeList()")) == Names(b.Get("FoeList()")),
              "son los mismos enemigos: " + a.Get("FoeList()") + "  //  " + b.Get("FoeList()"));
        check(a.Is("Mod('SharedEnemies').IsOwner()") && !b.Is("Mod('SharedEnemies').IsOwner()"), "los maneja el anfitrion");
        a.Do("AddTestBreakable(611000)");
        b.Do("AddTestBreakable(611001)");
        b.Do("BreakTestObject(611001)");
        check(Until(2, [&] { return a.Is("TestObjectGone(611000)") && b.Is("TestObjectGone(611001)"); }),
              "la vasija se rompe una vez en los dos, incluso con distintos ids");
        a.Do("AddTestPillar(612000)");
        b.Do("AddTestPillar(612001)");
        b.Do("BreakTestPillar(612001)");
        check(Until(2, [&] { return a.Get("TestPillarStage(612000)") == "TartarusPillarBase04A"; }),
              "un pilar cambia a la misma etapa sin disparar el escombro remoto");
        a.Do("Mod('SharedEnemies').PlayRoomObject(3, 1800, 900, 0, 60)");
        check(a.Get("TestPillarStage(612000)") == "TartarusPillarBase04A",
              "la misma etapa recibida dos veces no rompe otra seccion");
        a.Do("WatchFoeFlash(1)");
        b.Do("WatchFoeFlash(1)");
        std::string before = a.Get("FoeList()");
        b.Do("Hit(1, 10)");
        check(Until(1.5, [&] { return a.Get("FoeList()") != before && SameFoes(); }),
              "el golpe del invitado baja la vida en los dos: " + a.Get("FoeList()") + "  //  " + b.Get("FoeList()"));
        check(Number(a, "WatchedFlashes()") == 1 && Number(b, "WatchedFlashes()") <= 1,
              "golpe remoto destella una vez en el anfitrion y el acuse no duplica el flash local");
        check(Number(a, "WatchedShakes()") == 1, "el impacto remoto mueve solo al enemigo en el anfitrion");
        check(a.Get("WatchedDamageNumbers()") == "10" && b.Get("WatchedDamageNumbers()").empty(),
              "el anfitrion mira 10 de dano remoto y el invitado no lo cuenta dos veces");
        Wait(0.15);
        const int guestFlashes = Number(b, "WatchedFlashes()"), guestShakes = Number(b, "WatchedShakes()");
        before = b.Get("FoeList()");
        a.Do("Hit(1, 10)");
        check(Until(1.5, [&] { return b.Get("FoeList()") != before && SameFoes(); }),
              "y el del anfitrion tambien: " + a.Get("FoeList()") + "  //  " + b.Get("FoeList()"));
        check(Number(b, "WatchedFlashes()") == guestFlashes + 1, "golpe del anfitrion destella una vez en invitado");
        check(b.Get("WatchedDamageNumbers()") == "10" && Number(b, "WatchedShakes()") == guestShakes + 1,
              "el invitado ve el impacto y 10 de dano remoto");
        const int guestProtectedFlashes = Number(b, "WatchedFlashes()");
        a.Do("ProtectWatchedFoe() DamageWatchedFoe(1)");
        check(Until(2, [&] { return SameFoes(); }) && Number(b, "WatchedFlashes()") == guestProtectedFlashes && b.Get("WatchedDamageNumbers()") == "10",
              "una reduccion recibida con invulnerabilidad no destella");
        a.Do("UnprotectWatchedFoe()");
        Wait(0.15);
        StatusEffects();
        a.Do("ArmorWatchedFoe(8)");
        check(Until(2, [&] { return SameFoes(); }), "la armadura nueva llega al invitado");
        Wait(0.15);
        const int beforeSplit = Number(b, "WatchedFlashes()");
        const std::string beforeSplitNumbers = b.Get("WatchedDamageNumbers()");
        a.Do("ArmorWatchedFoe(0) DamageWatchedFoe(4)");
        check(Until(2, [&] { return SameFoes(); }) && Number(b, "WatchedFlashes()") == beforeSplit + 1 &&
                  b.Get("WatchedDamageNumbers()") == beforeSplitNumbers + ",12",
              "armadura y vida se muestran como un solo golpe de 12");
        const int beforeLethal = Number(b, "WatchedFlashes()");
        a.Do("Hit(1, 9999)");
        check(Until(2, [&] { return b.Is("WatchedFoeIsDead()"); }) && Number(b, "WatchedFlashes()") == beforeLethal,
              "una muerte remota no genera flash de golpe");
        Wait(2.5);
        check(Apart() < 120, "caminan igual en los dos: a " + std::to_string(Apart()) + " de distancia");
        if (!check(Fight(25, 45), "ganan juntos y se abren las puertas de los dos: " + State()))
            return;
        check(a.Get("Rewards") == "1" && b.Get("Rewards") == "1", "una recompensa para cada uno");

        Leave();
    }

    void Zones(const std::vector<const char *> &rooms) {
        int same = 0, total = 0;
        for (const char *room : rooms) {
            const bool in = Enter(room, total % 2 ? 0.3 : 0);
            const int rewards = Number(a, "Rewards") + Number(b, "Rewards");
            const bool won = in && Until(6, [&] { return Number(a, "FoeCount()") > 0; }) && Fight(25, 500);
            total += 1, same += won;
            std::printf("  %s: %s  almas %s/%s armas en el suelo %s/%s\n", room, won ? "ganada" : ("TRABADA " + State()).c_str(), a.Get("Souls").c_str(),
                        b.Get("Souls").c_str(), a.Get("WeaponsOnFloor()").c_str(), b.Get("WeaponsOnFloor()").c_str());
            if (!won)
                break;
            Until(1, [&] { return Number(a, "Rewards") + Number(b, "Rewards") >= rewards + 2; });
        }
        a.Do("ForgetJumps()");
        b.Do("ForgetJumps()");
        check(same == total, "todas ganadas por los dos");
    }

    // Uno tiene la prueba de dos dioses y el otro no: cada uno elige lo suyo y pelean juntos.
    void Gods() {
        const auto fight = [&](Pc &pc, const std::string &who) {
            Wait(1.5);
            check(pc.Is("PickDevotion()"), who + " elige a un dios");
            return check((Until(12, [&] { return Number(a, "FoeCount()") > 0 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }) ||
                          Explain()) && Fight(25, 150), "y pelean juntos: " + State());
        };
        const auto has = [&](Pc &pc) { return pc.Get("CurrentRun.CurrentRoom.Encounter.EncounterType") == "Devotion"; };
        if (!check(Enter("A_Combat11", 0, "SetDoor('A_Combat11', 'Devotion')") && has(a) && !has(b), "dos dioses para el anfitrion: " + State()) ||
            !fight(a, "el anfitrion"))
            return;
        if (!Until(8, ready))
            return;
        b.Do("WantDevotion()");
        if (check(Enter("A_Combat12") && !has(a) && has(b), "dos dioses para el invitado: " + State()))
            fight(b, "el invitado");
    }

    // Peleas con reglas propias.
    void Specials() {
        if (!check(Enter("A_Combat10", 0, "ShortSurvival(10)") && a.Get("CurrentRun.CurrentRoom.Encounter.Name") == "SurvivalTartarus" &&
                       b.Get("CurrentRun.CurrentRoom.Encounter.Name") == "SurvivalTartarus",
                   "prueba de supervivencia: " + State()))
            return;
        check(Until(12, [&] { return Number(a, "FoeCount()") > 1 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }) || Explain(), "con los mismos enemigos");
        if (!check(Fight(25, 30), "termina para los dos: " + State()))
            return;

        // Trampas deterministas: RandomizeTrapTypes elige el mismo tipo en los dos.
        a.Do("GetMapThingsByType = function() return {} end RandomizeTrapTypes(CurrentRun.CurrentRoom, { TrapOptions = { 'TrapPad', 'TrapFissure', 'SpikeTrap' }, FractionMin = 0.5, FractionMax = 0.8 })");
        b.Do("GetMapThingsByType = function() return {} end RandomizeTrapTypes(CurrentRun.CurrentRoom, { TrapOptions = { 'TrapPad', 'TrapFissure', 'SpikeTrap' }, FractionMin = 0.5, FractionMax = 0.8 })");
        check(a.Get("CurrentRun.CurrentRoom.TrapType") == b.Get("CurrentRun.CurrentRoom.TrapType") && a.Get("CurrentRun.CurrentRoom.TrapType") != "nil",
              "trampas sincronizadas: " + a.Get("CurrentRun.CurrentRoom.TrapType") + " / " + b.Get("CurrentRun.CurrentRoom.TrapType"));

        // Cofre de desafio (Infernal Trove): si el anfitrion lo activa, se activa tambien en el invitado.
        a.Do("CurrentRun.CurrentRoom.ChallengeSwitch = { ObjectId = SpawnObstacle({ Name = 'BlankObstacle', DestinationId = 40000 }) } CurrentRun.CurrentRoom.ChallengeEncounter = { Name = 'TimeChallengeTartarus', Completed = false }");
        b.Do("CurrentRun.CurrentRoom.ChallengeSwitch = { ObjectId = SpawnObstacle({ Name = 'BlankObstacle', DestinationId = 40000 }) } CurrentRun.CurrentRoom.ChallengeEncounter = { Name = 'TimeChallengeTartarus', Completed = false } ChallengeStarted = false local orig = StartChallengeEncounter StartChallengeEncounter = function(sw) ChallengeStarted = true CurrentRun.CurrentRoom.StartedChallengeEncounter = true end");
        a.Do("CurrentRun.CurrentRoom.StartedChallengeEncounter = true");
        check(Until(2, [&] { return b.Is("ChallengeStarted"); }), "cofre de desafio (Infernal Trove) sincronizado al invitado");
        a.Do("CurrentRun.CurrentRoom.ChallengeEncounter.Completed = true");
        b.Do("CurrentRun.CurrentRoom.ChallengeEncounter.Completed = true");
    }

    // Los premios de historia y el avance de Cerbero los decide y guarda el juego local.
    void StoryAndStyx() {
        a.Do("Combat = false"); b.Do("Combat = false");
        const auto enter = [&](const char *room) {
            if (!Until(5, ready)) return false;
            const int x = arrivals(a), y = arrivals(b);
            if (!a.Do(std::string("SetStoryDoor('") + room + "') Use(1)") || !b.Do("Use(2)")) return false;
            return Until(7, [&] { return arrivals(a) > x && arrivals(b) > y; })
                && a.Get("CurrentRun.CurrentRoom.Name") == room && b.Get("CurrentRun.CurrentRoom.Name") == room;
        };
        if (!check(enter("A_Story01"), "los dos llegan a la sala de Sisifo: " + State())) return;
        const char *meta = "GameState.Resources.MetaPoints or 0";
        const int ma = Number(a, meta), mb = Number(b, meta);
        const int left = Number(a, "StoryMetaReward(11)");
        check(left > 0 && Until(2, [&] { return Number(a, meta) == ma + left; }) && Number(b, meta) == mb,
              "la oscuridad de Sisifo cambia solo los recursos del jugador que la recoge");
        const int right = Number(b, "StoryMetaReward(19)");
        check(right > 0 && Until(2, [&] { return Number(b, meta) == mb + right; }) && Number(a, meta) == ma + left,
              "el otro recoge y conserva su propia recompensa, no la del anfitrion");
        for (const char *room : {"B_Story01", "C_Story01"}) {
            if (!check(enter(room), std::string("los dos llegan a ") + room + ": " + State())) return;
            check(a.Is("StoryFightReward()") && b.Is("StoryFightReward()"),
                  std::string(room) + ": el premio llama a la mejora de la partida local");
        }
        if (!check(enter("RoomSecret01"), "los dos llegan a la sala de Caos: " + State())) return;
        check(a.Is("CurrentRun.CurrentRoom.RewardStoreName == 'Secrets'") && b.Is("CurrentRun.CurrentRoom.RewardStoreName == 'Secrets'")
                  && Number(a, meta) == ma + left && Number(b, meta) == mb + right,
              "Caos conserva su tienda de recompensas y el saldo de la partida no se copia");
        if (!check(enter("D_Hub"), "los dos llegan al centro de Estigia: " + State())) return;
        check(!a.Is("StyxSackAvailable()") && !b.Is("StyxSackAvailable()"), "Cerbero no abre el paso antes del saco");
        if (!check(enter("D_Reprieve01"), "los dos llegan al rincon del saco: " + State())) return;
        check(a.Do("PickUpStyxSack()") && b.Do("PickUpStyxSack()"), "los dos recogen su saco");
        a.Do("for _, room in pairs(CurrentRun.RoomHistory) do if room.Name == 'D_Hub' then room.Store = room.Store or { StoreOptions = {} } end end");
        b.Do("for _, room in pairs(CurrentRun.RoomHistory) do if room.Name == 'D_Hub' then room.Store = room.Store or { StoreOptions = {} } end end");
        if (!check(enter("D_Hub"), "los dos regresan al centro de Estigia: " + State())) return;
        check(a.Is("UnlockStyxExit()") && b.Is("UnlockStyxExit()"), "la linea de Cerbero habilita la puerta real de Hades en cada juego");
    }

    void Leave() {
        // El anfitrion se va: el otro sigue con los que quedan.
        if (check(Enter("A_Combat11") && Until(6, [&] { return Number(b, "FoeCount()") > 1 && SameFoes(); }), "otra sala: " + State())) {
            a.Do("Keys[0x78] = true"); // F9: deja la partida
            Wait(0.5);
            check(Number(b, "FoeCount()") > 0 && Until(3, [&] { return b.Is("Mod('SharedEnemies').IsOwner() or not Shown('Amigo')"); }),
                  "si se corta la conexion, los enemigos no desaparecen");
            double next = 0;
            check(Until(40, [&] {
                      if (Now() > next)
                          next = Now() + 0.1, b.Do("Hit(math.random(20), 60)");
                      return b.Is("DoorsReady()");
                  }),
                  "y el que queda termina la pelea solo: " + State());
        }
    }

    std::string State() {
        const auto one = [](Pc &pc) {
            return pc.Get("RoomInfo()") + " [" + pc.Get("FoeList()") + "] " + pc.Get("Mod('SharedEnemies').Describe()") + " " + pc.Get("AllTexts()");
        };
        return one(a) + "  //  " + one(b);
    }

    // Distancia media entre cada enemigo y su copia.
    double Apart() {
        const auto read = [](std::string text) {
            std::vector<Vector2> list;
            for (char &c : text)
                if (c == ',')
                    c = ' ';
            const char *p = text.c_str();
            for (char *end;; p = end) {
                const float x = std::strtof(p, &end);
                if (end == p)
                    break;
                p = end;
                const float y = std::strtof(p, &end);
                list.push_back({x, y});
            }
            return list;
        };
        const std::vector<Vector2> x = read(a.Get("FoePlaces()")), y = read(b.Get("FoePlaces()"));
        double sum = 0;
        for (const Vector2 &one : x) {
            double best = 1e9;
            for (const Vector2 &two : y)
                best = std::min(best, static_cast<double>(std::hypot(one.x - two.x, one.y - two.y)));
            sum += best;
        }
        return x.empty() ? 0 : sum / x.size();
    }

    void Bosses(const std::vector<const char *> &rooms, int damage = 330) {
        for (const char *room : rooms) {
            // El invitado tarda mas en ver la presentacion: el jefe lo espera.
            b.Do("SlowEntrance = 1.5");
            if (!check(Enter(room) && Until(8, [&] { return Number(a, "FoeCount()") > 0 && Number(b, "FoeCount()") > 0; }),
                       std::string(room) + ": " + State()))
                return;
            // Sincronizacion de Pacto de Castigo (EM4 + Forced Overtime) y proteccion de invulnerabilidad de jefe.
            if (std::string(room) == "B_Boss01") {
                a.Do("GameState.MetaUpgrades.BossDifficultyShrineUpgrade = 4 GameState.MetaUpgrades.EnemySpeedShrineUpgrade = 2 BuildMetaupgradeCache()");
                b.Do("GameState.MetaUpgrades.BossDifficultyShrineUpgrade = 0 GameState.MetaUpgrades.EnemySpeedShrineUpgrade = 0 BuildMetaupgradeCache()");
                Wait(0.4);
                check(Number(b, "GetNumMetaUpgrades('BossDifficultyShrineUpgrade')") == 0 && Number(b, "GetNumMetaUpgrades('EnemySpeedShrineUpgrade')") == 0,
                      "por defecto el invitado mantiene su propio Pacto de Castigo");
                b.Do("Mod('Look').Set('SyncPact', true)");
                check(Until(2, [&] { return Number(b, "GetNumMetaUpgrades('BossDifficultyShrineUpgrade')") == 4 && Number(b, "GetNumMetaUpgrades('EnemySpeedShrineUpgrade')") == 2; }),
                      "con la opcion activa, el Pacto del anfitrion (EM4 + FO2) se sincroniza sin tocar el guardado");
                check(Number(b, "GameState.MetaUpgrades.BossDifficultyShrineUpgrade") == 0, "el guardado del invitado queda intacto");
                b.Do("Mod('Look').Set('SyncPact', false)");
                check(Until(2, [&] { return Number(b, "GetNumMetaUpgrades('BossDifficultyShrineUpgrade')") == 0; }),
                      "al desactivar la opcion, el invitado vuelve a su propio Pacto");
                // Si el jefe del invitado queda invulnerable por desfase cuando el dueno ya es vulnerable, se destraba.
                b.Do("for _, e in pairs(ActiveEnemies) do if e.IsBoss then SetUnitInvulnerable(e, 'StalePhaseLock') end end");
                check(Until(2.5, [&] { return b.Is("(function() for _, e in pairs(ActiveEnemies) do if e.IsBoss and e.InvulnerableFlags and e.InvulnerableFlags.StalePhaseLock then return false end end return true end)()"); }),
                      "guardia de proteccion destraba invulnerabilidad atascada del jefe");
                a.Do("GameState.MetaUpgrades.BossDifficultyShrineUpgrade = 0 GameState.MetaUpgrades.EnemySpeedShrineUpgrade = 0 BuildMetaupgradeCache()");
            }
            const bool won = Fight(45, damage);
            if (!check(won, std::string(room) + " vencido por los dos: " + State()))
                return;
            if (std::string(room) == "D_Boss01") {
                check(a.Is("Mod('SameRoom').IsEnding('E_Intro') and Mod('SameRoom').IsEnding('E_Story01') and Mod('SameRoom').IsEnding('Return01') and not Mod('SameRoom').IsEnding('D_Boss01')"),
                      "salas de superficie y final reconocidas como individuales");
                a.Do("local prev = CurrentRun.CurrentRoom.Encounter CurrentRun.CurrentRoom.Encounter = { Name = 'BossHadesPeaceful' } _G._hcoPeacefulFight = Mod('SameRoom').Fight('D_Boss01') CurrentRun.CurrentRoom.Encounter = prev");
                check(a.Is("_G._hcoPeacefulFight == false"), "BossHadesPeaceful (10mo escape) no comparte combate con el amigo");
                a.Do("CurrentRun.CurrentRoom.Name = 'E_Intro'");
                check(Until(2, [&] { return !a.Is("FriendVisible()"); }), "en superficie (E_Intro) el amigo se oculta para evitar bloqueos");
                a.Do("CurrentRun.CurrentRoom.Name = 'D_Boss01'");
            }
        }
    }

    void Death() {
        if (!check(Enter("A_Combat10") && Until(6, [&] { return Number(a, "FoeCount()") > 0 && SameFoes(); }), "pelean juntos"))
            return;
        check(a.Get("FriendBarShows()") == "100" && b.Get("FriendBarShows()") == "100", "cada uno ve la barra de vida del otro");
        b.Do("HurtMe(20)");
        check(Until(2, [&] { return a.Get("FriendBarShows()") == b.Get("math.floor(100 * CurrentRun.Hero.Health / CurrentRun.Hero.MaxHealth + 0.5)"); }) && a.Get("FriendBarShows()") != "100",
              "y baja cuando le pegan: " + a.Get("FriendBarShows()") + "%");
        // --- Muere el anfitrion
        const int hisRewards = Number(a, "Rewards"), myRewards = Number(b, "Rewards");
        a.Do("Still = true CheckLavaPresentation(CurrentRun.Hero, CurrentRun.Hero.ObjectId, { DamageAmount = 5 })");
        check(a.Is("ScreenAnchors.LavaVignette ~= nil"), "muere sobre lava");
        a.Do("HurtMe(9999)");
        check(Until(3, [&] { return a.Is("Mod('OwnRun').Spectating") && b.Is("Shown('murió')"); }) && a.Get("Deaths") == "0",
              "el que muere queda mirando: " + a.Get("AllTexts()") + "  //  " + b.Get("AllTexts()"));
        // Ya muerto, la lava donde quede escondido no tine la pantalla; tampoco la que lo mato.
        a.Do("CheckLavaPresentation(CurrentRun.Hero, CurrentRun.Hero.ObjectId, { DamageAmount = 5 })");
        check(Until(3, [&] { return a.Is("ScreenAnchors.LavaVignette == nil"); }) && a.Is("not CurrentRun.Hero.LavaPresentationActive"), "sin el filtro de la lava");
        check(Until(3, [&] { return !b.Is("FriendVisible()"); }), "desaparece de la sala del otro");
        check(Until(3, [&] { return a.Is("Hero.X < -5000"); }), "su personaje queda lejos de los enemigos");
        if (!check(Fight(20, 60, false, true), "el otro termina la pelea solo: " + State()))
            return;
        Wait(1);
        check(Number(a, "Rewards") == hisRewards && Number(b, "Rewards") == myRewards + 1, "el premio es solo para el que sigue vivo");
        const int x = arrivals(a), y = arrivals(b);
        b.Do("SetDoor('A_Combat11') Use(1)");
        check(Until(8, [&] { return arrivals(b) > y && arrivals(a) > x; }) && a.Get("CurrentRun.CurrentRoom.Name") == "A_Combat11",
              "pasa solo a la sala del que sigue vivo: " + a.Get("RoomInfo()"));
        check(Until(6, [&] { return Number(b, "FoeCount()") > 0 && Number(a, "FoeCount()") == Number(b, "FoeCount()"); }), "y ve su pelea: " + State());

        // --- Revivir
        const auto boons = [&](Pc &pc, const char *name) {
            Until(2, [&] { return !pc.Is("BoonsReady()"); });
            pc.Do("thread(OpenBoons, '" + std::string(name) + "')");
            return Until(3, [&] { return pc.Is("BoonsReady()"); });
        };
        check(boons(b, "WeaponUpgrade") && !b.Is("HasRevive()"), "el martillo no ofrece revivir");
        b.Do("thread(CloseBoons)");
        check(boons(b, "TrialUpgrade") && !b.Is("HasRevive()"), "Caos tampoco");
        b.Do("thread(CloseBoons)");
        check(boons(b, "HermesUpgrade") && b.Is("HasRevive()"), "la de Hermes si");
        b.Do("thread(CloseBoons)");
        check(boons(b, "ZeusUpgrade") && b.Is("HasRevive()") && b.Is("Shown('Revivir a Otro')"), "la bendicion de Zeus si: " + b.Get("AllTexts()"));
        b.Do("thread(RerollBoons)");
        Wait(0.6);
        check(b.Is("BoonsReady()") && b.Is("HasRevive()"), "y sigue ahi al cambiar las opciones");
        check(Until(2, [&] { return b.Is("PressReviveWithPad()"); }), "el mando alcanza el boton y activa la opcion por el menu real");
        check(Until(3, [&] { return !a.Is("Mod('OwnRun').Spectating"); }) && a.Is("CurrentRun.Hero.Health == math.floor(CurrentRun.Hero.MaxHealth / 2)"),
              "revive con la mitad de la vida: " + a.Get("CurrentRun.Hero.Health .. '/' .. CurrentRun.Hero.MaxHealth"));
        check(a.Is("math.abs(Hero.X) < 3000") && Until(3, [&] { return b.Is("FriendVisible()"); }), "al lado del amigo, y se vuelven a ver");
        a.Do("Still = false");
        check(boons(b, "ZeusUpgrade") && !b.Is("HasRevive()"), "con los dos vivos no hay opcion de revivir");
        b.Do("thread(CloseBoons)");
        check(Fight(40, 60), "terminan la pelea juntos: " + State());

        // --- Mueren los dos
        check(Enter("A_Combat12"), "siguen juntos: " + a.Get("RoomInfo()"));
        Wait(1);
        b.Do("Still = true HurtMe(9999)");
        Until(3, [&] { return b.Is("Mod('OwnRun').Spectating"); });
        check(b.Get("Deaths") == "0", "ahora mira el otro");
        a.Do("Still = true HurtMe(9999)");
        check(Until(6, [&] { return a.Get("Deaths") == "1" && b.Get("Deaths") == "1"; }), "si caen los dos, termina la fuga de los dos: " + State());

        // --- La casa
        a.Do("GoHome()");
        Wait(1);
        check(!a.Is("FriendVisible()"), "en la casa solo, no se ve a nadie");
        b.Do("GoHome()");
        check(Until(4, [&] { return a.Is("FriendVisible()") && b.Is("FriendVisible()"); }), "en la casa se ven los dos");
        a.Do("Still = false");
        b.Do("Still = false");
        Wait(1.5);
        const double apart = std::hypot(std::atof(a.Get("Hero.X").c_str()) - b.ghost.x, std::atof(a.Get("Hero.Y").c_str()) - b.ghost.y);
        check(apart < 150, "y caminan por la casa: a " + std::to_string(static_cast<int>(apart)) + " de distancia");
    }
};
