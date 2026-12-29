// Prueba la sala, la invitacion y los mensajes con varios usuarios en un Steam simulado.
#include "../src/steam_net.h"
#include "fake_steam_client.h"

#include <cstdio>

using hco::NetState;
using hco::SteamNet;

static int g_failed = 0;
static void Check(bool ok, const char *what) {
    std::printf("%s  %s\n", ok ? "OK   " : "FALLO", what);
    g_failed += !ok;
}

static double g_now = 1000;
static const char *g_missing = nullptr;
static void *Lookup(const char *name) { return g_missing && !std::strcmp(name, g_missing) ? nullptr : FakeLookup(name); }

struct Player {
    uint64_t id;
    SteamNet net;
    int received = 0;
    std::string last;            // lo ultimo que llego, de quien sea
    std::string from[hco::kMaxFriends]; // lo ultimo que llego de cada lugar

    explicit Player(uint64_t user) : id(user) {
        g_fake.SetUser(id);
        net.Init(Lookup, nullptr);
    }
    template <typename F> auto As(F f) {
        g_fake.SetUser(id);
        return f(net);
    }
    void Step(bool send) {
        g_fake.SetUser(id);
        g_fake.RunCallbacks();
        net.Pump(g_now);
        if (send) {
            const std::string text = "hola de " + std::to_string(id);
            for (int i = 0; i < hco::kMaxFriends; ++i)
                net.Send(i, text.data(), text.size());
        }
        net.Receive(g_now, [&](int peer, const uint8_t *d, size_t n) {
            ++received;
            last.assign(reinterpret_cast<const char *>(d), n);
            from[peer] = last;
        });
    }
    // En que lugar esta ese usuario, o -1.
    int Slot(uint64_t user) {
        return As([&](SteamNet &n) {
            hco::FriendStatus s;
            for (int i = 0; i < hco::kMaxFriends; ++i)
                if (n.Friend(i, s) && s.account == user)
                    return i;
            return -1;
        });
    }
    bool Sees(uint64_t user) {
        const int i = Slot(user);
        hco::FriendStatus s;
        return i >= 0 && As([&](SteamNet &n) { return n.Friend(i, s); }) && s.connected && from[i] == "hola de " + std::to_string(user);
    }
    int Order() {
        return As([](SteamNet &n) { return n.Status().order; });
    }
    NetState State() {
        return As([](SteamNet &n) { return n.Status().state; });
    }
};

static void Run(double ms, std::initializer_list<Player *> players, bool send = true) {
    for (const double end = g_now + ms; g_now < end; g_now += 16)
        for (Player *p : players)
            p->Step(send);
}

int main(int argc, char **argv) {
    if (argc != 2 || !g_fake.Load(argv[1])) {
        std::printf("No se pudo cargar el Steam simulado\n");
        return 1;
    }
    {
        g_missing = "SteamAPI_ISteamMatchmaking_JoinLobby";
        SteamNet incomplete;
        g_fake.SetUser(50);
        Check(!incomplete.Init(Lookup, nullptr) && !incomplete.Host(0), "sin una funcion de Steam no se activa");
        g_missing = nullptr;
    }

    // Se dejan vivos hasta el final, igual que en el juego.
    auto &a = *new Player(1), &b = *new Player(2), &c = *new Player(3);
    Check(a.State() == NetState::Off, "empieza sin sala");

    a.As([](SteamNet &n) { return n.Host(g_now) && n.Host(g_now); }); // F8 dos veces seguidas
    const uint64_t lobby = g_fake.LastLobby();
    Check(lobby == 9000, "apretar F8 dos veces no crea dos salas");
    Run(100, {&a});
    Check(a.State() == NetState::Waiting && g_fake.Invites() == 1, "sala lista y se abre el cuadro de invitar");
    a.As([](SteamNet &n) { return n.Host(g_now); });
    Check(g_fake.Invites() == 2 && g_fake.LastLobby() == lobby, "F8 de nuevo solo vuelve a invitar");

    g_fake.AcceptInvite(2, lobby); // el amigo acepta desde Steam
    Run(1200, {&a, &b});
    Check(a.State() == NetState::Connected && b.State() == NetState::Connected, "el amigo acepta y quedan conectados");
    Check(a.last == "hola de 2" && b.last == "hola de 1" && a.received > 20, "los datos llegan en los dos sentidos");
    hco::FriendStatus friendOfA;
    Check(a.As([&](SteamNet &n) { return n.Status().host && n.Friend(0, friendOfA) && !n.Friend(1, friendOfA) && n.Friend(0, friendOfA); }) &&
              friendOfA.connected && friendOfA.pingMs == 42 && friendOfA.name == "{Ami}@go#" && friendOfA.account == 2,
          "se ven nombre y ping");
    const int invites = g_fake.Invites();
    Check(b.As([](SteamNet &n) { return n.Host(g_now); }) && b.State() == NetState::Connected && g_fake.Invites() == invites + 1 &&
              g_fake.LastLobby() == lobby,
          "el invitado tambien puede invitar, a la misma sala");

    // Un desconocido no puede entrar ni enviar datos.
    const uint32_t strangers = a.net.Strangers();
    g_fake.SetUser(3);
    uint8_t identity[136]{};
    const int type = 16;
    const uint64_t target = 1;
    std::memcpy(identity, &type, 4), std::memcpy(identity + 8, &target, 8);
    using SendFn = int (*)(void *, const void *, const void *, uint32_t, int, int);
    reinterpret_cast<SendFn>(FakeLookup("SteamAPI_ISteamNetworkingMessages_SendMessageToUser"))(nullptr, identity, "malo", 4, 1, 7);
    Run(100, {&a, &b});
    Check(a.net.Strangers() == strangers + 1 && a.last == "hola de 2", "se ignoran los datos de un desconocido");

    Run(15000, {&a});
    Check(a.State() == NetState::Connected, "una carga larga no cuenta como desconexion");
    Run(6000, {&a});
    Check(a.State() == NetState::Linking, "avisa si el amigo deja de responder");
    const auto expired = a.net.PeerEpoch(0);
    // El saludo de ambos lados y la siguiente consulta de miembros (500 ms).
    Run(1500, {&a, &b});
    Check(a.State() == NetState::Connected && b.State() == NetState::Connected && a.net.PeerEpoch(0) >= expired,
          "se recupera solo cuando vuelve");
    const auto afterSilence = a.net.PeerEpoch(0);
    Check(afterSilence != 0, "una sesion recuperada vuelve a tener generacion");

    const uint32_t epoch = a.net.PeerEpoch(0);
    b.As([](SteamNet &n) { return n.Leave(), 0; });
    Run(1000, {&a, &b});
    Check(a.State() == NetState::Waiting && b.State() == NetState::Off, "el amigo sale y se lo puede invitar otra vez");
    g_now += 60000; // acepta otra invitacion mucho despues: no debe contarse como demora
    g_fake.AcceptInvite(2, lobby);
    Run(1200, {&a, &b});
    Check(b.State() == NetState::Connected && a.net.PeerEpoch(0) != epoch, "vuelve a entrar un minuto despues");

    // Entran el tercero y el cuarto.
    auto &d = *new Player(4), &e = *new Player(5);
    c.As([&](SteamNet &n) { return n.Join(lobby, g_now); });
    Run(1200, {&a, &b, &c});
    Check(a.Sees(2) && a.Sees(3) && b.Sees(1) && b.Sees(3) && c.Sees(1) && c.Sees(2), "de a tres, todos hablan con todos");
    Check(a.Slot(2) == 0 && a.Slot(3) == 1, "el que ya estaba conserva su lugar");
    d.As([&](SteamNet &n) { return n.Join(lobby, g_now); });
    Run(1200, {&a, &b, &c, &d});
    bool all = true;
    for (Player *p : {&a, &b, &c, &d})
        for (const uint64_t other : {1, 2, 3, 4})
            all = all && (other == p->id || p->Sees(other));
    Check(all, "de a cuatro, todos hablan con todos");
    Check(a.Order() == 0 && b.Order() == 1 && c.Order() == 2 && d.Order() == 3, "todos arman la misma lista");
    e.As([&](SteamNet &n) { return n.Join(lobby, g_now); });
    Run(100, {&a, &b, &c, &d, &e});
    Check(e.State() == NetState::Error && g_fake.Members(lobby) == 4, "sala llena: el quinto no entra");
    Check(!a.As([](SteamNet &n) { return n.Host(g_now); }), "sala llena: no se puede invitar a mas");
    b.As([](SteamNet &n) { return n.Leave(), 0; });
    Run(1200, {&a, &c, &d});
    Check(a.State() == NetState::Connected && a.Slot(2) == -1 && a.Slot(3) == 1 && a.Slot(4) == 2 && a.Sees(3) && a.Sees(4),
          "si sale uno, los demas siguen en su lugar");
    a.As([](SteamNet &n) { return n.Leave(), 0; });
    Run(1200, {&c, &d});
    Check(c.State() == NetState::Connected && d.State() == NetState::Connected && c.Sees(4) && d.Sees(3) &&
              c.As([](SteamNet &n) { return n.Status().host; }) && c.Order() == 0 && d.Order() == 1,
          "si sale el que invito, la partida sigue con otro anfitrion");
    b.As([&](SteamNet &n) { return n.Join(lobby, g_now); });
    Run(1200, {&b, &c, &d});
    Check(b.Sees(3) && b.Sees(4), "y se puede volver a entrar");
    c.As([](SteamNet &n) { return n.Leave(), 0; });
    d.As([](SteamNet &n) { return n.Leave(), 0; });
    Run(1200, {&b});
    b.As([](SteamNet &n) { return n.Leave(), 0; });
    Check(g_fake.Members(lobby) == 0, "la sala queda vacia");

    a.As([](SteamNet &n) { return n.Host(g_now); });
    Run(100, {&a});
    g_fake.AcceptInvite(2, g_fake.LastLobby());
    Run(1200, {&a, &b});
    a.As([](SteamNet &n) { return n.Leave(), 0; });
    Run(1000, {&a, &b});
    Check(b.State() == NetState::Error && g_fake.Members(lobby) == 0, "si el anfitrion cierra, el invitado sale");

    a.As([](SteamNet &n) { return n.Host(g_now); });
    Run(100, {&a});
    const uint64_t second = g_fake.LastLobby();
    using SetData = bool (*)(void *, uint64_t, const char *, const char *);
    reinterpret_cast<SetData>(FakeLookup("SteamAPI_ISteamMatchmaking_SetLobbyData"))(nullptr, second, "hco", "999");
    b.As([&](SteamNet &n) { return n.Join(second, g_now); });
    Run(100, {&a, &b});
    Check(b.State() == NetState::Error && g_fake.Members(second) == 1, "con otra version del mod no se conecta");

    c.As([](SteamNet &n) { return n.Leave(), n.Host(g_now); });
    const uint64_t third = g_fake.LastLobby();
    for (int i = 0; i < 2; ++i, g_now += 16000) // Steam no contesta
        c.As([](SteamNet &n) { return n.Pump(g_now), 0; });
    Check(c.State() == NetState::Error, "si Steam no responde, avisa");
    Run(100, {&c});
    Check(g_fake.Members(third) == 0, "una sala que llego tarde no queda abierta");

    const auto parse = SteamNet::LobbyFromCommandLine;
    Check(parse("Hades.exe +connect_lobby 109775241") == 109775241 && parse("\"C:\\a b\\Hades.exe\" \"+connect_lobby\" \"77\"") == 77 &&
              parse("Hades.exe") == 0 && parse("+connect_lobby") == 0 && parse("+connect_lobby abc") == 0 &&
              parse("+connect_lobbyx 5") == 0 && parse(nullptr) == 0,
          "lee la invitacion con el juego cerrado");
    Check(g_fake.MessagesAlive() == 0, "no quedan mensajes sin liberar");

    std::printf(g_failed ? "\n%d FALLOS\n" : "\nTODO BIEN\n", g_failed);
    return g_failed ? 1 : 0;
}
