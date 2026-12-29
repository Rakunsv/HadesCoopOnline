// Hades co-op online - formato de los mensajes entre los PC.
// Licencia MIT.
//
// Todo mensaje que llega de afuera se valida aqui antes de usarse.
#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace hco {

constexpr uint32_t kMagic = 0x314F4348; // "HCO1"
constexpr uint8_t kProtocolVersion = 11;
constexpr size_t kSteamHeaderSize = 24;
constexpr size_t kSteamPayloadMax = 1200; // todos los mensajes HCO, incluso la lista maxima de enemigos
constexpr uint8_t kTypeState = 1;
constexpr float kMaxCoord = 1000000.0f;

// Las ultimas acciones viajan repetidas en cada mensaje: si uno se pierde, llegan en el siguiente.
constexpr size_t kMaxActions = 10;
constexpr size_t kActionSize = 18;
constexpr size_t kHeaderSize = 72;
constexpr size_t kStateSize = kHeaderSize + kMaxActions * kActionSize;
constexpr uint16_t kMaxWeapon = 2000; // numero de arma en la lista de Puppet.lua, nunca un nombre
constexpr uint8_t kMaxMainWeapon = 6;
constexpr uint8_t kMaxAspect = 8;
constexpr uint16_t kMaxDepth = 9999;
constexpr uint16_t kMaxHealth = 60000;
constexpr uint8_t kMaxLastStands = 20;
constexpr uint32_t kMaxActionAgeMs = 1000;
constexpr int kMaxFriends = 3; // cuatro jugadores en total

// Effect: un arma que disparo una bendicion, hacia un lugar. EffectAt: lo mismo, pero sale de ese lugar.
// Release: suelta o recoge un arma (escudo de Zeus, arco). ProjectileDeath: explosion o fin de proyectil (bombas de Lucifer).
enum class ActionKind : uint8_t { Charge = 1, Fire = 2, Cancel = 3, Dash = 4, Effect = 5, EffectAt = 6, Release = 7, ProjectileDeath = 8, RoomObject = 9 };

struct HeroAction {
    uint32_t id = 0;
    uint32_t timeMs = 0;
    float angle = 0; // grados, [0, 360)
    float x = 0, y = 0; // hacia donde. Viaja en enteros, contado desde donde esta el personaje
    uint8_t kind = 0;
    uint16_t weapon = 0;
};

// Donde va cada uno en la fuga. Las salas viajan como hash: el que recibe solo las reconoce si
// existen en su juego. SameRoom.lua decide que hacer con esto.
struct Session {
    // Los mismos numeros que en SameRoom.lua. El bit 1 queda libre: en el mensaje es "se mueve".
    static constexpr uint16_t kReady = 2;     // eligio puerta y espera
    static constexpr uint16_t kLeaving = 4;   // ya sale hacia "next"
    static constexpr uint16_t kNextFlip = 8;  // la sala siguiente va en espejo
    static constexpr uint16_t kExitLeft = 16; // hacia que lado sale
    static constexpr uint16_t kExitRight = 32;
    static constexpr uint16_t kFlipped = 64; // su sala actual esta en espejo
    static constexpr uint16_t kOwner = 128;    // los enemigos de su sala los maneja su juego
    static constexpr uint16_t kFighting = 256; // su jefe ya esta listo para empezar
    static constexpr uint16_t kDead = 512;     // murio y mira como siguen los otros
    static constexpr uint16_t kHome = 1024;      // esta en la casa; con kReady, listo para empezar una fuga
    static constexpr uint16_t kChallenge = 2048; // abrio el cofre con desafio (Infernal Trove) en esta sala
    static constexpr uint16_t kAll =
        kReady | kLeaving | kNextFlip | kExitLeft | kExitRight | kFlipped | kOwner | kFighting | kDead | kHome | kChallenge;

    uint32_t room = 0; // 0 = no esta en una fuga
    uint32_t next = 0;
    uint16_t depth = 0;    // cuantas salas llevan juntos
    uint16_t runDepth = 0; // cuantas lleva su propia fuga
    uint16_t flags = 0;
    uint8_t color[3] = {0, 0, 0};
    static constexpr uint8_t kOutline = 1, kColoredDash = 2; // con contorno, y con el dash de ese color
    uint8_t style = 0;
    uint16_t health = 0;
    uint16_t maxHealth = 0;
    uint8_t lastStands = 0; // cuantas veces mas puede volver de la muerte
    uint8_t revives = 0;    // cuantas veces revivio al que recibe este mensaje, da la vuelta en 255
    // Lo que hay ademas de la pelea en "next" si esta saliendo, o si no en "room". Los bits, en Extras.lua.
    uint8_t extras = 0;
    static constexpr uint32_t kAllPact = 0x7FFFF; // 18 bits de Pacto de Castigo + bit 18 (valido)
    uint32_t seed = 0;      // el azar de los jefes: el mismo en todos los PC
    uint32_t encounter = 0; // que pelea hay en "next" si esta saliendo, o si no en "room"
    uint32_t pact = 0;      // niveles de Pacto de Castigo del anfitrion (EM1-4, Forced Overtime, etc.)
};

struct HeroState {
    uint32_t seq = 0;
    uint32_t timeMs = 0;
    uint32_t mapHash = 0;
    float x = 0;
    float y = 0;
    float angle = 0; // grados, [0, 360)
    bool moving = false;
    uint8_t weapon = 0; // arma principal, 0 = ninguna
    uint8_t aspect = 0;
    uint8_t actionCount = 0;
    Session session;
    HeroAction actions[kMaxActions]; // de la mas vieja a la mas nueva
};

inline float NormalizeAngle(float a) {
    a = std::fmod(a, 360.0f);
    if (a < 0)
        a += 360.0f;
    return a >= 360.0f ? 0.0f : a;
}

inline int16_t Offset(float v) {
    return static_cast<int16_t>(std::lround(v < -32000.0f ? -32000.0f : v > 32000.0f ? 32000.0f : v));
}

// FNV-1a, para comparar nombres de mapa sin enviar texto.
inline uint32_t HashName(const char *s) {
    uint32_t h = 2166136261u;
    for (; s && *s; ++s)
        h = (h ^ static_cast<uint8_t>(*s)) * 16777619u;
    return h;
}

inline bool IsValid(const HeroAction &a, uint32_t stateTimeMs) {
    return a.kind >= static_cast<uint8_t>(ActionKind::Charge) && a.kind <= static_cast<uint8_t>(ActionKind::RoomObject) &&
           (a.kind != static_cast<uint8_t>(ActionKind::RoomObject) || a.weapon <= 3) &&
           a.weapon >= 1 && a.weapon <= kMaxWeapon && std::isfinite(a.angle) && std::isfinite(a.x) && std::isfinite(a.y) &&
           stateTimeMs - a.timeMs <= kMaxActionAgeMs;
}

inline bool IsValid(const Session &s) {
    const uint16_t f = s.flags;
    if ((f & ~Session::kAll) != 0 || (s.pact & ~Session::kAllPact) != 0 || s.depth > kMaxDepth || s.runDepth > kMaxDepth)
        return false;
    if (s.style > (Session::kOutline | Session::kColoredDash))
        return false;
    if ((f & Session::kReady) && (f & Session::kLeaving))
        return false;
    if ((f & Session::kExitLeft) && (f & Session::kExitRight))
        return false;
    if (s.health > s.maxHealth || s.maxHealth > kMaxHealth || s.lastStands > kMaxLastStands)
        return false;
    if (s.room == 0 && (f & (Session::kOwner | Session::kFighting | Session::kDead)))
        return false;
    if (f & Session::kHome)
        return (f & ~(Session::kHome | Session::kReady)) == 0 && s.room == 0 && s.next == 0 && s.depth == 0;
    // Elegir puerta o salir solo tiene sentido dentro de una fuga y hacia alguna sala.
    const bool going = (f & (Session::kReady | Session::kLeaving)) != 0;
    if (going != (s.next != 0) || (going && s.room == 0))
        return false;
    return (s.room == 0) == (s.depth == 0);
}

inline bool IsValid(const HeroState &s) {
    if (!std::isfinite(s.x) || !std::isfinite(s.y) || !std::isfinite(s.angle) || std::fabs(s.x) > kMaxCoord ||
        std::fabs(s.y) > kMaxCoord || s.weapon > kMaxMainWeapon || s.aspect > kMaxAspect ||
        s.actionCount > kMaxActions || !IsValid(s.session))
        return false;
    for (size_t i = 0; i < s.actionCount; ++i) {
        if (!IsValid(s.actions[i], s.timeMs))
            return false;
        if (i > 0 && static_cast<int32_t>(s.actions[i].id - s.actions[i - 1].id) <= 0)
            return false;
    }
    return true;
}

// Solo corre en x64 (little endian), igual que el juego.
inline size_t Encode(const HeroState &s, uint8_t (&out)[kStateSize]) {
    if (!IsValid(s))
        return 0;
    std::memset(out, 0, kStateSize);
    const uint16_t flags = static_cast<uint16_t>(s.session.flags | (s.moving ? 1 : 0));
    const float angle = NormalizeAngle(s.angle);
    std::memcpy(out + 0, &kMagic, 4);
    out[4] = kProtocolVersion;
    out[5] = kTypeState;
    std::memcpy(out + 6, &flags, 2);
    std::memcpy(out + 8, &s.seq, 4);
    std::memcpy(out + 12, &s.timeMs, 4);
    std::memcpy(out + 16, &s.mapHash, 4);
    std::memcpy(out + 20, &s.x, 4);
    std::memcpy(out + 24, &s.y, 4);
    std::memcpy(out + 28, &angle, 4);
    out[32] = s.weapon;
    out[33] = s.aspect;
    out[34] = s.actionCount;
    std::memcpy(out + 36, &s.session.room, 4);
    std::memcpy(out + 40, &s.session.next, 4);
    std::memcpy(out + 44, &s.session.depth, 2);
    std::memcpy(out + 46, &s.session.runDepth, 2);
    std::memcpy(out + 48, s.session.color, 3);
    out[51] = s.session.style;
    std::memcpy(out + 52, &s.session.health, 2);
    std::memcpy(out + 54, &s.session.maxHealth, 2);
    out[56] = s.session.lastStands;
    out[57] = s.session.revives;
    out[58] = s.session.extras;
    std::memcpy(out + 60, &s.session.seed, 4);
    std::memcpy(out + 64, &s.session.encounter, 4);
    std::memcpy(out + 68, &s.session.pact, 4);
    for (size_t i = 0; i < s.actionCount; ++i) {
        const HeroAction &a = s.actions[i];
        uint8_t *p = out + kHeaderSize + i * kActionSize;
        const uint16_t turn = static_cast<uint16_t>(static_cast<uint32_t>(NormalizeAngle(a.angle) / 360.0f * 65536.0f));
        std::memcpy(p + 0, &a.id, 4);
        std::memcpy(p + 4, &a.timeMs, 4);
        std::memcpy(p + 8, &turn, 2);
        p[10] = a.kind;
        p[11] = 0;
        std::memcpy(p + 12, &a.weapon, 2);
        const int16_t dx = Offset(a.x - s.x), dy = Offset(a.y - s.y);
        std::memcpy(p + 14, &dx, 2);
        std::memcpy(p + 16, &dy, 2);
    }
    return kStateSize;
}

inline bool Decode(const uint8_t *data, size_t size, HeroState &out) {
    if (!data || size != kStateSize)
        return false;
    uint32_t magic;
    std::memcpy(&magic, data, 4);
    if (magic != kMagic || data[4] != kProtocolVersion || data[5] != kTypeState)
        return false;
    uint16_t flags;
    HeroState s;
    std::memcpy(&flags, data + 6, 2);
    std::memcpy(&s.seq, data + 8, 4);
    std::memcpy(&s.timeMs, data + 12, 4);
    std::memcpy(&s.mapHash, data + 16, 4);
    std::memcpy(&s.x, data + 20, 4);
    std::memcpy(&s.y, data + 24, 4);
    std::memcpy(&s.angle, data + 28, 4);
    s.weapon = data[32];
    s.aspect = data[33];
    s.actionCount = data[34];
    if (data[35] != 0 || data[59] != 0 || s.actionCount > kMaxActions)
        return false;
    std::memcpy(&s.session.room, data + 36, 4);
    std::memcpy(&s.session.next, data + 40, 4);
    std::memcpy(&s.session.depth, data + 44, 2);
    std::memcpy(&s.session.runDepth, data + 46, 2);
    std::memcpy(s.session.color, data + 48, 3);
    s.session.style = data[51];
    std::memcpy(&s.session.health, data + 52, 2);
    std::memcpy(&s.session.maxHealth, data + 54, 2);
    s.session.lastStands = data[56];
    s.session.revives = data[57];
    s.session.extras = data[58];
    std::memcpy(&s.session.seed, data + 60, 4);
    std::memcpy(&s.session.encounter, data + 64, 4);
    std::memcpy(&s.session.pact, data + 68, 4);
    s.session.flags = static_cast<uint16_t>(flags & ~1u);
    for (size_t i = 0; i < s.actionCount; ++i) {
        HeroAction &a = s.actions[i];
        const uint8_t *p = data + kHeaderSize + i * kActionSize;
        uint16_t turn;
        std::memcpy(&a.id, p + 0, 4);
        std::memcpy(&a.timeMs, p + 4, 4);
        std::memcpy(&turn, p + 8, 2);
        a.angle = static_cast<float>(turn) * 360.0f / 65536.0f;
        a.kind = p[10];
        if (p[11] != 0)
            return false;
        std::memcpy(&a.weapon, p + 12, 2);
        int16_t dx, dy;
        std::memcpy(&dx, p + 14, 2);
        std::memcpy(&dy, p + 16, 2);
        a.x = s.x + dx;
        a.y = s.y + dy;
    }
    if (!IsValid(s))
        return false;
    s.angle = NormalizeAngle(s.angle);
    s.moving = (flags & 1) != 0;
    out = s;
    return true;
}

} // namespace hco
