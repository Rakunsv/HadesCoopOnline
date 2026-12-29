// Hades co-op online - las bendiciones de cada uno y el trueque en la tienda.
// Licencia MIT.
//
// Las bendiciones viajan como hash de su nombre: el que recibe solo las reconoce si existen en su juego.
// Se repite siempre el estado completo, asi que un mensaje perdido no cambia nada. Boons.lua y Trade.lua
// deciden que hacer con esto. Igual que en protocol.h, todo lo que llega de afuera se valida aqui.
#pragma once

#include "foes.h"

namespace hco {

constexpr uint8_t kTypeBoons = 4;
constexpr uint8_t kTypeTrade = 5;

constexpr size_t kMaxBoons = 60;
constexpr size_t kBoonSize = 8;
constexpr size_t kBoonsHeaderSize = 12;
constexpr size_t kMaxBoonsSize = kBoonsHeaderSize + kMaxBoons * kBoonSize;
constexpr size_t kTradeSize = 40;
constexpr uint16_t kMaxGold = 60000;
constexpr uint8_t kMaxRarity = 6; // la posicion en la lista de Boons.lua
constexpr uint8_t kMaxBoonLevel = 99;

struct Boon {
    uint32_t name = 0;
    uint8_t rarity = 0;
    uint8_t level = 0;
};

inline bool IsValid(const Boon &b) {
    return b.name != 0 && b.rarity >= 1 && b.rarity <= kMaxRarity && b.level >= 1 && b.level <= kMaxBoonLevel;
}

struct BoonList {
    uint32_t seq = 0;
    uint8_t count = 0;
    Boon boons[kMaxBoons];
};

inline bool IsValid(const BoonList &l) {
    return l.count <= kMaxBoons && std::all_of(l.boons, l.boons + l.count, [](const Boon &b) { return IsValid(b); });
}

// Lo que entrega uno de los dos: una bendicion, plata, vida, o nada.
struct TradeSide {
    Boon boon; // name 0 = ninguna
    uint16_t gold = 0;
    uint16_t health = 0;
};

inline bool IsEmpty(const TradeSide &s) { return s.boon.name == 0 && s.gold == 0 && s.health == 0; }

inline bool IsValid(const TradeSide &s) {
    return (s.boon.name == 0 ? s.boon.rarity == 0 && s.boon.level == 0 : IsValid(s.boon)) && s.gold <= kMaxGold &&
           s.health <= kMaxHealth;
}

// Lo que le propongo y le contesto a uno de mis amigos: cada par tiene su propia cuenta y el mensaje va solo
// a el. "offer" y "done" numeran propuestas: 0 = ninguna.
struct Trade {
    static constexpr uint8_t kAccepted = 1, kRejected = 2, kImpossible = 3, kBusy = 4; // kBusy: ya hizo su trueque en esa tienda
    uint32_t seq = 0;
    uint16_t purse = 0;   // cuanta plata tengo
    uint8_t offer = 0;    // mi propuesta que sigue en pie
    uint8_t answer = 0;   // que contesto a la del otro
    uint8_t answerTo = 0; // a cual de las suyas
    uint8_t done = 0;     // la ultima mia que ya cumpli
    TradeSide give;       // lo mio
    TradeSide want;       // lo suyo
};

inline bool IsValid(const Trade &t) {
    return t.purse <= kMaxGold && t.answer <= Trade::kBusy && (t.answer != 0) == (t.answerTo != 0) &&
           (t.offer == 0 || (IsValid(t.give) && IsValid(t.want) && !(IsEmpty(t.give) && IsEmpty(t.want))));
}

namespace detail {
inline void PutBoon(uint8_t *p, const Boon &b) { Put(p, b.name), p[4] = b.rarity, p[5] = b.level; }
inline bool TakeBoon(const uint8_t *p, Boon &b) {
    Take(p, b.name);
    b.rarity = p[4], b.level = p[5];
    return p[6] == 0 && p[7] == 0;
}
inline void PutSide(uint8_t *p, const TradeSide &s) { PutBoon(p, s.boon), Put(p + 8, s.gold), Put(p + 10, s.health); }
inline bool TakeSide(const uint8_t *p, TradeSide &s) {
    Take(p + 8, s.gold), Take(p + 10, s.health);
    return TakeBoon(p, s.boon);
}
} // namespace detail

inline size_t Encode(const BoonList &l, uint8_t (&out)[kMaxBoonsSize]) {
    if (!IsValid(l))
        return 0;
    std::memset(out, 0, sizeof out);
    detail::Put(out + 0, kMagic);
    out[4] = kProtocolVersion, out[5] = kTypeBoons, out[6] = l.count;
    detail::Put(out + 8, l.seq);
    for (size_t i = 0; i < l.count; ++i)
        detail::PutBoon(out + kBoonsHeaderSize + i * kBoonSize, l.boons[i]);
    return kBoonsHeaderSize + l.count * kBoonSize;
}

inline bool Decode(const uint8_t *data, size_t size, BoonList &out) {
    if (!data || size < kBoonsHeaderSize || size > kMaxBoonsSize || !detail::HasHeader(data, kTypeBoons))
        return false;
    BoonList l;
    l.count = data[6];
    if (data[7] != 0 || l.count > kMaxBoons || size != kBoonsHeaderSize + l.count * kBoonSize)
        return false;
    detail::Take(data + 8, l.seq);
    for (size_t i = 0; i < l.count; ++i)
        if (!detail::TakeBoon(data + kBoonsHeaderSize + i * kBoonSize, l.boons[i]))
            return false;
    if (!IsValid(l))
        return false;
    out = l;
    return true;
}

inline size_t Encode(const Trade &t, uint8_t (&out)[kTradeSize]) {
    if (!IsValid(t))
        return 0;
    std::memset(out, 0, sizeof out);
    detail::Put(out + 0, kMagic);
    out[4] = kProtocolVersion, out[5] = kTypeTrade;
    detail::Put(out + 6, t.purse);
    detail::Put(out + 8, t.seq);
    out[12] = t.offer, out[13] = t.answer, out[14] = t.answerTo, out[15] = t.done;
    if (t.offer) {
        detail::PutSide(out + 16, t.give);
        detail::PutSide(out + 28, t.want);
    }
    return kTradeSize;
}

inline bool Decode(const uint8_t *data, size_t size, Trade &out) {
    if (!data || size != kTradeSize || !detail::HasHeader(data, kTypeTrade))
        return false;
    Trade t;
    detail::Take(data + 6, t.purse);
    detail::Take(data + 8, t.seq);
    t.offer = data[12], t.answer = data[13], t.answerTo = data[14], t.done = data[15];
    if (!detail::TakeSide(data + 16, t.give) || !detail::TakeSide(data + 28, t.want) || !IsValid(t))
        return false;
    if (t.offer == 0)
        t.give = t.want = {};
    out = t;
    return true;
}

// Guarda lo mas nuevo que llego.
template <typename T> class LatestOnly {
  public:
    void Reset() { m_has = false; }
    void Push(const T &v) {
        if (!m_has || IsNewer(v.seq, m_last.seq)) {
            m_last = v;
            m_has = true;
        }
    }
    const T *Get() const { return m_has ? &m_last : nullptr; }

  private:
    T m_last;
    bool m_has = false;
};

} // namespace hco
