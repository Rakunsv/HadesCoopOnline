// Hades co-op online - DLL que carga HadesModLoader.
// Licencia MIT. Basado en la interfaz de HadesModLoader / HadesCoopMod,
// Copyright (c) 2025 Uladzislau Niakalayevich, licencia MIT.

#include "boons.h"
#include "foes.h"
#include "loopback.h"
#include "menu.h"
#include "movies.h"
#include "players.h"
#include "protocol.h"
#include "remote_hero.h"
#include "steam_net.h"
#include "steering.h"

#include <windows.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdio>
#include <ctime>
#include <deque>
#include <iterator>
#include <limits>
#include <mutex>
#include <string>
#include <vector>

#define HCO_EXPORT extern "C" __declspec(dllexport)

struct lua_State;
using lua_CFunction = int (*)(lua_State *);

// Igual que en HadesModLoader (MOD_API_VERSION 2).
enum class eGameVariant : uint8_t { UNKNOWN, VULKAN, DX12, x86 };
struct IModApi {
    uint64_t version;
    eGameVariant gameVariant;
    void *(__cdecl *GetGameDll)();
    uint64_t(__cdecl *GetSymbolAddress)(const char *symbolName);
    bool(__cdecl *LoadDllSymbols)(void *handle, const char *dllName);
};

namespace {

struct Vector2 {
    float x, y;
};

// Se usa la copia de Lua del propio juego, no una nuestra: dos copias distintas
// sobre el mismo estado pueden corromper memoria.
struct Engine {
    void (*pushnumber)(lua_State *, double);
    double (*tonumberx)(lua_State *, int, int *);
    void (*pushboolean)(lua_State *, int);
    int (*toboolean)(lua_State *, int);
    const char *(*tolstring)(lua_State *, int, size_t *);
    const char *(*pushstring)(lua_State *, const char *);
    void (*pushcclosure)(lua_State *, lua_CFunction, int);
    void (*setglobal)(lua_State *, const char *);
    void (*getglobal)(lua_State *, const char *);
    int (*pcallk)(lua_State *, int arguments, int results, int errorHandler, int context, lua_CFunction);
    void (*settop)(lua_State *, int);

    void *(*UnitManager_Get)(int id);
    void (*Unit_MoveInput)(void *unit, const Vector2 *location, float speedFraction, bool strafe, float elapsed);
    void (*PlayerUnit_StopMoving)(void *unit);
    void (*Unit_StopMoving)(void *unit);
    float (*Unit_GetMaxSpeed)(void *unit);

    bool *requireFocus; // el juego se detiene cuando su ventana no es la activa
    uint8_t **window;
} g_engine{};

bool g_ready = false;
FILE *g_log = nullptr;
hco::Loopback g_link;
// No se destruye nunca: Steam puede avisar algo mientras el juego se cierra.
hco::SteamNet &g_steam = *new hco::SteamNet;
bool g_useSteam = false;
hco::SteeringConfig g_steering;

// Lo que se sabe de cada amigo. En los scripts son los jugadores 2, 3 y 4; aca, 0, 1 y 2.
struct Friend {
    hco::RemoteHero remote;
    hco::Sample sample;
    bool hasSample = false;
    int stopFrames = 0; // cuadros que faltan para dar por detenido a su personaje
    uint32_t epoch = 0;
    uint8_t revives = 0; // cuantas veces lo revivi
    hco::FoeStore foes;  // los enemigos que maneja el
    hco::HitStore hits;  // los golpes que les da a los mios
    hco::LatestOnly<hco::BoonList> boons;
    hco::LatestOnly<hco::Trade> trade; // lo ultimo que me dijo del trueque

    void Forget() {
        remote.Reset();
        foes.Reset();
        hits.Reset();
        boons.Reset();
        trade.Reset();
        hasSample = false;
        stopFrames = 0;
        revives = 0;
    }
};
Friend g_friends[hco::kMaxFriends];
int g_foesFrom = 0; // de quien son los enemigos que se estan leyendo: ver HcoFoesInfo

uint32_t g_seq = 0;
uint32_t g_actionId = 0;
std::deque<hco::HeroAction> g_actions; // las ultimas mias, se repiten en cada mensaje
uint32_t g_sentMap = 0;
uint32_t g_rejected = 0;
SHORT g_keyDown[256]{};
hco::Session g_session; // va dentro de cada mensaje
hco::FoeSnapshot g_foesOut;
std::vector<hco::Foe> g_foesOutList;
std::vector<std::array<float, hco::kMaxFriends>> g_foesOutAcks; // de cada enemigo, cuanto le desconte a cada amigo
std::vector<hco::Hit> g_hitsOut;
uint32_t g_foesSeq = 0;
uint32_t g_hitsSeq = 0;
hco::BoonList g_boonsOut; // mis bendiciones, para que mis amigos las vean
uint32_t g_boonsSeq = 0;
uint32_t g_tradeSeq = 0;
std::wstring g_folder;  // carpeta de esta DLL, terminada en barra
hco::ExtraPlayers g_extraPlayers;

// Seguir jugando con la ventana en segundo plano: ver KeepAlive.
std::atomic<bool> g_keepRunning{false};
bool g_vulkan = false;
std::mutex g_lastStateMutex;
uint8_t g_lastState[hco::kMaxFriends][hco::kStateSize]; // lo ultimo que le mande a cada uno
bool g_hasLastState = false;
double g_lastStateAt = 0;

double NowMs() {
    static const double toMs = [] {
        LARGE_INTEGER f;
        QueryPerformanceFrequency(&f);
        return 1000.0 / static_cast<double>(f.QuadPart);
    }();
    static const LONGLONG start = [] {
        LARGE_INTEGER c;
        QueryPerformanceCounter(&c);
        return c.QuadPart;
    }();
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    return static_cast<double>(c.QuadPart - start) * toMs;
}

void Log(const char *text) {
    if (!g_log)
        return;
    std::fprintf(g_log, "[%10.1f] %s\n", NowMs(), text);
    std::fflush(g_log);
}

void OpenLog() {
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       reinterpret_cast<LPCWSTR>(&OpenLog), &self);
    wchar_t path[MAX_PATH];
    const DWORD n = GetModuleFileNameW(self, path, MAX_PATH);
    if (n == 0 || n >= MAX_PATH)
        return;
    const std::wstring p(path, n);
    g_folder = p.substr(0, p.find_last_of(L"\\/") + 1);
    g_log = _wfopen((g_folder + L"hco.log").c_str(), L"w");
}

bool Number(lua_State *L, int index, double &out) {
    int ok = 0;
    out = g_engine.tonumberx(L, index, &ok);
    return ok && std::isfinite(out);
}

// Un entero dentro de [0, max]. Los que mandan los scripts siempre lo son: si no, es un error.
template <typename T> bool Whole(lua_State *L, int index, T &out, double max = std::numeric_limits<T>::max()) {
    double v;
    if (!Number(L, index, v) || v < 0 || v > max || v != std::floor(v))
        return false;
    out = static_cast<T>(v);
    return true;
}

bool Real(lua_State *L, int index, float &out) {
    double v;
    if (!Number(L, index, v) || std::abs(v) > std::numeric_limits<float>::max())
        return false;
    out = static_cast<float>(v);
    return true;
}

// peer: de 0 a kMaxFriends - 1. Sin Steam hay uno solo, el fantasma.
bool SendPacket(int peer, const void *packet, size_t size) {
    if (!size)
        return false;
    if (g_useSteam)
        return g_steam.Send(peer, packet, size);
    if (peer != 0)
        return false;
    g_link.Send(static_cast<const uint8_t *>(packet), size, NowMs());
    return true;
}

bool SendToAll(const void *packet, size_t size) {
    bool any = false;
    for (int i = 0; i < hco::kMaxFriends; ++i)
        any = SendPacket(i, packet, size) || any;
    return any;
}

void ForgetFriends() {
    for (Friend &f : g_friends)
        f.Forget();
}

void SetRenderDelay(double ms) {
    for (Friend &f : g_friends)
        f.remote.SetRenderDelay(ms);
}

// El amigo que nombra un script, de 2 a 4.
Friend *FriendAt(lua_State *L, int index) {
    int n;
    return Whole(L, index, n, hco::kMaxFriends + 1) && n >= 2 ? &g_friends[n - 2] : nullptr;
}
int IndexOf(const Friend *f) { return static_cast<int>(f - g_friends); }

int ReturnFalse(lua_State *L) {
    g_engine.pushboolean(L, 0);
    return 1;
}

// HcoConfigure(demoraMs, variacionMs, perdidaPorcentaje, retrasoDeDibujoMs)
int HcoConfigure(lua_State *L) {
    double delay, jitter, loss, render;
    if (!Number(L, 1, delay) || !Number(L, 2, jitter) || !Number(L, 3, loss) || !Number(L, 4, render))
        return ReturnFalse(L);
    g_useSteam = false;
    g_link.Configure(delay, jitter, loss);
    g_link.Clear();
    SetRenderDelay(render);
    ForgetFriends();
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoAction(tipo, arma, angulo, x, y): algo que hice hacia ese lugar y que los otros deben ver
int HcoAction(lua_State *L) {
    double kind, weapon, angle, x, y;
    if (!Number(L, 1, kind) || !Number(L, 2, weapon) || !Number(L, 3, angle) || !Number(L, 4, x) || !Number(L, 5, y))
        return ReturnFalse(L);
    hco::HeroAction a;
    a.timeMs = static_cast<uint32_t>(NowMs());
    a.kind = kind >= 0 && kind <= 255 ? static_cast<uint8_t>(kind) : 0;
    a.weapon = weapon >= 0 && weapon <= hco::kMaxWeapon ? static_cast<uint16_t>(weapon) : 0;
    a.angle = static_cast<float>(angle);
    a.x = static_cast<float>(x);
    a.y = static_cast<float>(y);
    if (!hco::IsValid(a, a.timeMs))
        return ReturnFalse(L);
    a.id = ++g_actionId;
    g_actions.push_back(a);
    if (g_actions.size() > hco::kMaxActions)
        g_actions.pop_front();
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoSend(x, y, angulo, seMueve, mapa, arma, aspecto)
int HcoSend(lua_State *L) {
    double x, y, angle, weapon, aspect;
    if (!Number(L, 1, x) || !Number(L, 2, y) || !Number(L, 3, angle) || !Number(L, 6, weapon) || !Number(L, 7, aspect))
        return ReturnFalse(L);
    hco::HeroState s;
    s.weapon = weapon >= 0 && weapon <= hco::kMaxMainWeapon ? static_cast<uint8_t>(weapon) : 0;
    s.aspect = aspect >= 0 && aspect <= hco::kMaxAspect ? static_cast<uint8_t>(aspect) : 0;
    s.seq = ++g_seq;
    s.timeMs = static_cast<uint32_t>(NowMs());
    s.mapHash = hco::HashName(g_engine.tolstring(L, 5, nullptr));
    s.x = static_cast<float>(x);
    s.y = static_cast<float>(y);
    s.angle = static_cast<float>(angle);
    s.moving = g_engine.toboolean(L, 4) != 0;
    s.session = g_session;
    if (s.mapHash != g_sentMap) {
        g_sentMap = s.mapHash;
        g_actions.clear(); // lo que hice en la sala anterior ya no se muestra
    }
    while (!g_actions.empty() && s.timeMs - g_actions.front().timeMs > hco::kMaxActionAgeMs)
        g_actions.pop_front();
    for (const hco::HeroAction &a : g_actions)
        s.actions[s.actionCount++] = a;
    bool sent = false;
    {
        std::lock_guard<std::mutex> lock(g_lastStateMutex);
        g_hasLastState = false;
        for (int i = 0; i < hco::kMaxFriends; ++i) {
            s.session.revives = g_friends[i].revives;
            const size_t size = hco::Encode(s, g_lastState[i]);
            if (!size)
                break;
            g_hasLastState = g_useSteam;
            sent = SendPacket(i, g_lastState[i], size) || sent;
        }
        g_lastStateAt = NowMs();
    }
    g_engine.pushboolean(L, sent);
    return 1;
}

// HcoReceive(): una vez por cuadro, antes que HcoSample. Lee todo lo que llego de todos.
int HcoReceive(lua_State *) {
    const double now = NowMs();
    const auto handler = [now](int peer, const uint8_t *data, size_t size) {
        Friend &from = g_friends[peer];
        if (g_useSteam) {
            const auto epoch = g_steam.EpochDuringReceive(peer);
            if (epoch != from.epoch) {
                from.Forget();
                from.epoch = epoch;
                g_actions.clear();
            }
        }
        hco::HeroState s;
        hco::FoeSnapshot foes;
        hco::HitList hits;
        hco::BoonList boons;
        hco::Trade trade;
        if (hco::Decode(data, size, s))
            from.remote.Push(s, now);
        else if (hco::Decode(data, size, foes))
            from.foes.Push(foes, now);
        else if (hco::Decode(data, size, hits))
            from.hits.Push(hits, now);
        else if (hco::Decode(data, size, boons))
            from.boons.Push(boons);
        else if (hco::Decode(data, size, trade))
            from.trade.Push(trade);
        else
            ++g_rejected;
    };
    if (g_useSteam) {
        g_steam.Pump(now);
        // Entro otra persona, o la misma despues de reiniciar su juego: sus mensajes
        // empiezan a contar de cero y los anteriores ya no sirven.
        for (int i = 0; i < hco::kMaxFriends; ++i)
            if (const uint32_t epoch = g_steam.PeerEpoch(i); epoch != g_friends[i].epoch) {
                g_friends[i].epoch = epoch;
                g_friends[i].Forget();
                g_actions.clear();
            }
        g_steam.Receive(now, handler);
    } else {
        g_link.Receive(now, [&](const uint8_t *data, size_t size) { handler(0, data, size); });
    }
    return 0;
}

// HcoSample(jugador, mapa) -> x, y, angulo, seMueve, sinSenal, arma, aspecto   |   false
int HcoSample(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    if (!f)
        return ReturnFalse(L);
    f->hasSample = f->remote.Get(NowMs(), hco::HashName(g_engine.tolstring(L, 2, nullptr)), f->sample);
    if (!f->hasSample)
        return ReturnFalse(L);
    g_engine.pushnumber(L, f->sample.x);
    g_engine.pushnumber(L, f->sample.y);
    g_engine.pushnumber(L, f->sample.angle);
    g_engine.pushboolean(L, f->sample.moving);
    g_engine.pushboolean(L, f->sample.stale);
    g_engine.pushnumber(L, f->sample.weapon);
    g_engine.pushnumber(L, f->sample.aspect);
    return 7;
}

uint32_t HashOrZero(const char *name) { return name && *name ? hco::HashName(name) : 0; }

// HcoSession(sala, siguiente, altura, alturaPropia, marcas): donde voy en la fuga. "" = ninguna sala.
// Las marcas son las de Session en protocol.h.
int HcoSession(lua_State *L) {
    double depth, runDepth, flags;
    if (!Number(L, 3, depth) || !Number(L, 4, runDepth) || !Number(L, 5, flags) || flags < 0 || flags > 0xFFFF)
        return ReturnFalse(L);
    const auto clamp = [](double v) { return static_cast<uint16_t>(v < 0 ? 0 : v > hco::kMaxDepth ? hco::kMaxDepth : v); };
    hco::Session s = g_session;
    s.room = HashOrZero(g_engine.tolstring(L, 1, nullptr));
    s.next = HashOrZero(g_engine.tolstring(L, 2, nullptr));
    s.depth = clamp(depth);
    s.runDepth = clamp(runDepth);
    s.flags = static_cast<uint16_t>(flags);
    const bool ok = hco::IsValid(s);
    if (ok)
        g_session = s;
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoColor(rojo, verde, azul, estilo): los colores de 0 a 255. Es lo que ven mis amigos; el estilo son las marcas de Session.
int HcoColor(lua_State *L) {
    uint8_t style;
    if (!Whole(L, 4, style, hco::Session::kOutline | hco::Session::kColoredDash))
        return ReturnFalse(L);
    g_session.style = style;
    for (int i = 0; i < 3; ++i) {
        double v;
        if (!Number(L, i + 1, v))
            return ReturnFalse(L);
        g_session.color[i] = static_cast<uint8_t>(v < 0 ? 0 : v > 255 ? 255 : v);
    }
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoVitals(vida, vidaMaxima, vidasExtra, semilla, encuentro, extras): lo demas que saben mis amigos de mi.
// "encuentro" es el nombre de lo que hay en la sala, "" = nada. "extras": ver Session.
int HcoVitals(lua_State *L) {
    double health, maxHealth;
    hco::Session s = g_session;
    if (!Number(L, 1, health) || !Number(L, 2, maxHealth) || !Whole(L, 3, s.lastStands) || !Whole(L, 4, s.seed) ||
        !Whole(L, 6, s.extras))
        return ReturnFalse(L);
    const auto whole = [](double v, double max) { return static_cast<uint16_t>(v < 0 ? 0 : v > max ? max : std::ceil(v)); };
    s.maxHealth = whole(maxHealth, hco::kMaxHealth);
    s.health = whole(health, s.maxHealth);
    s.lastStands = std::min(s.lastStands, hco::kMaxLastStands);
    s.encounter = HashOrZero(g_engine.tolstring(L, 5, nullptr));
    g_session = s;
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoRevives(jugador, veces): cuantas veces lo revivi en esta fuga. Lo sabe solo el.
int HcoRevives(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    g_engine.pushboolean(L, f && Whole(L, 2, f->revives));
    return 1;
}

// HcoPeerVitals(jugador) -> vida, vidaMaxima, vidasExtra, vecesQueMeRevivio, semilla, encuentro, extras   |   false
int HcoPeerVitals(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    const hco::HeroState *s = f ? f->remote.Latest() : nullptr;
    if (!s)
        return ReturnFalse(L);
    for (const uint32_t v : {uint32_t{s->session.health}, uint32_t{s->session.maxHealth}, uint32_t{s->session.lastStands},
                             uint32_t{s->session.revives}, s->session.seed, s->session.encounter, uint32_t{s->session.extras}})
        g_engine.pushnumber(L, v);
    return 7;
}

// HcoPact(pact): niveles empaquetados del Pacto de Castigo para sincronizar dificultad y EM1-4.
int HcoPact(lua_State *L) {
    uint32_t pact = 0;
    if (!Whole(L, 1, pact) || (pact & ~hco::Session::kAllPact) != 0)
        return ReturnFalse(L);
    g_session.pact = pact;
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoPeerPact(jugador) -> pact   |   false
int HcoPeerPact(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    const hco::HeroState *s = f ? f->remote.Latest() : nullptr;
    if (!s)
        return ReturnFalse(L);
    g_engine.pushnumber(L, s->session.pact);
    return 1;
}

// ----- Enemigos que manejo yo. En orden: Begin, Encounter y Type las veces que haga falta, Foe por
// cada enemigo vivo (de menor a mayor numero) y HcoFoeAck por cada amigo, y Send a cada amigo.

// HcoFoesBegin(lugar, altura, ultimoNumero, marcas)
int HcoFoesBegin(lua_State *L) {
    g_foesOut = {};
    g_foesOutList.clear();
    g_foesOutAcks.clear();
    g_foesOut.place = HashOrZero(g_engine.tolstring(L, 1, nullptr));
    g_engine.pushboolean(L, Whole(L, 2, g_foesOut.depth) && Whole(L, 3, g_foesOut.topId) && Whole(L, 4, g_foesOut.flags));
    return 1;
}

// HcoFoesEncounter(nombre, vecesTerminado) -> su numero   |   false si no entran mas
int HcoFoesEncounter(lua_State *L) {
    hco::FoeSnapshot::Encounter e;
    e.name = HashOrZero(g_engine.tolstring(L, 1, nullptr));
    if (g_foesOut.encounterCount >= hco::kMaxFoeEncounters || !Whole(L, 2, e.done))
        return ReturnFalse(L);
    g_foesOut.encounters[g_foesOut.encounterCount++] = e;
    g_engine.pushnumber(L, g_foesOut.encounterCount);
    return 1;
}

// HcoFoesType(nombre): uno de los que van a aparecer
int HcoFoesType(lua_State *L) {
    if (g_foesOut.typeCount >= hco::kMaxFoeTypes)
        return ReturnFalse(L);
    g_foesOut.types[g_foesOut.typeCount++] = HashOrZero(g_engine.tolstring(L, 1, nullptr));
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoFoe(numero, marcas, objetivo, encuentro, decision, escudos, tipo, idObjeto, ataque, x, y, angulo,
//        vida, vidaMaxima, armadura, etapa, ataques, caminos, saltos, ataqueActual, punto)
// El objetivo es el numero de jugador, como lo ven los scripts: 1 yo, 2 a 4 mis amigos, 0 nadie.
int HcoFoe(lua_State *L) {
    hco::Foe f;
    if (g_foesOutList.size() >= hco::kMaxFoes || !Whole(L, 1, f.id) || !Whole(L, 2, f.flags) || !Whole(L, 3, f.target) ||
        !Whole(L, 4, f.encounter) || !Whole(L, 5, f.decision) || !Whole(L, 6, f.hitShields) || !Whole(L, 8, f.objectId) ||
        !Real(L, 10, f.x) || !Real(L, 11, f.y) || !Real(L, 12, f.angle) || !Real(L, 13, f.health) ||
        !Real(L, 14, f.maxHealth) || !Real(L, 15, f.buffer) || !Whole(L, 16, f.stage) || !Whole(L, 17, f.attacks) ||
        !Whole(L, 18, f.moves) || !Whole(L, 19, f.hops) || !Whole(L, 21, f.point))
        return ReturnFalse(L);
    f.attackWeapon = HashOrZero(g_engine.tolstring(L, 20, nullptr));
    f.type = HashOrZero(g_engine.tolstring(L, 7, nullptr));
    f.weapon = HashOrZero(g_engine.tolstring(L, 9, nullptr));
    f.health = std::clamp(f.health, 0.0f, hco::kMaxFoeHealth);
    f.maxHealth = std::clamp(f.maxHealth, 0.0f, hco::kMaxFoeHealth);
    f.buffer = std::clamp(f.buffer, 0.0f, hco::kMaxFoeHealth);
    g_foesOut.SetAlive(f.id);
    const bool ok = (g_foesOutList.empty() || g_foesOutList.back().id < f.id) && hco::IsValid(f, g_foesOut);
    if (ok) {
        g_foesOutList.push_back(f);
        g_foesOutAcks.push_back({});
    }
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoFoeStatus(mascara, acumulaciones, aturdidoMs): estados activos del ultimo HcoFoe
int HcoFoeStatus(lua_State *L) {
    uint16_t mask, stacks, stunMs;
    const bool ok = !g_foesOutList.empty() && Whole(L, 1, mask, hco::kAllStatusMask) && Whole(L, 2, stacks) &&
                    Whole(L, 3, stunMs, hco::kMaxStunMs);
    if (ok) {
        g_foesOutList.back().statusMask = mask;
        g_foesOutList.back().statusStacks = stacks;
        g_foesOutList.back().stunMs = stunMs;
    }
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoFoeAck(jugador, total): del dano que dice haberle hecho, cuanto ya le desconte al ultimo HcoFoe
int HcoFoeAck(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    float total;
    const bool ok = f && !g_foesOutAcks.empty() && Real(L, 2, total) && total >= 0;
    if (ok)
        g_foesOutAcks.back()[static_cast<size_t>(IndexOf(f))] = total;
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoFoesSend(jugador): si no entran todos en un mensaje, van en varios
int HcoFoesSend(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    if (!f)
        return ReturnFalse(L);
    const int peer = IndexOf(f);
    for (int i = 0; i < hco::kMaxFriends; ++i)
        g_foesOut.people[i] = g_useSteam ? g_steam.Account(i) : 0;
    size_t from = 0;
    bool ok = true;
    do {
        const size_t n = std::min(g_foesOutList.size() - from, hco::kMaxFoesPerPacket);
        for (size_t i = 0; i < n; ++i) {
            g_foesOut.foes[i] = g_foesOutList[from + i];
            g_foesOut.foes[i].ack = g_foesOutAcks[from + i][static_cast<size_t>(peer)];
        }
        g_foesOut.foeCount = static_cast<uint8_t>(n);
        g_foesOut.seq = ++g_foesSeq;
        g_foesOut.timeMs = static_cast<uint32_t>(NowMs());
        uint8_t packet[hco::kMaxFoesSize];
        ok = SendPacket(peer, packet, hco::Encode(g_foesOut, packet)) && ok;
        from += n;
    } while (from < g_foesOutList.size());
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoHitNext(jugador, lugar, altura, anterior) -> numero, marcas, total, x, y, msDesdeQueLlego   |   false
// Los golpes de ese amigo a mis enemigos. "anterior" empieza en 0.
int HcoHitNext(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    uint16_t depth, after;
    if (!f || !Whole(L, 3, depth) || !Whole(L, 4, after))
        return ReturnFalse(L);
    const auto *k = f->hits.Next(HashOrZero(g_engine.tolstring(L, 2, nullptr)), depth, after);
    if (!k)
        return ReturnFalse(L);
    g_engine.pushnumber(L, k->hit.id);
    g_engine.pushnumber(L, k->hit.flags);
    g_engine.pushnumber(L, k->hit.total);
    g_engine.pushnumber(L, k->hit.x);
    g_engine.pushnumber(L, k->hit.y);
    g_engine.pushnumber(L, NowMs() - k->at);
    return 6;
}

// HcoHitStatusOf(jugador, lugar, altura, numero) -> mascara, acumulaciones, aturdidoMs, secuencia   |   false
int HcoHitStatusOf(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    uint16_t depth, id;
    if (!f || !Whole(L, 3, depth) || !Whole(L, 4, id))
        return ReturnFalse(L);
    const auto *k = f->hits.Find(HashOrZero(g_engine.tolstring(L, 2, nullptr)), depth, id);
    if (!k)
        return ReturnFalse(L);
    g_engine.pushnumber(L, k->hit.statusMask);
    g_engine.pushnumber(L, k->hit.statusStacks);
    g_engine.pushnumber(L, k->hit.stunMs);
    g_engine.pushnumber(L, k->hit.statusSeq);
    return 4;
}

// ----- Enemigos que maneja un amigo.

// HcoFoesInfo(jugador, lugar, altura) -> mensaje, msSinNoticias, ultimoNumero, marcas, encuentros, tipos   |   false
// Las funciones que siguen hablan de los enemigos del jugador por el que se pregunto aca la ultima vez.
int HcoFoesInfo(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    uint16_t depth;
    if (!f || !Whole(L, 3, depth))
        return ReturnFalse(L);
    g_foesFrom = IndexOf(f);
    const hco::FoeSnapshot *s = f->foes.Latest(HashOrZero(g_engine.tolstring(L, 2, nullptr)), depth);
    if (!s)
        return ReturnFalse(L);
    g_engine.pushnumber(L, s->seq);
    g_engine.pushnumber(L, f->foes.AgeMs(NowMs()));
    g_engine.pushnumber(L, s->topId);
    g_engine.pushnumber(L, s->flags);
    g_engine.pushnumber(L, s->encounterCount);
    g_engine.pushnumber(L, s->typeCount);
    return 6;
}

hco::FoeStore &Foes() { return g_friends[g_foesFrom].foes; }

// A quien persigue un enemigo suyo, con mis numeros de jugador.
int LocalTarget(uint8_t target) {
    if (target < 2)
        return target ? g_foesFrom + 2 : 0;
    const hco::FoeSnapshot *s = Foes().Latest();
    const uint32_t account = s ? s->people[target - 2] : 0;
    if (!account || !g_useSteam)
        return 0;
    if (account == g_steam.Account())
        return 1;
    for (int i = 0; i < hco::kMaxFriends; ++i)
        if (account == g_steam.Account(i))
            return i + 2;
    return 0;
}

// HcoFoesPlayer(numero) -> el que lleva ese numero de jugador en el PC que maneja a los enemigos, con mis numeros (0: nadie)
int HcoFoesPlayer(lua_State *L) {
    uint8_t target;
    g_engine.pushnumber(L, Whole(L, 1, target, hco::kMaxFriends + 1) ? LocalTarget(target) : 0);
    return 1;
}

// HcoFoesEncounterAt(numero) -> encuentro, vecesTerminado   |   false
int HcoFoesEncounterAt(lua_State *L) {
    uint8_t i;
    const hco::FoeSnapshot *s = Foes().Latest();
    if (!s || !Whole(L, 1, i) || i < 1 || i > s->encounterCount)
        return ReturnFalse(L);
    g_engine.pushnumber(L, s->encounters[i - 1].name);
    g_engine.pushnumber(L, s->encounters[i - 1].done);
    return 2;
}

// HcoFoesTypeAt(numero) -> tipo   |   false
int HcoFoesTypeAt(lua_State *L) {
    uint8_t i;
    const hco::FoeSnapshot *s = Foes().Latest();
    if (!s || !Whole(L, 1, i) || i < 1 || i > s->typeCount)
        return ReturnFalse(L);
    g_engine.pushnumber(L, s->types[i - 1]);
    return 1;
}

// HcoFoeAlive(numero): si sigue vivo en el juego de mi amigo
int HcoFoeAlive(lua_State *L) {
    uint16_t id;
    const hco::FoeSnapshot *s = Foes().Latest();
    g_engine.pushboolean(L, s && Whole(L, 1, id) && s->IsAlive(id));
    return 1;
}

// HcoFoeNext(anterior) -> numero, marcas, objetivo, encuentro, decision, escudos, tipo, idObjeto, ataque,
//                         x, y, angulo, vida, vidaMaxima, armadura, descontado, etapa, msDesdeQueLlego   |   false
int HcoFoeNext(lua_State *L) {
    uint16_t after;
    const auto *k = Whole(L, 1, after) ? Foes().Next(after) : nullptr;
    if (!k)
        return ReturnFalse(L);
    const hco::Foe &f = k->foe;
    const double values[] = {static_cast<double>(f.id), static_cast<double>(f.flags), static_cast<double>(LocalTarget(f.target)),
                             static_cast<double>(f.encounter), static_cast<double>(f.decision),
                             static_cast<double>(f.hitShields), static_cast<double>(f.type),
                             static_cast<double>(f.objectId), static_cast<double>(f.weapon), f.x, f.y, f.angle, f.health,
                             f.maxHealth, f.buffer, f.ack, static_cast<double>(f.stage), NowMs() - k->at};
    for (const double v : values)
        g_engine.pushnumber(L, v);
    return static_cast<int>(std::size(values));
}

// HcoFoeDoing(numero) -> ataques, caminos, saltos, ataqueActual, punto   |   false
int HcoFoeDoing(lua_State *L) {
    uint16_t id;
    const auto *k = Whole(L, 1, id) && id > 0 ? Foes().Next(static_cast<uint16_t>(id - 1)) : nullptr;
    if (!k || k->foe.id != id)
        return ReturnFalse(L);
    for (const uint32_t v : {uint32_t{k->foe.attacks}, uint32_t{k->foe.moves}, uint32_t{k->foe.hops}, k->foe.attackWeapon, k->foe.point})
        g_engine.pushnumber(L, v);
    return 5;
}

// HcoFoeStatusOf(numero) -> mascara, acumulaciones, aturdidoMs   |   false
int HcoFoeStatusOf(lua_State *L) {
    uint16_t id;
    const auto *k = Whole(L, 1, id) && id > 0 ? Foes().Next(static_cast<uint16_t>(id - 1)) : nullptr;
    if (!k || k->foe.id != id)
        return ReturnFalse(L);
    g_engine.pushnumber(L, k->foe.statusMask);
    g_engine.pushnumber(L, k->foe.statusStacks);
    g_engine.pushnumber(L, k->foe.stunMs);
    return 3;
}

// HcoFoeAt(numero) -> x, y, angulo, velocidadX, velocidadY   |   false. Donde tiene que verse ahora.
int HcoFoeAt(lua_State *L) {
    uint16_t id;
    hco::FoeSample s;
    if (!Whole(L, 1, id) || !Foes().Get(id, NowMs(), s))
        return ReturnFalse(L);
    for (const float v : {s.x, s.y, s.angle, s.vx, s.vy})
        g_engine.pushnumber(L, v);
    return 5;
}

// HcoFoeWalk(numero, idUnidad, xActual, yActual, segundos, veniaCaminando) -> si camina
// Lo lleva caminando hacia donde esta el del dueno, con los pasos y la velocidad del juego.
int HcoFoeWalk(lua_State *L) {
    uint16_t number;
    int id;
    float x, y, dt;
    hco::FoeSample s;
    if (!Whole(L, 1, number) || !Whole(L, 2, id) || !Real(L, 3, x) || !Real(L, 4, y) || !Real(L, 5, dt) ||
        !Foes().Get(number, NowMs(), s))
        return ReturnFalse(L);
    void *unit = g_engine.UnitManager_Get(id);
    if (!unit)
        return ReturnFalse(L);
    const bool walking = g_engine.toboolean(L, 6) != 0;
    const hco::Command c = hco::SteerFoe(x, y, s, g_engine.Unit_GetMaxSpeed(unit), walking);
    const bool walk = c.action == hco::Action::Walk;
    if (walk) {
        const Vector2 to{c.x, c.y};
        g_engine.Unit_MoveInput(unit, &to, c.speedFraction, false, dt);
    } else if (walking) {
        g_engine.Unit_StopMoving(unit);
    }
    g_engine.pushboolean(L, walk);
    return 1;
}

// HcoHit(numero, total, marcas, x, y): lo que le hice a un enemigo suyo, desde que aparecio
int HcoHit(lua_State *L) {
    hco::Hit h;
    if (!Whole(L, 1, h.id) || !Real(L, 2, h.total) || !Whole(L, 3, h.flags) || !Real(L, 4, h.x) || !Real(L, 5, h.y))
        return ReturnFalse(L);
    g_hitsOut.push_back(h);
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoHitStatus(mascara, acumulaciones, aturdidoMs, secuencia): estados del ultimo HcoHit
int HcoHitStatus(lua_State *L) {
    uint16_t mask, stacks, stunMs, seq;
    const bool ok = !g_hitsOut.empty() && Whole(L, 1, mask, hco::kAllStatusMask) && Whole(L, 2, stacks) &&
                    Whole(L, 3, stunMs, hco::kMaxStunMs) && Whole(L, 4, seq);
    if (ok) {
        g_hitsOut.back().statusMask = mask;
        g_hitsOut.back().statusStacks = stacks;
        g_hitsOut.back().stunMs = stunMs;
        g_hitsOut.back().statusSeq = seq;
    }
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoHitsSend(jugador, lugar, altura): al que maneja a los enemigos
int HcoHitsSend(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    hco::HitList l;
    l.place = HashOrZero(g_engine.tolstring(L, 2, nullptr));
    bool ok = f && Whole(L, 3, l.depth);
    for (size_t from = 0; ok && from < g_hitsOut.size(); from += l.count) {
        l.count = static_cast<uint8_t>(std::min(g_hitsOut.size() - from, hco::kMaxHitsPerPacket));
        std::copy_n(g_hitsOut.begin() + static_cast<ptrdiff_t>(from), l.count, l.hits);
        l.seq = ++g_hitsSeq;
        uint8_t packet[hco::kMaxHitsSize];
        ok = SendPacket(IndexOf(f), packet, hco::Encode(l, packet));
    }
    g_hitsOut.clear();
    g_engine.pushboolean(L, ok);
    return 1;
}

// HcoFoesReset(): al entrar a una sala o cambiar quien maneja a los enemigos
int HcoFoesReset(lua_State *) {
    for (Friend &f : g_friends) {
        f.foes.Reset();
        f.hits.Reset();
    }
    g_hitsOut.clear();
    return 0;
}

// HcoPeer(jugador) -> sala, siguiente, altura, alturaPropia, marcas, rojo, verde, azul, msSinNoticias, estilo   |   false
// Lo ultimo que se supo del amigo, este en la sala que este. Las salas son las de HcoHash.
int HcoPeer(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    const hco::HeroState *s = f ? f->remote.Latest() : nullptr;
    if (!s)
        return ReturnFalse(L);
    g_engine.pushnumber(L, s->session.room);
    g_engine.pushnumber(L, s->session.next);
    g_engine.pushnumber(L, s->session.depth);
    g_engine.pushnumber(L, s->session.runDepth);
    g_engine.pushnumber(L, s->session.flags);
    for (const uint8_t c : s->session.color)
        g_engine.pushnumber(L, c);
    g_engine.pushnumber(L, f->remote.LatestAgeMs(NowMs()));
    g_engine.pushnumber(L, s->session.style);
    return 10;
}

// ----- Bendiciones. Las mias: Begin, HcoBoon por cada una, Send.

int HcoBoonsBegin(lua_State *) {
    g_boonsOut.count = 0;
    return 0;
}

bool ReadBoon(lua_State *L, int index, hco::Boon &b) {
    b.name = HashOrZero(g_engine.tolstring(L, index, nullptr));
    return Whole(L, index + 1, b.rarity) && Whole(L, index + 2, b.level) && hco::IsValid(b);
}

void PushBoon(lua_State *L, const hco::Boon &b) {
    for (const uint32_t v : {b.name, uint32_t{b.rarity}, uint32_t{b.level}})
        g_engine.pushnumber(L, v);
}

// HcoBoon(nombre, rareza, nivel)
int HcoBoon(lua_State *L) {
    hco::Boon b;
    if (g_boonsOut.count >= hco::kMaxBoons || !ReadBoon(L, 1, b))
        return ReturnFalse(L);
    g_boonsOut.boons[g_boonsOut.count++] = b;
    g_engine.pushboolean(L, 1);
    return 1;
}

int HcoBoonsSend(lua_State *L) {
    g_boonsOut.seq = ++g_boonsSeq;
    uint8_t packet[hco::kMaxBoonsSize];
    g_engine.pushboolean(L, SendToAll(packet, hco::Encode(g_boonsOut, packet)));
    return 1;
}

// HcoPeerBoons(jugador) -> cuantas, numero de mensaje   |   false
int HcoPeerBoons(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    const hco::BoonList *l = f ? f->boons.Get() : nullptr;
    if (!l)
        return ReturnFalse(L);
    g_engine.pushnumber(L, l->count);
    g_engine.pushnumber(L, l->seq);
    return 2;
}

// HcoPeerBoon(jugador, posicion) -> bendicion, rareza, nivel   |   false
int HcoPeerBoon(lua_State *L) {
    uint8_t i;
    const Friend *f = FriendAt(L, 1);
    const hco::BoonList *l = f ? f->boons.Get() : nullptr;
    if (!l || !Whole(L, 2, i) || i < 1 || i > l->count)
        return ReturnFalse(L);
    PushBoon(L, l->boons[i - 1]);
    return 3;
}

// Lo que entrega uno: bendicion ("" si ninguna), rareza, nivel, plata, vida
bool ReadSide(lua_State *L, int index, hco::TradeSide &s) {
    const char *name = g_engine.tolstring(L, index, nullptr);
    if (name && *name && !ReadBoon(L, index, s.boon))
        return false;
    return Whole(L, index + 3, s.gold) && Whole(L, index + 4, s.health);
}

void PushSide(lua_State *L, const hco::TradeSide &s) {
    PushBoon(L, s.boon);
    g_engine.pushnumber(L, s.gold);
    g_engine.pushnumber(L, s.health);
}

// HcoTrade(jugador, miPlata, propuesta, respuesta, aCual, cumplida, [doy: 5 valores, quiero: 5 valores])
// Va solo a ese amigo. Sin propuesta (0), lo que doy y lo que quiero no se miran.
int HcoTrade(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    hco::Trade t;
    if (!f || !Whole(L, 2, t.purse) || !Whole(L, 3, t.offer) || !Whole(L, 4, t.answer) || !Whole(L, 5, t.answerTo) ||
        !Whole(L, 6, t.done) || (t.offer && (!ReadSide(L, 7, t.give) || !ReadSide(L, 12, t.want))))
        return ReturnFalse(L);
    t.seq = ++g_tradeSeq;
    uint8_t packet[hco::kTradeSize];
    g_engine.pushboolean(L, SendPacket(IndexOf(f), packet, hco::Encode(t, packet)));
    return 1;
}

// HcoPeerTrade(jugador) -> suPlata, propuesta, respuesta, aCual, cumplida, da (5 valores), quiere (5 valores)   |   false
int HcoPeerTrade(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    const hco::Trade *t = f ? f->trade.Get() : nullptr;
    if (!t)
        return ReturnFalse(L);
    g_engine.pushnumber(L, t->purse);
    for (const uint8_t v : {t->offer, t->answer, t->answerTo, t->done})
        g_engine.pushnumber(L, v);
    PushSide(L, t->give);
    PushSide(L, t->want);
    return 15;
}

// HcoHash(nombre) -> numero con el que viaja esa sala
int HcoHash(lua_State *L) {
    g_engine.pushnumber(L, HashOrZero(g_engine.tolstring(L, 1, nullptr)));
    return 1;
}

// HcoNextAction(jugador, idUnidad) -> tipo, arma, angulo, x, y   |   false. Llamar despues de HcoSample.
int HcoNextAction(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    int id;
    hco::HeroAction a;
    if (!f || !Whole(L, 2, id) || id != hco::ExtraPlayers::IdOf(IndexOf(f) + 2) || !f->hasSample || !f->remote.PopAction(NowMs(), a))
        return ReturnFalse(L);
    // Si venia caminando, se detiene antes de la animacion del ataque.
    if (a.kind <= static_cast<uint8_t>(hco::ActionKind::Dash)) {
        if (void *unit = f->stopFrames > 0 ? g_engine.UnitManager_Get(id) : nullptr)
            g_engine.PlayerUnit_StopMoving(unit);
        f->stopFrames = 0;
    }
    const double nowMs = NowMs();
    const double ageSec = f->remote.ActionAgeMs(nowMs, a) / 1000.0;
    g_engine.pushnumber(L, a.kind);
    g_engine.pushnumber(L, a.weapon);
    g_engine.pushnumber(L, a.angle);
    g_engine.pushnumber(L, a.x);
    g_engine.pushnumber(L, a.y);
    g_engine.pushnumber(L, ageSec);
    return 6;
}

// HcoMakePlayer(3 o 4) -> numero de unidad   |   false. El del jugador 2 lo crea TN_CoopMod.
int HcoMakePlayer(lua_State *L) {
    int n;
    const int id = Whole(L, 1, n, hco::ExtraPlayers::kLast) ? g_extraPlayers.Create(n) : 0;
    if (!id)
        return ReturnFalse(L);
    g_engine.pushnumber(L, id);
    return 1;
}

int HcoRemovePlayer(lua_State *L) {
    int n;
    g_engine.pushboolean(L, Whole(L, 1, n, hco::ExtraPlayers::kLast) && g_extraPlayers.Remove(n));
    return 1;
}

// HcoHasUnit(idUnidad): el personaje de un amigo no existe en todas las salas
int HcoHasUnit(lua_State *L) {
    int id;
    g_engine.pushboolean(L, Whole(L, 1, id) && id > 0 && g_engine.UnitManager_Get(id) != nullptr);
    return 1;
}

// HcoWalk(jugador, idUnidad, xActual, yActual, segundos)
//   -> 0 quieto, 1 caminando, 2 hay que teletransportar, 3 dash: copiar la posicion
int HcoWalk(lua_State *L) {
    Friend *f = FriendAt(L, 1);
    int id;
    double x, y, dt;
    if (!f || !Whole(L, 2, id) || id != hco::ExtraPlayers::IdOf(IndexOf(f) + 2) || !Number(L, 3, x) || !Number(L, 4, y) || !Number(L, 5, dt) || dt < 0 || dt > 0.5 || std::abs(x) > 32000 || std::abs(y) > 32000)
        return ReturnFalse(L);
    void *unit = g_engine.UnitManager_Get(id);
    if (!unit)
        return ReturnFalse(L);
    hco::Command c; // sin datos del amigo: quieto
    if (f->hasSample)
        c = hco::Steer(static_cast<float>(x), static_cast<float>(y), f->sample, g_steering);
    if (c.action == hco::Action::Walk) {
        const Vector2 to{c.x, c.y};
        g_engine.Unit_MoveInput(unit, &to, c.speedFraction, false, static_cast<float>(dt));
        f->stopFrames = 3;
    } else if (c.action == hco::Action::Stop && f->stopFrames > 0) {
        // Solo al dejar de caminar: repetirlo siempre cortaria el final de un ataque.
        g_engine.PlayerUnit_StopMoving(unit);
        --f->stopFrames;
    }
    g_engine.pushnumber(L, static_cast<int>(c.action));
    return 1;
}

bool IsKeyDown(int vk) {
    DWORD pid = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &pid);
    return pid == GetCurrentProcessId() && (GetAsyncKeyState(vk) & 0x8000) != 0;
}

// HcoKey(codigo) -> true una sola vez por pulsacion, y solo con el juego en primer plano
int HcoKey(lua_State *L) {
    double code;
    if (!Number(L, 1, code) || code < 1 || code > 254)
        return ReturnFalse(L);
    const int vk = static_cast<int>(code);
    const bool down = IsKeyDown(vk);
    const bool pressed = down && !g_keyDown[vk];
    g_keyDown[vk] = down;
    g_engine.pushboolean(L, pressed);
    return 1;
}

// HcoHeld(codigo) -> true mientras se mantiene apretada
int HcoHeld(lua_State *L) {
    double code;
    g_engine.pushboolean(L, Number(L, 1, code) && code >= 1 && code <= 254 && IsKeyDown(static_cast<int>(code)));
    return 1;
}

// ----- Con la ventana en segundo plano.
//
// Hades se detiene cuando su ventana no es la activa, y del todo si esta minimizada. Jugando con un
// amigo eso lo hace desaparecer y congela a los enemigos que maneja, asi que mientras hay un amigo:
//  - se apaga la opcion del propio juego que lo detiene sin foco (RequireFocusToUpdate);
//  - minimizado se borra la marca que hace saltear los cuadros (con Vulkan no: no se puede dibujar);
//  - si igual no corre (una carga larga), se repite el ultimo mensaje para que no se corte la conexion.
constexpr size_t kWindowHandle = 0;
constexpr size_t kWindowMinimized = 0x40;

HWND GameWindow() {
    uint8_t *window = g_engine.window ? *g_engine.window : nullptr;
    HWND handle = nullptr;
    if (window)
        std::memcpy(&handle, window + kWindowHandle, sizeof handle);
    DWORD process = 0;
    if (!handle || !GetWindowThreadProcessId(handle, &process) || process != GetCurrentProcessId())
        return nullptr;
    return handle;
}

DWORD WINAPI KeepAlive(void *) {
    bool wasActive = false, held[256]{};
    for (;;) {
        const bool on = g_keepRunning;
        Sleep(on ? 8 : 100);
        if (!on)
            continue;
        uint8_t packets[hco::kMaxFriends][hco::kStateSize];
        bool repeat = false;
        {
            std::lock_guard<std::mutex> lock(g_lastStateMutex);
            if (g_hasLastState && NowMs() - g_lastStateAt > 700) {
                std::memcpy(packets, g_lastState, sizeof packets);
                g_lastStateAt = NowMs();
                repeat = true;
            }
        }
        for (int i = 0; repeat && i < hco::kMaxFriends; ++i)
            g_steam.Send(i, packets[i], sizeof packets[i]);

        HWND window = GameWindow();
        if (!window)
            continue;
        if (!g_vulkan && IsIconic(window))
            reinterpret_cast<std::atomic<uint8_t> *>(*g_engine.window + kWindowMinimized)->store(0);
        // Al salir de la ventana se sueltan las teclas: si no, el personaje sigue caminando solo.
        const bool active = GetForegroundWindow() == window;
        for (int vk = 1; vk < 256; ++vk) {
            if (active) {
                held[vk] = (GetAsyncKeyState(vk) & 0x8000) != 0;
            } else if (wasActive && held[vk]) {
                held[vk] = false;
                const UINT message = vk == VK_LBUTTON ? WM_LBUTTONUP : vk == VK_RBUTTON ? WM_RBUTTONUP : WM_KEYUP;
                PostMessageW(window, message, message == WM_KEYUP ? vk : 0, message == WM_KEYUP ? 0xC0000001 : 0);
            }
        }
        wasActive = active;
    }
}

void SetKeepRunning(bool on) {
    static bool original = true;
    if (on == g_keepRunning)
        return;
    if (g_engine.requireFocus) {
        if (on)
            original = *g_engine.requireFocus;
        *g_engine.requireFocus = on ? false : original;
    }
    g_keepRunning = on;
    static HANDLE thread = nullptr;
    if (on && !thread) {
        thread = CreateThread(nullptr, 0, KeepAlive, nullptr, 0, nullptr);
        if (thread)
            CloseHandle(thread);
    }
    Log(on ? "El juego sigue corriendo en segundo plano" : "El juego vuelve a detenerse en segundo plano");
}

// HcoMouse() -> x, y, apretado: sobre 1920 x 1080, como las coordenadas de los menus   |   false sin el juego al frente
int HcoMouse(lua_State *L) {
    HWND window = GameWindow();
    POINT at;
    RECT area;
    if (!window || GetForegroundWindow() != window || !GetCursorPos(&at) || !ScreenToClient(window, &at) ||
        !GetClientRect(window, &area) || area.right <= 0 || area.bottom <= 0)
        return ReturnFalse(L);
    // Si la ventana no es 16:9, el juego queda centrado con franjas.
    const double scale = std::min(area.right / 1920.0, area.bottom / 1080.0);
    g_engine.pushnumber(L, (at.x - area.right / 2.0) / scale + 960.0);
    g_engine.pushnumber(L, (at.y - area.bottom / 2.0) / scale + 540.0);
    // GetAsyncKeyState mira el boton fisico: con los botones invertidos, el principal es el derecho.
    g_engine.pushboolean(L, IsKeyDown(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON));
    return 3;
}

// HcoStick() -> de -1 a 1: hacia donde empuja el mando a los costados, con la palanca izquierda o la cruz.
// Pregunta a la misma biblioteca que usa el juego (SDL), asi sirve cualquier mando que el juego acepte.
int HcoStick(lua_State *L) {
    static void *(__cdecl *fromPlayer)(int) = nullptr;
    static int16_t(__cdecl *getAxis)(void *, int) = nullptr;
    static uint8_t(__cdecl *getButton)(void *, int) = nullptr;
    static bool looked = false;
    if (!looked) {
        looked = true;
        const auto find = [sdl = GetModuleHandleW(L"SDL2.dll")](auto &function, const char *name) {
            const FARPROC f = sdl ? GetProcAddress(sdl, name) : nullptr;
            std::memcpy(&function, &f, sizeof function);
        };
        find(fromPlayer, "SDL_GameControllerFromPlayerIndex");
        find(getAxis, "SDL_GameControllerGetAxis");
        find(getButton, "SDL_GameControllerGetButton");
    }
    constexpr int kLeftX = 0, kLeftY = 1, kPadLeft = 13, kPadRight = 14; // de SDL_gamecontroller.h
    constexpr double kDeadZone = 9000;
    double push = 0;
    for (int i = 0; fromPlayer && getAxis && getButton && i < 4 && push == 0; ++i) {
        void *pad = fromPlayer(i); // nullptr si no hay
        if (!pad)
            continue;
        const double x = getAxis(pad, kLeftX), y = getAxis(pad, kLeftY);
        if (std::abs(x) > kDeadZone && std::abs(x) > std::abs(y))
            push = (x > 0 ? x - kDeadZone : x + kDeadZone) / (32767 - kDeadZone);
        else if (getButton(pad, kPadLeft))
            push = -1;
        else if (getButton(pad, kPadRight))
            push = 1;
    }
    g_engine.pushnumber(L, std::max(-1.0, std::min(1.0, push)));
    return 1;
}
// HcoHasArt() -> si estan instalados los efectos de color del dash (los arma colores.ps1)
int HcoHasArt(lua_State *L) {
    // De Content\Mods\HcoOnline\ a Content
    std::wstring folder = g_folder;
    for (int i = 0; i < 3 && !folder.empty(); ++i) {
        const size_t bar = folder.find_last_of(L'\\');
        folder.resize(bar == std::wstring::npos ? 0 : bar);
    }
    const std::wstring file = folder + L"\\Game\\Animations\\ZHcoOnline.sjson";
    g_engine.pushboolean(L, !folder.empty() && GetFileAttributesW(file.c_str()) != INVALID_FILE_ATTRIBUTES);
    return 1;
}

// HcoKeepRunning(si): en cada cuadro. Mientras haya un amigo, el juego no se detiene.
int HcoKeepRunning(lua_State *L) {
    SetKeepRunning(g_engine.toboolean(L, 1) != 0);
    // Minimizado no hay pantalla que marque el ritmo: sin esto usaria todo el procesador.
    if (HWND window = g_keepRunning ? GameWindow() : nullptr; window && IsIconic(window))
        Sleep(10);
    return 0;
}

// La primera linea de un archivo chico que esta al lado de esta DLL. "" si no esta.
std::string ReadLine(const wchar_t *name) {
    FILE *f = g_folder.empty() ? nullptr : _wfopen((g_folder + name).c_str(), L"rb");
    if (!f)
        return "";
    char text[64];
    const size_t n = std::fread(text, 1, sizeof text, f);
    std::fclose(f);
    const std::string all(text, n);
    return all.substr(0, all.find_first_of("\r\n"));
}

// HcoVersion() -> texto de version.txt   |   false
int HcoVersion(lua_State *L) {
    const std::string version = ReadLine(L"version.txt");
    if (version.empty())
        return ReturnFalse(L);
    g_engine.pushstring(L, version.c_str());
    return 1;
}

// ----- El menu principal (menu.h).

hco::MainMenu g_menu;
bool g_hasMenu = false;
lua_State *g_lua = nullptr;

void CallLua(const char *name) {
    if (!g_lua)
        return;
    g_engine.getglobal(g_lua, name);
    if (g_engine.pcallk(g_lua, 0, 0, 0, 0, nullptr) != 0) {
        const char *error = g_engine.tolstring(g_lua, -1, nullptr);
        Log(("ERROR en " + std::string(name) + ": " + (error ? error : "?")).c_str());
        g_engine.settop(g_lua, -2);
    }
}

// Si el juego se cierra de golpe justo al armar el boton, a la tercera vez ya no se arma: el modo se elige
// igual desde "Modo de juego". Una version nueva del mod vuelve a probar.
constexpr wchar_t kMenuTries[] = L"menu-intentos.txt";

void MenuFrame(void *menu) {
    static int frames = -1;
    if (frames < 0) {
        const std::string version = ReadLine(L"version.txt"), last = ReadLine(kMenuTries);
        const size_t space = last.find(' ');
        const int tries = space != std::string::npos && last.substr(0, space) == version ? std::atoi(last.c_str() + space) : 0;
        if (tries >= 3) {
            g_hasMenu = false;
            Log("Sin boton en el menu principal: las ultimas veces el juego se cerro al armarlo");
        } else if (FILE *f = _wfopen((g_folder + kMenuTries).c_str(), L"wb")) {
            std::fprintf(f, "%s %d", version.c_str(), tries + 1);
            std::fclose(f);
        }
        frames = 0;
    }
    if (!g_hasMenu)
        return;
    if (g_menu.Frame(menu))
        Log(g_menu.Corner() ? "Boton agregado al menu principal" : "Boton agregado al menu principal, sin la version");
    if (frames < 200 && ++frames == 200)
        DeleteFileW((g_folder + kMenuTries).c_str());
}

// HcoMenu(boton, esquina): los textos. El boton llama a HcoMenuPlay(), y si se vuelve sin jugar, a HcoMenuBack().
int HcoMenu(lua_State *L) {
    const char *button = g_engine.tolstring(L, 1, nullptr), *corner = g_engine.tolstring(L, 2, nullptr);
    if (g_hasMenu && button && corner)
        g_menu.SetTexts(button, corner);
    g_engine.pushboolean(L, g_hasMenu);
    return 1;
}

// HcoTime() -> segundos de reloj. No se detiene con el menu de pausa ni con la camara lenta.
int HcoTime(lua_State *L) {
    g_engine.pushnumber(L, NowMs() / 1000.0);
    return 1;
}

// HcoShadow(si): hay contornos en pantalla, que no rodeen la sombra -> cuantos cuadros se cambiaron hasta ahora
int HcoShadow(lua_State *L) {
    hco::Movies::on = g_engine.toboolean(L, 1) != 0;
    g_engine.pushnumber(L, hco::Movies::frames);
    return 1;
}

// HcoLoadConfig() -> texto de hco-config.txt   |   false
int HcoLoadConfig(lua_State *L) {
    FILE *f = g_folder.empty() ? nullptr : _wfopen((g_folder + L"hco-config.txt").c_str(), L"rb");
    if (!f)
        return ReturnFalse(L);
    char text[4096];
    const size_t n = std::fread(text, 1, sizeof text - 1, f);
    std::fclose(f);
    text[n] = 0;
    g_engine.pushstring(L, text);
    return 1;
}

// HcoSaveConfig(texto): siempre en hco-config.txt, al lado de esta DLL
int HcoSaveConfig(lua_State *L) {
    const char *text = g_engine.tolstring(L, 1, nullptr);
    FILE *f = !text || std::strlen(text) > 4000 || g_folder.empty()
                  ? nullptr
                  : _wfopen((g_folder + L"hco-config.txt").c_str(), L"wb");
    if (!f)
        return ReturnFalse(L);
    const bool written = std::fputs(text, f) >= 0;
    const bool closed = std::fclose(f) == 0;
    g_engine.pushboolean(L, written && closed);
    return 1;
}

// HcoUpdate(): abre HadesCoopOnline.exe, que esta al lado de esta DLL, para buscar una version nueva. No recibe nada de Lua.
int HcoUpdate(lua_State *L) {
    const std::wstring program = g_folder + L"HadesCoopOnline.exe";
    if (g_folder.empty() || GetFileAttributesW(program.c_str()) == INVALID_FILE_ATTRIBUTES)
        return ReturnFalse(L);
    std::wstring command = L"\"" + program + L"\" --actualizar";
    STARTUPINFOW start{};
    start.cb = sizeof start;
    PROCESS_INFORMATION process{};
    const bool opened = CreateProcessW(program.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr,
                                       nullptr, &start, &process);
    if (opened) {
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
    }
    Log(opened ? "Actualizador abierto" : "No se pudo abrir el actualizador");
    g_engine.pushboolean(L, opened);
    return 1;
}
// HcoLog(texto)
int HcoLog(lua_State *L) {
    if (const char *text = g_engine.tolstring(L, 1, nullptr))
        Log(text);
    return 0;
}

// HcoStats() -> enviados, perdidos, recibidos, rechazados
int HcoStats(lua_State *L) {
    g_engine.pushnumber(L, g_link.sent);
    g_engine.pushnumber(L, g_link.lost);
    g_engine.pushnumber(L, g_link.received);
    g_engine.pushnumber(L, g_rejected);
    return 4;
}

void *SteamLookup(const char *name) {
    HMODULE dll = GetModuleHandleW(L"steam_api64.dll");
    return dll ? reinterpret_cast<void *>(GetProcAddress(dll, name)) : nullptr;
}

// Solo la ultima sala propia, no se guarda nada del jugador ni de su partida.
uint64_t g_writtenLobby = 0;
std::time_t g_lobbyWrittenAt = 0;
void RememberLobby() {
    const uint64_t lobby = g_steam.Lobby();
    const auto now = std::time(nullptr);
    if (!lobby || g_folder.empty() || now < 0 || (lobby == g_writtenLobby && now >= g_lobbyWrittenAt && now - g_lobbyWrittenAt < 300))
        return;
    const auto path = g_folder + L"hco-reconnect.txt";
    const auto pending = path + L".part";
    if (FILE *file = _wfopen(pending.c_str(), L"wb")) {
        const bool ok = std::fprintf(file, "%llu %llu", static_cast<unsigned long long>(lobby),
            static_cast<unsigned long long>(now)) > 0;
        const bool closed = std::fclose(file) == 0;
        if (ok && closed && MoveFileExW(pending.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            g_writtenLobby = lobby;
            g_lobbyWrittenAt = now;
        }
    }
}

uint64_t LastLobby() {
    if (g_folder.empty())
        return 0;
    unsigned long long lobby = 0, at = 0;
    if (FILE *file = _wfopen((g_folder + L"hco-reconnect.txt").c_str(), L"rb")) {
        const int count = std::fscanf(file, "%20llu %20llu", &lobby, &at);
        std::fclose(file);
        const auto now = static_cast<unsigned long long>(std::time(nullptr));
        if (count != 2 || at > now || now - at > 6 * 60 * 60)
            return 0;
    }
    return lobby;
}

bool EnsureSteam() {
    static bool checkedCommandLine = false;
    if (!GetModuleHandleW(L"steam_api64.dll") || !g_steam.Init(SteamLookup, Log))
        return false;
    if (!checkedCommandLine) {
        checkedCommandLine = true;
        const uint64_t invite = hco::SteamNet::LobbyFromCommandLine(GetCommandLineA());
        if (const uint64_t lobby = invite ? invite : LastLobby())
            g_steam.Join(lobby, NowMs());
    }
    return true;
}

// HcoUseSteam(retrasoDeDibujoMs): los datos van y vienen por Steam
int HcoUseSteam(lua_State *L) {
    double render;
    if (!Number(L, 1, render) || !EnsureSteam())
        return ReturnFalse(L);
    g_useSteam = true;
    SetRenderDelay(render);
    ForgetFriends();
    g_engine.pushboolean(L, 1);
    return 1;
}

// HcoHost(): crea la sala y abre el cuadro de invitar; si ya existe, solo lo abre
int HcoHost(lua_State *L) {
    g_engine.pushboolean(L, EnsureSteam() && g_steam.Host(NowMs()));
    return 1;
}

int HcoLeave(lua_State *) {
    g_steam.Leave();
    g_writtenLobby = 0;
    if (!g_folder.empty())
        DeleteFileW((g_folder + L"hco-reconnect.txt").c_str());
    g_actions.clear();
    {
        std::lock_guard<std::mutex> lock(g_lastStateMutex);
        g_hasLastState = false;
    }
    return 0;
}

// HcoStatus() -> estado, anfitrion, mensaje, miLugar   |   false sin Steam. El lugar es el de la lista que
// todos arman igual (0 el anfitrion): sirve para decidir lo mismo en todos los PC sin preguntarse.
int HcoStatus(lua_State *L) {
    if (!EnsureSteam())
        return ReturnFalse(L);
    g_steam.Pump(NowMs());
    const hco::NetStatus s = g_steam.Status();
    if (!s.host && (s.state == hco::NetState::Connected || s.state == hco::NetState::Linking))
        RememberLobby();
    g_engine.pushnumber(L, static_cast<int>(s.state));
    g_engine.pushboolean(L, s.host);
    g_engine.pushstring(L, s.message.c_str());
    g_engine.pushnumber(L, s.order);
    return 4;
}

// HcoFriend(jugador) -> nombre, ping, lugar, llegan datos, entrada   |   false si ahi no hay nadie
// "entrada" es otro numero cada vez que en ese lugar entra alguien.
int HcoFriend(lua_State *L) {
    const Friend *f = FriendAt(L, 1);
    hco::FriendStatus s;
    if (!f || !g_useSteam || !g_steam.Friend(IndexOf(f), s))
        return ReturnFalse(L);
    g_engine.pushstring(L, s.name.c_str());
    g_engine.pushnumber(L, s.pingMs);
    g_engine.pushnumber(L, s.order);
    g_engine.pushboolean(L, s.connected);
    g_engine.pushnumber(L, g_steam.PeerEpoch(IndexOf(f)));
    return 5;
}

template <typename T> bool Resolve(const IModApi *api, T &target, const char *symbol) {
    target = reinterpret_cast<T>(api->GetSymbolAddress(symbol));
    if (!target) {
        const std::string text = std::string("FALTA la funcion del juego: ") + symbol;
        Log(text.c_str());
    }
    return target != nullptr;
}

void InstallMenu(const IModApi *api) {
    hco::MenuEngine menu{};
    bool ok = g_engine.getglobal && g_engine.pcallk && g_engine.settop;
#define HCO_MENU(field, symbol) ok = ok && Resolve(api, menu.field, symbol)
#include "symbols_menu.inc"
#undef HCO_MENU
    if (!ok)
        return;
    g_menu.guard_ = MenuFrame;
    g_hasMenu = g_menu.Install(menu, [] { CallLua("HcoMenuPlay"); }, [] { CallLua("HcoMenuBack"); });
    if (!g_hasMenu)
        Log("No se pudo preparar el menu principal");
}

} // namespace

HCO_EXPORT bool __cdecl HadesModInit(const IModApi *api) {
    OpenLog();
    if (!api || api->version < 2) {
        Log("HadesModLoader demasiado viejo");
        return false;
    }
    bool ok = true;
    g_vulkan = api->gameVariant == eGameVariant::VULKAN;
    hco::PlayersEngine players{};
#define HCO_RESOLVE(field, symbol) ok = Resolve(api, g_engine.field, symbol) && ok
#define HCO_OPTIONAL(field, symbol) Resolve(api, g_engine.field, symbol)
#define HCO_PLAYERS(field, symbol) Resolve(api, players.field, symbol)
#include "symbols.inc"
#undef HCO_PLAYERS
#undef HCO_OPTIONAL
#undef HCO_RESOLVE
    g_ready = ok;
    players.GetUnit = g_engine.UnitManager_Get;
    g_extraPlayers.Install(players);
    if (!g_extraPlayers.Ready())
        Log("AVISO: con mas de un amigo, se va a ver a uno solo");
    if (ok) {
        InstallMenu(api);
        if (!hco::Movies::Install())
            Log("AVISO: el contorno va a rodear tambien la sombra");
    }
    Log(ok ? "Iniciado: todas las funciones del juego encontradas" : "No iniciado: version de Hades no compatible");
    return ok;
}

HCO_EXPORT void __cdecl HadesModLuaCreated(lua_State *L) {
    if (!g_ready)
        return;
    g_lua = L;
    SetKeepRunning(false);
    hco::Movies::on = false;
    ForgetFriends();
    g_link.Clear();
    g_actions.clear();
    g_foesOutList.clear();
    g_foesOutAcks.clear();
    g_hitsOut.clear();
    g_session = {};
#define HCO_REGISTER(fn)                                                                                               \
    g_engine.pushcclosure(L, fn, 0);                                                                                   \
    g_engine.setglobal(L, #fn)
    HCO_REGISTER(HcoConfigure);
    HCO_REGISTER(HcoSend);
    HCO_REGISTER(HcoAction);
    HCO_REGISTER(HcoNextAction);
    HCO_REGISTER(HcoHasUnit);
    HCO_REGISTER(HcoReceive);
    HCO_REGISTER(HcoSample);
    HCO_REGISTER(HcoMakePlayer);
    HCO_REGISTER(HcoRemovePlayer);
    HCO_REGISTER(HcoWalk);
    HCO_REGISTER(HcoKey);
    HCO_REGISTER(HcoHeld);
    HCO_REGISTER(HcoTime);
    HCO_REGISTER(HcoKeepRunning);
    HCO_REGISTER(HcoVersion);
    HCO_REGISTER(HcoMenu);
    HCO_REGISTER(HcoSession);
    HCO_REGISTER(HcoColor);
    HCO_REGISTER(HcoPeer);
    HCO_REGISTER(HcoVitals);
    HCO_REGISTER(HcoRevives);
    HCO_REGISTER(HcoPeerVitals);
    HCO_REGISTER(HcoPact);
    HCO_REGISTER(HcoPeerPact);
    HCO_REGISTER(HcoFoesBegin);
    HCO_REGISTER(HcoFoesEncounter);
    HCO_REGISTER(HcoFoesType);
    HCO_REGISTER(HcoFoe);
    HCO_REGISTER(HcoFoeStatus);
    HCO_REGISTER(HcoFoeAck);
    HCO_REGISTER(HcoFoesSend);
    HCO_REGISTER(HcoFoesInfo);
    HCO_REGISTER(HcoFoesPlayer);
    HCO_REGISTER(HcoFoesEncounterAt);
    HCO_REGISTER(HcoFoesTypeAt);
    HCO_REGISTER(HcoFoeAlive);
    HCO_REGISTER(HcoFoeNext);
    HCO_REGISTER(HcoFoeDoing);
    HCO_REGISTER(HcoFoeStatusOf);
    HCO_REGISTER(HcoFoeAt);
    HCO_REGISTER(HcoFoeWalk);
    HCO_REGISTER(HcoFoesReset);
    HCO_REGISTER(HcoHit);
    HCO_REGISTER(HcoHitStatus);
    HCO_REGISTER(HcoHitsSend);
    HCO_REGISTER(HcoHitNext);
    HCO_REGISTER(HcoHitStatusOf);
    HCO_REGISTER(HcoBoonsBegin);
    HCO_REGISTER(HcoBoon);
    HCO_REGISTER(HcoBoonsSend);
    HCO_REGISTER(HcoPeerBoons);
    HCO_REGISTER(HcoPeerBoon);
    HCO_REGISTER(HcoTrade);
    HCO_REGISTER(HcoPeerTrade);
    HCO_REGISTER(HcoMouse);
    HCO_REGISTER(HcoStick);
    HCO_REGISTER(HcoShadow);
    HCO_REGISTER(HcoHasArt);
    HCO_REGISTER(HcoHash);
    HCO_REGISTER(HcoLoadConfig);
    HCO_REGISTER(HcoSaveConfig);
    HCO_REGISTER(HcoUpdate);
    HCO_REGISTER(HcoLog);
    HCO_REGISTER(HcoStats);
    HCO_REGISTER(HcoUseSteam);
    HCO_REGISTER(HcoHost);
    HCO_REGISTER(HcoLeave);
    HCO_REGISTER(HcoStatus);
    HCO_REGISTER(HcoFriend);
#undef HCO_REGISTER
    g_useSteam = false;
    // Se registra ya en el menu para no perder una invitacion aceptada.
    EnsureSteam();
    Log("Lua listo");
}

HCO_EXPORT bool __cdecl HadesModStart() { return g_ready; }
HCO_EXPORT bool __cdecl HadesModStop() { return true; }
