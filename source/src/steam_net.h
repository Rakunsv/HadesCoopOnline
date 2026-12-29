// Hades co-op online - sala, invitacion y mensajes por Steam.
// Licencia MIT.
//
// Usa la steam_api64.dll que ya trae el juego y que el juego ya inicializo. No se usa
// SteamAPI_ManualDispatch_*: romperia los avisos que recibe el propio Hades.
#pragma once

#include "protocol.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <random>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <type_traits>

namespace hco {

enum class NetState : int {
    Off = 0,
    Creating = 1,   // creando la sala
    Waiting = 2,    // sala lista, no hay nadie mas
    Joining = 3,    // entrando a la sala de un amigo
    Linking = 4,    // hay alguien mas en la sala, todavia sin datos
    Connected = 5,  // llegan datos de alguno
    Error = 6,
};

struct NetStatus {
    NetState state = NetState::Off;
    bool host = false;
    int order = 0; // mi lugar en la lista que todos arman igual: el anfitrion es 0
    std::string message;
};

struct FriendStatus {
    bool connected = false; // llegan sus datos
    int pingMs = -1;
    int order = 0;
    uint32_t account = 0; // su numero de cuenta de Steam: el mismo en todos los PC
    std::string name;
};

class SteamNet {
  public:
    using Lookup = void *(*)(const char *name);
    using LogFn = void (*)(const char *text);

    static constexpr const char *kLobbyVersion = "12"; // cambia si cambia el formato de los mensajes

    // Se puede llamar varias veces; false si el juego no es la version de Steam.
    bool Init(Lookup lookup, LogFn log) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_ready)
            return true;
        if (m_unsupported)
            return false;
        m_log = log;
        bool ok = true;
        auto get = [&](auto &target, const char *name) {
            target = reinterpret_cast<std::remove_reference_t<decltype(target)>>(lookup(name));
            if (!target) {
                ok = false;
                Log(std::string("FALTA la funcion de Steam: ") + name);
            }
        };
        get(m_api.RegisterCallback, "SteamAPI_RegisterCallback");
        get(m_api.Matchmaking, "SteamAPI_SteamMatchmaking_v009");
        get(m_api.Friends, "SteamAPI_SteamFriends_v017");
        get(m_api.User, "SteamAPI_SteamUser_v021");
        get(m_api.Apps, "SteamAPI_SteamApps_v008");
        get(m_api.Messages, "SteamAPI_SteamNetworkingMessages_SteamAPI_v002");
        get(m_api.NetUtils, "SteamAPI_SteamNetworkingUtils_SteamAPI_v004");
        get(m_api.InitRelay, "SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess");
        get(m_api.CreateLobby, "SteamAPI_ISteamMatchmaking_CreateLobby");
        get(m_api.JoinLobby, "SteamAPI_ISteamMatchmaking_JoinLobby");
        get(m_api.LeaveLobby, "SteamAPI_ISteamMatchmaking_LeaveLobby");
        get(m_api.GetNumMembers, "SteamAPI_ISteamMatchmaking_GetNumLobbyMembers");
        get(m_api.GetMember, "SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex");
        get(m_api.GetOwner, "SteamAPI_ISteamMatchmaking_GetLobbyOwner");
        get(m_api.SetLobbyData, "SteamAPI_ISteamMatchmaking_SetLobbyData");
        get(m_api.GetLobbyData, "SteamAPI_ISteamMatchmaking_GetLobbyData");
        get(m_api.InviteDialog, "SteamAPI_ISteamFriends_ActivateGameOverlayInviteDialog");
        get(m_api.PersonaName, "SteamAPI_ISteamFriends_GetFriendPersonaName");
        get(m_api.GetSteamID, "SteamAPI_ISteamUser_GetSteamID");
        get(m_api.GetBuildId, "SteamAPI_ISteamApps_GetAppBuildId");
        get(m_api.Send, "SteamAPI_ISteamNetworkingMessages_SendMessageToUser");
        get(m_api.Receive, "SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel");
        get(m_api.Accept, "SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser");
        get(m_api.Close, "SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser");
        get(m_api.SessionInfo, "SteamAPI_ISteamNetworkingMessages_GetSessionConnectionInfo");
        get(m_api.Release, "SteamAPI_SteamNetworkingMessage_t_Release");
        if (!ok) {
            m_unsupported = true;
            return false;
        }
        // Steam puede no estar listo todavia; se vuelve a intentar mas tarde.
        if (!m_api.User() || !m_api.Matchmaking() || !m_api.Messages())
            return false;

        Register(m_onJoinRequested, 333, 16, [](SteamNet *self, const uint8_t *p) {
            self->OnJoinRequested(Read<uint64_t>(p));
        });
        Register(m_onLobbyEnter, 504, 24, [](SteamNet *self, const uint8_t *p) {
            self->OnLobbyEnter(Read<uint64_t>(p), Read<uint32_t>(p + 16));
        });
        if (void *utils = m_api.NetUtils())
            m_api.InitRelay(utils);
        m_me = m_api.GetSteamID(m_api.User());
        std::random_device random;
        m_random.seed(static_cast<uint64_t>(random()) << 32 ^ random() ^ m_me ^
                      static_cast<uint64_t>(std::chrono::steady_clock::now().time_since_epoch().count()));
        m_ready = true;
        Log("Steam listo");
        return true;
    }

    bool Ready() {
        std::lock_guard<std::mutex> lock(m_mutex);
        return m_ready;
    }

    // Crea la sala. Al quedar lista se abre el cuadro para invitar. Si ya hay una, propia o de un amigo, solo lo abre.
    bool Host(double nowMs) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_ready)
            return false;
        if (m_lobby) {
            if (Count() >= kMaxFriends)
                return false; // no entra nadie mas
            OpenInvite();
            return true;
        }
        if (m_state == NetState::Creating)
            return true;
        if (m_state == NetState::Joining)
            return false;
        LeaveLocked();
        m_host = true;
        SetState(NetState::Creating, "Creando la sala");
        m_deadline = nowMs + kTimeoutMs;
        m_api.CreateLobby(m_api.Matchmaking(), kFriendsOnly, kMaxFriends + 1);
        return true;
    }

    // Entra a una sala: por invitacion con el juego cerrado (+connect_lobby).
    bool Join(uint64_t lobby, double nowMs) {
        std::lock_guard<std::mutex> lock(m_mutex);
        return JoinLocked(lobby, nowMs);
    }

    void Leave() {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_ready)
            LeaveLocked();
        SetState(NetState::Off, "");
    }

    // Una vez por cuadro.
    void Pump(double nowMs) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_ready)
            return;
        if (m_deadline < 0)
            m_deadline = nowMs + kTimeoutMs;
        if ((m_state == NetState::Creating || m_state == NetState::Joining) && m_deadline > 0 && nowMs > m_deadline) {
            LeaveLocked();
            SetState(NetState::Error, "Steam no respondio. Intenta de nuevo");
            return;
        }
        if (!m_lobby || nowMs < m_nextCheck)
            return;
        m_nextCheck = nowMs + 500;

        void *mm = m_api.Matchmaking();
        if (!mm)
            return;
        uint64_t others[kMaxFriends]{};
        int count = 0;
        const int members = m_api.GetNumMembers(mm, m_lobby);
        for (int i = 0; i < members && count < kMaxFriends; ++i)
            if (const uint64_t id = m_api.GetMember(mm, m_lobby, i); id && id != m_me)
                others[count++] = id;
        const auto *end = others + count;
        bool left = false, entered = false;
        for (Peer &p : m_peers)
            if (p.id && std::find(static_cast<const uint64_t *>(others), end, p.id) == end) {
                ClosePeer(p);
                left = true;
            }
        for (int i = 0; i < count; ++i) {
            if (std::any_of(std::begin(m_peers), std::end(m_peers), [&](const Peer &p) { return p.id == others[i]; }))
                continue;
            // Cada uno conserva su lugar mientras esta en la sala: su numero no cambia porque salga otro.
            Peer &p = *std::find_if(std::begin(m_peers), std::end(m_peers), [](const Peer &q) { return q.id == 0; });
            p.id = others[i], p.epoch = ++m_epoch;
            p.token = Token();
            entered = true;
        }
        if (left && count == 0 && !m_host) {
            LeaveLocked();
            SetState(NetState::Error, "El anfitrion cerro la partida");
            return;
        }
        // Si se va el que invito, Steam le pasa la sala a otro y la partida sigue.
        const uint64_t owner = m_api.GetOwner(mm, m_lobby);
        m_host = owner == m_me;
        const auto order = [&](uint64_t id) {
            int before = 0;
            const auto first = [&](uint64_t a, uint64_t b) { return a != b && (a == owner || (b != owner && a < b)); };
            before += first(m_me, id);
            for (int i = 0; i < count; ++i)
                before += first(others[i], id);
            return before;
        };
        m_order = order(m_me);
        bool alive = false;
        for (Peer &p : m_peers) {
            if (!p.id)
                continue;
            p.order = order(p.id);
            const Identity id = MakeIdentity(p.id);
            m_api.Accept(m_api.Messages(), &id);
            if (p.lastReceive >= 0 && nowMs - p.lastReceive >= kSilenceMs) {
                p.token = Token();
                p.remote = 0;
                p.lastReceive = -1;
                p.epoch = ++m_epoch;
            }
            p.alive = p.lastReceive >= 0 && nowMs - p.lastReceive < kSilenceMs;
            alive = alive || p.alive;
        }
        if (count == 0) {
            if (left)
                SetState(NetState::Waiting, "Tu amigo salio. Puedes invitarlo de nuevo");
        } else if (alive) {
            if (m_state != NetState::Connected)
                SetState(NetState::Connected, "Conectado");
        } else if (m_state == NetState::Connected && !entered) {
            SetState(NetState::Linking, "Sin datos de tu amigo");
        } else if (entered || m_state == NetState::Waiting) {
            SetState(NetState::Linking, "Tu amigo entro a la sala");
        }
    }

    // peer: de 0 a kMaxFriends - 1. Los demas no lo reciben.
    bool Send(int peer, const void *data, size_t size) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_ready || peer < 0 || peer >= kMaxFriends || !m_peers[peer].id)
            return false;
        void *messages = m_api.Messages();
        if (!messages)
            return false;
        const Identity id = MakeIdentity(m_peers[peer].id);
        Peer &p = m_peers[peer];
        if (!data || !size || size > kSteamPayloadMax)
            return false;
        if (!p.remote) {
            SendEnvelope(messages, id, p, nullptr, 0);
            return false;
        }
        return SendEnvelope(messages, id, p, data, size);
    }

    // handler(amigo, datos, tamano). Solo se entrega lo que mandan los que estan en la sala.
    template <typename F> void Receive(double nowMs, F &&handler) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_ready)
            return;
        void *messages = m_api.Messages();
        if (!messages)
            return;
        uint8_t *batch[16];
        for (int round = 0; round < 8; ++round) {
            const int n = std::clamp(m_api.Receive(messages, kChannel, batch, 16), 0, 16);
            for (int i = 0; i < n; ++i) {
                const uint8_t *m = batch[i];
                if (!m)
                    continue;
                const auto *data = Read<const uint8_t *>(m);
                const int size = Read<int>(m + 8);
                const bool isSteamUser = Read<int>(m + 16) == kIdentitySteamID;
                const uint64_t from = Read<uint64_t>(m + 24);
                int peer = 0;
                while (peer < kMaxFriends && m_peers[peer].id != from)
                    ++peer;
                if (isSteamUser && from && peer < kMaxFriends && data &&
                    size >= static_cast<int>(kSteamHeaderSize) && size <= static_cast<int>(kSteamHeaderSize + kSteamPayloadMax) &&
                    Read<uint32_t>(data) == kMagic && data[4] == kProtocolVersion &&
                    data[5] == 0 && data[6] == 0 && data[7] == 0) {
                    Peer &p = m_peers[peer];
                    const uint64_t sender = Read<uint64_t>(data + 8), target = Read<uint64_t>(data + 16);
                    if (sender && size == static_cast<int>(kSteamHeaderSize)) {
                        if (target == p.token && sender != p.remote &&
                            std::find(p.retired.begin(), p.retired.end(), sender) == p.retired.end()) {
                            if (p.remote) {
                                p.retired[p.retireNext++ % p.retired.size()] = p.remote;
                                p.epoch = ++m_epoch;
                                p.lastReceive = -1;
                                p.alive = false;
                            }
                            p.remote = sender;
                            SendEnvelope(messages, MakeIdentity(from), p, nullptr, 0, sender);
                        }
                        // Un saludo nunca entrega datos de juego.
                        if (target == 0)
                            SendEnvelope(messages, MakeIdentity(from), p, nullptr, 0, sender);
                    } else if (sender && sender == p.remote && target == p.token) {
                        p.lastReceive = nowMs;
                        p.alive = true;
                        if (m_state == NetState::Linking || m_state == NetState::Waiting)
                            SetState(NetState::Connected, "Conectado");
                        handler(peer, data + kSteamHeaderSize, static_cast<size_t>(size) - kSteamHeaderSize);
                    } else if (sender) {
                        // La respuesta por si sola no autoriza este paquete. Pide un saludo con mi token.
                        SendEnvelope(messages, MakeIdentity(from), p, nullptr, 0);
                    }
                } else {
                    ++m_strangers;
                }
                m_api.Release(batch[i]);
            }
            if (n < 16)
                break;
        }
    }

    NetStatus Status() {
        std::lock_guard<std::mutex> lock(m_mutex);
        NetStatus s;
        s.state = m_state;
        s.host = m_host;
        s.order = m_order;
        s.message = m_message;
        return s;
    }

    // false si en ese lugar no hay nadie.
    bool Friend(int peer, FriendStatus &out) {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_ready || peer < 0 || peer >= kMaxFriends || !m_peers[peer].id)
            return false;
        const Peer &p = m_peers[peer];
        out = {};
        out.connected = p.alive, out.order = p.order, out.account = static_cast<uint32_t>(p.id);
        if (void *friends = m_api.Friends())
            if (const char *name = m_api.PersonaName(friends, p.id))
                out.name = name;
        alignas(16) uint8_t realtime[1024]{};
        const Identity id = MakeIdentity(p.id);
        if (void *messages = m_api.Messages())
            if (m_api.SessionInfo(messages, &id, nullptr, realtime) != 0)
                out.pingMs = Read<int>(realtime + 4);
        return true;
    }

    uint32_t Account() const { return static_cast<uint32_t>(m_me); }
    uint32_t Account(int peer) {
        std::lock_guard<std::mutex> lock(m_mutex);
        return static_cast<uint32_t>(m_peers[peer].id);
    }

    // Cambia cada vez que en ese lugar entra o sale alguien.
    uint32_t PeerEpoch(int peer) {
        std::lock_guard<std::mutex> lock(m_mutex);
        return m_peers[peer].epoch;
    }

    uint32_t EpochDuringReceive(int peer) const { return m_peers[peer].epoch; } // Receive mantiene el mutex

    uint64_t Lobby() {
        std::lock_guard<std::mutex> lock(m_mutex);
        return m_lobby;
    }

    uint32_t Strangers() const { return m_strangers; }

    // Busca "+connect_lobby <numero>": asi abre Steam el juego al aceptar una invitacion.
    static uint64_t LobbyFromCommandLine(const char *line) {
        const char *at = line ? std::strstr(line, "+connect_lobby") : nullptr;
        if (!at)
            return 0;
        at += std::strlen("+connect_lobby");
        if (*at != ' ' && *at != '"')
            return 0;
        while (*at == ' ' || *at == '"')
            ++at;
        if (*at < '0' || *at > '9')
            return 0;
        return std::strtoull(at, nullptr, 10);
    }

  private:
    static constexpr int kFriendsOnly = 1;
    static constexpr int kChannel = 7;
    static constexpr int kUnreliableNoNagle = 1;
    static constexpr int kIdentitySteamID = 16;
    static constexpr double kTimeoutMs = 15000;
    // Cargar un mapa en un disco lento puede tardar bastante, y mientras tanto no se manda nada.
    static constexpr double kSilenceMs = 20000;

#pragma pack(push, 1)
    struct Identity { // SteamNetworkingIdentity
        int type;
        int size;
        uint64_t steamId;
        uint8_t rest[120];
    };
#pragma pack(pop)
    static_assert(sizeof(Identity) == 136);

    // Mismo formato en memoria que CCallbackBase de Steam (compilado con MSVC). MSVC invierte
    // el orden de las dos funciones Run; como aqui las dos hacen lo mismo, el orden no importa.
    struct Callback;
    struct CallbackTable {
        void (*run0)(Callback *, void *, bool, uint64_t);
        void (*run1)(Callback *, void *);
        int (*size)(Callback *);
    };
    struct Callback {
        const CallbackTable *table = nullptr;
        uint8_t flags = 0;
        int id = 0;
        int bytes = 0;
        SteamNet *owner = nullptr;
        void (*handler)(SteamNet *, const uint8_t *) = nullptr;
    };
    static_assert(offsetof(Callback, flags) == 8 && offsetof(Callback, id) == 12);

    struct Api {
        void (*RegisterCallback)(void *, int);
        void *(*Matchmaking)();
        void *(*Friends)();
        void *(*User)();
        void *(*Apps)();
        void *(*Messages)();
        void *(*NetUtils)();
        void (*InitRelay)(void *);
        uint64_t (*CreateLobby)(void *, int type, int maxMembers);
        uint64_t (*JoinLobby)(void *, uint64_t lobby);
        void (*LeaveLobby)(void *, uint64_t lobby);
        int (*GetNumMembers)(void *, uint64_t lobby);
        uint64_t (*GetMember)(void *, uint64_t lobby, int index);
        uint64_t (*GetOwner)(void *, uint64_t lobby);
        bool (*SetLobbyData)(void *, uint64_t lobby, const char *key, const char *value);
        const char *(*GetLobbyData)(void *, uint64_t lobby, const char *key);
        void (*InviteDialog)(void *, uint64_t lobby);
        const char *(*PersonaName)(void *, uint64_t user);
        uint64_t (*GetSteamID)(void *);
        int (*GetBuildId)(void *);
        int (*Send)(void *, const Identity *, const void *, uint32_t size, int flags, int channel);
        int (*Receive)(void *, int channel, uint8_t **out, int max);
        bool (*Accept)(void *, const Identity *);
        bool (*Close)(void *, const Identity *);
        int (*SessionInfo)(void *, const Identity *, void *info, void *realtime);
        void (*Release)(void *);
    };

    struct Peer {
        uint64_t id = 0; // 0 = nadie
        double lastReceive = -1;
        uint32_t epoch = 0;
        int order = 0;
        bool alive = false;
        uint64_t token = 0, remote = 0;
        std::array<uint64_t, 8> retired{};
        unsigned retireNext = 0;
    };

    template <typename T> static T Read(const uint8_t *p) {
        T v;
        std::memcpy(&v, p, sizeof v);
        return v;
    }

    static Identity MakeIdentity(uint64_t user) {
        Identity id{};
        id.type = kIdentitySteamID;
        id.size = 8;
        id.steamId = user;
        return id;
    }

    uint64_t Token() {
        uint64_t token;
        do { token = m_random(); } while (!token);
        return token;
    }

    bool SendEnvelope(void *messages, const Identity &id, const Peer &p, const void *data, size_t size, uint64_t reply = 0) {
        uint8_t packet[kSteamHeaderSize + kSteamPayloadMax]{};
        std::memcpy(packet, &kMagic, 4);
        packet[4] = kProtocolVersion;
        std::memcpy(packet + 8, &p.token, 8);
        // Solo una respuesta a un saludo sin destino lleva un destinatario.
        std::memcpy(packet + 16, reply ? &reply : data ? &p.remote : &reply, 8);
        if (size)
            std::memcpy(packet + kSteamHeaderSize, data, size);
        return m_api.Send(messages, &id, packet, static_cast<uint32_t>(kSteamHeaderSize + size), kUnreliableNoNagle, kChannel) == 1;
    }

    void Register(Callback &cb, int id, int bytes, void (*handler)(SteamNet *, const uint8_t *)) {
        static const CallbackTable table = {
            [](Callback *self, void *p, bool, uint64_t) {
                self->handler(self->owner, static_cast<const uint8_t *>(p));
            },
            [](Callback *self, void *p) { self->handler(self->owner, static_cast<const uint8_t *>(p)); },
            [](Callback *self) { return self->bytes; },
        };
        cb.table = &table;
        cb.id = id;
        cb.bytes = bytes;
        cb.owner = this;
        cb.handler = handler;
        m_api.RegisterCallback(&cb, id);
    }

    void OnJoinRequested(uint64_t lobby) {
        std::lock_guard<std::mutex> lock(m_mutex);
        Log("Invitacion aceptada");
        JoinLocked(lobby, -1); // el plazo empieza en el proximo cuadro
    }

    void OnLobbyEnter(uint64_t lobby, uint32_t response) {
        std::lock_guard<std::mutex> lock(m_mutex);
        void *mm = m_api.Matchmaking();
        const bool expected =
            m_host ? m_state == NetState::Creating : (m_state == NetState::Joining && lobby == m_joinTarget);
        if (!mm)
            return;
        if (!expected) {
            // Llego tarde, ya se cancelo: no quedarse dentro de una sala que nadie usa.
            if (response == 1 && lobby != m_lobby)
                m_api.LeaveLobby(mm, lobby);
            return;
        }
        if (response != 1) {
            SetState(NetState::Error, "No se pudo entrar: la sala esta llena o ya no existe");
            return;
        }
        m_lobby = lobby;
        m_deadline = 0;
        m_nextCheck = 0;
        const std::string build = std::to_string(m_api.GetBuildId(m_api.Apps()));
        if (m_host) {
            m_api.SetLobbyData(mm, lobby, "hco", kLobbyVersion);
            m_api.SetLobbyData(mm, lobby, "build", build.c_str());
            SetState(NetState::Waiting, "Sala lista. Invita a tus amigos");
            OpenInvite();
            return;
        }
        const auto same = [&](const char *key, const std::string &mine) {
            const char *theirs = m_api.GetLobbyData(mm, lobby, key);
            return theirs && mine == theirs;
        };
        if (!same("hco", kLobbyVersion) || !same("build", build)) {
            LeaveLocked();
            SetState(NetState::Error, "Tienen versiones distintas: actualicen todos el mod");
            return;
        }
        SetState(NetState::Linking, "Entraste a la sala");
    }

    bool JoinLocked(uint64_t lobby, double nowMs) {
        if (!m_ready || !lobby)
            return false;
        if (lobby == m_lobby)
            return true;
        LeaveLocked();
        m_joinTarget = lobby;
        SetState(NetState::Joining, "Entrando a la sala");
        m_deadline = nowMs >= 0 ? nowMs + kTimeoutMs : -1;
        m_api.JoinLobby(m_api.Matchmaking(), lobby);
        return true;
    }

    void OpenInvite() {
        if (void *friends = m_api.Friends())
            m_api.InviteDialog(friends, m_lobby);
    }

    void ClosePeer(Peer &p) {
        const Identity id = MakeIdentity(p.id);
        if (void *messages = m_api.Messages())
            m_api.Close(messages, &id);
        p = {};
        p.epoch = ++m_epoch;
    }

    int Count() const {
        return static_cast<int>(std::count_if(std::begin(m_peers), std::end(m_peers), [](const Peer &p) { return p.id != 0; }));
    }

    void LeaveLocked() {
        for (Peer &p : m_peers)
            if (p.id)
                ClosePeer(p);
        if (m_lobby)
            if (void *mm = m_api.Matchmaking())
                m_api.LeaveLobby(mm, m_lobby);
        m_lobby = 0;
        m_joinTarget = 0;
        m_host = false;
        m_order = 0;
        m_deadline = 0;
    }

    void SetState(NetState state, const char *message) {
        if (state != m_state)
            Log("Red: estado " + std::to_string(static_cast<int>(state)) + " " + message);
        m_state = state;
        m_message = message;
    }

    void Log(const std::string &text) {
        if (m_log)
            m_log(text.c_str());
    }

    std::mutex m_mutex;
    Api m_api{};
    LogFn m_log = nullptr;
    bool m_ready = false;
    Callback m_onJoinRequested, m_onLobbyEnter;

    NetState m_state = NetState::Off;
    std::string m_message;
    bool m_host = false;
    uint64_t m_me = 0, m_lobby = 0, m_joinTarget = 0;
    Peer m_peers[kMaxFriends];
    int m_order = 0;
    // m_deadline: 0 sin plazo, negativo todavia sin empezar a contar
    double m_deadline = 0, m_nextCheck = 0;
    uint32_t m_strangers = 0, m_epoch = 0;
    std::mt19937_64 m_random;
    bool m_unsupported = false;
};

} // namespace hco
