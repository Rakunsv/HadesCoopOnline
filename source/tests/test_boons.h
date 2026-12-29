// Las bendiciones y el trueque: lo que viaja por la red. Lo incluye test_core.cpp.
#pragma once

static BoonList MakeBoons(uint32_t seq, uint8_t count) {
    BoonList l;
    l.seq = seq, l.count = count;
    for (uint8_t i = 0; i < count; ++i)
        l.boons[i] = {1000u + i, static_cast<uint8_t>(1 + i % kMaxRarity), static_cast<uint8_t>(1 + i)};
    return l;
}

static void TestBoons() {
    uint8_t b[kMaxBoonsSize];
    BoonList out;
    for (size_t count : {0, 1, 17, 60}) {
        const size_t size = Encode(MakeBoons(9, static_cast<uint8_t>(count)), b);
        CHECK(size == 12 + count * 8 && Decode(b, size, out) && out.seq == 9 && out.count == count);
        if (count)
            CHECK(out.boons[count - 1].name == 999 + count && out.boons[count - 1].level == count);
        CHECK(!Decode(b, size - 1, out) && !Decode(b, size + 8, out) && !Decode(nullptr, size, out));
    }
    BoonList bad = MakeBoons(1, 3);
    for (const Boon &wrong : {Boon{0, 1, 1}, Boon{5, 0, 1}, Boon{5, kMaxRarity + 1, 1}, Boon{5, 1, 0}, Boon{5, 1, 100}}) {
        bad.boons[1] = wrong;
        CHECK(Encode(bad, b) == 0);
    }
    bad = MakeBoons(1, 1), bad.count = 61;
    CHECK(Encode(bad, b) == 0);

    // Bytes al azar, del tamano que dicen tener.
    std::mt19937 rng(3);
    int accepted = 0;
    for (int i = 0; i < 200000; ++i) {
        for (auto &v : b)
            v = static_cast<uint8_t>(rng() % 5);
        const size_t count = rng() % 4;
        std::memcpy(b, &kMagic, 4);
        b[4] = kProtocolVersion, b[5] = kTypeBoons, b[6] = static_cast<uint8_t>(count), b[7] = 0;
        for (size_t k = 0; k < count && i % 2; ++k)
            b[12 + k * 8 + 6] = b[12 + k * 8 + 7] = 0;
        if (Decode(b, 12 + count * 8, out)) {
            CHECK(IsValid(out));
            ++accepted;
        }
    }
    CHECK(accepted > 1000);

    LatestOnly<BoonList> latest;
    CHECK(!latest.Get());
    latest.Push(MakeBoons(5, 2)), latest.Push(MakeBoons(4, 9));
    CHECK(latest.Get() && latest.Get()->count == 2);
    latest.Push(MakeBoons(6, 3));
    CHECK(latest.Get()->count == 3);
    latest.Reset();
    CHECK(!latest.Get());
}

static void TestTrade() {
    uint8_t b[kTradeSize];
    Trade t, out;
    t.seq = 3, t.purse = 480;
    CHECK(Encode(t, b) == kTradeSize && Decode(b, kTradeSize, out) && out.offer == 0 && out.purse == 480);
    t.offer = 4, t.give = {{10, 3, 2}, 150, 20}, t.want = {{20, 1, 1}, 0, 7}, t.answer = Trade::kRejected, t.answerTo = 9, t.done = 2;
    CHECK(Encode(t, b) == kTradeSize && Decode(b, kTradeSize, out));
    CHECK(out.offer == 4 && out.give.boon.name == 10 && out.give.boon.rarity == 3 && out.give.boon.level == 2 && out.want.boon.name == 20 && out.answer == 2 &&
          out.answerTo == 9 && out.done == 2 && out.seq == 3);
    CHECK(out.give.gold == 150 && out.give.health == 20 && out.want.gold == 0 && out.want.health == 7);
    CHECK(!Decode(b, kTradeSize - 1, out) && !Decode(nullptr, kTradeSize, out));
    for (size_t i : {0, 4, 5, 22, 23, 34, 35}) { // cabecera y bytes que deben ir en cero
        uint8_t c[kTradeSize];
        std::memcpy(c, b, kTradeSize);
        c[i] ^= 0x40;
        CHECK(!Decode(c, kTradeSize, out));
    }
    const auto valid = [&](const std::function<void(Trade &)> &change) {
        Trade x = t;
        change(x);
        return Encode(x, b) != 0;
    };
    CHECK(valid([](Trade &) {}) && valid([](Trade &x) { x.answer = Trade::kAccepted; }));
    CHECK(valid([](Trade &x) { x.answer = Trade::kBusy; }) && !valid([](Trade &x) { x.answer = Trade::kBusy + 1; }) && !valid([](Trade &x) { x.answer = 0; }) && !valid([](Trade &x) { x.answerTo = 0; }));
    CHECK(!valid([](Trade &x) { x.purse = kMaxGold + 1; }) && !valid([](Trade &x) { x.give.gold = kMaxGold + 1; }) && !valid([](Trade &x) { x.want.health = kMaxHealth + 1; }));
    CHECK(!valid([](Trade &x) { x.want.boon.level = 0; }) && !valid([](Trade &x) { x.want.boon.rarity = 7; }) && !valid([](Trade &x) { x.give.boon.name = 0; }));
    // Un regalo: un lado puede ir vacio, los dos no.
    CHECK(valid([](Trade &x) { x.want = {}; }) && valid([](Trade &x) { x.give = {}; }) && valid([](Trade &x) { x.want = {}, x.give = {{}, 5, 0}; }) &&
          !valid([](Trade &x) { x.give = x.want = {}; }));

    // En la casa: listo para empezar, y nada de salas.
    uint8_t h[kStateSize];
    HeroState home = Make(1, 1, 0, 0), seen;
    home.session = {};
    home.session.flags = Session::kHome | Session::kReady;
    CHECK(Encode(home, h) == kStateSize && Decode(h, kStateSize, seen) && seen.session.flags == (Session::kHome | Session::kReady));
    home.session.flags = Session::kHome | Session::kLeaving;
    CHECK(Encode(home, h) == 0);
    home.session.flags = Session::kHome, home.session.room = 5, home.session.depth = 1;
    CHECK(Encode(home, h) == 0);
    home.session = {};
    home.session.flags = Session::kReady;
    CHECK(Encode(home, h) == 0);

    // El color y lo que se muestra de cada uno.
    uint8_t s[kStateSize];
    HeroState state = Make(1, 1, 0, 0), read;
    state.session.style = Session::kOutline | Session::kColoredDash;
    CHECK(Encode(state, s) == kStateSize && Decode(s, kStateSize, read) && read.session.style == 3);
    state.session.style = 4;
    CHECK(Encode(state, s) == 0);

    // Desafio de cofre (Infernal Trove) en Session::flags.
    state = Make(1, 1, 0, 0);
    state.session.room = 1, state.session.depth = 1, state.session.flags = Session::kOwner | Session::kChallenge;
    state.session.pact = Session::kAllPact;
    CHECK(Encode(state, s) == kStateSize && Decode(s, kStateSize, read) && (read.session.flags & Session::kChallenge) != 0 && read.session.pact == Session::kAllPact);
    state.session.pact = Session::kAllPact + 1;
    CHECK(Encode(state, s) == 0);
}
