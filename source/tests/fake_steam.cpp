// Steam simulado: una steam_api64.dll falsa con varios usuarios dentro del mismo proceso.
// Solo para las pruebas; nunca se instala. FakeSetUser elige quien "esta jugando".
#include <windows.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#define API extern "C" __declspec(dllexport)

namespace {
struct Pending {
    int id;
    std::vector<uint8_t> data;
};
struct Message {
    uint64_t from;
    std::vector<uint8_t> data;
};
struct User {
    std::vector<std::pair<int, void *>> callbacks;
    std::deque<Pending> pending;
    std::multimap<double, Message> inbox; // cuando llega
};
struct Lobby {
    int max = 2;
    std::vector<uint64_t> members;
    std::map<std::string, std::string> data;
};
std::map<uint64_t, User> g_users;
std::map<uint64_t, Lobby> g_lobbies;
uint64_t g_me = 0, g_nextLobby = 9000;
int g_invites = 0, g_messagesAlive = 0;
int g_dummy;
int g_delay = 0, g_jitter = 0, g_loss = 0; // ms, ms, %
std::mutex g_messages; // el mod tambien manda desde otro hilo cuando el juego no corre
std::thread::id g_mainThread;
std::map<HMODULE, uint64_t> g_modules; // cada copia del mod es de un usuario
HMODULE ModuleOf(const void *code) {
    HMODULE m = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, static_cast<LPCWSTR>(code), &m);
    return m;
}
double Clock() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

template <typename T> void Put(std::vector<uint8_t> &v, size_t at, T value) { std::memcpy(v.data() + at, &value, sizeof value); }

void PushEnter(uint64_t user, uint64_t lobby, uint32_t response) {
    Pending p{504, std::vector<uint8_t>(24)};
    Put(p.data, 0, lobby);
    Put(p.data, 16, response);
    g_users[user].pending.push_back(p);
}
} // namespace

// --- control desde las pruebas
API void FakeSetUser(uint64_t user) {
    g_me = user;
    g_mainThread = std::this_thread::get_id();
}
API uint64_t FakeLastLobby() { return g_nextLobby - 1; }
API void FakeNet(int delay, int jitter, int loss) { g_delay = delay, g_jitter = jitter, g_loss = loss; }
API int FakeInvites() { return g_invites; }
API int FakeMessagesAlive() { return g_messagesAlive; }
API int FakeMembers(uint64_t lobby) { return g_lobbies.count(lobby) ? static_cast<int>(g_lobbies[lobby].members.size()) : 0; }
API void FakeRestart(uint64_t user) {
    const std::lock_guard<std::mutex> lock(g_messages);
    g_users[user].callbacks.clear();
    g_users[user].pending.clear();
    // Se conserva el buzon para que la prueba incluya paquetes de antes del reinicio.
}
API void FakeAcceptInvite(uint64_t user, uint64_t lobby) {
    Pending p{333, std::vector<uint8_t>(16)};
    Put(p.data, 0, lobby);
    g_users[user].pending.push_back(p);
}
API void FakeRunCallbacks() {
    User &u = g_users[g_me];
    while (!u.pending.empty()) {
        Pending p = u.pending.front();
        u.pending.pop_front();
        for (auto &[id, cb] : u.callbacks)
            if (id == p.id) // como Steam: la segunda funcion de la tabla es Run(void*)
                reinterpret_cast<void (*)(void *, void *)>((*reinterpret_cast<void ***>(cb))[1])(cb, p.data.data());
    }
}

// --- lo que usa el mod
API void SteamAPI_RegisterCallback(void *cb, int id) {
    g_modules[ModuleOf(__builtin_return_address(0))] = g_me;
    g_users[g_me].callbacks.emplace_back(id, cb);
}
API void *SteamAPI_SteamMatchmaking_v009() { return &g_dummy; }
API void *SteamAPI_SteamFriends_v017() { return &g_dummy; }
API void *SteamAPI_SteamUser_v021() { return &g_dummy; }
API void *SteamAPI_SteamApps_v008() { return &g_dummy; }
API void *SteamAPI_SteamNetworkingMessages_SteamAPI_v002() { return &g_dummy; }
API void *SteamAPI_SteamNetworkingUtils_SteamAPI_v004() { return &g_dummy; }
API void SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess(void *) {}
API uint64_t SteamAPI_ISteamMatchmaking_CreateLobby(void *, int, int max) {
    const uint64_t id = g_nextLobby++;
    g_lobbies[id].max = max;
    g_lobbies[id].members.push_back(g_me);
    PushEnter(g_me, id, 1);
    return 1;
}
API uint64_t SteamAPI_ISteamMatchmaking_JoinLobby(void *, uint64_t lobby) {
    auto it = g_lobbies.find(lobby);
    if (it == g_lobbies.end() || it->second.members.empty())
        PushEnter(g_me, lobby, 2);
    else if (static_cast<int>(it->second.members.size()) >= it->second.max)
        PushEnter(g_me, lobby, 4);
    else {
        it->second.members.push_back(g_me);
        PushEnter(g_me, lobby, 1);
    }
    return 1;
}
API void SteamAPI_ISteamMatchmaking_LeaveLobby(void *, uint64_t lobby) { std::erase(g_lobbies[lobby].members, g_me); }
API int SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(void *, uint64_t lobby) { return FakeMembers(lobby); }
API uint64_t SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(void *, uint64_t lobby, int i) { return g_lobbies[lobby].members[i]; }
API uint64_t SteamAPI_ISteamMatchmaking_GetLobbyOwner(void *, uint64_t lobby) { return g_lobbies[lobby].members[0]; }
API bool SteamAPI_ISteamMatchmaking_SetLobbyData(void *, uint64_t lobby, const char *k, const char *v) {
    g_lobbies[lobby].data[k] = v;
    return true;
}
API const char *SteamAPI_ISteamMatchmaking_GetLobbyData(void *, uint64_t lobby, const char *k) { return g_lobbies[lobby].data[k].c_str(); }
API void SteamAPI_ISteamFriends_ActivateGameOverlayInviteDialog(void *, uint64_t) { ++g_invites; }
API const char *SteamAPI_ISteamFriends_GetFriendPersonaName(void *, uint64_t user) {
    return user == 2 ? "{Ami}@go#" : user == 3 ? "Tercero" : user == 4 ? "Cuarto" : "Otro";
}
API uint64_t SteamAPI_ISteamUser_GetSteamID(void *) { return g_me; }
API int SteamAPI_ISteamApps_GetAppBuildId(void *) { return 10929685; }
API int SteamAPI_ISteamNetworkingMessages_SendMessageToUser(void *, const uint8_t *identity, const void *data, uint32_t size, int, int) {
    int type;
    uint64_t to;
    std::memcpy(&type, identity, 4);
    std::memcpy(&to, identity + 8, 8);
    if (type != 16 || !g_users.count(to))
        return 2;
    const auto *b = static_cast<const uint8_t *>(data);
    const std::lock_guard<std::mutex> lock(g_messages);
    const uint64_t from = std::this_thread::get_id() == g_mainThread ? g_me : g_modules[ModuleOf(__builtin_return_address(0))];
    if (g_loss && std::rand() % 100 < g_loss)
        return 1; // Steam no avisa
    const double at = Clock() + g_delay + (g_jitter ? std::rand() % g_jitter : 0);
    g_users[to].inbox.emplace(at, Message{from, std::vector<uint8_t>(b, b + size)});
    return 1;
}
API int SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel(void *, int, uint8_t **out, int max) {
    const std::lock_guard<std::mutex> lock(g_messages);
    auto &inbox = g_users[g_me].inbox;
    int n = 0;
    for (const double now = Clock(); n < max && !inbox.empty() && inbox.begin()->first <= now; ++n) {
        const Message m = inbox.begin()->second;
        inbox.erase(inbox.begin());
        auto *raw = new uint8_t[256 + m.data.size()]{};
        uint8_t *body = raw + 256;
        std::memcpy(body, m.data.data(), m.data.size());
        const int size = static_cast<int>(m.data.size()), type = 16, idSize = 8;
        std::memcpy(raw, &body, 8);
        std::memcpy(raw + 8, &size, 4);
        std::memcpy(raw + 16, &type, 4);
        std::memcpy(raw + 20, &idSize, 4);
        std::memcpy(raw + 24, &m.from, 8);
        out[n] = raw;
        ++g_messagesAlive;
    }
    return n;
}
API bool SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser(void *, const void *) { return true; }
API bool SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser(void *, const void *) { return true; }
API int SteamAPI_ISteamNetworkingMessages_GetSessionConnectionInfo(void *, const void *, void *, uint8_t *realtime) {
    const int state = 3, ping = 42;
    std::memcpy(realtime, &state, 4);
    std::memcpy(realtime + 4, &ping, 4);
    return state;
}
API void SteamAPI_SteamNetworkingMessage_t_Release(uint8_t *m) {
    --g_messagesAlive;
    delete[] m;
}
