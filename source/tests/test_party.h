// Tres y cuatro jugadores. Lo incluye test_rooms.cpp.
//   tres, cuatro              conectarse, ir juntos de sala en sala, y que uno se vaya y vuelva
//   trespelea, cuatropelea    los mismos enemigos para todos, con la vida que toca; morir y revivir
//   trestrueque, cuatrotrueque  un trueque por persona en cada tienda
#pragma once

struct Party {
    std::function<bool(bool, const std::string &)> check;
    explicit Party(std::function<bool(bool, const std::string &)> c) : check(std::move(c)) {}

    static std::string Num(int n) { return std::to_string(n); }
    static bool All(const std::function<bool(Pc &)> &is) {
        for (Pc &pc : g_pcs)
            if (pc.running && !is(pc))
                return false;
        return true;
    }
    static bool AllAre(const std::string &expression) {
        return All([&](Pc &pc) { return pc.Is(expression); });
    }
    static void AllDo(const std::string &code) {
        for (Pc &pc : g_pcs)
            pc.Do(code);
    }
    static std::string Each(const std::string &expression) {
        std::string text;
        for (Pc &pc : g_pcs)
            text += (text.empty() ? "" : "  //  ") + pc.Get(expression);
        return text;
    }
    static int Number(Pc &pc, const std::string &expression) { return std::atoi(pc.Get(expression).c_str()); }
    static bool Ready() { return AllAre("DoorsReady()"); }
    static std::string Room(Pc &pc) { return pc.Get("CurrentRun.CurrentRoom.Name"); }
    // Todos en la misma sala, a la misma altura y en el mismo espejo.
    static bool Together() {
        const auto where = [](Pc &pc) { return pc.Get("CurrentRun.CurrentRoom.Name .. tostring(CurrentRun.CurrentRoom.Flipped) .. (CurrentRun.CurrentRoom.HcoDepth or 1)"); };
        const std::string first = where(g_pcs[0]);
        return All([&](Pc &pc) { return where(pc) == first; });
    }
    static std::vector<int> Arrived() {
        std::vector<int> list;
        for (Pc &pc : g_pcs)
            list.push_back(Number(pc, "Arrivals"));
        return list;
    }
    static bool AllArrive(const std::vector<int> &before, double seconds = 8) {
        return Until(seconds, [&] {
            for (size_t i = 0; i < g_pcs.size(); ++i)
                if (g_pcs[i].running && Number(g_pcs[i], "Arrivals") <= before[i])
                    return false;
            return true;
        });
    }
    // Todos eligen puerta y se espera a que lleguen. La 1 del anfitrion lleva a esa sala.
    static bool Go(const char *room = nullptr, double delay = 0) {
        if (!Until(8, Ready))
            return false;
        const std::vector<int> before = Arrived();
        if (room)
            g_pcs[0].Do("SetDoor('" + std::string(room) + "')");
        for (Pc &pc : g_pcs) {
            pc.Do("Use(" + Num(room ? 1 + (&pc != &g_pcs[0]) : 1 + std::rand() % 2) + ")");
            if (delay > 0)
                Wait(delay);
        }
        return AllArrive(before);
    }
    static std::string Friends() { return Num(static_cast<int>(g_pcs.size()) - 1); }
    static bool Connected() {
        return AllAre("#Mod('Friends').All() == " + Friends() + " and (function() for _, f in ipairs(Mod('Friends').All()) do if not f.Connected or not f.Peer then return false end end return true end)()");
    }
    // El numero que tiene ese jugador en la pantalla de otro, o 0.
    static int NumberIn(Pc &pc, Pc &other) {
        const char *names[] = {"Otro", "Amigo", "Tercero", "Cuarto"}; // los del Steam simulado
        return Number(pc, std::string("(function() for _, f in ipairs(Mod('Friends').All()) do if f.Name == '") + names[other.user - 1] + "' then return f.Number end end return 0 end)()");
    }
    static bool Sees(Pc &pc, Pc &other) {
        const int number = NumberIn(pc, other);
        return number > 0 && pc.Is("FriendVisible(" + Num(number) + ")");
    }
    // Todos se ven entre todos, y cada uno esta donde dice su dueno.
    static bool AllSee() {
        for (Pc &pc : g_pcs)
            for (Pc &other : g_pcs) {
                if (&pc == &other)
                    continue;
                const int number = NumberIn(pc, other);
                if (!Sees(pc, other) || std::hypot(pc.ghosts[number - 2].x - std::atof(other.Get("Hero.X").c_str()), pc.ghosts[number - 2].y - std::atof(other.Get("Hero.Y").c_str())) > 250)
                    return false;
            }
        return true;
    }

    bool Connect() {
        const char *weapons[] = {"SwordWeapon", "BowWeapon", "ShieldWeapon", "SpearWeapon"};
        for (Pc &pc : g_pcs)
            pc.Do(std::string("StartFakeRun('") + weapons[pc.user - 1] + "', 2)");
        if (!check(Until(4, Ready), "todos empiezan una fuga"))
            return false;
        g_pcs[0].Do("Keys[0x77] = true");
        Wait(0.4);
        for (size_t i = 1; i < g_pcs.size(); ++i)
            g_fake.AcceptInvite(static_cast<int>(i) + 1, g_fake.LastLobby());
        if (!check(Until(8, Connected), "todos conectados con todos: " + Each("AllTexts()")))
            return false;
        for (Pc &pc : g_pcs) // cada uno por su lado
            pc.Do("CenterX, CenterY = " + Num(600 + pc.user * 350) + ", " + Num(300 + pc.user % 2 * 500));
        check(Until(4, AllSee), "y se ven entre todos, cada uno en su lugar");
        return true;
    }

    void Rooms() {
        const char *colors[] = {"40,110,255", "40,220,70", "", ""};
        std::set<std::string> different;
        bool same = true;
        for (Pc &pc : g_pcs) {
            const std::string own = pc.Get("OutlineOf('yo')");
            different.insert(own);
            same &= pc.user > 2 || own == colors[pc.user - 1];
            for (Pc &other : g_pcs)
                same &= &pc == &other || other.Get("OutlineOf('amigo', " + Num(NumberIn(other, pc)) + ")") == own;
        }
        check(same && different.size() == g_pcs.size(), "cada uno tiene un color distinto, el mismo en todas las pantallas: " + Each("OutlineOf('yo')"));
        check(AllAre("(function() for _, f in ipairs(Mod('Friends').All()) do if not Shown(f.Name) then return false end end return true end)()"), "se ven todos los nombres: " + Each("AllTexts()"));
        Pc &last = g_pcs.back();
        check(g_pcs[0].Get("FriendLook(" + Num(NumberIn(g_pcs[0], last)) + ")").find(last.user == 3 ? "ShieldWeapon" : "SpearWeapon") == 0, "y el arma de cada uno: " + g_pcs[0].Get("FriendLook(" + Num(NumberIn(g_pcs[0], last)) + ")"));

        // El ultimo en elegir: nadie sale antes
        Until(5, Ready);
        std::vector<int> before = Arrived();
        for (size_t i = 0; i + 1 < g_pcs.size(); ++i)
            g_pcs[i].Do("Use(1)");
        Wait(1);
        check(Arrived() == before && g_pcs[0].Is("Shown('Esperando a que')"), "si falta uno solo por elegir, esperan todos: " + g_pcs[0].Get("AllTexts()"));
        last.Do("Use(2)");
        check(AllArrive(before) && Together(), "y salen juntos: " + Each("RoomInfo()"));

        int crossed = 0, together = 0;
        std::string path;
        for (int i = 0; i < 16; ++i) {
            if (!Go(nullptr, std::rand() % 2 * 0.05))
                break;
            ++crossed;
            // Los que eligieron la tienda van a la tienda, y se juntan en la siguiente.
            const std::string depth = g_pcs[0].Get("CurrentRun.CurrentRoom.HcoDepth");
            std::set<std::string> rooms;
            for (Pc &pc : g_pcs)
                rooms.insert(Room(pc));
            bool shop = false;
            for (const std::string &room : rooms)
                shop |= room.find("Shop") != std::string::npos;
            const bool good = Together() || (shop && rooms.size() == 2 && AllAre("CurrentRun.CurrentRoom.HcoDepth == " + depth));
            together += good;
            path += " " + Room(g_pcs[0]);
            if (!good)
                std::printf("  distinta sala: %s\n", Each("RoomInfo()").c_str());
        }
        check(crossed == 16 && together == 16, Num(together) + " de " + Num(crossed) + " puertas juntos:" + path + (crossed < 16 ? "  " + Each("AllTexts()") : ""));

        // Uno se va: los demas siguen, sin su personaje
        Until(5, Ready);
        Pc &gone = g_pcs[1];
        const int before2 = NumberIn(g_pcs[0], gone);
        gone.Do("Keys[0x78] = true");
        check(Until(6, [&] { return Number(g_pcs[0], "#Mod('Friends').All()") == static_cast<int>(g_pcs.size()) - 2 && !g_pcs[0].Is("FriendVisible(" + Num(before2) + ")"); }) &&
                  Sees(g_pcs[0], last), "si uno sale de la sala, los demas siguen conectados: " + g_pcs[0].Get("AllTexts()"));
        before = Arrived();
        for (Pc &pc : g_pcs)
            if (&pc != &gone)
                pc.Do("SetDoor('B_Combat07') Use(1)");
        check(Until(8, [&] { return Number(g_pcs[0], "Arrivals") > before[0] && Number(last, "Arrivals") > before.back(); }) && Room(g_pcs[0]) == Room(last), "y siguen sin el: " + Each("RoomInfo()"));
        g_fake.AcceptInvite(gone.user, g_fake.LastLobby());
        // En la lista comun queda ultimo: cambian los lugares, no los personajes.
        check(Until(8, Connected), "vuelve a entrar a la misma sala de Steam");
        Until(5, Ready);
        before = Arrived();
        gone.Do("SetDoor('B_Combat05') Use(1)");
        check(Until(8, [&] { return Room(gone) == Room(g_pcs[0]); }) && Until(5, [&] { return Number(g_pcs[0], "Mod('Friends').HeroesHere()[" + Friends() + "] and 1 or 0") == 1; }), "y los alcanza con una puerta: " + Each("RoomInfo()"));

        // Se va el que hizo la sala: los demas siguen igual
        if (g_pcs.size() > 3) {
            g_pcs[0].Do("Keys[0x78] = true");
            check(Until(8, [&] {
                      for (size_t i = 1; i < g_pcs.size(); ++i)
                          if (Number(g_pcs[i], "Mod('Friends').AnyConnected() and #Mod('Friends').All() or 0") != static_cast<int>(g_pcs.size()) - 2)
                              return false;
                      return true;
                  }), "si se va el que invito, los otros tres siguen conectados: " + Each("AllTexts()"));
        }
        AllMenus();
    }

    // Con varios amigos, el menu tiene un renglon por cada uno y se elige de quien ver las bendiciones.
    void AllMenus() {
        Pc &pc = g_pcs.back();
        g_pcs[1].Do("GiveBoon('ZeusWeaponTrait', 'Rare', 3)"), g_pcs[2].Do("GiveBoon('AresRushTrait', 'Epic', 1)");
        Until(4, [&] { return pc.Is("Mod('Boons').Known()[2] ~= nil"); });
        Wait(0.5);
        pc.Do("Keys[0x75] = true");
        check(Menus::Open(pc, "Menu") && pc.Is("Shown('Contorno de mis amigos')") && pc.Is("Shown('Efectos de mis amigos')") && pc.Is("Shown('Bendiciones de tus amigos')"), "el menu habla de todos: " + pc.Get("AllTexts()"));
        pc.Do("for key, piece in pairs(Mod('Window').Current().Components) do if TextOf(key) == 'Bendiciones de tus amigos' then PressedKey = key:match('^[^/]+') end end");
        Menus::Press(pc, pc.Get("PressedKey"));
        check(Menus::Open(pc, "BoonList"), "se abren sus bendiciones: " + pc.Get("AllTexts()"));
        const std::string first = pc.Get("AllTexts()");
        std::string other;
        for (const char *key : {"otro2", "otro3", "otro4"})
            if (pc.Is(std::string("Piece('") + key + "') ~= nil") && Menus::Press(pc, key) && Menus::Open(pc, "BoonList") && pc.Get("AllTexts()") != first)
                other = key;
        check(!other.empty(), "y se puede pasar de un amigo a otro: " + other);
        pc.Do("PressControl('Cancel')");
        Menus::Open(pc, "Menu");
        pc.Do("PressControl('Cancel')");
        Until(2, [&] { return pc.Get("WindowName()") == "nada"; });
    }

    //---------------------------------------------------------------- Peleas
    static bool SameFoes() {
        const std::string foes = g_pcs[0].Get("FoeList()");
        return !foes.empty() && All([&](Pc &pc) { return pc.Get("FoeList()") == foes; });
    }
    static std::string State() { return Each("RoomInfo() .. ' ' .. FoeList()"); }
    bool Enter(const char *room) {
        AllDo("Combat = true");
        return Go(room) && Until(8, [] { return AllAre("FoeCount() > 0"); });
    }
    bool Fight(double seconds, int damage, const std::function<bool(Pc &)> &hits = nullptr) {
        double next = 0;
        const bool won = Until(seconds, [&] {
            if (Now() > next) {
                next = Now() + 0.15;
                for (Pc &pc : g_pcs)
                    if (pc.running && (!hits || hits(pc)))
                        pc.Do("Hit(math.random(20), " + Num(damage) + ")");
            }
            return Ready();
        });
        if (!won)
            for (Pc &pc : g_pcs)
                std::printf("  jugador %d, trabado en:%s\n", pc.user, pc.Get("Stuck()").c_str());
        return won;
    }
    // De los ataques que vio el dueno de los enemigos, cuantos vio tambien ese PC, y contra el mismo jugador.
    void SameAttacks(double seconds, bool several = true) {
        AllDo("Attacks = {}");
        const double from = Now();
        Wait(seconds);
        std::vector<Fights::Shot> owner;
        Pc *boss = nullptr;
        for (Pc &pc : g_pcs)
            if (pc.Is("Mod('SharedEnemies').IsOwner()"))
                boss = &pc;
        if (!check(boss != nullptr, "alguien maneja a los enemigos"))
            return;
        owner = Fights::Shots(*boss);
        std::set<int> attacked;
        for (Pc &pc : g_pcs) {
            if (&pc == boss)
                continue;
            std::vector<Fights::Shot> copy = Fights::Shots(pc);
            int total = 0, found = 0, same = 0;
            for (const Fights::Shot &s : owner) {
                if (s.at < from + 0.3 || s.at > from + seconds - 0.6)
                    continue;
                ++total;
                if (s.who)
                    attacked.insert(s.who);
                for (Fights::Shot &c : copy)
                    if (!c.used && c.foe == s.foe && c.weapon == s.weapon && std::fabs(c.at - s.at) < 0.6) {
                        c.used = true, ++found, same += c.who == s.who || !c.who || !s.who;
                        break;
                    }
            }
            check(total > 2 && total - found <= std::max(1.0, total * 0.1) && same >= found * 0.95,
                  "jugador " + Num(pc.user) + ": " + Num(found) + " de " + Num(total) + " ataques se ven igual, " + Num(same) + " contra el mismo jugador");
        }
        check(attacked.size() > 1 || !several, "los enemigos atacan a mas de uno: " + Num(static_cast<int>(attacked.size())));
    }

    void FightTogether() {
        if (!check(Enter("A_Combat10") && Until(3, SameFoes), "los mismos enemigos para todos: " + State()))
            return;
        // Tienen mas vida cuantos mas somos: 1.75 con dos, 2.5 con tres, 3.25 con cuatro.
        const std::string factor = g_pcs[0].Get("(function() for id, e in pairs(ActiveEnemies) do if e.RequiredKill and EnemyData[e.Name] and EnemyData[e.Name].MaxHealth then "
                                                "return string.format('%.2f', e.MaxHealth / EnemyData[e.Name].MaxHealth) end end end)()");
        check(factor == (g_pcs.size() == 3 ? "2.50" : "3.25"), "con mas vida porque somos " + Num(static_cast<int>(g_pcs.size())) + ": x" + factor);
        // The generated foe can spend its first turn moving instead of attacking.
        // Collect more samples without relaxing the agreement or target assertions.
        SameAttacks(16);
        const std::string before = g_pcs[0].Get("FoeList()");
        g_pcs.back().Do("Hit(1, 10)");
        check(Until(2, [&] { return g_pcs[0].Get("FoeList()") != before && SameFoes(); }), "el golpe de uno le baja la vida en todos: " + State());

        // Muere uno, y otro lo revive
        Pc &dead = g_pcs[1], &healer = g_pcs[2];
        dead.Do("Still = true HurtMe(99999)");
        check(Until(4, [&] { return dead.Is("Mod('OwnRun').Spectating") && !Sees(g_pcs[0], dead) && !Sees(healer, dead) && healer.Is("Shown('murió')"); }),
              "el que muere queda mirando, y desaparece de las pantallas de los demas: " + dead.Get("AllTexts()"));
        const int rewards = Number(dead, "Rewards");
        check(Fight(25, 90, [&](Pc &pc) { return &pc != &dead; }) && Number(dead, "Rewards") == rewards, "los demas terminan la pelea: " + State());
        const std::vector<int> old = Arrived();
        AllDo("Combat = false");
        for (Pc &pc : g_pcs)
            if (&pc != &dead)
                pc.Do("Use(1)");
        check(AllArrive(old) && Room(dead) == Room(g_pcs[0]), "y pasa con ellos a la sala siguiente: " + Each("RoomInfo()"));
        Until(5, Ready);
        healer.Do("thread(OpenBoons, 'ZeusUpgrade')");
        check(Until(3, [&] { return healer.Is("BoonsReady() and HasRevive()"); }), "cualquiera puede revivirlo con una bendicion");
        check(Until(2, [&] { return healer.Is("PressReviveWithPad()"); }), "el mando elige revivir tambien con varios amigos");
        check(Until(4, [&] { return !dead.Is("Mod('OwnRun').Spectating") && Sees(g_pcs[0], dead) && Sees(healer, dead); }) && !g_pcs[0].Is("Shown('murió')"), "revive, y todos lo vuelven a ver");
        dead.Do("Still = false");

        // Se detiene el que maneja a los enemigos, y despues se va
        Wait(1); // al revivirlo, las puertas de quien lo hizo se abren otra vez
        if (!check(Enter("A_Combat12"), "otra pelea: " + State()))
            return;
        Wait(1);
        Pc *owner = &g_pcs[0];
        for (Pc &pc : g_pcs)
            if (pc.Is("Mod('SharedEnemies').IsOwner()"))
                owner = &pc;
        owner->Do("Keys[0x78] = true");
        const auto others = [&](const std::function<bool(Pc &)> &is) {
            return All([&](Pc &pc) { return &pc == owner || is(pc); });
        };
        const auto oneOwner = [&] {
            int owners = 0;
            for (Pc &pc : g_pcs)
                owners += &pc != owner && pc.Is("Mod('SharedEnemies').IsOwner()");
            return owners == 1;
        };
        check(Until(8, oneOwner), "si se va el que los manejaba, sigue otro: " + Each("tostring(Mod('SharedEnemies').IsOwner())"));
        double next = 0;
        check(Until(25, [&] {
                  if (Now() > next) {
                      next = Now() + 0.15;
                      for (Pc &pc : g_pcs)
                          pc.Do("Hit(math.random(20), 90)");
                  }
                  return others([](Pc &pc) { return pc.Is("DoorsReady()"); });
              }), "y los demas terminan la pelea juntos: " + State());
    }

    void Boss() {
        if (!check(Enter("A_Boss01"), "el primer jefe, entre todos: " + State()))
            return;
        Wait(1);
        SameAttacks(16, false);
        check(Fight(40, 260), "vencido: " + State());
    }

    //---------------------------------------------------------------- Trueque
    bool ToShop(const char *room) {
        AllDo("Combat = false");
        if (!Until(5, Ready))
            return false;
        AllDo("SetDoor('" + std::string(room) + "')");
        const std::vector<int> before = Arrived();
        AllDo("Use(1)");
        const bool there = AllArrive(before) && Until(5, Ready) && All([&](Pc &pc) { return Room(pc) == room; });
        AllDo("CurrentRun.CurrentRoom.ChosenRewardType = 'Shop' AddCharon()");
        return there && Until(3, [] { return AllAre("CharonText() ~= 'nada'"); });
    }
    // Uno le ofrece plata a otro. Con varios, primero elige con quien.
    bool Offer(Pc &from, Pc &to) {
        const std::string name = from.Get("Mod('Friends').Get(" + Num(NumberIn(from, to)) + ").Name");
        from.Do("TalkToCharon()");
        if (!Until(2, [&] { const std::string w = from.Get("WindowName()"); return w == "TradeWho" || w == "Trade"; }))
            return false;
        if (from.Get("WindowName()") == "TradeWho") {
            from.Do("PressedKey = nil for key in pairs(Mod('Window').Current().Components) do if key:find('^amigo') and TextOf(key) == '" + name + "' then PressedKey = key:match('^[^/]+') end end");
            Menus::Press(from, from.Get("PressedKey"));
        }
        if (!Menus::Open(from, "Trade", 3) || !from.Is("Mod('Window').Current().Friend.Name == '" + name + "'"))
            return false;
        from.Do("local p = Piece('oro/doy').Args Mouse = { p.BarX + p.BarWidth, p.Y, false }");
        Wait(0.06);
        from.Do("local p = Piece('oro/doy').Args Mouse = { p.BarX + p.BarWidth, p.Y, true }");
        Wait(0.06);
        from.Do("Mouse[3] = false");
        Wait(0.06);
        from.Do("Mouse = nil");
        Menus::Press(from, "proponer");
        return Until(2, [&] { return from.Get("WindowName()") == "nada"; });
    }
    static bool Accept(Pc &pc) {
        if (!Menus::Open(pc, "TradeQuestion", 4))
            return false;
        Wait(0.8);
        Menus::Press(pc, "aceptar");
        if (!Menus::Open(pc, "TradeOffer", 3))
            return false;
        Wait(0.8);
        return Menus::Press(pc, "aceptar");
    }

    void Trades() {
        AllDo("CurrentRun.Money = 100");
        if (!check(ToShop("A_Shop01"), "todos en la tienda, y Caronte les ofrece el trueque: " + Each("CharonText()")))
            return;
        Pc &a = g_pcs[0], &b = g_pcs[1], &c = g_pcs[2];
        check(a.Get("CharonText()").find("Hacer un trueque") != std::string::npos, "con varios, no nombra a nadie: " + a.Get("CharonText()"));
        // Mientras "a" espera a "b", "c" le ofrece a "a": vale una sola a la vez
        check(Offer(a, b), "se elige con quien");
        check(Until(3, [&] { return b.Get("WindowName()") == "TradeQuestion"; }) && c.Get("WindowName()") == "nada", "la pregunta le llega solo a ese");
        check(Accept(b) && Until(4, [&] { return a.Get("CurrentRun.Money") == "0" && b.Get("CurrentRun.Money") == "200"; }), "y se hace: " + Each("CurrentRun.Money"));
        check(Until(3, [&] { return a.Get("CharonText()") == "nada" && b.Get("CharonText()") == "nada"; }), "los dos que ya cambiaron no pueden otra vez: " + Each("CharonText()"));
        // El que quedo le ofrece a uno que ya hizo el suyo
        if (g_pcs.size() == 3) {
            check(Offer(c, a) && Until(4, [&] { return c.Is("Shown('ya hizo su trueque en esta tienda')"); }) && a.Get("WindowName()") == "nada", "al que ya hizo el suyo no se le pregunta, y se avisa: " + c.Get("AllTexts()"));
            check(Offer(c, b) && Until(4, [&] { return c.Get("CharonText()") == "nada"; }) && c.Get("CurrentRun.Money") == "100", "entre tres, uno se queda sin: " + c.Get("CharonText()"));
        } else {
            Pc &d = g_pcs[3];
            check(Offer(d, c) && Accept(c) && Until(4, [&] { return d.Get("CurrentRun.Money") == "0" && c.Get("CurrentRun.Money") == "200"; }), "entre cuatro, los otros dos hacen el suyo: " + Each("CurrentRun.Money"));
            check(Until(3, [] { return AllAre("CharonText() == 'nada'"); }), "y no queda ninguno mas");
        }
        // En la tienda siguiente, otra vez. Dos le ofrecen al mismo: se pregunta de a una
        AllDo("CurrentRun.Money = 100");
        if (!check(ToShop("B_Shop01"), "en otra tienda, todos pueden otra vez: " + Each("CharonText()")))
            return;
        check(Offer(b, a) && Offer(c, a) && Menus::Open(a, "TradeQuestion", 3), "dos le ofrecen al mismo");
        check(Accept(a) && Until(5, [&] { return a.Get("CurrentRun.Money") == "200" && c.Is("Shown('ya hizo su trueque en esta tienda')"); }) &&
                  Number(b, "CurrentRun.Money") + Number(c, "CurrentRun.Money") == 100, "acepta una, y el otro conserva lo suyo: " + Each("CurrentRun.Money"));
        AllMenus();
    }

    void Run(const std::string &part) {
        if (!Connect())
            return;
        const std::string what = part.substr(part[0] == 't' ? 4 : 6);
        if (what == "pelea")
            FightTogether();
        else if (what == "jefe")
            Boss();
        else if (what == "trueque")
            Trades();
        else
            Rooms();
        AllDo("ForgetJumps()");
    }
};