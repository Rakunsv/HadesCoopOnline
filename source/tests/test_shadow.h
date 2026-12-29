// La sombra de Zagreo se reconoce en el dibujo, sin tocar al personaje.
#include "../src/shadow.h"

#include <cstring>

inline void TestShadow() {
    constexpr int w = 96, h = 128, pitch = 128;
    std::vector<uint8_t> alpha(pitch * h), luma(pitch * h, 90); // fuera del dibujo la luz es cualquier cosa
    const auto box = [&](int x0, int y0, int x1, int y1, int light) {
        for (int y = y0; y < y1; ++y)
            for (int x = x0; x < x1; ++x)
                alpha[y * pitch + x] = 255, luma[y * pitch + x] = static_cast<uint8_t>(light);
    };
    const auto at = [](int x, int y) { return y * w + x; };
    box(20, 98, 80, 112, 0);  // la sombra, detras de las piernas
    box(8, 104, 20, 106, 0);  // la sombra de la lanza: muy fina
    box(38, 40, 58, 74, 120); // el cuerpo
    box(40, 74, 45, 116, 120), box(52, 74, 57, 116, 120);
    box(38, 20, 58, 34, 0); // el pelo
    box(40, 34, 56, 40, 160);
    box(47, 44, 49, 70, 0); // una linea del dibujo
    alpha[97 * pitch + 30] = 120; // el borde difuso

    hco::ShadowFinder finder;
    const auto has = [&](const std::vector<int> &all, int x, int y) { return std::find(all.begin(), all.end(), at(x, y)) != all.end(); };
    const std::vector<int> found = finder.Find(alpha.data(), pitch, luma.data(), pitch, w, h);
    CHECK(has(found, 21, 99) && has(found, 48, 105) && has(found, 79, 111) && has(found, 9, 105) && has(found, 30, 97));
    bool body = false;
    for (const int i : found)
        body = body || i / w < 90 || luma[i / w * pitch + i % w] == 120;
    CHECK(!body && !has(found, 48, 27) && !has(found, 48, 60));
    CHECK(hco::Faded(255) < 0.95 * 255 && hco::Faded(255) > 0.85 * 255 && hco::Faded(0) == 0);

    // Un cuadro vacio, uno chico y un fondo negro no cambian.
    std::vector<uint8_t> none(pitch * h), full(pitch * h, 255), dark(pitch * h, 0);
    CHECK(finder.Find(none.data(), pitch, dark.data(), pitch, w, h).empty());
    CHECK(finder.Find(alpha.data(), pitch, luma.data(), pitch, 4, 4).empty());
    CHECK(finder.Find(full.data(), pitch, dark.data(), pitch, w, h).empty());
}