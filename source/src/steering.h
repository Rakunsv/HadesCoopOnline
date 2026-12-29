// Hades co-op online - decide como llevar al heroe remoto a donde deberia estar.
// Licencia MIT.
#pragma once

#include "foes.h"
#include "remote_hero.h"

#include <cmath>

namespace hco {

// Dash: tambien se copia la posicion, pero es un movimiento normal y no una correccion.
enum class Action : int { Stop = 0, Walk = 1, Teleport = 2, Dash = 3 };

struct Command {
    Action action = Action::Stop;
    float x = 0; // punto hacia el que caminar, o destino del teletransporte
    float y = 0;
    float speedFraction = 0;
};

struct SteeringConfig {
    float maxSpeed = 540.0f;      // unidades por segundo
    float correction = 8.0f;      // que tan rapido se corrige la diferencia (1/s)
    float arriveDistance = 12.0f; // quieto y mas cerca que esto: se considera que llego
    float teleportDistance = 350.0f;
    float dashFactor = 1.5f; // mas rapido que esto respecto a maxSpeed: es un dash
};

inline Command Steer(float curX, float curY, const Sample &target, const SteeringConfig &cfg) {
    Command c;
    const float ex = target.x - curX, ey = target.y - curY;
    const float error = std::sqrt(ex * ex + ey * ey);

    const float targetSpeed = std::sqrt(target.vx * target.vx + target.vy * target.vy);
    // Un dash es mas rapido que correr: caminando no se alcanza, asi que se copia el recorrido.
    const bool dash = targetSpeed > cfg.maxSpeed * cfg.dashFactor;
    if (dash || error > cfg.teleportDistance) {
        c.action = dash ? Action::Dash : Action::Teleport;
        c.x = target.x;
        c.y = target.y;
        return c;
    }
    if (targetSpeed < 1.0f && error <= cfg.arriveDistance)
        return c;

    // La velocidad del amigo mas una correccion proporcional a lo que falta.
    const float vx = target.vx + ex * cfg.correction;
    const float vy = target.vy + ey * cfg.correction;
    const float speed = std::sqrt(vx * vx + vy * vy);
    if (speed < 1.0f)
        return c;

    c.action = Action::Walk;
    c.speedFraction = std::min(speed / cfg.maxSpeed, 1.0f);
    // Se apunta lejos para que solo importe la direccion.
    c.x = curX + vx / speed * 200.0f;
    c.y = curY + vy / speed * 200.0f;
    return c;
}

// Un enemigo que copia al del otro PC. maxSpeed es la que le da el juego en este momento.
inline Command SteerFoe(float curX, float curY, const FoeSample &target, float maxSpeed, bool walking) {
    constexpr float kCorrection = 6.0f, kStill = 20.0f, kStart = 30.0f, kArrive = 10.0f;
    Command c;
    const float ex = target.x - curX, ey = target.y - curY;
    if (maxSpeed < 1.0f ||
        (std::hypot(target.vx, target.vy) < kStill && std::hypot(ex, ey) < (walking ? kArrive : kStart)))
        return c;
    const float vx = target.vx + ex * kCorrection, vy = target.vy + ey * kCorrection, speed = std::hypot(vx, vy);
    if (speed < 1.0f)
        return c;
    c.action = Action::Walk;
    c.speedFraction = std::min(speed / maxSpeed, 1.0f);
    c.x = curX + vx / speed * 200.0f;
    c.y = curY + vy / speed * 200.0f;
    return c;
}

} // namespace hco
