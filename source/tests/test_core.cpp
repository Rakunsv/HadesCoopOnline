// Pruebas de la parte que no necesita el juego.
#include "../src/boons.h"
#include "../src/foes.h"
#include "../src/loopback.h"
#include "../src/protocol.h"
#include "../src/remote_hero.h"
#include "../src/steering.h"

#include <cstdio>
#include <deque>
#include <functional>
#include <initializer_list>
#include <limits>

static int g_failed = 0;
#define CHECK(cond)                                                                                                    \
    do {                                                                                                               \
        if (!(cond)) {                                                                                                 \
            std::printf("FALLO %s:%d  %s\n", __FILE__, __LINE__, #cond);                                               \
            ++g_failed;                                                                                                \
        }                                                                                                              \
    } while (0)

using namespace hco;
#include "test_foes.h"
#include "test_shadow.h"

static HeroState Make(uint32_t seq, uint32_t t, float x, float y, float angle = 0, bool moving = true, uint32_t map = 7) {
    HeroState s;
    s.seq = seq, s.timeMs = t, s.mapHash = map, s.x = x, s.y = y, s.angle = angle, s.moving = moving;
    return s;
}

static void TestProtocol() {
    uint8_t b[kStateSize];
    HeroState out;
    CHECK(Encode(Make(5, 1234, 10.5f, -20.25f, -90), b) == kStateSize);
    CHECK(Decode(b, kStateSize, out));
    CHECK(out.seq == 5 && out.timeMs == 1234 && out.x == 10.5f && out.y == -20.25f && out.angle == 270 && out.moving);

    // Mensajes rotos o malintencionados.
    CHECK(!Decode(nullptr, kStateSize, out));
    CHECK(!Decode(b, kStateSize - 1, out));
    CHECK(!Decode(b, 0, out));
    for (size_t i : {0, 4, 5, 7, 35, 51, 59}) {
        uint8_t c[kStateSize];
        std::memcpy(c, b, kStateSize);
        c[i] ^= 0x40;
        CHECK(!Decode(c, kStateSize, out));
    }
    const float bad[] = {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), 5e6f};
    for (float f : bad)
        for (size_t at : {20, 24, 28}) {
            if (f == 5e6f && at == 28)
                continue; // un angulo grande es valido, se normaliza
            uint8_t c[kStateSize];
            std::memcpy(c, b, kStateSize);
            std::memcpy(c + at, &f, 4);
            CHECK(!Decode(c, kStateSize, out));
        }
    CHECK(Encode(Make(1, 1, bad[0], 0), b) == 0);

    // Bytes al azar: nunca debe aceptar valores fuera de rango.
    std::mt19937 rng(1);
    for (int i = 0; i < 200000; ++i) {
        uint8_t c[kStateSize];
        for (auto &v : c)
            v = static_cast<uint8_t>(rng());
        std::memcpy(c, &kMagic, 4);
        c[4] = kProtocolVersion, c[5] = kTypeState;
        if (Decode(c, kStateSize, out))
            CHECK(IsValid(out) && out.angle >= 0 && out.angle < 360);
    }
}

// Donde va cada uno en la fuga, y su color.
static void TestSession() {
    uint8_t b[kStateSize];
    HeroState out, s = Make(1, 1, 0, 0);
    s.session.room = 0xAABBCCDD, s.session.next = 0x11223344, s.session.depth = 12, s.session.runDepth = 34;
    s.session.flags = Session::kLeaving | Session::kNextFlip | Session::kExitRight | Session::kFlipped;
    s.session.color[0] = 1, s.session.color[1] = 200, s.session.color[2] = 255;
    CHECK(Encode(s, b) == kStateSize && Decode(b, kStateSize, out) && out.moving);
    CHECK(out.session.room == 0xAABBCCDD && out.session.next == 0x11223344 && out.session.depth == 12 && out.session.runDepth == 34);
    CHECK(out.session.flags == s.session.flags && out.session.color[0] == 1 && out.session.color[1] == 200 && out.session.color[2] == 255);

    const auto valid = [](uint32_t room, uint32_t next, uint16_t depth, uint16_t flags) {
        Session x;
        x.room = room, x.next = next, x.depth = depth, x.flags = flags;
        return IsValid(x);
    };
    CHECK(valid(0, 0, 0, 0) && valid(5, 0, 1, 0) && valid(5, 6, 1, Session::kReady) && valid(5, 0, 1, Session::kFlipped));
    CHECK(!valid(5, 0, 1, Session::kReady));                      // elige una puerta que no lleva a nada
    CHECK(!valid(5, 6, 1, 0));                                    // destino sin haber elegido
    CHECK(!valid(0, 6, 0, Session::kLeaving));                    // sale sin estar en una sala
    CHECK(!valid(5, 6, 1, Session::kReady | Session::kLeaving));
    CHECK(!valid(5, 6, 1, Session::kLeaving | Session::kExitLeft | Session::kExitRight));
    CHECK(!valid(5, 0, 0, 0) && !valid(0, 0, 3, 0) && !valid(5, 0, kMaxDepth + 1, 0));
    CHECK(!valid(5, 0, 1, 1) && !valid(5, 0, 1, 1024) && !valid(5, 0, 1, 0x8000));
    CHECK(valid(5, 0, 1, Session::kOwner | Session::kFighting | Session::kDead) && !valid(0, 0, 0, Session::kDead));

    RemoteHero r(100);
    CHECK(!r.Latest());
    CHECK(r.Push(s, 1000) && r.Latest()->session.depth == 12 && r.LatestAgeMs(1500) == 500);
    HeroState other = Make(2, 50, 0, 0, 0, true, 9); // otra sala: igual se sabe donde esta
    other.session.room = 77, other.session.depth = 13;
    CHECK(r.Push(other, 1600) && r.Latest()->session.room == 77 && r.LatestAgeMs(1600) == 0);
    r.Reset();
    CHECK(!r.Latest());
}

#include "test_boons.h"

static HeroAction Act(uint32_t id, uint32_t t, ActionKind kind = ActionKind::Fire, uint16_t weapon = 1, float angle = 0) {
    HeroAction a;
    a.id = id, a.timeMs = t, a.kind = static_cast<uint8_t>(kind), a.weapon = weapon, a.angle = angle;
    return a;
}

static HeroState With(HeroState s, std::initializer_list<HeroAction> actions) {
    for (const HeroAction &a : actions)
        s.actions[s.actionCount++] = a;
    return s;
}

static void TestActions() {
    uint8_t b[kStateSize];
    HeroState out;
    HeroState s = With(Make(1, 5000, 1200, -300), {Act(7, 4990, ActionKind::Charge, 3, -90), Act(8, 5000, ActionKind::EffectAt, kMaxWeapon, 359.999f)});
    s.weapon = 6, s.aspect = 4;
    s.actions[1].x = 1850.4f, s.actions[1].y = -900, s.actions[0].x = 1e6f;
    CHECK(Encode(s, b) == kStateSize && Decode(b, kStateSize, out));
    CHECK(out.weapon == 6 && out.aspect == 4 && out.actionCount == 2);
    CHECK(out.actions[0].id == 7 && out.actions[0].timeMs == 4990 && out.actions[0].kind == 1 && out.actions[0].weapon == 3);
    CHECK(std::fabs(out.actions[0].angle - 270) < 0.01f);
    CHECK(std::fabs(std::remainder(out.actions[1].angle, 360.0f)) < 0.01f);
    CHECK(out.actions[1].kind == 6 && std::fabs(out.actions[1].x - 1850) < 0.6f && std::fabs(out.actions[1].y + 900) < 0.6f && out.actions[0].x == 33200); // mas lejos que un mapa: hasta donde entra

    // Valores que nunca se deben aceptar.
    const auto reject = [&](size_t at, uint8_t value) {
        uint8_t c[kStateSize];
        std::memcpy(c, b, kStateSize);
        c[at] = value;
        CHECK(!Decode(c, kStateSize, out));
    };
    reject(32, kMaxMainWeapon + 1);
    reject(33, kMaxAspect + 1);
    reject(34, kMaxActions + 1);
    reject(34, 255);
    reject(35, 1);
    constexpr size_t first = kHeaderSize;
    reject(first + 10, 0);              // tipo de accion que no existe
    reject(first + 10, 10);
    reject(first + 11, 1);              // byte reservado
    reject(first + 12, 0);              // arma que no existe
    {
        HeroState bad = s;
        bad.actions[0].weapon = kMaxWeapon + 1;
        CHECK(Encode(bad, b) == 0);
        HeroState ext = With(Make(1, 5000, 100, 200), {Act(1, 4995, ActionKind::Release, 512, 45), Act(2, 5000, ActionKind::ProjectileDeath, kMaxWeapon, 180)});
        CHECK(Encode(ext, b) == kStateSize && Decode(b, kStateSize, out));
        CHECK(out.actions[0].kind == static_cast<uint8_t>(ActionKind::Release) && out.actions[0].weapon == 512);
        CHECK(out.actions[1].kind == static_cast<uint8_t>(ActionKind::ProjectileDeath) && out.actions[1].weapon == kMaxWeapon);
        HeroState object = With(Make(1, 5000, 100, 200), {Act(1, 4995, ActionKind::RoomObject, 2, 0)});
        CHECK(Encode(object, b) == kStateSize && Decode(b, kStateSize, out));
        CHECK(out.actions[0].kind == static_cast<uint8_t>(ActionKind::RoomObject) && out.actions[0].weapon == 2);
        object.actions[0].weapon = 4;
        CHECK(Encode(object, b) == 0);
        Encode(s, b);
    }
    reject(first + 5, 0);               // accion de hace demasiado
    reject(first, 9);                   // desordenadas
    CHECK(Encode(With(Make(1, 5000, 0, 0), {Act(1, 5001)}), b) == 0); // del futuro

    // Cada accion se entrega una vez, en su momento.
    RemoteHero r(100);
    HeroAction a;
    CHECK(!r.PopAction(0, a));
    CHECK(r.Push(With(Make(1, 1000, 0, 0), {Act(1, 100), Act(2, 900)}), 1000)); // la 1 es vieja: recien conectado
    CHECK(!r.PopAction(999, a));
    CHECK(r.PopAction(1000, a) && a.id == 2 && !r.PopAction(1000, a));
    CHECK(r.Push(With(Make(3, 1100, 0, 0), {Act(2, 900), Act(3, 1040), Act(4, 1090)}), 1100));
    CHECK(r.PopAction(1150, a) && a.id == 3 && !r.PopAction(1150, a));
    CHECK(!r.Push(With(Make(2, 1050, 0, 0), {Act(3, 1040)}), 1110)); // atrasado
    CHECK(r.PopAction(1190, a) && a.id == 4);
    CHECK(r.Push(With(Make(4, 1200, 0, 0), {Act(5, 1150), Act(6, 1190)}), 1200));
    CHECK(!r.PopAction(5000, a)); // demasiado tarde para mostrarlas
    CHECK(r.Push(With(Make(5, 5000, 0, 0), {Act(7, 4990)}), 5000));
    CHECK(r.Push(Make(6, 5010, 0, 0, 0, true, 9), 5010)); // cambio de sala
    CHECK(!r.PopAction(5200, a));
}

// Con mala conexion los ataques deben llegar todos, en orden y sin repetirse.
static void SimulateActions(double delay, double jitter, double loss) {
    Loopback link;
    link.Configure(delay, jitter, loss);
    RemoteHero remote(100 + jitter);
    std::deque<HeroAction> recent;
    uint32_t seq = 0, made = 0, seen = 0, lastId = 0;
    double late = 0;
    int frame = 0;
    for (double t = 0; t < 60000; t += 1000.0 / 60, ++frame) {
        if (t > 500 && t < 59000 && frame % 7 == 0) { // mas rapido que cualquier arma del juego
            recent.push_back(Act(++made, static_cast<uint32_t>(t)));
            if (recent.size() > kMaxActions)
                recent.pop_front();
        }
        if (frame % 2 == 0) {
            HeroState s = Make(++seq, static_cast<uint32_t>(t), 0, 0);
            for (const HeroAction &a : recent)
                if (s.timeMs - a.timeMs <= kMaxActionAgeMs)
                    s.actions[s.actionCount++] = a;
            uint8_t b[kStateSize];
            const size_t size = Encode(s, b);
            CHECK(size == kStateSize);
            link.Send(b, size, t);
        }
        link.Receive(t, [&](const uint8_t *d, size_t size) {
            HeroState s;
            CHECK(Decode(d, size, s));
            remote.Push(s, t);
        });
        HeroAction a;
        while (remote.PopAction(t, a)) {
            CHECK(a.id == lastId + 1);
            lastId = a.id, ++seen;
            late = std::max(late, t - a.timeMs - delay - 100 - jitter);
        }
    }
    std::printf("ataques con perdida %.0f%%  hechos %u  vistos %u  atraso maximo %.0f ms\n", loss, made, seen, late);
    CHECK(made > 400 && seen == made);
    CHECK(late < 120);
}

static void TestInterpolation() {
    RemoteHero r(100);
    Sample s;
    CHECK(!r.Get(0, 7, s));
    CHECK(r.Push(Make(1, 1000, 0, 0, 350), 5050));
    CHECK(r.Push(Make(2, 1100, 100, 0, 10), 5150));
    CHECK(!r.Push(Make(2, 1100, 999, 0), 5151)); // repetido
    CHECK(!r.Push(Make(1, 1000, 999, 0), 5152)); // atrasado
    CHECK(r.Get(5200, 7, s));                    // mitad de camino
    CHECK(std::fabs(s.x - 50) < 0.5f);
    CHECK(std::fabs(std::remainder(s.angle, 360.0f)) < 0.5f); // 350 -> 10 pasa por 0
    CHECK(std::fabs(s.vx - 1000) < 1);
    CHECK(!r.Get(5200, 8, s)); // otro mapa

    CHECK(r.Get(5250 + 50, 7, s) && s.x > 100 && s.x <= 201); // continua un poco
    CHECK(r.Get(5250 + 5000, 7, s) && s.stale && !s.moving && s.x <= 201);

    CHECK(r.Push(Make(3, 1200, 5000, 0), 5250)); // teletransporte: no se dibuja el recorrido
    CHECK(r.Get(5300, 7, s) && s.x == 5000 && s.vx == 0);

    CHECK(r.Push(Make(4, 1300, 1, 1, 0, true, 9), 5350)); // cambio de mapa
    CHECK(!r.Get(5400, 7, s) && r.Get(5400, 9, s));
    CHECK(!r.Push(Make(3, 1200, 5, 5, 0, true, 7), 5360)); // atrasado del mapa anterior
    CHECK(r.Get(5400, 9, s));

    RemoteHero w(0); // el contador de mensajes da la vuelta
    CHECK(w.Push(Make(0xFFFFFFFF, 10, 0, 0), 10) && w.Push(Make(0, 20, 1, 0), 20));
}

// Simula al amigo caminando, la conexion y al personaje del juego siguiendolo.
// dashes: cada tanto recorre 400 unidades en 0,2 s, bastante mas rapido que correr.
static void Simulate(const char *name, double delay, double jitter, double loss, float maxAvg, float maxPeak, bool dashes) {
    Loopback link;
    link.Configure(delay, jitter, loss);
    RemoteHero remote(100 + jitter);
    SteeringConfig cfg;
    float gx = 0, gy = 0;
    double sum = 0, peak = 0, nextSend = 0;
    int n = 0, teleports = 0, reversals = 0;
    float lastDx = 0, lastDy = 0;
    uint32_t seq = 0;
    float px = 0, py = 0;
    const double frame = 1000.0 / 60;
    for (double t = 0; t < 60000; t += frame) {
        // 2 s caminando en curva, 0,7 s quieto.
        const bool moving = std::fmod(t, 2700.0) < 2000.0;
        if (moving) {
            const double a = t / 900.0;
            const double cycle = std::fmod(t, 2700.0);
            const double speed = dashes && cycle > 1000 && cycle < 1200 ? 2000 : 540;
            px += static_cast<float>(std::cos(a) * speed * frame / 1000);
            py += static_cast<float>(std::sin(a) * speed * frame / 1000);
        }
        if (t >= nextSend) {
            nextSend += 1000.0 / 30;
            uint8_t b[kStateSize];
            if (size_t size = Encode(Make(++seq, static_cast<uint32_t>(t), px, py, 0, moving), b))
                link.Send(b, size, t);
        }
        link.Receive(t, [&](const uint8_t *d, size_t size) {
            HeroState s;
            CHECK(Decode(d, size, s));
            remote.Push(s, t);
        });
        Sample s;
        if (!remote.Get(t, 7, s))
            continue;
        const Command c = Steer(gx, gy, s, cfg);
        float dx = 0, dy = 0;
        if (c.action == Action::Teleport) {
            gx = c.x, gy = c.y;
            ++teleports;
        } else if (c.action == Action::Dash) {
            dx = c.x - gx, dy = c.y - gy;
            gx = c.x, gy = c.y;
        } else if (c.action == Action::Walk) {
            const float len = std::hypot(c.x - gx, c.y - gy);
            const float step = c.speedFraction * cfg.maxSpeed * static_cast<float>(frame / 1000);
            dx = (c.x - gx) / len * step, dy = (c.y - gy) / len * step;
            gx += dx, gy += dy;
        }
        if (dx * lastDx + dy * lastDy < -0.5f)
            ++reversals; // ir hacia atras de un cuadro a otro se ve como un tiron
        lastDx = dx, lastDy = dy;
        if (t > 1500) {
            const double e = std::hypot(s.x - gx, s.y - gy);
            sum += e, peak = std::max(peak, e), ++n;
        }
    }
    const double avg = sum / n;
    std::printf("%-22s error medio %5.1f  maximo %5.1f  teletransportes %d  tirones %d\n", name, avg, peak, teleports,
                reversals);
    CHECK(avg < maxAvg);
    CHECK(peak < maxPeak);
    CHECK(teleports <= 1);
    CHECK(reversals <= 5);
}

int main() {
    TestProtocol();
    TestSession();
    TestFoes();
    TestActions();
    TestBoons();
    TestTrade();
    TestShadow();
    TestInterpolation();
    SimulateActions(20, 0, 0);
    SimulateActions(60, 20, 1);
    SimulateActions(150, 60, 5);
    Simulate("conexion perfecta", 20, 0, 0, 15, 80, false);
    Simulate("internet normal", 60, 20, 1, 15, 100, false);
    Simulate("internet mala", 150, 60, 5, 25, 150, false);
    Simulate("perfecta con dash", 20, 0, 0, 15, 80, true);
    Simulate("normal con dash", 60, 20, 1, 15, 100, true);
    Simulate("mala con dash", 150, 60, 5, 25, 200, true);
    std::printf(g_failed ? "\n%d FALLOS\n" : "\nTODO BIEN\n", g_failed);
    return g_failed ? 1 : 0;
}
