// Hades co-op online - los personajes del tercer y cuarto jugador.
// Licencia MIT. Sigue los pasos de CoopContext::CreatePlayerUnit de HadesCoopMod,
// Copyright (c) 2025 Uladzislau Niakalayevich, licencia MIT.
//
// El motor de Hades guarda lugar para dos jugadores nada mas, y TN_CoopMod usa los dos. Estos no se anotan en esa
// lista: son personajes del jugador que nadie controla con un teclado ni un mando, y que mueve Puppet.lua.
#pragma once

#include <malloc.h>

#include <cstdint>
#include <cstring>

namespace hco {

struct PlayersEngine {
    void *(*Manager)();
    void *(*NewPlayer)(void *self, uint64_t index, const uint8_t *controller);
    void *(*GetUnitData)(uint32_t name);
    // La posicion son dos float en un solo registro.
    void *(*CreateUnit)(void *data, uint64_t location, void *mapThing, bool initialize);
    void (*DeleteUnit)(void *unit);
    void *(*GetUnit)(int id);
};

class ExtraPlayers {
  public:
    static constexpr int kFirst = 3, kLast = 4;

    void Install(const PlayersEngine &engine) {
        m_engine = engine;
        m_ready = engine.Manager && engine.NewPlayer && engine.GetUnitData && engine.CreateUnit && engine.DeleteUnit &&
                  engine.GetUnit;
    }
    bool Ready() const { return m_ready; }

    static int IdOf(int number) { return 40001 - number; } // el mio es 40000 y el del segundo 39999

    // Devuelve su numero de unidad, o 0. Nace en el lugar del mio.
    int Create(int number) {
        if (!m_ready || number < kFirst || number > kLast || m_engine.GetUnit(IdOf(number)))
            return 0;
        uint8_t *mine = MyUnit();
        if (!mine)
            return 0;
        const auto *original = At<uint8_t *>(mine, kUnitMapThing);
        if (!original)
            return 0;
        uint32_t name;
        std::memcpy(&name, original + kMapThingName, sizeof name);
        void *data = m_engine.GetUnitData(name);
        void *player = Player(number);
        auto *mapThing = static_cast<uint8_t *>(_aligned_malloc(kMapThingSize, 16));
        if (!data || !player || !mapThing) {
            _aligned_free(mapThing);
            return 0;
        }
        std::memcpy(mapThing, original, kMapThingSize);
        const int id = IdOf(number);
        std::memcpy(mapThing + kMapThingId, &id, sizeof id);
        auto *unit = static_cast<uint8_t *>(m_engine.CreateUnit(data, At<uint64_t>(mine, kUnitLocation), mapThing, true));
        if (!unit)
            return 0;
        std::memcpy(unit + kUnitPlayer, &player, sizeof player);
        std::memcpy(static_cast<uint8_t *>(player) + kPlayerUnit, &unit, sizeof unit);
        return id;
    }

    bool Remove(int number) {
        void *unit = m_ready && number >= kFirst && number <= kLast ? m_engine.GetUnit(IdOf(number)) : nullptr;
        if (!unit)
            return false;
        m_engine.DeleteUnit(unit);
        void *none = nullptr;
        std::memcpy(static_cast<uint8_t *>(Player(number)) + kPlayerUnit, &none, sizeof none);
        return true;
    }

  private:
    // Tamanos y lugares de HadesCoopMod (interface\Player.h, Thing.h, Unit.h, MapThingDef.h).
    static constexpr size_t kPlayerSize = 0xD0, kPlayerUnit = 0x18, kManagerPlayers = 0x18;
    static constexpr size_t kUnitLocation = 0x70, kUnitMapThing = 0x220, kUnitPlayer = 0x380;
    static constexpr size_t kMapThingSize = 0xF8, kMapThingName = 4, kMapThingId = 0x10;

    template <typename T> static T At(const void *base, size_t offset) {
        T v;
        std::memcpy(&v, static_cast<const uint8_t *>(base) + offset, sizeof v);
        return v;
    }

    uint8_t *MyUnit() const {
        const void *manager = m_engine.Manager();
        const auto *players = manager ? At<void *const *>(manager, kManagerPlayers) : nullptr;
        return players && players[0] ? At<uint8_t *>(players[0], kPlayerUnit) : nullptr;
    }

    // Se crea una vez y dura hasta cerrar el juego: los personajes de cada sala apuntan a el.
    void *Player(int number) {
        void *&player = m_players[number - kFirst];
        if (!player) {
            void *memory = _aligned_malloc(kPlayerSize, 16);
            if (!memory)
                return nullptr;
            std::memset(memory, 0, kPlayerSize);
            const uint8_t noController = 4; // el mismo valor que usa el juego antes de asignar uno
            m_engine.NewPlayer(memory, static_cast<uint64_t>(number - 1), &noController);
            player = memory;
        }
        return player;
    }

    PlayersEngine m_engine{};
    bool m_ready = false;
    void *m_players[kLast - kFirst + 1] = {};
};

} // namespace hco
