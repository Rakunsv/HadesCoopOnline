// Dos, tres o cuatro jugadores completos en un solo proceso: cada uno con su copia de la DLL, sus scripts del mod
// y los scripts reales de Hades. Cruzan puertas conectados por el Steam simulado.
#include <windows.h>

extern "C" {
#include "lauxlib.h"
#include "lua.h"
#include "lualib.h"
}

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <set>
#include <span>
#include <sstream>
#include <string>
#include <vector>

#include "fake_steam_client.h"

struct Vector2 {
    float x, y;
};

struct Pc {
    int user = 0;
    std::string mod;
    lua_State *L = nullptr;
    Vector2 ghosts[3]{}; // los personajes de los demas: 39999, 39998 y 39997
    bool exists[3]{};
    Vector2 &ghost = ghosts[0];
    std::set<int> others; // enemigos
    bool running = true;

    bool Do(const std::string &code) {
        Use();
        lua_settop(L, 0);
        lua_pushcfunction(L, [](lua_State *l) {
            luaL_traceback(l, l, lua_tostring(l, 1), 1);
            return 1;
        });
        if (luaL_loadstring(L, code.c_str()) || lua_pcall(L, 0, LUA_MULTRET, 1)) {
            std::printf("ERROR de Lua (jugador %d): %s\n", user, lua_tostring(L, -1));
            lua_settop(L, 0);
            return false;
        }
        lua_remove(L, 1);
        return true;
    }
    std::string Get(const std::string &expression) {
        std::string value;
        if (Do("return tostring(" + expression + ")")) {
            const char *text = lua_tostring(L, 1);
            value = text ? text : "";
        }
        lua_settop(L, 0);
        return value;
    }
    bool Is(const std::string &expression) { return Get(expression) == "true"; }
    void Use();
};
static Pc g_all[4];
static std::span<Pc> g_pcs(g_all, 2);
static Pc *g_pc = g_all;
void Pc::Use() {
    g_pc = this;
    g_fake.SetUser(user);
}

// Un "personaje" es su numero: el mod solo se lo pasa al motor.
static bool IsFriend(int id) { return id <= 39999 && id > 39996; }
static void *FakeGet(int id) {
    return (IsFriend(id) && g_pc->exists[39999 - id]) || g_pc->others.count(id) ? reinterpret_cast<void *>(static_cast<intptr_t>(id)) : nullptr;
}
static void FakeMove(void *unit, const Vector2 *to, float fraction, bool, float dt) {
    const auto id = static_cast<int>(reinterpret_cast<intptr_t>(unit));
    if (!IsFriend(id)) {
        lua_State *L = g_pc->L;
        lua_getglobal(L, "FakeWalk");
        for (const double v : {static_cast<double>(id), static_cast<double>(to->x), static_cast<double>(to->y), static_cast<double>(fraction),
                               static_cast<double>(dt)})
            lua_pushnumber(L, v);
        lua_call(L, 5, 0);
        return;
    }
    Vector2 &ghost = g_pc->ghosts[39999 - id];
    const float dx = to->x - ghost.x, dy = to->y - ghost.y, len = std::hypot(dx, dy);
    if (len > 0) {
        ghost.x += dx / len * fraction * 540 * dt;
        ghost.y += dy / len * fraction * 540 * dt;
    }
}
static void FakeStop(void *) {}
static float FakeSpeed(void *) { return 320; }

static uint64_t GetSymbol(const char *name) {
#define MAP(text, fn)                                                                                                  \
    if (!std::strcmp(name, text))                                                                                      \
    return reinterpret_cast<uint64_t>(&fn)
    MAP("lua_pushnumber", lua_pushnumber);
    MAP("lua_tonumberx", lua_tonumberx);
    MAP("lua_pushboolean", lua_pushboolean);
    MAP("lua_toboolean", lua_toboolean);
    MAP("lua_tolstring", lua_tolstring);
    MAP("lua_pushstring", lua_pushstring);
    MAP("lua_pushcclosure", lua_pushcclosure);
    MAP("lua_setglobal", lua_setglobal);
    MAP("sgg::UnitManager::Get", FakeGet);
    MAP("?MoveInput@Unit@sgg@@QEAAXAEBVVector2@Vectormath@@M_NM@Z", FakeMove);
    MAP("sgg::PlayerUnit::StopMoving", FakeStop);
    MAP("sgg::Unit::StopMoving", FakeStop);
    MAP("sgg::Unit::GetMaxSpeed", FakeSpeed);
    return 0;
}

struct Api {
    uint64_t version;
    uint8_t variant;
    void *(*getDll)();
    uint64_t (*getSymbol)(const char *);
    bool (*load)(void *, const char *);
};

// Sin numero de personaje, el del primer amigo.
static int FriendAt(lua_State *L, int argument) {
    const int id = static_cast<int>(luaL_optnumber(L, argument, 39999));
    return IsFriend(id) ? 39999 - id : luaL_error(L, "no es un amigo: %d", id);
}
static int FakeGetGhost(lua_State *L) {
    const Vector2 &ghost = g_pc->ghosts[FriendAt(L, 1)];
    lua_pushnumber(L, ghost.x);
    lua_pushnumber(L, ghost.y);
    return 2;
}
static int FakeSetGhost(lua_State *L) {
    g_pc->ghosts[FriendAt(L, 3)] = {static_cast<float>(luaL_checknumber(L, 1)), static_cast<float>(luaL_checknumber(L, 2))};
    return 0;
}
static int FakeSetUnit(lua_State *L) { // existe, y cual
    const bool exists = lua_toboolean(L, 1) != 0;
    const int id = static_cast<int>(luaL_optnumber(L, 2, 39999));
    if (IsFriend(id))
        g_pc->exists[39999 - id] = exists;
    else if (exists)
        g_pc->others.insert(id);
    else
        g_pc->others.erase(id);
    return 0;
}
static int FakeUnitExists(lua_State *L) {
    lua_pushboolean(L, g_pc->exists[FriendAt(L, 1)]);
    return 1;
}
static int ModRequire(lua_State *L) {
    lua_Debug info{};
    if (!lua_getstack(L, 1, &info) || !lua_getinfo(L, "S", &info))
        return luaL_error(L, "ModRequire sin archivo");
    lua_getglobal(L, "FakeModRequire");
    lua_pushstring(L, info.source);
    lua_pushvalue(L, 1);
    lua_call(L, 2, 1);
    return 1;
}

static bool Create(Pc &pc, int user, const std::string &mod, const char *tn, const char *scripts, const std::string &tests) {
    pc.user = user, pc.mod = mod;
    pc.Use();
    HMODULE dll = LoadLibraryA((mod + "/HcoNet.dll").c_str());
    if (!dll)
        return false;
    auto init = reinterpret_cast<bool (*)(const Api *)>(reinterpret_cast<void *>(GetProcAddress(dll, "HadesModInit")));
    auto created = reinterpret_cast<void (*)(lua_State *)>(reinterpret_cast<void *>(GetProcAddress(dll, "HadesModLuaCreated")));
    static Api api{2, 2, nullptr, GetSymbol, nullptr};
    if (!init || !created || !init(&api))
        return false;
    pc.L = luaL_newstate();
    luaL_openlibs(pc.L);
    lua_register(pc.L, "FakeGetGhost", FakeGetGhost);
    lua_register(pc.L, "FakeSetGhost", FakeSetGhost);
    lua_register(pc.L, "FakeSetUnit", FakeSetUnit);
    lua_register(pc.L, "FakeUnitExists", FakeUnitExists);
    lua_register(pc.L, "ModRequire", ModRequire);
    const auto global = [&](const char *name, const char *value) {
        lua_pushstring(pc.L, value);
        lua_setglobal(pc.L, name);
    };
    global("MOD_DIR", mod.c_str());
    global("TN_DIR", tn);
    global("SCRIPTS_DIR", scripts);
    global("TESTS_DIR", tests.c_str());
    lua_pushnumber(pc.L, user);
    lua_setglobal(pc.L, "PLAYER");
    created(pc.L);
    if (luaL_dofile(pc.L, (tests + "/real_game.lua").c_str())) {
        std::printf("ERROR de Lua (jugador %d): %s\n", user, lua_tostring(pc.L, -1));
        return false;
    }
    return true;
}

static double Now() {
    static LARGE_INTEGER start{}, f{};
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    if (!f.QuadPart) {
        QueryPerformanceFrequency(&f);
        start = now;
    }
    return 10 + static_cast<double>(now.QuadPart - start.QuadPart) / f.QuadPart;
}

static bool g_broken = false;
// Avanza los juegos hasta que se cumpla la condicion o pase el tiempo.
static bool Until(double seconds, const std::function<bool()> &done) {
    for (const double end = Now() + seconds; Now() < end && !g_broken;) {
        for (Pc &pc : g_pcs) {
            pc.Use();
            g_fake.RunCallbacks();
            if (pc.running && !pc.Do("Tick(" + std::to_string(Now()) + ")"))
                g_broken = true;
        }
        if (done && done())
            return true;
        Sleep(5);
    }
    return false;
}
static void Wait(double seconds) { Until(seconds, nullptr); }

#include "test_fights.h"
#include "test_menus.h"
#include "test_party.h"

int main(int argc, char **argv) {
    // donde estan las copias del mod (se les agrega 1, 2...), TN_CoopMod, carpeta de pruebas, steam_api64.dll, scripts
    // del juego y que parte: "fuga" (una fuga entera juntos), "casos" (esperas, muertes, puertas raras, color)...
    if (argc != 7 || !g_fake.Load(argv[4]))
        return 2;
    const std::string part = argv[6];
    if (part.compare(0, 4, "tres") == 0 || part.compare(0, 6, "cuatro") == 0)
        g_pcs = {g_all, part[0] == 't' ? 3u : 4u};
    int failed = 0;
    const auto check = [&](bool ok, const std::string &what) {
        std::printf("%s  %s\n", ok ? "OK   " : "FALLO", what.c_str());
        failed += !ok;
        return ok;
    };
    setvbuf(stdout, nullptr, _IONBF, 0);
    timeBeginPeriod(1);
    Pc &a = g_pcs[0], &b = g_pcs[1];
    for (size_t i = 0; i < g_pcs.size(); ++i) {
        const std::string number = std::to_string(i + 1);
        if (!Create(g_pcs[i], static_cast<int>(i) + 1, argv[1] + number + "/HcoOnline", argv[2], argv[5], argv[3]))
            return 1;
    }
    check(true, std::to_string(g_pcs.size()) + " juegos con los scripts reales de Hades");

    const auto info = [](Pc &pc) { return pc.Get("RoomInfo()"); };
    const auto field = [](const std::string &text, int n) {
        size_t from = 0;
        for (; n > 0; --n)
            from = text.find('|', from) + 1;
        return text.substr(from, text.find('|', from) - from);
    };
    const auto ready = [&] { return a.Is("DoorsReady()") && b.Is("DoorsReady()"); };
    const auto arrivals = [](Pc &pc) { return std::atoi(pc.Get("Arrivals").c_str()); };
    const auto same = [&] {
        const std::string x = info(a), y = info(b);
        return field(x, 0) == field(y, 0) && field(x, 1) == field(y, 1) && field(x, 3) == field(y, 3) &&
               a.Get("StartsAt()") == b.Get("StartsAt()");
    };
    // Los dos eligen puerta y se espera a que lleguen.
    const auto cross = [&](int doorA, int doorB, double delay) {
        if (!Until(5, ready))
            return false;
        const int x = arrivals(a), y = arrivals(b);
        a.Do("Use(" + std::to_string(doorA) + ")");
        if (delay > 0)
            Wait(delay);
        b.Do("Use(" + std::to_string(doorB) + ")");
        return Until(6, [&] { return arrivals(a) > x && arrivals(b) > y; });
    };

    if (g_pcs.size() > 2) {
        Party(check).Run(part);
    } else {
    // Conexion
    if (!check(a.Do("StartFakeRun('SwordWeapon', 2)") && b.Do("StartFakeRun('BowWeapon', 3)") && Until(3, ready), "los dos empiezan una fuga"))
        return 1;
    a.Do("Keys[0x77] = true");
    Wait(0.4);
    g_fake.AcceptInvite(2, g_fake.LastLobby());
    check(Until(5, [&] { return a.Is("Shown('Amigo')") && a.Is("Shown('42 ms')") && b.Is("Shown('42 ms')"); }), "conectados: se ve el nombre y el ping");
    Wait(0.4);
    Fights fights{a, b, check, ready, arrivals};
    Menus menus{a, b, check, ready, arrivals};
    if (part != "fuga" && part != "casos")
        g_fake.Net(40, 50, 6); // una conexion mediocre
    if (part == "pacto") {
        check(b.Is("not Mod('Look').Has('SyncPact')"), "Pacto independiente por defecto");
        a.Do("SetPactLevel(3)");
        b.Do("SetPactLevel(1) Mod('Look').Set('SyncPact', true)");
        check(Until(4, [&] { return b.Is("PactLevel() == 3 and SavedPactLevel() == 1"); }), "Pacto efimero");
        b.Do("CurrentRun.Hero.IsDead = true");
        check(Until(2, [&] { return b.Is("PactLevel() == 1 and SavedPactLevel() == 1"); }), "al morir vuelve su Pacto");
        b.Do("CurrentRun.Hero.IsDead = false");
        check(Until(2, [&] { return b.Is("PactLevel() == 3"); }), "Pacto vuelve al reanudar");
        b.Do("CurrentDeathAreaRoom = {}");
        check(Until(2, [&] { return b.Is("PactLevel() == 1 and SavedPactLevel() == 1"); }), "al volver a casa queda el Pacto local");
        b.Do("CurrentDeathAreaRoom = nil");
        check(Until(2, [&] { return b.Is("PactLevel() == 3"); }), "reconexion prepara Pacto");
        b.Do("HcoLeave()");
        check(Until(3, [&] { return b.Is("PactLevel() == 1 and SavedPactLevel() == 1"); }), "salir restaura Pacto local");
        g_fake.AcceptInvite(2, g_fake.LastLobby());
        check(Until(4, [&] { return b.Is("PactLevel() == 3 and SavedPactLevel() == 1"); }), "reconexion recibe Pacto fresco");
    } else if (part == "superficie") {
        check(b.Is("TestSurfaceWalk()"), "entrada real: plazo, teletransporte y limpieza del motor");
        check(b.Do("SetJoinTestRoom('D_Boss01', 35)"), "invitado queda en la salida de Hades");
        a.Do("CurrentDeathAreaRoom = {}");
        check(Until(5, [&] { return b.Is("DoorsReady() and Mod('Friends').Get(2).Peer.Home"); }) &&
            b.Do("SetDoor('E_Intro') Use(1)"), "invitado toma su salida aunque el anfitrion ya volvio a casa");
        check(Until(4, [&] { return b.Is("CurrentRun.CurrentRoom.Name == 'E_Intro'") && arrivals(b) > 1; }), "la salida sigue la historia personal");
    } else if (part == "reconexion") {
        const uint64_t lobby = g_fake.LastLobby();
        check(a.Do("Combat = true SetDoor('A_Combat10')") && b.Do("Combat = true SetDoor('A_Combat10')") &&
              cross(1, 1, 0.02), "entran juntos a una pelea");
        check(Until(5, [&] { return a.Is("Mod('SharedEnemies').IsOwner()") && b.Is("FriendVisible()"); }), "antes de cortar hay dueño y copia");
        b.Do("HcoLeave()");
        Wait(1.2);
        g_fake.AcceptInvite(2, lobby);
        check(Until(5, [&] { return b.Is("FriendVisible()") && same() && a.Is("Mod('SharedEnemies').IsOwner()"); }), "reconexion en combate conserva al dueño y al personaje");
        b.Do("HcoLeave()");
        Wait(1.2);
        check(a.Do("SetJoinTestRoom('A_Combat11', 3)") && b.Do("SetJoinTestRoom('A_Combat10', 2)"), "host ya cruzo mientras el invitado no");
        g_fake.AcceptInvite(2, lobby);
        const auto sameCombat = [&] {
            const auto x = info(a), y = info(b);
            return field(x, 0) == field(y, 0) && field(x, 1) == field(y, 1) && field(x, 3) == field(y, 3);
        };
        check(Until(8, [&] { return field(info(b), 0) == "A_Combat11" && sameCombat() &&
            b.Is("next(ActiveEnemies) ~= nil and not Mod('SharedEnemies').IsOwner()"); }),
            "checkpoint anterior alcanza al anfitrion y recibe sus enemigos: " + info(b));
        const std::string restart = std::string(argv[1]) + "2-restart/HcoOnline";
        check(Until(4, [&] { return b.Is("Mod('Friends').AnyConnected()"); }) && b.Do("SaveJoinTestRoom()"), "guarda el id de sala vigente antes de reiniciar");
        if (!check(std::filesystem::is_directory(restart), "hay una copia aislada para reiniciar"))
            return 1;
        g_fake.Restart(2);
        lua_close(b.L);
        b.exists[0] = b.exists[1] = b.exists[2] = false;
        b.others.clear();
        if (!check(Create(b, 2, restart, argv[2], argv[5], argv[3]) &&
            b.Do("StartFakeRun('BowWeapon', 3) LoadJoinTestRoom()"),
            "reabre la partida local en una instancia nueva"))
            return 1;
        check(Until(8, [&] { return field(info(b), 0) == "A_Combat11" && sameCombat() &&
            b.Is("FriendVisible() and next(ActiveEnemies) ~= nil"); }),
            "reiniciar encuentra la sala de Steam y recupera los enemigos del anfitrion");
    } else if (part == "menus") {
        menus.Settings();
    } else if (part == "bendiciones") {
        menus.Boons();
        menus.Interruptions();
    } else if (part == "tienda") {
        menus.Shop();
    } else if (part == "efectos") {
        menus.Effects();
    } else if (part == "extras") {
        menus.Extras();
    } else if (part == "ingles") {
        menus.English();
    } else if (part == "trueque") {
        menus.Trade();
    } else if (part == "copias") {
        fights.Mirror({"A_Combat10"});
    } else if (part == "copias3") {
        fights.Mirror({"B_Combat03"});
    } else if (part == "copias4") {
        fights.Mirror({"C_Combat05"});
    } else if (part == "copias2") {
        fights.Mirror({"D_Combat03"});
    } else if (part.compare(0, 5, "jefe-") == 0) {
        fights.MirrorBoss(part.substr(5));
    } else if (part == "ausente") {
        fights.Absent();
    } else if (part == "pelea") {
        fights.Rooms();
    } else if (part == "zonas") {
        fights.Zones({"A_MiniBoss01", "B_Combat03", "B_MiniBoss01"});
    } else if (part == "zonas2") {
        fights.Zones({"C_Combat05", "C_MiniBoss01", "D_Combat03"});
    } else if (part == "menores") {
        fights.Zones({"A_MiniBoss02", "A_MiniBoss03", "A_MiniBoss04", "B_MiniBoss02"});
    } else if (part == "menores2") {
        fights.Zones({"C_MiniBoss02", "D_MiniBoss01", "D_MiniBoss02"});
    } else if (part == "menores3") {
        fights.Zones({"D_MiniBoss03", "D_MiniBoss04"});
    } else if (part == "dioses") {
        fights.Gods();
    } else if (part == "historias") {
        fights.StoryAndStyx();
    } else if (part == "especiales") {
        fights.Specials();
    } else if (part == "furias") {
        fights.Bosses({"A_Boss01", "A_Boss02", "A_Boss03"});
    } else if (part == "jefes") {
        fights.Bosses({"B_Boss01", "C_Boss01"});
    } else if (part == "final") {
        fights.Bosses({"D_Boss01"}, 1500);
    } else if (part == "muerte") {
        fights.Death();
    } else if (part == "casos") {
    // --- Color, arma y visibilidad
    check(a.Get("OutlineOf('yo')") == "40,110,255" && a.Get("OutlineOf('amigo')") == "40,220,70" &&
              b.Get("OutlineOf('yo')") == "40,220,70" && b.Get("OutlineOf('amigo')") == "40,110,255",
          "colores automaticos: anfitrion azul e invitado verde en los dos PC");
    check(a.Is("FriendVisible()") && std::fabs(a.ghost.x - b.ghost.x) < 400, "en la misma sala se ven");
    check(a.Get("FriendLook()").find("BowWeapon") == 0 && a.Get("FriendLook()").find("BowLoadAmmoTrait") != std::string::npos,
          "ves el arma y el aspecto de tu amigo: " + a.Get("FriendLook()"));
    check(b.Get("FriendLook()").find("SwordWeapon") == 0 && b.Get("FriendLook()").find("SwordCriticalParryTrait") != std::string::npos,
          "y el el tuyo: " + b.Get("FriendLook()"));

    check(a.Is("LoadsOneHero()"), "una partida guardada al morir se carga con un solo personaje");
    check(a.Get("GiftDialogs()") == "1 1", "un regalo se agradece una sola vez: " + a.Get("GiftDialogs()"));

    // --- Pausa: el reloj del juego se detiene, el mio no
    a.Do("Still = true Paused = true Hero.X = 5000");
    Wait(0.6);
    check(std::fabs(b.ghost.x - 5000) < 5 && a.Is("Shown('42 ms')"), "con el juego en pausa, tu amigo te sigue viendo");
    a.Do("Still, Paused = false, false");

    // --- Esperar en la puerta
    Until(5, ready);
    a.Do("Use(1)");
    Wait(0.5);
    check(arrivals(a) == 1 && a.Is("Shown('Esperando a que')") && b.Is("Shown('te espera en la salida')"),
          "uno espera al otro en la puerta, con aviso en los dos PC");
    b.Do("Use(2)");
    if (!check(Until(6, [&] { return arrivals(a) == 2 && arrivals(b) == 2; }) && same(), "salen juntos: " + info(a) + "  //  " + info(b)))
        return 1;
    } else {
    // --- Una fuga completa
    int crossed = 0, kept = 0, comparable = 0, waitingForever = 0, different = 0, noEncounter = 0;
    std::string path = field(info(a), 0);
    std::srand(7);
    bool reachedHades = false;
    for (int i = 0; i < 70 && !g_broken; ++i) {
        if (!Until(5, ready)) {
            std::printf("  sin puertas en %s / %s\n", info(a).c_str(), info(b).c_str());
            break;
        }
        const int doorA = 1 + std::rand() % 2, doorB = 1 + std::rand() % 2;
        const std::string rewardA = a.Get("DoorReward(" + std::to_string(doorA) + ")"), rewardB = b.Get("DoorReward(" + std::to_string(doorB) + ")");
        const std::string roomA = a.Get("DoorRoom(" + std::to_string(doorA) + ")"), roomB = b.Get("DoorRoom(" + std::to_string(doorB) + ")");
        if (!cross(doorA, doorB, (std::rand() % 3) * 0.05)) {
            ++waitingForever;
            std::printf("  no salieron de %s / %s: %s\n", info(a).c_str(), info(b).c_str(), a.Get("AllTexts()").c_str());
            break;
        }
        ++crossed;
        const std::string x = info(a), y = info(b);
        path += " " + field(x, 0);
        if (!same()) {
            ++different;
            std::printf("  distinta sala: %s / %s (puertas %s y %s)\n", x.c_str(), y.c_str(), roomA.c_str(), roomB.c_str());
        }
        noEncounter += x.find("SIN ENCUENTRO") != std::string::npos || y.find("SIN ENCUENTRO") != std::string::npos;
        // El anfitrion decide: su sala es la de su puerta. La recompensa de cada uno es la de su puerta.
        kept += field(x, 2) == rewardA;
        kept += field(y, 2) == rewardB;
        comparable += 2;
        if (field(x, 2) != rewardA || field(y, 2) != rewardB)
            std::printf("  otra recompensa en %s: %s -> %s, %s -> %s\n", field(x, 0).c_str(), rewardA.c_str(), field(x, 2).c_str(),
                        rewardB.c_str(), field(y, 2).c_str());
        if (field(x, 0) == "D_Boss01") {
            reachedHades = true;
            break;
        }
    }
    std::printf("  recorrido: %s\n", path.c_str());
    check(crossed >= 25 && waitingForever == 0, std::to_string(crossed) + " puertas cruzadas juntos, nadie quedo trabado");
    check(different == 0 && noEncounter == 0, "siempre la misma sala, en el mismo espejo y con algo adentro");
    check(kept >= comparable * 8 / 10, std::to_string(kept) + " de " + std::to_string(comparable) + " recompensas son las de la propia puerta");
    check(reachedHades, "llegan juntos a Hades");

    // --- Seguir al otro a cualquier sala que exista
    b.Do("StartFakeRun('BowWeapon', 3)");
    const std::string everywhere = b.Get("FollowEverywhere(" + std::to_string(Now()) + ")");
    check(everywhere.find("fallaron 0:") != std::string::npos, "se puede seguir al amigo a cualquier sala: " + everywhere);
    }
    if (part == "casos") {

    // --- Uno muere, vuelve a empezar y alcanza al otro
    b.Do("GoHome()");
    a.Do("StartFakeRun('SwordWeapon', 2)");
    Until(5, [&] { return a.Is("DoorsReady()"); });
    Wait(0.3);
    int before = arrivals(a);
    a.Do("Use(1)");
    Wait(0.5);
    check(arrivals(a) == before && a.Is("Shown('no empezó su fuga')") && a.Is("Shown('en la casa')"), "en la primera sala se espera al amigo: " + a.Get("AllTexts()"));
    check(!a.Is("FriendVisible()"), "si tu amigo no esta en la sala, no se lo ve");
    for (int i = 0; i < 3; ++i) {
        a.Do("Use(1)");
        Wait(0.9);
    }
    check(arrivals(a) == before, "insistir con la misma puerta no lo deja irse solo");
    // Mas adelante en la fuga tambien espera: el otro empieza una nueva y lo alcanza.
    for (int i = 0; i < 2; ++i) {
        if (i == 0)
            b.Do("StartFakeRun('BowWeapon', 3)");
        Until(5, ready);
        before = arrivals(a);
        a.Do("Use(1)"), b.Do("Use(1)");
        check(Until(5, [&] { return arrivals(a) > before && same(); }), "con los dos en su fuga, salen juntos: " + info(a) + "  //  " + info(b));
    }
    b.Do("GoHome()");
    Until(5, [&] { return a.Is("DoorsReady()"); });
    Wait(0.4);
    before = arrivals(a);
    a.Do("Use(1)");
    check(Until(2, [&] { return a.Is("Shown('cuando salga viene a tu sala')"); }), "con el amigo en la casa, su puerta espera: " + a.Get("AllTexts()"));
    b.Do("StartFakeRun('BowWeapon', 3)");
    Until(5, ready);
    Wait(0.4);
    check(arrivals(a) == before && a.Is("Shown('viene más atrás')"), "el que va adelante espera: " + a.Get("AllTexts()"));
    before = arrivals(b);
    b.Do("Use(1)");
    check(Until(5, [&] { return arrivals(b) > before && field(info(b), 0) == field(info(a), 0); }) && field(info(b), 1) == field(info(a), 1),
          "el que volvio a empezar llega de una puerta a la sala del otro: " + info(b));
    before = arrivals(a);
    Until(5, ready);
    b.Do("Use(2)");
    check(Until(5, [&] { return arrivals(a) > before; }) && Until(3, [&] { return arrivals(a) == before + 1 && same(); }),
          "y desde ahi siguen juntos: " + info(a) + "  //  " + info(b));

    // --- Empezar la fuga desde la casa: de a dos
    a.Do("GoHome('RoomPreRun')"), b.Do("GoHome('DeathArea')");
    Wait(0.4);
    before = arrivals(a);
    const int beforeB = arrivals(b);
    a.Do("LeaveHouse()");
    Wait(0.8);
    a.Do("LeaveHouse()");
    Wait(0.6);
    check(arrivals(a) == before && a.Is("Shown('salga contigo')") && b.Is("Shown('te espera en la salida para empezar')"),
          "en la casa se espera al otro para empezar: " + a.Get("AllTexts()") + "  //  " + b.Get("AllTexts()"));
    b.Do("GoHome('RoomPreRun')");
    Wait(0.4);
    check(arrivals(a) == before, "que el otro llegue a la armeria no alcanza");
    b.Do("LeaveHouse()");
    check(Until(6, [&] { return arrivals(a) > before && arrivals(b) > beforeB; }) && Until(5, ready) && field(info(a), 0) == "RoomOpening" && same(),
          "cuando los dos salen, empiezan juntos: " + info(a) + "  //  " + info(b));
    // Si el otro ya esta en una fuga, no hay a quien esperar en la casa: se lo alcanza con la primera puerta.
    b.Do("GoHome('RoomPreRun')");
    Wait(0.3);
    const int again = arrivals(b);
    b.Do("LeaveHouse()");
    check(Until(4, [&] { return arrivals(b) > again; }) && Until(5, ready), "el que vuelve a empezar con el otro en su fuga no espera en la casa");

    // --- Puertas especiales
    for (const char *room : {"RoomSecret01", "A_Story01", "A_PreBoss01"}) {
        // Se fuerza en la puerta 1 del anfitrion. El invitado elige una puerta comun.
        a.Do(std::string("ForceDoor = '") + room + "'");
        cross(2, 2, 0);
        Until(5, ready);
        const std::string mine = b.Get("DoorReward(2)");
        check(a.Get("DoorRoom(1)") == room && cross(1, 2, 0) && same() && field(info(a), 0) == room,
              std::string("puerta especial del anfitrion a ") + room + ": " + field(info(a), 2) + " y " + field(info(b), 2) + " (su puerta: " + mine + ")");
    }

    // --- Perder la conexion mientras se espera
    Until(5, ready);
    before = arrivals(b);
    b.Do("Use(1)");
    Wait(0.4);
    const bool waited = arrivals(b) == before;
    a.Do("Keys[0x78] = true");
    check(waited && Until(4, [&] { return arrivals(b) > before; }), "si el amigo se va de la partida, la puerta se abre");
    Wait(0.6);
    check(b.Is("Shown('F8 invitar')") && !b.Is("FriendVisible()"), "y el juego avisa: " + b.Get("AllTexts()"));

    // El color se prueba en test_menus.h
    a.Do("Keys[0x77] = true");
    Wait(0.4);
    g_fake.AcceptInvite(2, g_fake.LastLobby());
    check(Until(5, [&] { return b.Is("Shown('42 ms')"); }), "y se puede volver a invitar");
    }
    }

    // --- Resultado
    for (Pc &pc : g_pcs) {
        pc.Use();
        std::ifstream logFile(pc.mod + "/hco.log");
        const std::string text((std::istreambuf_iterator<char>(logFile)), {});
        check(!text.empty() && text.find("ERROR:") == std::string::npos, "registro sin errores, jugador " + std::to_string(pc.user));
        for (size_t i = text.find("ERROR:"); i != std::string::npos; i = text.find("ERROR:", i + 1))
            std::printf("  hco.log: %s\n", text.substr(i, text.find('\n', i) - i).c_str());
        const std::string problems = pc.Get("ProblemList()");
        check(problems.empty(), "el juego no se queja, jugador " + std::to_string(pc.user) + (problems.empty() ? "" : "\n    " + problems));
    }
    check(!g_broken, "ningun error de Lua");
    std::printf(failed ? "\n%d FALLOS\n" : "\nTODO BIEN\n", failed);
    return failed ? 1 : 0;
}
