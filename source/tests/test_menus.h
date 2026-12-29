// Menus del mod, tienda y trueque, con los dos jugadores conectados. Lo incluye test_rooms.cpp.
// Los botones se pulsan como lo hace el juego: el motor avisa a la pantalla que los estaba esperando.
#pragma once

struct Menus {
    Pc &a, &b;
    std::function<bool(bool, const std::string &)> check;
    std::function<bool()> ready;
    std::function<int(Pc &)> arrivals;

    static std::string Str(const std::string &s) { return "'" + s + "'"; }
    static bool Open(Pc &pc, const char *name, double seconds = 2) {
        return Until(seconds, [&] { return pc.Get("WindowName()") == name; });
    }
    static bool Press(Pc &pc, const std::string &key) {
        const bool pressed = pc.Is("Press(" + Str(key) + ")");
        Wait(0.12); // el juego vuelve a mirar los botones 0,05 s despues
        return pressed;
    }
    static std::string Room(Pc &pc) {
        const std::string info = pc.Get("RoomInfo()");
        return info.substr(0, info.find('|'));
    }
    static int Depth(Pc &pc) { return std::atoi(pc.Get("CurrentRun.CurrentRoom.HcoDepth or 1").c_str()); }

    // Una imagen que no existe no se ve ni se puede pulsar.
    void Arts() {
        int used = 0;
        for (Pc *pc : {&a, &b}) {
            used += std::atoi(pc->Get("(function() local count = 0 for _ in pairs(Arts) do count = count + 1 end return count end)()").c_str());
            const std::string missing = pc->Get("(function() local text = io.open(MOD_DIR .. '/../../Game/Animations/ZHcoOnline.sjson'):read('*a') local names, out = {}, {} "
                "for name in text:gmatch('Name = \"([^\"]+)\"') do names[name] = true end "
                "for name in pairs(Arts) do if not names[name] then out[#out + 1] = name end end return table.concat(out, ' ') end)()");
            check(missing.empty(), "las imagenes de los menus existen " + missing);
        }
        check(used > 3, "y se usaron: " + std::to_string(used));
    }

    // --- Color, contorno, dash y como se abre
    void Settings() {
        Until(5, ready);
        const auto cut = [&](const std::string &name) { return a.Get("Mod('Window').Short('" + name + "', 13)"); };
        check(cut("Amigo") == "Amigo" && cut("ElDestructorDeMundos_77") == "ElDestructo..." && cut("Ñandúñandúñandú") == "Ñandúñandúñ..." && cut("Ñandúñandúñan") == "Ñandúñandúñan",
              "un nombre largo se corta sin romper los acentos: " + cut("Ñandúñandúñandú"));
        a.Do("Still = true Keys[0x75] = true");
        check(Open(a, "Menu") && a.Is("Shown('Menú online')") && a.Is("Shown('Brillo')"), "F6 abre el menu online");
        check(a.Get("HoveredKey()") == "paleta3.1", "con el mando ya hay algo elegido: " + a.Get("HoveredKey()"));
        // Hacia donde no hay nada elegible el juego llama a FreeFormSelectFailed: tiene que seguir existiendo.
        const auto toward = [&](const char *from, const char *way) {
            a.Do(std::string("Hover(Piece('") + from + "').Id) FreeFormSelectFailed(" + way + ")");
            return a.Get("HoveredKey()");
        };
        check(toward("dash", "0, 1") == "efectos" && toward("efectos", "0, 1") == "accion1" && toward("automatico", "-1, 0") == "dash" && toward("accion1", "0, 1") == "accion3" && toward("accion3", "0, 1") == "accion3" && toward("barra1", "1, 0") == "barra1",
              "con el mando se llega a los botones de abajo, y en el borde no pasa nada: " + toward("dash", "0, 1"));
        a.Do("Hover(Piece('paleta3.1').Id) Keys[0x75] = true");
        check(Until(2, [&] { return a.Get("WindowName()") == "nada" && !a.Is("Shown('Menú online')"); }) && a.Is("IsEmpty(ActiveScreens)"), "F6 lo cierra y no deja nada");
        check(a.Is("(function() FreeFormSelectFailed(0, 1) FreeFormSelectFailed(-1, 0) return true end)()"), "y sin menu, tampoco falla");
        a.Do("Controls.AdvancedTooltip = true");
        Wait(0.3);
        const bool early = a.Get("WindowName()") != "nada";
        check(!early && Open(a, "Menu", 1), "mantener el boton de las bendiciones lo abre, un toque no");
        Wait(1);
        check(a.Get("WindowName()") == "Menu", "seguir apretando no lo cierra");
        a.Do("Controls.AdvancedTooltip = false");

        check(Press(a, "paleta3.13") && a.Get("OutlineOf('yo')") == "13,13,255" && Until(2, [&] { return b.Get("OutlineOf('amigo')") == "13,13,255"; }),
              "un color de la paleta cambia el mio y mi amigo lo ve: " + a.Get("OutlineOf('yo')"));

        // Barra con el mando: la palanca a los costados
        a.Do("Hover(Piece('barra1').Id) Stick = 1");
        Wait(0.06);
        a.Do("Stick = 0");
        Wait(0.1);
        const std::string tap = a.Get("OutlineOf('yo')");
        a.Do("Stick = 1");
        Wait(0.9);
        a.Do("Stick = 0");
        Wait(0.05);
        const std::string held = a.Get("OutlineOf('yo')");
        check(tap != "13,13,255" && held != tap, "la palanca mueve la barra, un toque o seguido: " + tap + " -> " + held);
        a.Do("Hover(Piece('barra2').Id) Held[0x25] = true");
        Wait(0.6);
        a.Do("Held[0x25] = false");
        Wait(0.05);
        check(a.Get("OutlineOf('yo')") != held, "y las flechas tambien: " + a.Get("OutlineOf('yo')"));
        // Con el mouse: apretar y arrastrar, aunque se salga
        a.Do("Mouse = { 960, 540, false }");
        Wait(0.05);
        a.Do("local bar = Piece('barra1') Mouse = { bar.X, bar.Y, true }");
        Wait(0.05);
        const std::string middle = a.Get("OutlineOf('yo')");
        a.Do("Mouse = { 100, 900, true }");
        Wait(0.05);
        const std::string start = a.Get("OutlineOf('yo')");
        a.Do("Mouse = { 1500, 900, false }");
        Wait(0.05);
        a.Do("Mouse = { 1500, 900, true }");
        Wait(0.05);
        check(middle != start && a.Get("OutlineOf('yo')") == start, "con el mouse se arrastra y se suelta: " + middle + " -> " + start);
        a.Do("Mouse = nil");
        Press(a, "paleta1.19");
        check(a.Get("OutlineOf('yo')") == "255,255,255", "hay blanco: " + a.Get("OutlineOf('yo')"));
        check(Press(a, "automatico") && a.Get("OutlineOf('yo')") == "40,110,255" && a.Is("Piece('automatico').On"), "vuelve al color automatico");
        Press(a, "paleta3.1");

        // La intensidad: cambia los dos contornos de mi pantalla, sin tocar el color ni lo que ve mi amigo
        const auto strength = [](Pc &p, const char *who) {
            return p.Get(std::string("OutlineStrength('") + who + "')");
        };
        const std::string before = strength(a, "yo");
        a.Do("Hover(Piece('barra4').Id) Held[0x25] = true");
        Wait(3);
        a.Do("Held[0x25] = false");
        Wait(0.05);
        check(before == "2.00/0.57" && strength(a, "yo") == "1.00/0.25" && strength(a, "amigo") == "1.00/0.25" && strength(b, "yo") == before &&
                  a.Get("OutlineOf('yo')") == "255,13,13",
              "la barra del contorno lo afina: " + before + " -> " + strength(a, "yo"));
        a.Do("Stick = 1");
        Wait(3);
        a.Do("Stick = 0");
        Wait(0.05);
        check(strength(a, "yo") == "3.00/0.90" && a.Get("OutlineOf('yo')") == "255,13,13", "y lo refuerza: " + strength(a, "yo"));

        check(Press(a, "contorno") && a.Get("OutlineOf('yo')") == "nada" && Until(2, [&] { return b.Get("OutlineOf('amigo')") == "nada"; }),
              "apagar mi contorno lo apaga en los dos PC");
        check(b.Get("OutlineOf('yo')") == "40,220,70" && a.Get("OutlineOf('amigo')") == "40,220,70", "sin tocar el de mi amigo");
        check(Press(a, "contornoamigo") && a.Get("OutlineOf('amigo')") == "nada" && b.Get("OutlineOf('yo')") == "40,220,70", "el de mi amigo se apaga solo en mi pantalla");
        Press(a, "contorno");
        check(a.Get("OutlineOf('yo')") == "255,13,13" && Until(2, [&] { return b.Get("OutlineOf('amigo')") == "255,13,13"; }), "y vuelve");

        // Dash
        const auto trail = [&] { return a.Get("DashOf('yo', 'FireFx')") + " " + a.Get("DashOf('yo', 'FireGraphic')"); };
        check(Until(1, [&] { return trail() == "HcoTrail_0-4 HcoDash_0-4"; }), "mi dash es de mi color: " + trail());
        a.Do("SetWeaponProperty({ WeaponName = 'RushWeapon', DestinationId = 40000, Property = 'FireFx', Value = 'BlinkTrailVerticalB-Artemis' })");
        check(Until(1, [&] { return trail() == "HcoTrailArtemis_0-4 HcoDash_0-4"; }), "con la bendicion de Artemisa conserva su forma: " + trail());
        b.Do("Effects = {}");
        a.Do("HcoAction(4, 39, 0, 0, 0)");
        check(Until(2, [&] { return b.Is("Effects['HcoTrail_0-4']"); }), "mi amigo ve mi dash de mi color");
        check(Press(a, "dash") && Until(1, [&] { return trail() == "BlinkTrailVerticalB-Artemis ZagreusDashNoCollide"; }), "apagarlo devuelve el del juego: " + trail());
        Wait(0.3);
        b.Do("Effects = {}");
        a.Do("HcoAction(4, 39, 0, 0, 0)");
        check(Until(2, [&] { return b.Is("Effects['BlinkTrailVerticalB']"); }) && !b.Is("Effects['HcoTrail_0-4']"), "y mi amigo tambien lo ve normal");
        check(a.Is("(function() local text = io.open(MOD_DIR .. '/../../Game/Animations/ZHcoOnline.sjson'):read('*a') local names, count = {}, 0 "
                   "for name in text:gmatch('Name = \"([^\"]+)\"') do names[name] = true end "
                   "for _, base in ipairs({ 'BlinkTrailVerticalB', 'BlinkTrail-AthenaDark', 'BlinkTrailVerticalB-Artemis', 'BlinkTrailVerticalB-Zeus', "
                   "'ZagreusDashNoCollide', 'ZagreusDashNoCollide_Athena', 'ZagreusDashNoCollide_Zeus' }) do "
                   "for r = 0, 255, 15 do for g = 0, 255, 15 do for bl = 0, 255, 15 do "
                   "if not names[Mod('Dash').Colored(base, { r, g, bl })] then return false end count = count + 1 end end end end "
                   "for name in text:gmatch('\"(Hco[^\"]+)\"') do if not names[name] then return false end end return count > 30000 end)()"),
              "existe un efecto para cualquier color");

        const auto key = [&](const char *color) { return a.Get(std::string("Mod('Dash').Key({ ") + color + " })"); };
        check(key("0, 255, 0") == "16-4" && key("0, 150, 0") == "12-2-3" && key("0, 90, 0") == "12-2-2" && key("0, 40, 0") == "12-2-1" &&
                  key("0, 0, 0") == "negro" && key("60, 60, 60") == "gris1" && key("173, 173, 173") == "gris3" && key("255, 255, 255") == "blanco",
              "el dash distingue los tonos oscuros, los grises y el negro");

        // Guardado
        const std::string saved = a.Get("OutlineOf('yo')");
        a.Do("PressControl('Cancel')");
        check(Until(2, [&] { return a.Get("WindowName()") == "nada"; }), "el boton de volver lo cierra");
        std::ifstream file(a.mod + "/hco-config.txt");
        const std::string config((std::istreambuf_iterator<char>(file)), {});
        check(config.find("color = FF0D0D") != std::string::npos && config.find("contorno = si") != std::string::npos &&
                  config.find("contorno del amigo = no") != std::string::npos && config.find("dash de color = no") != std::string::npos &&
                  config.find("intensidad del contorno = 100") != std::string::npos,
              "queda guardado: " + config);
        a.Do("Mod('Look').Set('Dash', true) Mod('Look').Set('FriendOutline', true) Mod('Look').SetLevel(0) Mod('Look').Load()");
        check(a.Get("Mod('Look').Has('Dash')") == "false" && a.Get("Mod('Look').Has('FriendOutline')") == "false" && a.Is("Mod('Look').Has('Outline')") &&
                  a.Get("Mod('Look').ToHex(Mod('Look').Mine())") == "FF0D0D" && a.Get("Mod('Look').Level()") == "1",
              "y se vuelve a leer igual");
        a.Do("Mod('Look').Set('Dash', true) Mod('Look').Set('FriendOutline', true) Still = false");
        Connection();
        Ping();
        Arts();
    }

    void Connection() {
        a.Do("Keys[0x75] = true");
        Open(a, "Menu");
        check(a.Is("Shown('Salir de la sala')") && a.Is("Shown('Invitar a otro amigo')") && !a.Is("Shown('por Steam')"), "conectado, ofrece salir de la sala o invitar a alguien mas");
        Press(a, "accion2");
        check(Until(2, [&] { return a.Is("Shown('Invitar a un amigo por Steam')"); }), "salir de la sala desde el menu, y cambia el boton: " + a.Get("AllTexts()"));
        Press(a, "accion1");
        check(Until(2, [&] { return a.Is("Shown('Cancelar la invitación')"); }), "invitar desde el menu, sin teclado");
        check(Until(2, [&] { return a.Is("PressControl('Cancel')") || a.Get("WindowName()") == "nada"; }), "se puede cerrar mientras espera");
        Wait(0.5);
        g_fake.AcceptInvite(2, g_fake.LastLobby());
        check(Until(5, [&] { return a.Is("Shown('42 ms')") && b.Is("Shown('42 ms')"); }),
              "y se vuelven a conectar: " + a.Get("AllTexts()") + "  //  " + b.Get("AllTexts()"));
    }

    void Ping() {
        const auto color = [&] {
            return a.Get("(function() for id, text in pairs(Texts) do if text == '42 ms' then return table.concat(TextColors[id], ',') end end end)()");
        };
        check(a.Is("Shown('Amigo')") && !a.Is("Shown('Amigo  42')") && color() == "94,235,109,255", "42 ms en verde, separado del nombre: " + color());
        // Actualizar no crea nada de nuevo: eso era lo que parpadeaba.
        a.Do("Created = 0 local create = SpawnObstacle SpawnObstacle = function(args) Created = Created + (args.UseScreenLocation and 1 or 0) return create(args) end "
             "PingMs = 40 HcoRealFriend = HcoFriend HcoFriend = function(n) local name, _, order, connected, epoch = HcoRealFriend(n) PingMs = PingMs + 70 return name, name and PingMs, order, connected, epoch end");
        Wait(1.7);
        const std::string colors = a.Get("(function() for id, text in pairs(Texts) do if text:match('^%d+ ms$') then return text .. ' ' .. table.concat(TextColors[id], ',') end end end)()");
        check(a.Get("Created") == "0" && colors.find(" ms 255,") != std::string::npos, "el ping cambia sin parpadear, y con mala conexion va hacia el rojo: " + colors);
        a.Do("HcoFriend = HcoRealFriend");
    }

    // --- Con el juego en ingles no queda nada en castellano
    void English() {
        Until(5, ready);
        const auto clean = [&](Pc &pc, const std::string &what) { check(pc.Get("SpanishLeft()").empty(), what + ": " + pc.Get("AllTexts()")); };
        a.Do("Language = 'en' GiveBoon('ZeusWeaponTrait', 'Rare', 3) GiveBoon('AthenaRushTrait', 'Epic', 1)");
        b.Do("Language = 'fr' GiveBoon('DionysusWeaponTrait', 'Heroic', 1) GiveBoon('ZeusSecondaryTrait', 'Rare', 2)");
        Until(3, [&] { return a.Is("#Mod('Boons').Of(2) >= 2") && b.Is("#Mod('Boons').Of(2) >= 2"); });
        a.Do("Keys[0x75] = true");
        check(Open(a, "Menu") && a.Is("Shown('Online menu')") && a.Is("Shown('Brightness')") && a.Is("Shown([[Amigo's outline]])") && a.Is("Shown('Leave the lobby')"),
              "el menu online sale en ingles: " + a.Get("AllTexts()"));
        clean(a, "todo el menu");
        Press(a, "accion3");
        check(Open(a, "BoonList") && a.Is("Shown([[Amigo's current build]])"), "las bendiciones del amigo tambien: " + a.Get("AllTexts()"));
        a.Do("Hover(Piece('bendicion2').Id)");
        clean(a, "y su ficha");
        a.Do("PressControl('Cancel')");
        Open(a, "Menu");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });

        if (!check(ToShop("A_Shop01") && a.Get("CharonText()").find("Trade with Amigo") != std::string::npos, "Caronte ofrece el trueque: " + a.Get("CharonText()")))
            return;
        check(a.Is("Shown('Talk to Charon to trade')"), "y se avisa arriba: " + a.Get("AllTexts()"));
        a.Do("Language = 'ko'");
        check(Until(2, [&] { return a.Get("CharonText()").find("Amigo 님과 거래") != std::string::npos; }), "Caronte ofrece el trueque en coreano");
        a.Do("Language = 'en'");
        a.Do("TalkToCharon()");
        check(Open(a, "Trade") && a.Is("Shown('Choose what you give or get')"), "la ventana del trueque sale en ingles");
        clean(a, "toda la ventana");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });
        check(Propose(a, "ZeusWeaponTrait", "DionysusWeaponTrait") && a.Is("Shown('Waiting for Amigo to answer')"), "la espera: " + a.Get("AllTexts()"));
        clean(a, "nada mas en la espera");
        // El otro tiene el juego en frances: tambien ingles.
        check(Open(b, "TradeQuestion", 4) && b.Is("Shown('wants to trade with you')"), "en cualquier otro idioma tambien es ingles");
        clean(b, "el aviso");
        Wait(0.8);
        Press(b, "aceptar");
        check(Open(b, "TradeOffer", 3) && b.Is("Shown('You get')") && b.Is("Shown('Level 3')"), "la oferta");
        clean(b, "toda la oferta");
        Wait(0.8);
        Press(b, "aceptar");
        check(Until(4, [&] { return Traits(b).find("ZeusWeaponTrait Rare 3") != std::string::npos; }), "y el trueque se hace: " + Traits(b));
        // Cambiar el idioma con el juego abierto
        a.Do("Language = 'es' Keys[0x75] = true");
        check(Open(a, "Menu") && a.Is("Shown('Menú online')"), "al pasar el juego a castellano, el mod tambien");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });
        a.Do("Language = 'ko' Keys[0x75] = true");
        check(Open(a, "Menu") && a.Is("Shown('온라인 메뉴')") && a.Is("Shown('밝기')") &&
            a.Is("Shown('호스트의 형벌 규약')") && a.Is("Shown('대기실 나가기')"), "el menu online sale en coreano");
        check(a.Is("Mod('Texts')('Esperando a %s', 'Amigo') == 'Amigo 님을 기다리는 중'"), "la traduccion coreana conserva los argumentos");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });
    }

    // --- Las bendiciones del amigo
    void Boons() {
        Until(5, ready);
        a.Do("GiveBoon('ZeusWeaponTrait', 'Rare', 3) GiveBoon('AthenaRushTrait', 'Epic', 1)");
        b.Do("GiveBoon('DionysusWeaponTrait', 'Common', 1) GiveBoon('AresRushTrait', 'Heroic', 2)");
        Until(2, [&] { return b.Is("#Mod('Boons').Of(2) >= 3") && a.Is("#Mod('Boons').Of(2) >= 3"); });
        b.Do("Keys[0x75] = true");
        Open(b, "Menu");
        check(b.Is("Shown('Bendiciones de Amigo')") || b.Is("Shown('Bendiciones de')"), "el menu ofrece ver las bendiciones del amigo");
        Press(b, "accion3");
        check(Open(b, "BoonList") && b.Is("Shown('ZeusWeaponTrait')") && b.Is("Shown('Boon_Rare')") && b.Is("Shown('Nivel 3')"),
              "se ve la primera, con su rareza y nivel: " + b.Get("AllTexts()"));
        const std::string total = b.Get("Mod('Boons').Of(2)[1].Level");
        b.Do("Hover(Piece('bendicion2').Id)");
        check(b.Is("Shown('AthenaRushTrait')") && b.Is("Shown('Boon_Epic')"), "pasar por otra muestra la otra: " + b.Get("AllTexts()"));
        a.Do("GiveBoon('PoseidonSecondaryTrait', 'Common', 1)");
        check(Until(4, [&] { return b.Is("Piece('bendicion3') ~= nil and Shown('AthenaRushTrait')"); }), "si consigue otra, aparece sola");
        b.Do("PressControl('Cancel')");
        check(Open(b, "Menu"), "al cerrarla vuelve al menu");
        b.Do("PressControl('Cancel')");
        Until(2, [&] { return b.Get("WindowName()") == "nada"; });
        Arts();
        // Los numeros son los mismos que ve el dueno.
        const std::string mine = a.Get("(function() for _, t in pairs(CurrentRun.Hero.Traits) do if t.Name == 'ZeusWeaponTrait' then "
                                       "local d = DeepCopyTable(t) SetTraitTextData(t, { OldOnly = true }) return t.NewTotal[1] end end end)()");
        const std::string theirs = b.Get("(function() local real, value = CreateTextBoxWithFormat, nil CreateTextBoxWithFormat = function(args) value = args.LuaValue.NewTotal[1] end "
                                         "Mod('Boons').Card({ Components = {} }, 'x', Mod('Boons').Of(2)[1], 2, { X = 0, Y = 0, Width = 500, Height = 300 }) "
                                         "CreateTextBoxWithFormat = real return value end)()");
        check(mine == theirs && mine != "nil", "los numeros de la ficha son los de su dueno: " + mine + " y " + theirs + " (nivel " + total + ")");
        Tray();
    }

    void Tray() {
        a.Do("ShowCombatUI = function() end ShowResourceUIs = ShowCombatUI thread(ShowAdvancedTooltip, {})");
        check(Until(2, [&] { return a.Is("ScreenAnchors.TraitTrayScreen ~= nil and ScreenAnchors.TraitTrayScreen.CanClose == true"); }) &&
                  a.Is("ScreenAnchors.TraitTrayScreen.Components['hco/amigo'] ~= nil"),
              "la lista de bendiciones del juego (B) tiene el boton del amigo");
        Wait(0.1);
        a.Do("Hover(ScreenAnchors.TraitTrayScreen.Components['hco/amigo'].Id) PressControl('Confirm')");
        check(Open(a, "BoonList") && a.Is("ScreenAnchors.TraitTrayScreen == nil") && a.Is("Shown('DionysusWeaponTrait')"), "y abre las suyas: " + a.Get("AllTexts()"));
        a.Do("PressControl('Cancel')");
        check(Until(2, [&] { return a.Get("WindowName()") == "nada"; }) && a.Is("IsEmpty(ActiveScreens)"), "al cerrarla se sigue jugando");
        a.Do("thread(ShowAdvancedTooltip, {})");
        Until(2, [&] { return a.Is("ScreenAnchors.TraitTrayScreen ~= nil and ScreenAnchors.TraitTrayScreen.CanClose == true"); });
        Wait(0.1);
        a.Do("PressId(ScreenAnchors.TraitTrayScreen.Components['hco/menu'].Id)");
        check(Open(a, "Menu"), "tambien se abre el menu online desde ahi");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });
    }

    // --- Tienda: cada uno a su sala, y se vuelven a juntar
    void Shop() {
        Until(5, ready);
        const auto door = [&](Pc &pc, const char *room) { pc.Do(std::string("SetDoor('") + room + "')"); };
        const auto cross = [&](int doorA, int doorB, double delay) {
            Until(5, ready);
            const int x = arrivals(a), y = arrivals(b);
            a.Do("Use(" + std::to_string(doorA) + ")");
            Wait(delay);
            b.Do("Use(" + std::to_string(doorB) + ")");
            return Until(6, [&] { return arrivals(a) > x && arrivals(b) > y; }) && Until(5, ready);
        };
        door(a, "A_Shop01"), door(b, "A_Combat05");
        const std::string reward = b.Get("DoorReward(1)");
        check(cross(1, 1, 0.3) && Room(a) == "A_Shop01" && Room(b) == "A_Combat05" && b.Get("RoomInfo()").find(reward) != std::string::npos,
              "el que elige la tienda va a la tienda y el otro a su sala: " + a.Get("RoomInfo()") + "  //  " + b.Get("RoomInfo()"));
        check(Depth(a) == Depth(b) && Until(2, [&] { return b.Is("Shown('está en la tienda')") && a.Is("Shown('está en otra sala')"); }) && !a.Is("FriendVisible()"),
              "cada uno sabe donde esta el otro: " + a.Get("AllTexts()") + "  //  " + b.Get("AllTexts()"));
        // El trueque no necesita que el otro este en la tienda. En plena pelea espera a que termine.
        a.Do("CurrentRun.CurrentRoom.ChosenRewardType = 'Shop' AddCharon() GiveBoon('AthenaRushTrait', 'Epic', 1)");
        b.Do("local e = CurrentRun.CurrentRoom.Encounter e.InProgress, e.Completed, e.EncounterType = true, false, 'Default'");
        check(Until(3, [&] { return a.Get("CharonText()") != "nada" && a.Is("#Mod('Boons').Mine() > 0"); }), "con mi amigo en otra sala, Caronte igual ofrece el trueque: " + a.Get("AllTexts()"));
        check(Propose(a, "AthenaRushTrait", nullptr) && Until(2, [&] { return b.Is("Shown('Lo ves al terminar la pelea')"); }) && b.Get("WindowName()") == "nada",
              "mientras pelea solo se le avisa: " + b.Get("AllTexts()"));
        b.Do("CurrentRun.CurrentRoom.Encounter.InProgress, CurrentRun.CurrentRoom.Encounter.Completed = false, true");
        check(Accept(b) && Until(3, [&] { return Traits(b).find("AthenaRushTrait Epic 1") != std::string::npos && Traits(a).find("AthenaRushTrait") == std::string::npos; }),
              "al terminar ve la oferta, la acepta y la recibe en su sala: " + Traits(a) + "  //  " + Traits(b));
        check(cross(1, 1, 0.1) && Room(a) == Room(b) && Depth(a) == Depth(b), "y en la puerta siguiente se juntan: " + a.Get("RoomInfo()") + "  //  " + b.Get("RoomInfo()"));

        // Al reves: la tienda es del invitado, y el anfitrion decide las salas
        door(a, "A_Combat07"), door(b, "A_Shop01");
        check(cross(1, 1, 0) && Room(a) == "A_Combat07" && Room(b) == "A_Shop01", "tambien si la tienda es la del invitado: " + Room(a) + " y " + Room(b));
        cross(1, 1, 0.1);
        // Insistir con la puerta de la tienda no lo deja irse solo
        Until(5, ready);
        door(a, "A_Shop01"), door(b, "A_Combat09");
        int before = arrivals(a);
        for (int i = 0; i < 3; ++i) {
            a.Do("Use(1)");
            Wait(0.7);
        }
        check(arrivals(a) == before, "a la tienda tampoco se va uno solo");
        before = arrivals(b);
        b.Do("Use(1)");
        check(Until(5, [&] { return arrivals(b) > before; }) && Until(3, [&] { return Room(a) == "A_Shop01"; }) && Room(b) == "A_Combat09" && Depth(a) == Depth(b),
              "cuando el otro elige, cada uno va a la suya: " + Room(a) + " y " + Room(b));
        // Muere el que quedo solo: mira y sigue a su amigo desde la tienda
        Until(5, ready);
        b.Do("OwnRunTest = Mod('OwnRun') HurtMe(99999)");
        check(Until(3, [&] { return b.Is("OwnRunTest.Spectating == true"); }), "si muere mientras el otro compra, no termina su fuga: " + b.Get("AllTexts()"));
        before = arrivals(b);
        a.Do("Use(2)");
        check(Until(6, [&] { return arrivals(b) > before && Room(a) == Room(b); }), "y lo sigue a la sala siguiente: " + Room(a) + " y " + Room(b));
    }

    // --- Los efectos de los ataques de mi amigo
    void Effects() {
        Until(5, ready);
        const auto shots = [&] { return b.Get("table.concat(FriendShots, ' ')"); };
        const auto fire = [&](const char *weapon, int x, int y) {
            b.Do("FriendShots = {}");
            a.Do("Marca = Marca or SpawnObstacle({ Name = 'BlankObstacle', DestinationId = 40000 }) Teleport({ Id = Marca, OffsetX = " + std::to_string(x) + ", OffsetY = " + std::to_string(y) +
                 " }) FireWeaponFromUnit({ Weapon = '" + weapon + "', Id = 40000, DestinationId = Marca })");
        };
        fire("LightningStrikeX", 1300, 640);
        check(Until(2, [&] { return shots() == "LightningStrikeX@1300,640"; }), "el rayo de Zeus de mi amigo cae en el mismo lugar, y no hace dano: " + shots());
        // Muchos golpes a la vez: no se manda uno por enemigo
        b.Do("FriendShots = {}");
        a.Do("for _ = 1, 30 do FireWeaponFromUnit({ Weapon = 'ChainLightning', Id = 40000, DestinationId = Marca }) end");
        Wait(0.8);
        check(b.Is("#FriendShots >= 1 and #FriendShots <= 4"), "con treinta a la vez se ven unos pocos: " + b.Get("#FriendShots"));
        fire("SwordWeapon", 1300, 640);
        Wait(0.5);
        check(b.Is("#FriendShots == 0"), "un arma comun no se manda dos veces: " + shots());

        a.Do("WithMissingHealthUi()");
        check(a.Is("HealthUiSafe"), "una barra pendiente no rompe el juego mientras la interfaz de combate se descarga");
        check(Until(2, [&] { return a.Get("FriendLook()").find("BowWeapon") == 0 && b.Get("FriendLook()").find("SwordWeapon") == 0; }),
              "cada lado conserva el arma distinta del amigo");

        // Lo que deja el dash, y como cambia el arma
        b.Do("GiveBoon('AthenaRushTrait', 'Common', 1)");
        a.Do("GiveBoon('AresRushTrait', 'Common', 1) GiveBoon('ZeusWeaponTrait', 'Rare', 1)");
        check(Until(3, [&] {
            return a.Get("DashOf('amigo', 'Projectile')") == "AthenaRushProjectile" &&
                   b.Get("DashOf('amigo', 'Projectile')") == "AresRushProjectile";
        }), "cada PC dibuja el efecto del otro, no el efecto propio");
        Until(3, [&] { return b.Is("#Mod('Boons').Of(2) >= 3"); });
        Wait(0.3);
        const std::string left = b.Get("GetWeaponDataValue({ Id = 39999, WeaponName = 'RushWeapon', Property = 'Projectile' })");
        b.Do("FriendShots = {}");
        a.Do("HcoAction(4, 39, 0, 0, 0)");
        check(Until(2, [&] { return shots().find("AphroditeWalkingRetaliate@") == 0; }) && left != "nil" &&
                  b.Get("GetWeaponDataValue({ Id = 39999, WeaponName = 'AphroditeWalkingRetaliate', Property = 'Projectile' })") == left,
              "su dash deja lo que le puso Ares: " + left + ", " + shots());
        const char *look = "(function() local n = 0 for _, list in pairs(Mod('FriendEffects').Changes(Mod('Friends').HeroOf(2), Mod('Boons').Of(2))) do n = n + #list end return n end)()";
        check(std::atoi(b.Get(look).c_str()) > 3, "y sus armas se ven con sus bendiciones: " + b.Get(look) + " cambios");
        const std::string all = b.Get("BoonChanges()");
        check(all.find("fallan 0") != std::string::npos, "todas las bendiciones se pueden mostrar: " + all);

        // Un llamado que dura: termina cuando el deja de usarlo
        b.Do("FriendShots, Ended = {}, false local clear = ClearEffect ClearEffect = function(args) if args.Name == 'MagicShieldShoutInvincible' then Ended = true end return clear(args) end");
        a.Do("CurrentRun.Hero.SuperActive = true FireWeaponFromUnit({ Weapon = 'AthenaShoutWeapon', Id = 40000, DestinationId = 40000 })");
        Wait(1.5);
        check(b.Is("#FriendShots == 1 and not Ended"), "su llamado se ve mientras dura: " + shots());
        a.Do("CurrentRun.Hero.SuperActive = false");
        check(Until(1.5, [&] { return b.Is("Ended"); }), "y se termina");

        const auto forward = a.Get("DynamicWeaponNumbers(false)"), reverse = b.Get("DynamicWeaponNumbers(true)");
        check(!forward.empty() && forward == reverse && std::atoi(forward.c_str()) > 0,
              "los numeros de armas dinamicas no dependen de pairs: " + forward + " / " + reverse);

        // Armas adicionales (Artemis Support Fire, bombas de Lucifer, catalogo dinamico)
        check(std::atoi(a.Get("#Mod('FriendEffects').DynamicWeapons()").c_str()) > 100, "catalogo dinamico de armas cargado: " + a.Get("#Mod('FriendEffects').DynamicWeapons()"));
        fire("ArtemisLegendary", 1100, 420);
        check(Until(2, [&] { return shots() == "ArtemisLegendary@1100,420"; }), "Artemis Support Fire sincronizado sin dano: " + shots());
        fire("GunBombWeapon", 800, 520);
        check(Until(2, [&] { return shots() == "GunBombWeapon@800,520"; }), "bomba de Lucifer sincronizada sin dano: " + shots());

        b.Do("ImpactAnimations, FriendShots = {}, {}");
        a.Do("SimulateProjectileDeath('DionysusLobProjectile', 'RangedWeapon', 1300, 640, 2) "
             "SimulateProjectileDeath('DionysusLobProjectile', 'RangedWeapon', 1300, 640, 0)");
        Wait(0.5);
        check(b.Is("#ImpactAnimations == 0 and #FriendShots == 0"), "sin reenviar impactos de un amigo o proyectil sin dueno");
        a.Do("SimulateProjectileDeath('DionysusLobProjectile', 'RangedWeapon', 1300, 640)");
        check(Until(2, [&] { return b.Is("ImpactAnimations[1] == 'DionysusCloudB@1300,640' and #FriendShots == 0"); }),
              "la niebla aparece en el impacto real sin volver a disparar el proyectil");
        a.Do("SimulateProjectileDeath('DemeterRushProjectile', 'RushWeapon', 1100, 420) "
             "SimulateProjectileDeath('GuanYuFireworksSpawner', 'SpearWeaponThrow', 1000, 540)");
        check(Until(2, [&] {
            return b.Is("ImpactAnimations[2] == 'DemeterSpinIn@1100,420' and ImpactAnimations[3] == 'GuanYuFirecrackers@1000,540' and #FriendShots == 0");
        }), "los impactos de Demeter y Guan Yu son visuales y mantienen sus coordenadas");

        // Apagado
        b.Do("Keys[0x75] = true");
        Open(b, "Menu");
        check(Press(b, "efectos") && b.Get("Mod('Look').Has('FriendEffects')") == "false", "se apaga desde el menu online");
        b.Do("PressControl('Cancel')");
        Until(2, [&] { return b.Get("WindowName()") == "nada"; });
        fire("LightningStrikeX", 1300, 640);
        Wait(0.6);
        check(b.Is("#FriendShots == 0"), "y no se ven mas: " + shots());
        b.Do("Mod('Look').Set('FriendEffects', true)");
        Wait(0.3);
        fire("LightningStrikeX", 900, 300);
        check(Until(2, [&] { return shots() == "LightningStrikeX@900,300"; }), "prendido otra vez, vuelven: " + shots());
    }

    // --- La fuente de Caronte, el pozo que compra bendiciones y el cofre: los mismos en los dos, y en el mismo lugar
    void Extras() {
        check(a.Get("LocalExtraUnlocks(true)") == "true,true,true" && b.Get("LocalExtraUnlocks(false)") == "false,false,false",
              "el invitado no hereda el pozo, el cofre ni la pesca que se permiten en la partida del otro");
        a.Do("WithExtras = true"), b.Do("WithExtras = true");
        int crossed = 0, equal = 0, wells = 0, others = 0;
        std::string different;
        for (int i = 0; i < 24 && Until(5, ready); ++i) {
            const int x = arrivals(a), y = arrivals(b);
            a.Do("Use(" + std::to_string(1 + std::rand() % 2) + ")"), b.Do("Use(" + std::to_string(1 + std::rand() % 2) + ")");
            if (!Until(6, [&] { return arrivals(a) > x && arrivals(b) > y; }) || Room(a) == "D_Boss01")
                break;
            ++crossed;
            const std::string mine = a.Get("ExtrasHere()"), his = b.Get("ExtrasHere()");
            // Si uno va a la tienda y el otro no, cada sala tiene lo suyo.
            equal += mine == his || Room(a) != Room(b);
            if (mine != his)
                different += " " + Room(a) + ":" + mine + "/" + Room(b) + ":" + his;
            wells += mine.find("WellShop@") != std::string::npos, others += mine.find("Trait") != std::string::npos || mine.find("Switch") != std::string::npos;
        }
        check(crossed >= 20 && equal == crossed, "la fuente y los cofres son los mismos en los dos: " + std::to_string(equal) + " de " + std::to_string(crossed) + different);
        check(wells >= 2 && others >= 1, "y aparecen: " + std::to_string(wells) + " fuentes, " + std::to_string(others) + " de las otras cosas");
        a.Do("WithExtras = nil"), b.Do("WithExtras = nil");

        // La tienda con mi amigo muerto: tambien la tiene, para cuando reviva.
        for (const char *room : {"A_Shop01", "B_PreBoss01"}) {
            Until(5, ready);
            b.Do("HurtMe(99999)");
            Until(3, [&] { return b.Is("Mod('OwnRun').Spectating") && a.Is("Shown('murió')"); });
            a.Do(std::string("SetDoor('") + room + "') local door = Mod('SameRoom') ");
            a.Do("for _, door in pairs(OfferedExitDoors) do if door.Room.Name == '" + std::string(room) + "' then door.Room.ChosenRewardType, door.Room.ForceLootName = 'Shop', nil end end");
            const int y = arrivals(b);
            a.Do("Use(1)");
            // Desde la sala de despues del jefe, antes se ve el mapa de la zona.
            const bool there = Until(20, [&] { return arrivals(b) > y; }) && Room(a) == room && Room(b) == room;
            check(there && a.Get("CurrentRun.CurrentRoom.ChosenRewardType") == "Shop" && b.Get("CurrentRun.CurrentRoom.ChosenRewardType") == "Shop",
                  std::string("el que mira tambien tiene la tienda: ") + b.Get("RoomInfo()") + (there ? "" : b.Get("Stuck()")));
            Until(5, ready);
            a.Do("Mod('SameRoom').Revive(Mod('Friends').Get(2))");
            check(Until(4, [&] { return !b.Is("Mod('OwnRun').Spectating"); }), "y al revivir puede usarla");
            Wait(2.5); // recien revivido no recibe dano
        }
    }

    // --- Trueque
    std::string Traits(Pc &pc) { return pc.Get("MyBoons()"); }
    bool ToShop(const char *room) {
        Until(5, ready);
        a.Do(std::string("SetDoor('") + room + "')"), b.Do(std::string("SetDoor('") + room + "')");
        const int x = arrivals(a), y = arrivals(b);
        a.Do("Use(1)"), b.Do("Use(1)");
        const bool there = Until(6, [&] { return arrivals(a) > x && arrivals(b) > y; }) && Until(5, ready) && Room(a) == room && Room(b) == room;
        a.Do("CurrentRun.CurrentRoom.ChosenRewardType = 'Shop' AddCharon()"), b.Do("CurrentRun.CurrentRoom.ChosenRewardType = 'Shop' AddCharon()");
        return there && Until(2, [&] { return a.Get("CharonText()") != "nada" && b.Get("CharonText()") != "nada"; });
    }
    // La celda de esa bendicion en la ventana de trueque.
    static std::string Cell(Pc &pc, const char *side, const char *name) {
        return pc.Get(std::string("(function() for _, cell in ipairs(Mod('Window').Current().Cells) do if cell.Boon.Name == '") + name +
                      "' and cell.Side.Key == '" + side + "' then for key, piece in pairs(Mod('Window').Current().Components) do if piece == cell then return key end end end end end)()");
    }
    bool Propose(Pc &pc, const char *give, const char *want) {
        pc.Do("TalkToCharon()");
        if (!Open(pc, "Trade"))
            return false;
        if (give)
            Press(pc, Cell(pc, "doy", give));
        if (want)
            Press(pc, Cell(pc, "quiero", want));
        Press(pc, "proponer");
        return Until(2, [&] { return pc.Get("WindowName()") == "nada"; });
    }
    // Mi amigo ve el aviso, abre la oferta y contesta.
    bool Accept(Pc &pc, const char *answer = "aceptar") {
        if (!Open(pc, "TradeQuestion", 4))
            return false;
        Wait(0.8);
        Press(pc, "aceptar");
        if (!Open(pc, "TradeOffer", 3))
            return false;
        Wait(0.8);
        return Press(pc, answer);
    }
    // Lleva una barra hasta esa parte con el mouse.
    void Slide(Pc &pc, const std::string &bar, double part) {
        const std::string at = "local p = Piece('" + bar + "').Args ";
        char x[80];
        std::snprintf(x, sizeof x, "p.BarX + p.BarWidth * %.4f, p.Y", part);
        pc.Do(at + "Mouse = { " + x + ", false }");
        Wait(0.06);
        pc.Do(at + "Mouse = { " + x + ", true }");
        Wait(0.06);
        pc.Do(at + "Mouse = { " + x + ", false }");
        Wait(0.06);
        pc.Do("Mouse = nil");
    }

    // Un pedido escrito a mano. Se repite, como lo hace el mod: aqui se pierden mensajes.
    void Ask(const std::string &offer) {
        for (int i = 0; i < 6; i++) {
            a.Do("HcoTrade(2, 100, " + offer + ")");
            Wait(0.12);
        }
    }

    void Trade() {
        Until(5, ready);
        a.Do("GiveBoon('ZeusWeaponTrait', 'Rare', 3) GiveBoon('AthenaRushTrait', 'Epic', 1) GiveBoon('ZeusSecondaryTrait', 'Common', 1)");
        b.Do("GiveBoon('DionysusWeaponTrait', 'Heroic', 1) GiveBoon('AresRushTrait', 'Common', 2) GiveBoon('ZeusSecondaryTrait', 'Rare', 1)");
        const auto lists = [&] { return a.Is("#Mod('Boons').Of(2) >= 3") && b.Is("#Mod('Boons').Of(2) >= 3"); };
        check(Until(3, lists), "cada uno recibe las bendiciones del otro, aunque se pierdan mensajes");
        if (!check(ToShop("A_Shop01"), "los dos en la tienda: Caronte ofrece el trueque: " + a.Get("CharonText()")))
            return;
        check(a.Is("Shown('Habla con Caronte para hacer un trueque')"), "y se avisa arriba");

        // La ventana
        a.Do("TalkToCharon()");
        check(Open(a, "Trade") && a.Get("HoveredKey()") == "doy1" && a.Is("Shown('Elige qué das o qué recibes')"), "hablarle abre la ventana: " + a.Get("AllTexts()"));
        Press(a, "proponer");
        check(a.Get("WindowName()") == "Trade", "sin elegir no se puede proponer");
        Press(a, Cell(a, "doy", "AthenaRushTrait"));
        Press(a, Cell(a, "quiero", "DionysusWeaponTrait"));
        check(a.Is("Shown('otra en ese lugar')"), "no deja quedarse con dos de ataque: " + a.Get("TextOf('proponer/texto')"));
        Press(a, "proponer");
        check(a.Get("WindowName()") == "Trade", "y el boton no hace nada");
        Press(a, Cell(a, "quiero", "DionysusWeaponTrait"));
        check(a.Is("Shown('Amigo ya tiene otra en ese lugar')"), "tampoco se le regala un dash a quien ya tiene otro");
        Press(a, Cell(a, "doy", "ZeusSecondaryTrait"));
        check(a.Is("Shown('Regalar a')") && a.Is("Shown('Su nivel sube a 2')"), "sin pedir nada es un regalo, y si ya la tiene le sube el nivel: " + a.Get("AllTexts()"));
        Press(a, Cell(a, "quiero", "ZeusSecondaryTrait"));
        check(a.Is("Shown('Proponer a')") && !a.Is("Shown('nivel sube a')"), "cambiar la misma por la misma no sube nada: " + a.Get("AllTexts()"));
        Press(a, Cell(a, "doy", "ZeusSecondaryTrait"));
        check(a.Is("Shown('Proponer a')") && a.Is("Shown('Tu nivel sube a 2')"), "pedir una repetida sin dar la tuya, si: " + a.Get("AllTexts()"));
        // Plata y vida: con el mouse y con el mando
        a.Do("CurrentRun.Money = 200"), b.Do("CurrentRun.Money = 90");
        Wait(0.5);
        Slide(a, "oro/doy", 0.5);
        const std::string half = a.Get("TextOf('oro/doy/cuanto')");
        a.Do("Hover(Piece('oro/doy').Id) Stick = 1");
        Wait(0.06);
        a.Do("Stick = 0");
        Wait(0.1);
        check(half == "100 de 200" && a.Get("TextOf('oro/doy/cuanto')") == "105 de 200", "la plata se elige con el mouse y con el mando: " + half + ", " + a.Get("TextOf('oro/doy/cuanto')"));
        Slide(a, "oro/quiero", 1);
        check(a.Get("TextOf('oro/quiero/cuanto')") == "90 de 90", "y se puede pedir la de mi amigo: " + a.Get("TextOf('oro/quiero/cuanto')"));
        b.Do("CurrentRun.Money = 40");
        check(Until(2, [&] { return a.Get("TextOf('oro/quiero/cuanto')") == "40 de 40"; }), "si gasta, baja lo que se le puede pedir: " + a.Get("TextOf('oro/quiero/cuanto')"));
        check(a.Is("Shown('la tiene llena')") && a.Is("Shown('la tienes llena')"), "con la vida llena no se puede recibir mas");
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });

        // Rechazado
        const std::string mine = Traits(a), theirs = Traits(b);
        check(Propose(a, "ZeusWeaponTrait", "DionysusWeaponTrait") && a.Is("Shown('Esperando a que')"), "propone ataque por ataque y espera");
        check(Open(b, "TradeQuestion") && b.Is("Shown('quiere hacer un trueque contigo')"), "a mi amigo le sale el aviso: " + b.Get("AllTexts()"));
        b.Is("Press('aceptar')");
        Wait(0.1);
        check(b.Get("WindowName()") == "TradeQuestion", "lo que se pulse en el primer instante no cuenta");
        Wait(0.8);
        Press(b, "rechazar");
        check(Until(2, [&] { return a.Is("Shown('no aceptó el trueque')"); }) && Traits(a) == mine && Traits(b) == theirs, "rechazar el aviso no cambia nada, y se sabe");
        Wait(0.3);
        Propose(a, "ZeusWeaponTrait", "DionysusWeaponTrait");
        Open(b, "TradeQuestion");
        Wait(0.8);
        Press(b, "aceptar");
        check(Open(b, "TradeOffer") && b.Is("Shown('Nivel 3')") && Traits(b) == theirs, "aceptar el aviso abre la oferta, y todavia no cambia nada: " + b.Get("AllTexts()"));
        Wait(0.8);
        Press(b, "rechazar");
        check(Until(2, [&] { return a.Is("Shown('no aceptó el trueque')") && b.Get("WindowName()") == "nada"; }) && Traits(a) == mine && Traits(b) == theirs, "ahi tambien se puede decir que no");
        Wait(0.3);

        // El cartel de Caronte se tiene que ver siempre que estoy al lado
        a.Do("NearCharon()");
        const std::string prompt = a.Get("CharonPrompt()");
        a.Do("TalkToCharon()");
        Open(a, "Trade");
        b.Do("CurrentRun.Money = CurrentRun.Money + 1");
        Wait(0.3);
        a.Do("PressControl('Cancel')");
        Until(2, [&] { return a.Get("WindowName()") == "nada"; });
        Wait(0.1);
        check(prompt.find("Trueque con") != std::string::npos && a.Get("CharonPrompt()") == prompt, "al lado de Caronte se ve el cartel, y sigue al cerrar la ventana: " + a.Get("CharonPrompt()"));

        // Retirado
        Propose(a, "ZeusWeaponTrait", "DionysusWeaponTrait");
        check(Until(1, [&] { return a.Get("CharonPrompt()").find("Retirar el trueque") != std::string::npos; }), "despues de proponer dice como retirarlo: " + a.Get("CharonPrompt()"));
        Open(b, "TradeQuestion");
        a.Do("TalkToCharon()");
        check(Until(2, [&] { return b.Get("WindowName()") == "nada" && b.Is("Shown('retiró el trueque')"); }) && Traits(a) == mine, "retirarlo cierra la pregunta de mi amigo");
        check(Until(1, [&] { return a.Get("CharonPrompt()") == prompt; }), "y vuelve a ofrecerlo: " + a.Get("CharonPrompt()"));

        // Los dos a la vez: vale la del anfitrion. Con mala conexion.
        g_fake.Net(60, 60, 12);
        a.Do("TalkToCharon()"), b.Do("TalkToCharon()");
        Open(a, "Trade"), Open(b, "Trade");
        for (Pc *pc : {&a, &b}) {
            Press(*pc, Cell(*pc, "doy", pc == &a ? "ZeusWeaponTrait" : "AresRushTrait"));
            Press(*pc, Cell(*pc, "quiero", pc == &a ? "DionysusWeaponTrait" : "AthenaRushTrait"));
        }
        a.Is("Press('proponer')"), b.Is("Press('proponer')");
        check(Open(b, "TradeQuestion", 4) && a.Get("WindowName()") == "nada", "si los dos proponen a la vez, pregunta una sola vez: " + a.Get("WindowName()") + " y " + b.Get("WindowName()"));
        Accept(b);
        const auto swapped = [&] {
            return Traits(a).find("DionysusWeaponTrait Heroic 1") != std::string::npos && Traits(b).find("ZeusWeaponTrait Rare 3") != std::string::npos &&
                   Traits(a).find("ZeusWeaponTrait") == std::string::npos && Traits(b).find("DionysusWeaponTrait") == std::string::npos;
        };
        check(Until(5, swapped), "aceptado: cambian en los dos PC, con su rareza y nivel: " + Traits(a) + "  //  " + Traits(b));
        check(Traits(a).find("AthenaRushTrait Epic 1") != std::string::npos && Traits(b).find("AresRushTrait Common 2") != std::string::npos, "y las demas quedan como estaban");
        const std::string after = Traits(a) + Traits(b);
        Wait(1);
        check(a.Get("CharonText()") == "nada" && b.Get("CharonText()") == "nada", "uno solo por tienda: Caronte ya no lo ofrece");
        a.Do("TalkToCharon() HcoTalkToCharon(ActiveEnemies[78001])");
        Wait(0.5);
        check(a.Get("WindowName()") == "nada" && Traits(a) + Traits(b) == after, "ni se repite");
        g_fake.Net(40, 50, 6);

        // Otra tienda: se puede de nuevo. Y un pedido trucho no pasa.
        check(ToShop("A_PreBoss01"), "en la tienda siguiente se puede otra vez: " + a.Get("CharonText()"));

        // Un regalo repetido: a mi amigo le sube un nivel. Con plata y vida de los dos lados.
        const auto purse = [](Pc &pc) { return pc.Get("CurrentRun.Money") + "/" + pc.Get("CurrentRun.Hero.Health"); };
        a.Do("GiveBoon('AresRushTrait', 'Epic', 4) CurrentRun.Money = 300 CurrentRun.Hero.Health = 20"), b.Do("CurrentRun.Money = 10 CurrentRun.Hero.Health = 30");
        Until(3, [&] { return b.Is("Mod('Boons').Find(Mod('Boons').Of(2), 'AresRushTrait') ~= nil"); });
        Wait(0.5);
        a.Do("TalkToCharon()");
        Open(a, "Trade");
        Press(a, Cell(a, "doy", "AresRushTrait"));
        check(a.Is("Shown('Su nivel sube a 3')"), "se avisa que a mi amigo le sube el nivel");
        Slide(a, "oro/doy", 0.5), Slide(a, "vida/quiero", 1);
        check(a.Get("TextOf('vida/quiero/cuanto')") == "29 de 29", "nadie puede quedarse sin nada de vida: " + a.Get("TextOf('vida/quiero/cuanto')"));
        Press(a, "proponer");
        check(Accept(b) && Until(4, [&] { return Traits(b).find("AresRushTrait Common 3") != std::string::npos && purse(b) == "160/1" && purse(a) == "150/49"; }) &&
                  Traits(a).find("AresRushTrait") == std::string::npos,
              "sube un solo nivel, y pasan la plata y la vida: " + Traits(a) + " " + purse(a) + "  //  " + Traits(b) + " " + purse(b));

        // Otra tienda: solo plata, sin ninguna bendicion
        check(ToShop("B_Shop01"), "y en otra tienda, otra vez");
        a.Do("TalkToCharon()");
        Open(a, "Trade");
        Slide(a, "oro/doy", 1);
        Press(a, "proponer");
        check(Accept(b) && Until(4, [&] { return a.Is("CurrentRun.Money == 0") && b.Is("CurrentRun.Money == 310"); }), "se puede regalar solo plata: " + purse(a) + "  //  " + purse(b));

        ToShop("A_PreBoss01");
        a.Do("Mod('Trade').Frame = function() end");
        const std::string safe = Traits(b);
        const auto fake = [&](const std::string &offer) {
            Ask(offer);
            return b.Get("WindowName()") == "nada" && Traits(b) == safe;
        };
        const std::string dash = "'AthenaRushTrait', 3, 1, 0, 0, ", nothing = "'', 0, 0, 0, 0";
        check(fake("7, 0, 0, 0, " + dash + "'DionysusWeaponTrait', 4, 1, 0, 0") && fake("8, 0, 0, 0, 'SwordCriticalParryTrait', 1, 1, 0, 0, 'AresRushTrait', 1, 3, 0, 0") &&
                  fake("9, 0, 0, 9, 'AthenaRushTrait', 6, 1, 0, 0, 'AresRushTrait', 1, 3, 0, 0") && fake("10, 0, 0, 0, " + dash + "'AresRushTrait', 1, 1, 0, 0") &&
                  fake("11, 0, 0, 0, " + nothing + ", '', 0, 0, 5000, 0") && fake("12, 0, 0, 0, " + nothing + ", '', 0, 0, 0, 400") && fake("13, 0, 0, 0, " + nothing + ", " + nothing),
              "se rechaza solo lo que no tengo, lo que no es de un dios, lo que no coincide o lo que no me alcanza");
        Ask("20, 0, 0, 0, " + dash + "'AresRushTrait', 1, 3, 0, 0");
        check(Open(b, "TradeQuestion"), "y lo que esta bien se pregunta");
        // Mi amigo se desconecta con la pregunta abierta
        a.Do("Keys[0x78] = true");
        check(Until(9, [&] { return b.Get("WindowName()") == "nada"; }) && Traits(b) == safe && b.Get("CharonText()") == "nada", "si se corta la conexion, la pregunta se cierra y nadie pierde nada");
        Arts();
    }

    // --- Salir de la sala con una ventana abierta, y una pelea
    void Interruptions() {
        Until(5, ready);
        const int x = arrivals(a), y = arrivals(b);
        a.Do("Use(1)");
        Wait(0.2);
        a.Do("Keys[0x75] = true");
        Open(a, "Menu");
        b.Do("Use(1)");
        check(Until(5, [&] { return arrivals(a) > x && arrivals(b) > y; }) && a.Get("WindowName()") == "nada" && a.Is("IsEmpty(ActiveScreens)"),
              "si hay que salir de la sala, el menu se cierra solo");
        Until(5, ready);
        a.Do("Keys[0x75] = true");
        Open(a, "Menu");
        a.Do("CurrentRun.CurrentRoom.Encounter.InProgress = true CurrentRun.CurrentRoom.Encounter.Completed = false CurrentRun.CurrentRoom.Encounter.EncounterType = 'Default'");
        check(Until(2, [&] { return a.Get("WindowName()") == "nada"; }), "si empieza una pelea, tambien");
        a.Do("Keys[0x75] = true");
        Wait(0.3);
        check(a.Get("WindowName()") == "nada" && a.Is("Shown('Termina la pelea')"), "en plena pelea no se abre, y se avisa");
    }
};
