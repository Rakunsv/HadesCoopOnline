// Acceso de las pruebas al Steam simulado (build\steam_api64.dll).
#pragma once

#include <windows.h>

#include <cstdint>

struct FakeSteam {
    HMODULE dll = nullptr;
    void (*SetUser)(uint64_t) = nullptr;
    uint64_t (*LastLobby)() = nullptr;
    void (*Net)(int, int, int) = nullptr; // demora y variacion en ms, y % de perdida
    int (*Invites)() = nullptr;
    int (*MessagesAlive)() = nullptr;
    int (*Members)(uint64_t) = nullptr;
    void (*AcceptInvite)(uint64_t, uint64_t) = nullptr;
    void (*RunCallbacks)() = nullptr;
    void (*Restart)(uint64_t) = nullptr;

    bool Load(const char *path) {
        dll = LoadLibraryA(path);
        if (!dll)
            return false;
        auto get = [&](auto &f, const char *name) {
            f = reinterpret_cast<std::remove_reference_t<decltype(f)>>(reinterpret_cast<void *>(GetProcAddress(dll, name)));
            return f != nullptr;
        };
        return get(SetUser, "FakeSetUser") && get(LastLobby, "FakeLastLobby") && get(Invites, "FakeInvites") && get(Net, "FakeNet") &&
               get(MessagesAlive, "FakeMessagesAlive") && get(Members, "FakeMembers") &&
               get(AcceptInvite, "FakeAcceptInvite") && get(RunCallbacks, "FakeRunCallbacks") && get(Restart, "FakeRestart");
    }
};

inline FakeSteam g_fake;
inline void *FakeLookup(const char *name) { return reinterpret_cast<void *>(GetProcAddress(g_fake.dll, name)); }
