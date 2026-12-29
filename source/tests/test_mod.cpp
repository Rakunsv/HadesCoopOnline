// Carga la DLL real y los scripts reales dentro de un Hades simulado, en tiempo real.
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
#include <fstream>
#include <functional>
#include <iterator>
#include <string>

#include "../src/protocol.h"
#include "../src/steam_net.h"
#include "fake_steam_client.h"

struct Vector2 {
    float x, y;
};
static Vector2 g_ghost{0, 0};
static int g_moveCalls = 0, g_stopCalls = 0, g_badCalls = 0;
static int g_unit;
static bool g_unitExists = false;

static void *FakeGet(int id) { return id == 39999 && g_unitExists ? &g_unit : nullptr; }
static void FakeMove(void *unit, const Vector2 *to, float fraction, bool strafe, float dt) {
    ++g_moveCalls;
    if (unit != &g_unit || strafe || !(fraction >= 0 && fraction <= 1) || !(dt > 0 && dt < 0.5f))
        ++g_badCalls;
    const float dx = to->x - g_ghost.x, dy = to->y - g_ghost.y, len = std::hypot(dx, dy);
    if (len > 0) {
        g_ghost.x += dx / len * fraction * 540 * dt;
        g_ghost.y += dy / len * fraction * 540 * dt;
    }
}
static void FakeStop(void *unit) {
    ++g_stopCalls;
    if (unit != &g_unit)
        ++g_badCalls;
}

static float FakeSpeed(void *) { return 320; }

static const char *g_hide = nullptr;
static uint64_t GetSymbol(const char *name) {
    if (g_hide && !std::strcmp(name, g_hide))
        return 0;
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

static int FakeGetGhost(lua_State *L) {
    lua_pushnumber(L, g_ghost.x);
    lua_pushnumber(L, g_ghost.y);
    return 2;
}
static int FakeSetGhost(lua_State *L) {
    g_ghost = {static_cast<float>(luaL_checknumber(L, 1)), static_cast<float>(luaL_checknumber(L, 2))};
    return 0;
}

static int FakeSetUnit(lua_State *L) {
    g_unitExists = lua_toboolean(L, 1) != 0;
    return 0;
}

// Como en el cargador real, es una funcion de C: asi "return ModRequire(...)" conserva quien llama.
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

static bool Run(lua_State *L, const char *code) {
    if (luaL_dostring(L, code)) {
        std::printf("ERROR de Lua: %s\n", lua_tostring(L, -1));
        return false;
    }
    return true;
}

int main(int argc, char **argv) {
    if (argc != 6 || !g_fake.Load(argv[4]))
        return 2;
    const std::string part = argv[5]; // "fantasma" u "online": corren a la vez, cada una con su copia
    g_fake.SetUser(1);
    const std::string mod = argv[1], tn = argv[2], tests = argv[3];
    HMODULE dll = LoadLibraryA((mod + "/HcoNet.dll").c_str());
    if (!dll) {
        std::printf("No se pudo cargar la DLL (%lu)\n", GetLastError());
        return 1;
    }
    auto init = reinterpret_cast<bool (*)(const Api *)>(GetProcAddress(dll, "HadesModInit"));
    auto created = reinterpret_cast<void (*)(lua_State *)>(GetProcAddress(dll, "HadesModLuaCreated"));
    if (!init || !created || !GetProcAddress(dll, "HadesModStart") || !GetProcAddress(dll, "HadesModStop")) {
        std::printf("Faltan funciones exportadas\n");
        return 1;
    }

    int failed = 0;
    auto check = [&](bool ok, const char *what) {
        std::printf("%s  %s\n", ok ? "OK   " : "FALLO", what);
        failed += !ok;
    };

    Api api{2, 2, nullptr, GetSymbol, nullptr};
    Api old = api;
    old.version = 1;
    check(!init(&old), "rechaza un cargador de mods viejo");
    g_hide = "sgg::UnitManager::Get";
    check(!init(&api), "se niega a iniciar si falta una funcion del juego");
    g_hide = nullptr;
    check(init(&api), "inicia con todas las funciones");

    lua_State *L = luaL_newstate();
    luaL_openlibs(L);
    lua_register(L, "FakeGetGhost", FakeGetGhost);
    lua_register(L, "FakeSetGhost", FakeSetGhost);
    lua_register(L, "FakeSetUnit", FakeSetUnit);
    lua_register(L, "ModRequire", ModRequire);
    lua_pushstring(L, mod.c_str());
    lua_setglobal(L, "MOD_DIR");
    lua_pushstring(L, tn.c_str());
    lua_setglobal(L, "TN_DIR");
    created(L);
    if (luaL_dofile(L, (tests + "/fake_game.lua").c_str())) {
        std::printf("ERROR de Lua: %s\n", lua_tostring(L, -1));
        return 1;
    }
    check(true, "menu y activacion del modo");

    std::function<void(double)> onFrame;
    auto play = [&](double from, double seconds) {
        LARGE_INTEGER f, start, now;
        QueryPerformanceFrequency(&f);
        QueryPerformanceCounter(&start);
        for (int i = 0;; ++i) {
            QueryPerformanceCounter(&now);
            const double t = static_cast<double>(now.QuadPart - start.QuadPart) / f.QuadPart;
            if (t >= seconds)
                return true;
            const double target = i / 60.0;
            if (target > t)
                Sleep(static_cast<DWORD>((target - t) * 1000));
            if (onFrame)
                onFrame(from + target);
            char code[64];
            std::snprintf(code, sizeof code, "Tick(%f)", from + target);
            if (!Run(L, code))
                return false;
        }
    };
    auto distance = [&] {
        lua_getglobal(L, "Hero");
        lua_getfield(L, -1, "X");
        lua_getfield(L, -2, "Y");
        const double d = std::hypot(lua_tonumber(L, -2) - g_ghost.x, lua_tonumber(L, -1) - g_ghost.y);
        lua_pop(L, 3);
        return d;
    };

    timeBeginPeriod(1);
    if (part == "fantasma") {
    check(Run(L, "CheckLocalView()"), "HUD, camara, zoom y bendiciones de una sola persona");
    check(Run(L, "CheckOwnRun()"), "puertas, recompensas, cambio de sala y muerte solo cuentan contigo");
    check(Run(L, "CheckEvents()"), "el aliado no golpea ni recoge");
    check(play(1, 5), "5 s caminando y con dash, conexion perfecta");
    check(g_moveCalls > 100 && g_stopCalls > 0, "el fantasma camina y se detiene");
    check(distance() < 700, "el fantasma va cerca del jugador");
    Run(L, "Keys[0x76] = true");
    check(play(6, 2), "F7: conexion normal");
    Run(L, "Keys[0x76] = true");
    check(play(8, 3), "F7: conexion mala");
    check(distance() < 900, "sigue cerca con mala conexion");
    check(Run(L, "LastLabel('Fantasma') Shown('conexión mala')"), "texto del fantasma");
    Run(L, "Map = 'RoomOpening' Hero.X, Hero.Y = -9000, 4000");
    check(play(11, 2), "cambio de mapa");
    check(distance() < 900, "aparece en el mapa nuevo");

    // Ataques y dash, todavia con la conexion mala: demora de hasta 210 ms, 5% de perdida.
    Run(L, "Still = true");
    check(play(13, 1), "quieto");
    const int stops = g_stopCalls;
    check(play(14, 0.3) && g_stopCalls == stops, "quieto, no se interrumpen las animaciones");
    double at = 14.3;
    const auto act = [&](const char *code, double seconds) {
        const bool ok = Run(L, code) && play(at, seconds);
        at += seconds;
        return ok;
    };
    act("ClearAttacks()", 0.02);
    for (int i = 0; i < 4; ++i) {
        act("Attack('SwordWeapon', 90)", 0.15);
        act("Attack('SwordWeapon2', 90)", 0.2);
        act("Attack('SwordWeapon3', 90)", 0.3);
    }
    act("", 1);
    check(Run(L, "CheckAttacks()"), "el aliado repite 12 golpes en orden, sin repetir ni perder");
    check(Run(L, "assert(math.abs(GhostAngle - 90) < 0.1)"), "ataca hacia donde ataco yo");
    act("ClearAttacks() Attack('RushWeapon', 0)", 1.2);
    check(Run(L, "CheckDash()"), "el dash se ve y se oye");
    act("ClearAttacks() RefuseToFire('SwordParry')", 0.02);
    for (int i = 0; i < 5; ++i)
        act("Attack('SwordParry', 45)", 0.3);
    act("", 1.2);
    check(Run(L, "CheckRefused(5)"), "si el juego no dispara un arma, se ve la animacion");
    act("ClearAttacks() ChangeWeapon()", 1.5);
    check(Run(L, "CheckWeapon()"), "el aliado cambia de arma contigo");
    act("CancelCharge()", 1.2);
    check(Run(L, "CheckCancel()"), "cargar el arco y cancelar");
    act("ClearAttacks() Attack('BowWeapon') Attack('ArmaDesconocida')", 1.2);
    check(Run(L, "assert(#Fired == 1 and Fired[1] == 'BowWeapon')"), "flecha si, arma desconocida no");
    } else {
    Run(L, "Map = 'RoomOpening'");
    // Modo online: la DLL real es el usuario 1 y la prueba hace de amigo (usuario 2).
    hco::SteamNet &buddy = *new hco::SteamNet;
    g_fake.SetUser(2);
    check(buddy.Init(FakeLookup, nullptr), "el amigo tiene Steam");
    g_fake.SetUser(1);
    float bx = 3000, by = 3000;
    uint32_t seq = 0;
    int fromMe = 0;
    bool sending = true;
    uint32_t friendAttack = 0, friendAttackMs = 0;
    hco::HeroState mine;
    onFrame = [&](double t) {
        g_fake.SetUser(2);
        g_fake.RunCallbacks();
        const double ms = t * 1000;
        buddy.Pump(ms);
        bx += static_cast<float>(std::cos(t) * 540 / 60), by += static_cast<float>(std::sin(t) * 540 / 60);
        if (sending && ++seq % 2 == 0) {
            hco::HeroState s;
            s.seq = seq, s.timeMs = static_cast<uint32_t>(ms), s.mapHash = hco::HashName("RoomOpening");
            s.x = bx, s.y = by, s.moving = true, s.weapon = 1;
            if (friendAttack) {
                hco::HeroAction &a = s.actions[s.actionCount++];
                a.id = friendAttack, a.timeMs = friendAttackMs, a.kind = 2, a.weapon = 2;
                if (s.timeMs - a.timeMs > 500)
                    friendAttack = 0;
            }
            uint8_t packet[hco::kStateSize];
            buddy.Send(0, packet, hco::Encode(s, packet));
        }
        buddy.Receive(ms, [&](int, const uint8_t *d, size_t n) { fromMe += hco::Decode(d, n, mine); });
        g_fake.SetUser(1);
        g_fake.RunCallbacks();
    };
    auto friendDistance = [&] { return std::hypot(bx - g_ghost.x, by - g_ghost.y); };

    check(Run(L, "StartOnline()") && play(20, 0.3), "modo online activado");
    check(Run(L, "Shown('F8 invitar a un amigo')"), "ofrece invitar");
    Run(L, "Keys[0x77] = true");
    check(play(20.3, 0.8) && g_fake.Invites() == 1, "F8 abre el cuadro de invitar de Steam");
    check(Run(L, "Shown('Esperando a tus amigos   F8 invitar')"), "espera al amigo");
    g_fake.AcceptInvite(2, g_fake.LastLobby());
    check(play(21.1, 2.5), "el amigo acepta");
    check(Run(L, "LastLabel('Amigo') Shown('Amigo') Shown('42 ms')"), "muestra nombre (sin simbolos raros) y ping");
    check(friendDistance() < 200, "el jugador 2 sigue al amigo");
    check(fromMe > 40 && mine.mapHash == hco::HashName("RoomOpening"), ("el amigo recibe tus movimientos: " + std::to_string(fromMe) + " mensajes en 2,5 s").c_str());
    friendAttack = 900, friendAttackMs = 23600;
    check(Run(L, "ClearAttacks() Attack('SwordWeapon', 180)") && play(23.6, 0.6), "ataques cruzados");
    check(Run(L, "assert(#Fired == 1 and Fired[1] == 'SwordWeapon2')"), "ves el ataque de tu amigo una sola vez");
    check(mine.weapon == 1 && mine.actionCount == 2 && mine.actions[1].kind == 2 && std::fabs(mine.actions[1].angle - 180) < 0.1f,
          "tu amigo recibe tu ataque y tu arma");

    sending = false;
    g_fake.SetUser(2);
    buddy.Leave();
    g_fake.SetUser(1);
    check(play(24.2, 1.5) && Run(L, "Shown('Esperando a tus amigos   F8 invitar')"), "el amigo sale");
    const int moves = g_moveCalls;
    check(play(25.7, 0.3) && g_moveCalls == moves && friendDistance() > 5000, "sin amigo, el jugador 2 se esconde");
    seq = 0; // reinicio su juego: vuelve a contar desde cero
    sending = true;
    g_fake.AcceptInvite(2, g_fake.LastLobby());
    check(play(26.0, 2) && friendDistance() < 200, "el amigo vuelve despues de reiniciar su juego");
    Run(L, "Keys[0x78] = true");
    check(play(28.0, 0.7) && Run(L, "Shown('F8 invitar a un amigo')"), "F9 sale de la sala");
    }

    check(g_badCalls == 0, "todos los valores enviados al motor son validos");
    std::ifstream logFile(mod + "/hco.log");
    const std::string logText((std::istreambuf_iterator<char>(logFile)), {});
    check(!logText.empty() && logText.find("ERROR:") == std::string::npos, "el registro no tiene errores");
    for (size_t i = logText.find("ERROR:"); i != std::string::npos; i = logText.find("ERROR:", i + 1))
        std::printf("  hco.log: %s\n", logText.substr(i, logText.find('\n', i) - i).c_str());
    lua_close(L);
    std::printf(failed ? "\n%d FALLOS\n" : "\nTODO BIEN\n", failed);
    return failed ? 1 : 0;
}
