// Hades co-op online - los enemigos que comparten los jugadores.
// Licencia MIT.
//
// En cada sala, el juego de uno maneja a los enemigos ("dueno"). Les manda a los otros como estan
// todos, y cada uno le manda los golpes que da. SharedEnemies.lua decide que hacer con esto.
// Igual que en protocol.h, todo lo que llega de afuera se valida aqui antes de usarse.
#pragma once

#include "protocol.h"

#include <algorithm>
#include <deque>
#include <map>
#include <vector>

namespace hco {

constexpr uint8_t kTypeFoes = 2;
constexpr uint8_t kTypeHits = 3;

constexpr size_t kMaxFoeEncounters = 6;
constexpr size_t kMaxFoeTypes = 12;
constexpr size_t kMaxFoesPerPacket = 16;
constexpr size_t kMaxFoes = 160;
constexpr size_t kAliveBits = 256;
constexpr size_t kFoeSize = 64;
constexpr size_t kFoesHeaderSize = 60 + kMaxFoeEncounters * 8 + kMaxFoeTypes * 4 + kMaxFriends * 4;
constexpr size_t kMaxFoesSize = kFoesHeaderSize + kMaxFoesPerPacket * kFoeSize;

constexpr size_t kHitSize = 24;
constexpr size_t kHitsHeaderSize = 20;
constexpr size_t kMaxHitsPerPacket = 48;
constexpr size_t kMaxHitsSize = kHitsHeaderSize + kMaxHitsPerPacket * kHitSize;

constexpr float kMaxFoeHealth = 1000000.0f;
constexpr float kMaxHitTotal = 1.0e9f;
constexpr uint16_t kAllStatusMask = 0x0FFF;
constexpr uint16_t kMaxStunMs = 5000;

// Las marcas son las de SharedEnemies.lua.
struct Foe {
    static constexpr uint8_t kAllFlags = 0x3F;
    uint16_t id = 0;
    uint8_t flags = 0;
    uint8_t target = 0;    // a quien persigue: 0 nadie, 1 al dueno, 2 en adelante a people[target - 2]
    uint8_t encounter = 0; // numero en la lista de encuentros del mismo mensaje, 0 = ninguno
    uint8_t decision = 0;  // cuantos ataques decidio, da la vuelta en 255
    uint8_t hitShields = 0;
    uint8_t stage = 0; // etapa de su pelea, si es un jefe
    uint32_t type = 0; // hash de su nombre
    uint32_t objectId = 0;
    uint32_t weapon = 0; // hash del ultimo ataque que decidio
    // Lo que va haciendo, en orden. Son cuentas que dan la vuelta en 255: si un mensaje se pierde, el
    // siguiente trae lo mismo y mas.
    uint8_t attacks = 0;       // cuantos ataques empezo
    uint8_t moves = 0;         // cuantos caminos termino desde la ultima decision
    uint8_t hops = 0;          // cuantos saltos dio hacia un punto del mapa
    uint32_t attackWeapon = 0; // hash del ultimo ataque que empezo
    uint32_t point = 0;        // el punto del mapa de su ultimo salto
    float x = 0;
    float y = 0;
    float angle = 0;
    float health = 0;
    float maxHealth = 0;
    float buffer = 0; // armadura
    float ack = 0;    // cuanto del dano del que recibe este mensaje ya esta descontado en health y buffer
    uint16_t statusMask = 0;   // bits de estados activos en SharedEnemies.lua
    uint16_t statusStacks = 0; // 4 bits cada uno: veneno, frio, perdicion, marca
    uint16_t stunMs = 0;       // duracion restante de aturdimiento en ms
};

struct FoeSnapshot {
    static constexpr uint16_t kAllFlags = 0x07;
    struct Encounter {
        uint32_t name = 0;
        uint8_t done = 0; // cuantas veces termino de crear a sus enemigos
    };
    uint16_t flags = 0;
    uint32_t seq = 0;
    uint32_t timeMs = 0;
    uint32_t place = 0;
    uint16_t depth = 0;
    uint16_t topId = 0;                // el ultimo numero usado
    uint8_t alive[kAliveBits / 8] = {}; // bit i: vive el enemigo topId - i
    uint8_t encounterCount = 0;
    uint8_t typeCount = 0;
    uint8_t foeCount = 0;
    Encounter encounters[kMaxFoeEncounters];
    uint32_t types[kMaxFoeTypes] = {}; // los que van a aparecer: para cargarlos antes
    uint32_t people[kMaxFriends] = {}; // los otros jugadores, por su numero de cuenta de Steam
    Foe foes[kMaxFoesPerPacket];

    bool IsAlive(uint16_t id) const {
        const int back = static_cast<int>(topId) - id;
        return id != 0 && back >= 0 && back < static_cast<int>(kAliveBits) && (alive[back / 8] >> (back % 8) & 1);
    }
    void SetAlive(uint16_t id) {
        const int back = static_cast<int>(topId) - id;
        if (id != 0 && back >= 0 && back < static_cast<int>(kAliveBits))
            alive[back / 8] |= static_cast<uint8_t>(1 << (back % 8));
    }
};

inline bool InRange(float v, float low, float high) { return std::isfinite(v) && v >= low && v <= high; }

inline bool IsValid(const Foe &f, const FoeSnapshot &s) {
    return f.id != 0 && f.id <= s.topId && s.IsAlive(f.id) && (f.flags & ~Foe::kAllFlags) == 0 && f.target <= kMaxFriends + 1 &&
           f.encounter <= s.encounterCount && f.type != 0 && InRange(f.x, -kMaxCoord, kMaxCoord) &&
           InRange(f.y, -kMaxCoord, kMaxCoord) && std::isfinite(f.angle) && InRange(f.maxHealth, 0, kMaxFoeHealth) &&
           InRange(f.health, 0, kMaxFoeHealth) && InRange(f.buffer, 0, kMaxFoeHealth) && InRange(f.ack, 0, kMaxHitTotal) &&
           (f.statusMask & ~kAllStatusMask) == 0 && f.stunMs <= kMaxStunMs;
}

inline bool IsValid(const FoeSnapshot &s) {
    if ((s.flags & ~FoeSnapshot::kAllFlags) != 0 || s.place == 0 || s.depth == 0 || s.depth > kMaxDepth ||
        s.encounterCount > kMaxFoeEncounters || s.typeCount > kMaxFoeTypes || s.foeCount > kMaxFoesPerPacket)
        return false;
    for (size_t i = 0; i < s.foeCount; ++i)
        if (!IsValid(s.foes[i], s) || (i > 0 && s.foes[i].id <= s.foes[i - 1].id))
            return false;
    return true;
}

namespace detail {
template <typename T> void Put(uint8_t *p, const T &v) { std::memcpy(p, &v, sizeof v); }
template <typename T> void Take(const uint8_t *p, T &v) { std::memcpy(&v, p, sizeof v); }
inline uint16_t Turn(float angle) { return static_cast<uint16_t>(static_cast<uint32_t>(NormalizeAngle(angle) / 360.0f * 65536.0f)); }
inline bool HasHeader(const uint8_t *data, uint8_t type) {
    uint32_t magic;
    Take(data, magic);
    return magic == kMagic && data[4] == kProtocolVersion && data[5] == type;
}
} // namespace detail

inline size_t Encode(const FoeSnapshot &s, uint8_t (&out)[kMaxFoesSize]) {
    using detail::Put;
    if (!IsValid(s))
        return 0;
    std::memset(out, 0, sizeof out);
    Put(out + 0, kMagic);
    out[4] = kProtocolVersion;
    out[5] = kTypeFoes;
    Put(out + 6, s.flags);
    Put(out + 8, s.seq);
    Put(out + 12, s.timeMs);
    Put(out + 16, s.place);
    Put(out + 20, s.depth);
    Put(out + 22, s.topId);
    std::memcpy(out + 24, s.alive, sizeof s.alive);
    out[56] = s.encounterCount;
    out[57] = s.typeCount;
    out[58] = s.foeCount;
    for (size_t i = 0; i < s.encounterCount; ++i) {
        Put(out + 60 + i * 8, s.encounters[i].name);
        out[60 + i * 8 + 4] = s.encounters[i].done;
    }
    for (size_t i = 0; i < s.typeCount; ++i)
        Put(out + 60 + kMaxFoeEncounters * 8 + i * 4, s.types[i]);
    for (int i = 0; i < kMaxFriends; ++i)
        Put(out + 60 + kMaxFoeEncounters * 8 + kMaxFoeTypes * 4 + i * 4, s.people[i]);
    for (size_t i = 0; i < s.foeCount; ++i) {
        const Foe &f = s.foes[i];
        uint8_t *p = out + kFoesHeaderSize + i * kFoeSize;
        Put(p + 0, f.id);
        p[2] = f.flags, p[3] = f.target, p[4] = f.encounter, p[5] = f.decision, p[6] = f.hitShields, p[7] = f.stage;
        Put(p + 8, f.type);
        Put(p + 12, f.objectId);
        Put(p + 16, f.weapon);
        Put(p + 20, f.x);
        Put(p + 24, f.y);
        Put(p + 28, detail::Turn(f.angle));
        p[30] = f.attacks, p[31] = f.moves, p[56] = f.hops;
        Put(p + 48, f.attackWeapon);
        Put(p + 52, f.point);
        Put(p + 32, f.health);
        Put(p + 36, f.maxHealth);
        Put(p + 40, f.buffer);
        Put(p + 44, f.ack);
        Put(p + 57, f.statusMask);
        Put(p + 59, f.statusStacks);
        Put(p + 61, f.stunMs);
        p[63] = 0;
    }
    return kFoesHeaderSize + s.foeCount * kFoeSize;
}

inline bool Decode(const uint8_t *data, size_t size, FoeSnapshot &out) {
    using detail::Take;
    if (!data || size < kFoesHeaderSize || size > kMaxFoesSize || !detail::HasHeader(data, kTypeFoes))
        return false;
    FoeSnapshot s;
    Take(data + 6, s.flags);
    Take(data + 8, s.seq);
    Take(data + 12, s.timeMs);
    Take(data + 16, s.place);
    Take(data + 20, s.depth);
    Take(data + 22, s.topId);
    std::memcpy(s.alive, data + 24, sizeof s.alive);
    s.encounterCount = data[56], s.typeCount = data[57], s.foeCount = data[58];
    if (data[59] != 0 || s.encounterCount > kMaxFoeEncounters || s.typeCount > kMaxFoeTypes ||
        s.foeCount > kMaxFoesPerPacket || size != kFoesHeaderSize + s.foeCount * kFoeSize)
        return false;
    for (size_t i = 0; i < s.encounterCount; ++i) {
        Take(data + 60 + i * 8, s.encounters[i].name);
        s.encounters[i].done = data[60 + i * 8 + 4];
    }
    for (size_t i = 0; i < s.typeCount; ++i)
        Take(data + 60 + kMaxFoeEncounters * 8 + i * 4, s.types[i]);
    for (int i = 0; i < kMaxFriends; ++i)
        Take(data + 60 + kMaxFoeEncounters * 8 + kMaxFoeTypes * 4 + i * 4, s.people[i]);
    for (size_t i = 0; i < s.foeCount; ++i) {
        Foe &f = s.foes[i];
        const uint8_t *p = data + kFoesHeaderSize + i * kFoeSize;
        uint16_t turn;
        Take(p + 0, f.id);
        f.flags = p[2], f.target = p[3], f.encounter = p[4], f.decision = p[5], f.hitShields = p[6], f.stage = p[7];
        Take(p + 8, f.type);
        Take(p + 12, f.objectId);
        Take(p + 16, f.weapon);
        Take(p + 20, f.x);
        Take(p + 24, f.y);
        Take(p + 28, turn);
        f.angle = static_cast<float>(turn) * 360.0f / 65536.0f;
        f.attacks = p[30], f.moves = p[31], f.hops = p[56];
        Take(p + 48, f.attackWeapon);
        Take(p + 52, f.point);
        Take(p + 57, f.statusMask);
        Take(p + 59, f.statusStacks);
        Take(p + 61, f.stunMs);
        if (p[63] != 0)
            return false;
        Take(p + 32, f.health);
        Take(p + 36, f.maxHealth);
        Take(p + 40, f.buffer);
        Take(p + 44, f.ack);
    }
    if (!IsValid(s))
        return false;
    out = s;
    return true;
}

// Los golpes del que no es dueno. "total" suma todo lo que le hizo a ese enemigo: si un mensaje se
// pierde, el siguiente trae lo mismo y mas.
struct Hit {
    static constexpr uint16_t kAllFlags = 0x07; // 1: empujo  2: aturdido  4: lleva estados
    uint16_t id = 0;
    uint16_t flags = 0;
    float total = 0;
    float x = 0;
    float y = 0;
    uint16_t statusMask = 0;
    uint16_t statusStacks = 0;
    uint16_t stunMs = 0;
    uint16_t statusSeq = 0;
};

struct HitList {
    uint32_t seq = 0;
    uint32_t place = 0;
    uint16_t depth = 0;
    uint8_t count = 0;
    Hit hits[kMaxHitsPerPacket];
};

inline bool IsValid(const HitList &l) {
    if (l.place == 0 || l.depth == 0 || l.depth > kMaxDepth || l.count > kMaxHitsPerPacket)
        return false;
    for (size_t i = 0; i < l.count; ++i) {
        const Hit &h = l.hits[i];
        if (h.id == 0 || (h.flags & ~Hit::kAllFlags) != 0 || !InRange(h.total, 0, kMaxHitTotal) ||
            !InRange(h.x, -kMaxCoord, kMaxCoord) || !InRange(h.y, -kMaxCoord, kMaxCoord) ||
            (h.statusMask & ~kAllStatusMask) != 0 || h.stunMs > kMaxStunMs)
            return false;
    }
    return true;
}

inline size_t Encode(const HitList &l, uint8_t (&out)[kMaxHitsSize]) {
    using detail::Put;
    if (!IsValid(l))
        return 0;
    std::memset(out, 0, sizeof out);
    Put(out + 0, kMagic);
    out[4] = kProtocolVersion;
    out[5] = kTypeHits;
    out[6] = l.count;
    Put(out + 8, l.seq);
    Put(out + 12, l.place);
    Put(out + 16, l.depth);
    for (size_t i = 0; i < l.count; ++i) {
        uint8_t *p = out + kHitsHeaderSize + i * kHitSize;
        Put(p + 0, l.hits[i].id);
        Put(p + 2, l.hits[i].flags);
        Put(p + 4, l.hits[i].total);
        Put(p + 8, l.hits[i].x);
        Put(p + 12, l.hits[i].y);
        Put(p + 16, l.hits[i].statusMask);
        Put(p + 18, l.hits[i].statusStacks);
        Put(p + 20, l.hits[i].stunMs);
        Put(p + 22, l.hits[i].statusSeq);
    }
    return kHitsHeaderSize + l.count * kHitSize;
}

inline bool Decode(const uint8_t *data, size_t size, HitList &out) {
    using detail::Take;
    if (!data || size < kHitsHeaderSize || size > kMaxHitsSize || !detail::HasHeader(data, kTypeHits))
        return false;
    HitList l;
    l.count = data[6];
    if (data[7] != 0 || data[18] != 0 || data[19] != 0 || l.count > kMaxHitsPerPacket ||
        size != kHitsHeaderSize + l.count * kHitSize)
        return false;
    Take(data + 8, l.seq);
    Take(data + 12, l.place);
    Take(data + 16, l.depth);
    for (size_t i = 0; i < l.count; ++i) {
        const uint8_t *p = data + kHitsHeaderSize + i * kHitSize;
        Take(p + 0, l.hits[i].id);
        Take(p + 2, l.hits[i].flags);
        Take(p + 4, l.hits[i].total);
        Take(p + 8, l.hits[i].x);
        Take(p + 12, l.hits[i].y);
        Take(p + 16, l.hits[i].statusMask);
        Take(p + 18, l.hits[i].statusStacks);
        Take(p + 20, l.hits[i].stunMs);
        Take(p + 22, l.hits[i].statusSeq);
    }
    if (!IsValid(l))
        return false;
    out = l;
    return true;
}

inline bool IsNewer(uint32_t a, uint32_t b) { return static_cast<int32_t>(a - b) > 0; }

struct FoeSample {
    float x = 0;
    float y = 0;
    float angle = 0;
    float vx = 0; // unidades por segundo
    float vy = 0;
};

// Lo ultimo que se sabe de los enemigos del dueno, y por donde vienen caminando.
class FoeStore {
  public:
    struct Point {
        uint32_t timeMs = 0; // en el reloj del dueno
        float x = 0;
        float y = 0;
        float angle = 0;
    };
    struct Known {
        Foe foe;
        double at = 0;
        std::deque<Point> path;
    };

    void Reset() {
        m_known.clear();
        m_has = false;
        m_hasOffset = false;
    }

    // Devuelve false si el mensaje es viejo o repetido.
    bool Push(const FoeSnapshot &s, double nowMs) {
        if (m_has && !IsNewer(s.seq, m_last.seq))
            return false;
        if (m_has && (s.place != m_last.place || s.depth != m_last.depth))
            m_known.clear();
        m_last = s;
        m_has = true;
        m_at = nowMs;
        // Igual que en remote_hero.h: el mensaje que menos tardo indica la diferencia de relojes.
        const double offset = nowMs - static_cast<double>(s.timeMs);
        m_offsetMs = !m_hasOffset || offset < m_offsetMs ? offset : m_offsetMs + std::min(offset - m_offsetMs, 0.1);
        m_hasOffset = true;
        for (size_t i = 0; i < s.foeCount; ++i) {
            const Foe &f = s.foes[i];
            Known &k = m_known[f.id];
            k.foe = f;
            k.at = nowMs;
            k.path.push_back({s.timeMs, f.x, f.y, f.angle});
            if (k.path.size() > kMaxPath)
                k.path.pop_front();
        }
        for (auto it = m_known.begin(); it != m_known.end();)
            it = s.IsAlive(it->first) ? std::next(it) : m_known.erase(it);
        return true;
    }

    const FoeSnapshot *Latest(uint32_t place, uint16_t depth) const {
        return m_has && m_last.place == place && m_last.depth == depth ? &m_last : nullptr;
    }
    const FoeSnapshot *Latest() const { return m_has ? &m_last : nullptr; }
    double AgeMs(double nowMs) const { return nowMs - m_at; }

    const Known *Next(uint16_t after) const {
        const auto it = m_known.upper_bound(after);
        return it == m_known.end() ? nullptr : &it->second;
    }

    // Donde tiene que verse ahora: un poco en el pasado, entre dos posiciones reales.
    bool Get(uint16_t id, double nowMs, FoeSample &out) const {
        const auto it = m_known.find(id);
        if (it == m_known.end() || it->second.path.empty())
            return false;
        const std::deque<Point> &path = it->second.path;
        const double t = nowMs - m_offsetMs - kRenderDelayMs;
        const auto fill = [&out](const Point &p) { out = {p.x, p.y, p.angle, 0, 0}; };
        if (path.size() == 1 || t <= path.front().timeMs) {
            fill(path.front());
            return true;
        }
        size_t i = path.size() - 1;
        while (i > 1 && t < path[i - 1].timeMs)
            --i;
        const Point &a = path[i - 1], &b = path[i];
        const double span = static_cast<double>(b.timeMs) - a.timeMs;
        const float dx = b.x - a.x, dy = b.y - a.y;
        fill(b);
        // Un salto enorme es un teletransporte: no se dibuja el recorrido.
        if (span <= 0 || dx * dx + dy * dy > kJump * kJump)
            return true;
        const double late = t - b.timeMs;
        if (late <= kMaxExtrapolationMs) {
            out.vx = static_cast<float>(dx * 1000.0 / span);
            out.vy = static_cast<float>(dy * 1000.0 / span);
        }
        const float k = static_cast<float>((late > 0 ? span + std::min(late, kMaxExtrapolationMs) : t - a.timeMs) / span);
        out.x = a.x + dx * k;
        out.y = a.y + dy * k;
        out.angle = NormalizeAngle(a.angle + std::remainder(b.angle - a.angle, 360.0f) * std::min(k, 1.0f));
        return true;
    }

    static constexpr double kRenderDelayMs = 70.0;
    static constexpr double kMaxExtrapolationMs = 80.0;
    static constexpr float kJump = 250.0f;

  private:
    static constexpr size_t kMaxPath = 8;
    std::map<uint16_t, Known> m_known;
    double m_offsetMs = 0;
    bool m_hasOffset = false;
    FoeSnapshot m_last;
    double m_at = 0;
    bool m_has = false;
};

// Los golpes que llegaron de uno de los otros, para el dueno.
class HitStore {
  public:
    struct Known {
        Hit hit;
        double at = 0;
    };

    void Reset() {
        m_known.clear();
        m_has = false;
    }

    bool Push(const HitList &l, double nowMs) {
        if (m_has && !IsNewer(l.seq, m_seq))
            return false;
        if (!m_has || l.place != m_place || l.depth != m_depth)
            m_known.clear();
        m_has = true, m_seq = l.seq, m_place = l.place, m_depth = l.depth;
        for (size_t i = 0; i < l.count; ++i) {
            Known &k = m_known[l.hits[i].id];
            const float total = std::max(k.hit.total, l.hits[i].total); // nunca baja
            const bool hadStatus = k.hit.id != 0 && static_cast<int16_t>(l.hits[i].statusSeq - k.hit.statusSeq) < 0;
            const uint16_t prevMask = k.hit.statusMask, prevStacks = k.hit.statusStacks;
            const uint16_t prevStun = k.hit.stunMs, prevSeq = k.hit.statusSeq;
            k.hit = l.hits[i];
            k.hit.total = total;
            if (hadStatus) {
                k.hit.statusMask = prevMask;
                k.hit.statusStacks = prevStacks;
                k.hit.stunMs = prevStun;
                k.hit.statusSeq = prevSeq;
            }
            k.at = nowMs;
        }
        return true;
    }

    const Known *Next(uint32_t place, uint16_t depth, uint16_t after) const {
        if (!m_has || place != m_place || depth != m_depth)
            return nullptr;
        const auto it = m_known.upper_bound(after);
        return it == m_known.end() ? nullptr : &it->second;
    }

    const Known *Find(uint32_t place, uint16_t depth, uint16_t id) const {
        if (!m_has || place != m_place || depth != m_depth)
            return nullptr;
        const auto it = m_known.find(id);
        return it == m_known.end() ? nullptr : &it->second;
    }

  private:
    std::map<uint16_t, Known> m_known;
    uint32_t m_seq = 0, m_place = 0;
    uint16_t m_depth = 0;
    bool m_has = false;
};

} // namespace hco
