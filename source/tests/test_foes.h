// Los mensajes de enemigos compartidos. Lo incluye test_core.cpp.
#pragma once

static FoeSnapshot MakeFoes(uint32_t seq, uint16_t topId, std::initializer_list<int> ids) {
    FoeSnapshot s;
    s.seq = seq, s.timeMs = 5, s.place = 77, s.depth = 3, s.topId = topId, s.flags = 1;
    s.encounterCount = 1, s.encounters[0].name = 123, s.encounters[0].done = 2;
    s.typeCount = 2, s.types[0] = 9, s.types[1] = 10;
    s.people[0] = 0xFFFFFFFF, s.people[2] = 77;
    for (int id : ids) {
        s.SetAlive(static_cast<uint16_t>(id));
        Foe &f = s.foes[s.foeCount++];
        f.id = static_cast<uint16_t>(id), f.type = 9, f.x = 100.0f * id, f.y = -5, f.angle = 90;
        f.health = 50, f.maxHealth = 80, f.buffer = 7, f.ack = 3.5f, f.stage = 4, f.target = kMaxFriends + 1, f.encounter = 1;
        f.flags = Foe::kAllFlags, f.decision = 200, f.attacks = 255, f.moves = 7, f.hops = 3, f.weapon = 11;
        f.attackWeapon = 0xDEADBEEF, f.point = 1234567;
        f.statusMask = 0x0013, f.statusStacks = 0x0043, f.stunMs = 450;
    }
    return s;
}

// Un enemigo camina a 300 por segundo; los mensajes llegan salteados y con demoras distintas.
static void TestFoeWalk() {
    FoeStore store;
    std::mt19937 rng(5);
    float x = 0;
    double worst = 0, worstStep = 0, delivered = 0;
    std::deque<std::pair<double, FoeSnapshot>> wire;
    uint32_t seq = 0;
    bool walking = false;
    for (double now = 0; now < 6000; now += 7) {
        const auto real = [](double t) { return static_cast<float>(t < 4000 ? t * 0.3 : 1200); }; // a los 4 s se detiene
        if (std::fmod(now, 49) < 7 && rng() % 20) { // se pierde 1 de cada 20
            FoeSnapshot s = MakeFoes(++seq, 3, {3});
            s.timeMs = static_cast<uint32_t>(now), s.foes[0].x = real(now), s.foes[0].y = 0;
            delivered = std::max(delivered, now + 20 + rng() % 15);
            wire.push_back({delivered, s});
        }
        while (!wire.empty() && wire.front().first <= now)
            store.Push(wire.front().second, now), wire.pop_front();
        FoeSample sample;
        if (!store.Get(3, now, sample))
            continue;
        const Command c = SteerFoe(x, 0, sample, 320, walking);
        walking = c.action == Action::Walk;
        const float before = x;
        if (walking)
            x += (c.x > x ? 1 : -1) * c.speedFraction * 320 * 0.007f;
        if (now > 1000)
            worst = std::max(worst, std::fabs(static_cast<double>(x - real(now - 90))));
        worstStep = std::max(worstStep, std::fabs(static_cast<double>(x - before)));
    }
    CHECK(worst < 25 && worstStep < 2.3 && !walking && std::fabs(x - 1200) < 12);
    FoeSample sample;
    CHECK(!store.Get(4, 0, sample)); // de ese no se sabe nada
}

static void TestFoes() {
    TestFoeWalk();
    uint8_t b[kMaxFoesSize];
    FoeSnapshot out;
    const FoeSnapshot s = MakeFoes(1, 12, {3, 9, 12});
    const size_t size = Encode(s, b);
    CHECK(size == kFoesHeaderSize + 3 * kFoeSize && kMaxFoesSize <= 1200);
    CHECK(Decode(b, size, out) && out.foeCount == 3 && out.topId == 12 && out.flags == 1);
    CHECK(out.IsAlive(3) && out.IsAlive(12) && !out.IsAlive(4) && !out.IsAlive(13) && !out.IsAlive(0));
    CHECK(out.encounters[0].name == 123 && out.encounters[0].done == 2 && out.types[1] == 10);
    const Foe &f = out.foes[1];
    CHECK(f.id == 9 && f.x == 900 && f.health == 50 && f.maxHealth == 80 && f.buffer == 7 && f.ack == 3.5f && f.stage == 4);
    CHECK(out.people[0] == 0xFFFFFFFF && out.people[1] == 0 && out.people[2] == 77);
    CHECK(f.target == kMaxFriends + 1 && f.encounter == 1 && std::fabs(f.angle - 90) < 0.01f);
    CHECK(f.flags == Foe::kAllFlags && f.decision == 200 && f.attacks == 255 && f.moves == 7 && f.hops == 3);
    CHECK(f.weapon == 11 && f.attackWeapon == 0xDEADBEEF && f.point == 1234567);
    CHECK(f.statusMask == 0x0013 && f.statusStacks == 0x0043 && f.stunMs == 450);
    CHECK(!Decode(b, size - 1, out) && !Decode(b, 0, out) && !Decode(nullptr, size, out));

    uint8_t c[kMaxFoesSize];
    const auto rejects = [&](const std::function<void(FoeSnapshot &)> &change) {
        FoeSnapshot bad = s;
        change(bad);
        return Encode(bad, c) == 0;
    };
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].x = std::numeric_limits<float>::quiet_NaN(); }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].id = 4; })); // no figura entre los vivos
    CHECK(rejects([](FoeSnapshot &x) { x.foes[1].id = 3; })); // repetido
    CHECK(rejects([](FoeSnapshot &x) { x.foes[2].health = -1; }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[2].encounter = 2; })); // no esta en la lista
    CHECK(rejects([](FoeSnapshot &x) { x.flags = 0x100; }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].target = kMaxFriends + 2; }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].flags = Foe::kAllFlags + 1; }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].statusMask = kAllStatusMask + 1; }));
    CHECK(rejects([](FoeSnapshot &x) { x.foes[0].stunMs = kMaxStunMs + 1; }));

    // Lo que se recuerda: uno muerto se olvida, y un mensaje atrasado no lo revive.
    FoeStore store;
    CHECK(store.Push(s, 0) && !store.Push(s, 1));
    CHECK(store.Latest(77, 3) && !store.Latest(77, 4) && !store.Latest(78, 3));
    CHECK(store.Push(MakeFoes(3, 12, {3, 12}), 10));
    CHECK(!store.Push(MakeFoes(2, 12, {3, 9, 12}), 11));
    CHECK(store.Next(0)->foe.id == 3 && store.Next(3)->foe.id == 12 && !store.Next(12));

    HitList l;
    l.seq = 1, l.place = 77, l.depth = 3, l.count = 2;
    l.hits[0].id = 3, l.hits[0].total = 10, l.hits[0].flags = 4, l.hits[0].statusMask = 0x0003, l.hits[0].statusStacks = 0x0043, l.hits[0].stunMs = 350, l.hits[0].statusSeq = 2;
    l.hits[1].id = 9, l.hits[1].total = 4, l.hits[1].flags = 3, l.hits[1].x = 6;
    uint8_t h[kMaxHitsSize];
    HitList got;
    const size_t hitSize = Encode(l, h);
    CHECK(kMaxHitsSize <= 1200 && Decode(h, hitSize, got) && got.count == 2 && got.hits[1].total == 4 && got.hits[1].x == 6 && got.hits[1].flags == 3);
    CHECK(got.hits[0].statusMask == 0x0003 && got.hits[0].statusStacks == 0x0043 && got.hits[0].stunMs == 350 && got.hits[0].statusSeq == 2);
    l.hits[1].flags = 8;
    CHECK(Encode(l, h) == 0);
    l.hits[1].flags = 3;
    l.hits[0].statusMask = kAllStatusMask + 1;
    CHECK(Encode(l, h) == 0);
    l.hits[0].statusMask = 0x0003;
    l.hits[0].stunMs = kMaxStunMs + 1;
    CHECK(Encode(l, h) == 0);
    l.hits[0].stunMs = 350;
    CHECK(Encode(l, h) == hitSize);
    CHECK(!Decode(h, hitSize - 1, got) && !Decode(b, size, got)); // cortado, o de otro tipo
    HitStore hits;
    CHECK(hits.Push(l, 0) && !hits.Push(l, 0));
    l.seq = 2, l.hits[0].total = 6, l.hits[0].statusSeq = 1, l.hits[0].statusMask = 0; // un total nunca baja, un estado viejo no pisa uno nuevo
    CHECK(hits.Push(l, 1) && hits.Next(77, 3, 0)->hit.total == 10 && hits.Find(77, 3, 3)->hit.statusMask == 0x0003 && hits.Next(77, 3, 3)->hit.id == 9 && !hits.Next(77, 4, 0));
    l.hits[0].total = -1;
    CHECK(Encode(l, h) == 0);

    // Mensajes con bytes cambiados al azar: nunca debe aceptar valores fuera de rango.
    std::mt19937 rng(3);
    int accepted = 0;
    for (int i = 0; i < 200000; ++i) {
        std::memcpy(c, b, size);
        for (int k = 0; k < 3; ++k)
            c[6 + rng() % (size - 6)] = static_cast<uint8_t>(rng());
        if (Decode(c, size, out)) {
            ++accepted;
            CHECK(IsValid(out));
        }
    }
    CHECK(accepted > 0);
}
