// Hades co-op online - reconstruye el movimiento del otro jugador.
// Licencia MIT.
//
// Los mensajes llegan a saltos, desordenados o no llegan. Se muestra al amigo un
// poco en el pasado (renderDelayMs) para poder interpolar entre dos posiciones reales.
#pragma once

#include "protocol.h"

#include <algorithm>
#include <deque>

namespace hco {

struct Sample {
    float x = 0;
    float y = 0;
    float angle = 0;
    float vx = 0; // velocidad del amigo, unidades por segundo
    float vy = 0;
    bool moving = false;
    bool stale = false; // hace demasiado que no llega nada
    uint8_t weapon = 0;
    uint8_t aspect = 0;
};

class RemoteHero {
  public:
    explicit RemoteHero(double renderDelayMs = 100.0) : m_renderDelayMs(renderDelayMs) {}

    void SetRenderDelay(double ms) { m_renderDelayMs = ms; }

    void Reset() {
        m_states.clear();
        m_actions.clear();
        m_hasOffset = false;
        m_hasActionId = false;
        m_firstPush = true;
    }

    // nowMs: reloj local al recibir. Devuelve false si el mensaje es viejo o repetido.
    bool Push(const HeroState &s, double nowMs) {
        if (!m_states.empty()) {
            if (s.mapHash != m_states.back().mapHash) {
                // Un mensaje atrasado del mapa anterior no debe devolvernos a el.
                if (static_cast<int32_t>(s.seq - m_states.back().seq) <= 0)
                    return false;
                m_states.clear();
                m_actions.clear();
            } else if (static_cast<int32_t>(s.seq - m_states.back().seq) <= 0) {
                return false;
            }
        }

        // El mensaje que menos tardo es el que mejor indica la diferencia de relojes.
        // Se deja subir de a poco por si la conexion empeora o los relojes se separan.
        const double offset = nowMs - static_cast<double>(s.timeMs);
        if (!m_hasOffset || offset < m_offsetMs) {
            m_offsetMs = offset;
            m_hasOffset = true;
        } else {
            m_offsetMs += std::min(offset - m_offsetMs, 0.1);
        }

        m_states.push_back(s);
        m_lastPushMs = nowMs;
        if (m_states.size() > kMaxStates)
            m_states.pop_front();
        PushActions(s);
        return true;
    }

    // Lo ultimo que se supo del amigo, este en el mapa que este. nullptr si todavia nada.
    const HeroState *Latest() const { return m_states.empty() ? nullptr : &m_states.back(); }
    double LatestAgeMs(double nowMs) const { return nowMs - m_lastPushMs; }
    double ActionAgeMs(double nowMs, const HeroAction &action) const {
        return std::max(0.0, nowMs - m_offsetMs - m_renderDelayMs - action.timeMs);
    }

    // Entrega cada accion una sola vez, cuando el dibujo llega a ese momento.
    bool PopAction(double nowMs, HeroAction &out) {
        const double t = nowMs - m_offsetMs - m_renderDelayMs;
        while (!m_actions.empty() && m_actions.front().timeMs <= t) {
            out = m_actions.front();
            m_actions.pop_front();
            if (t - out.timeMs <= kMaxActionDelayMs)
                return true;
            // Demasiado tarde: un golpe viejo se veria fuera de lugar.
        }
        return false;
    }

    bool Get(double nowMs, uint32_t localMapHash, Sample &out) const {
        if (m_states.empty() || m_states.back().mapHash != localMapHash)
            return false;

        const double t = nowMs - m_offsetMs - m_renderDelayMs;
        const HeroState &first = m_states.front();
        const HeroState &last = m_states.back();

        if (t <= first.timeMs) {
            Fill(first, out);
            return true;
        }
        if (t >= last.timeMs) {
            Fill(last, out);
            const double late = t - last.timeMs;
            if (m_states.size() >= 2 && last.moving) {
                // Continua el ultimo movimiento muy poco tiempo; despues espera quieto.
                const HeroState &prev = m_states[m_states.size() - 2];
                const double span = static_cast<double>(last.timeMs) - prev.timeMs;
                if (span > 0) {
                    const float k = static_cast<float>(std::min(late, kMaxExtrapolationMs) / span);
                    out.x += (last.x - prev.x) * k;
                    out.y += (last.y - prev.y) * k;
                    if (late <= kMaxExtrapolationMs) {
                        out.vx = static_cast<float>((last.x - prev.x) * 1000.0 / span);
                        out.vy = static_cast<float>((last.y - prev.y) * 1000.0 / span);
                    }
                }
            }
            if (late > kMaxExtrapolationMs)
                out.moving = false;
            out.stale = late > kStaleMs;
            return true;
        }

        for (size_t i = m_states.size() - 1; i > 0; --i) {
            const HeroState &a = m_states[i - 1];
            const HeroState &b = m_states[i];
            if (t < a.timeMs)
                continue;
            const double span = static_cast<double>(b.timeMs) - a.timeMs;
            const float k = span > 0 ? static_cast<float>((t - a.timeMs) / span) : 1.0f;
            Fill(b, out);
            const float dx = b.x - a.x, dy = b.y - a.y;
            // Un salto enorme es un teletransporte: no se dibuja el recorrido.
            if (dx * dx + dy * dy <= kTeleportDistance * kTeleportDistance) {
                out.x = a.x + dx * k;
                out.y = a.y + dy * k;
                if (span > 0) {
                    out.vx = static_cast<float>(dx * 1000.0 / span);
                    out.vy = static_cast<float>(dy * 1000.0 / span);
                }
            }
            const float turn = std::remainder(b.angle - a.angle, 360.0f);
            out.angle = NormalizeAngle(a.angle + turn * k);
            out.moving = a.moving || b.moving;
            return true;
        }
        Fill(first, out);
        return true;
    }

  private:
    static constexpr size_t kMaxStates = 64;
    static constexpr double kMaxExtrapolationMs = 100.0;
    static constexpr double kStaleMs = 2000.0;
    static constexpr float kTeleportDistance = 600.0f;
    static constexpr size_t kMaxPending = 64;
    static constexpr double kMaxActionDelayMs = 400.0;
    static constexpr uint32_t kFirstActionAgeMs = 250;

    // Cada mensaje repite las ultimas acciones: solo se guardan las que no se vieron.
    void PushActions(const HeroState &s) {
        for (size_t i = 0; i < s.actionCount; ++i) {
            const HeroAction &a = s.actions[i];
            if (m_hasActionId && static_cast<int32_t>(a.id - m_lastActionId) <= 0)
                continue;
            m_hasActionId = true;
            m_lastActionId = a.id;
            // Al conectarse no se repite lo que el amigo hizo antes.
            if (m_firstPush && s.timeMs - a.timeMs > kFirstActionAgeMs)
                continue;
            if (m_actions.size() < kMaxPending)
                m_actions.push_back(a);
        }
        m_firstPush = false;
    }

    static void Fill(const HeroState &s, Sample &out) {
        out.x = s.x;
        out.y = s.y;
        out.angle = s.angle;
        out.vx = out.vy = 0;
        out.moving = s.moving;
        out.stale = false;
        out.weapon = s.weapon;
        out.aspect = s.aspect;
    }

    std::deque<HeroState> m_states;
    std::deque<HeroAction> m_actions;
    uint32_t m_lastActionId = 0;
    bool m_hasActionId = false;
    bool m_firstPush = true;
    double m_renderDelayMs;
    double m_lastPushMs = 0;
    double m_offsetMs = 0;
    bool m_hasOffset = false;
};

} // namespace hco
