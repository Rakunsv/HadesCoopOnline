// Hades co-op online - conexion simulada para probar con un solo PC.
// Licencia MIT.
#pragma once

#include <cstdint>
#include <random>
#include <vector>

namespace hco {

class Loopback {
  public:
    void Configure(double delayMs, double jitterMs, double lossPercent) {
        m_delay = delayMs;
        m_jitter = jitterMs;
        m_loss = lossPercent;
    }

    void Send(const uint8_t *data, size_t size, double nowMs) {
        ++sent;
        std::uniform_real_distribution<double> unit(0.0, 1.0);
        if (unit(m_rng) * 100.0 < m_loss) {
            ++lost;
            return;
        }
        m_queue.push_back({nowMs + m_delay + unit(m_rng) * m_jitter, std::vector<uint8_t>(data, data + size)});
    }

    // Entrega lo que ya "llego". Con variacion alta puede llegar desordenado, como en internet.
    template <typename F> void Receive(double nowMs, F &&handler) {
        for (size_t i = 0; i < m_queue.size();) {
            if (m_queue[i].at <= nowMs) {
                std::vector<uint8_t> data = std::move(m_queue[i].data);
                m_queue.erase(m_queue.begin() + static_cast<std::ptrdiff_t>(i));
                ++received;
                handler(data.data(), data.size());
            } else {
                ++i;
            }
        }
    }

    void Clear() { m_queue.clear(); }

    uint32_t sent = 0;
    uint32_t lost = 0;
    uint32_t received = 0;

  private:
    struct Item {
        double at;
        std::vector<uint8_t> data;
    };
    std::vector<Item> m_queue;
    std::mt19937 m_rng{12345};
    double m_delay = 100;
    double m_jitter = 0;
    double m_loss = 0;
};

} // namespace hco
