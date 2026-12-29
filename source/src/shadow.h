// Hades co-op online. Licencia MIT.
// La sombra de Zagreo viene pintada en el mismo dibujo que el, igual de opaca: por eso el contorno del motor la rodea.
// Aqui se la reconoce en cada cuadro y se le baja un poco la opacidad (kShadow): a la vista casi no cambia, pero queda
// por debajo del umbral del contorno (THRESHOLD en Look.lua), que solo mira lo del todo opaco.
#pragma once

#include <algorithm>
#include <cstdint>
#include <vector>

namespace hco {

constexpr int kShadow = 228; // de 255: lo que queda de una sombra opaca. 0,95 x 255 = 242 es lo minimo con contorno

inline uint8_t Faded(uint8_t alpha) { return static_cast<uint8_t>(alpha * kShadow / 255); }

class ShadowFinder {
public:
    // alpha y luma: las capas del cuadro, de w x h. Devuelve los puntos de la sombra: y * w + x.
    const std::vector<int> &Find(const uint8_t *alpha, int alphaPitch, const uint8_t *luma, int lumaPitch, int w, int h) {
        m_shadow.clear();
        if (w < 8 || h < 8)
            return m_shadow;
        // Donde hay algo dibujado: casi todo el cuadro esta vacio.
        int top = h, bottom = -1, left = w, right = -1;
        m_last.assign(w, -1);
        for (int y = 0; y < h; ++y) {
            const uint8_t *row = alpha + y * alphaPitch;
            for (int x = 0; x < w; ++x)
                if (row[x] >= 128)
                    top = std::min(top, y), bottom = y, left = std::min(left, x), right = std::max(right, x), m_last[x] = y;
        }
        if (bottom - top < 8)
            return m_shadow;
        m_mark.assign(size_t(w) * h, 0);
        for (int y = top; y <= bottom; ++y)
            for (int x = left; x <= right; ++x)
                if (alpha[y * alphaPitch + x] >= 200 && luma[y * lumaPitch + x] <= 24)
                    m_mark[size_t(y) * w + x] = kBlack;
        // El nucleo: negro con negro alrededor. Asi las lineas negras del dibujo no cuentan.
        for (int y = std::max(top, 1); y <= std::min(bottom, h - 2); ++y)
            for (int x = std::max(left, 1); x <= std::min(right, w - 2); ++x) {
                const uint8_t *m = &m_mark[size_t(y) * w + x];
                if (m[0] && m[-1] && m[1] && m[-w] && m[w] && m[-w - 1] && m[-w + 1] && m[w - 1] && m[w + 1])
                    m_mark[size_t(y) * w + x] = kCore;
            }
        // Cada mancha es sombra si esta en el piso, o si no tiene nada del cuerpo por debajo. El pelo tambien es negro,
        // pero esta arriba y debajo tiene al personaje.
        const int size = bottom - top;
        int ceiling = h;
        for (int start = top * w; start < (bottom + 1) * w; ++start) {
            if (m_mark[start] != kCore)
                continue;
            const size_t first = m_shadow.size();
            m_floor.assign(w, -1);
            int deepest = 0;
            long long sum = 0;
            m_shadow.push_back(start), m_mark[start] = kSeen;
            for (size_t i = first; i < m_shadow.size(); ++i) {
                const int x = m_shadow[i] % w, y = m_shadow[i] / w;
                m_floor[x] = std::max(m_floor[x], y), deepest = std::max(deepest, y), sum += y;
                for (const int next : {m_shadow[i] - 1, m_shadow[i] + 1, m_shadow[i] - w, m_shadow[i] + w})
                    if (m_mark[next] == kCore) // el borde del cuadro nunca es nucleo
                        m_mark[next] = kSeen, m_shadow.push_back(next);
            }
            int columns = 0, clear = 0;
            for (int x = left; x <= right; ++x)
                if (m_floor[x] >= 0)
                    ++columns, clear += m_last[x] <= m_floor[x] + 3;
            const int count = static_cast<int>(m_shadow.size() - first), middle = static_cast<int>(sum / count);
            const bool onFloor = middle >= top + size * 70 / 100;
            if (count < 4 || deepest < top + size * 55 / 100 || (!onFloor && clear * 2 < columns))
                m_shadow.resize(first);
            else
                ceiling = std::min(ceiling, start / w);
        }
        if (m_shadow.size() * 4 > size_t(w) * h) // un fondo negro no es una sombra
            m_shadow.clear();
        for (const int at : m_shadow)
            m_mark[at] = kShadowMark;
        // Desde el nucleo se recupera lo fino, sin subir por las lineas del dibujo, y despues el borde difuso.
        const auto grow = [&](size_t i, auto &&wanted) {
            const int x = m_shadow[i] % w, y = m_shadow[i] / w;
            for (int ny = std::max(y - 1, 0); ny <= std::min(y + 1, h - 1); ++ny)
                for (int nx = std::max(x - 1, 0); nx <= std::min(x + 1, w - 1); ++nx) {
                    uint8_t &mark = m_mark[size_t(ny) * w + nx];
                    if (mark != kShadowMark && wanted(nx, ny, mark))
                        mark = kShadowMark, m_shadow.push_back(ny * w + nx);
                }
        };
        for (size_t i = 0; i < m_shadow.size(); ++i)
            grow(i, [&](int, int y, uint8_t mark) { return mark != 0 && y >= ceiling - 2; });
        for (int step = 0; step < 2; ++step) {
            const size_t count = m_shadow.size();
            for (size_t i = 0; i < count; ++i)
                grow(i, [&](int x, int y, uint8_t) {
                    const int a = alpha[y * alphaPitch + x];
                    return a > 0 && (a < 250 || luma[y * lumaPitch + x] <= 40);
                });
        }
        return m_shadow;
    }

private:
    static constexpr uint8_t kBlack = 1, kCore = 2, kSeen = 3, kShadowMark = 4;
    std::vector<uint8_t> m_mark;
    std::vector<int> m_last, m_floor, m_shadow;
};

} // namespace hco
