// Hades co-op online. Licencia MIT.
// Los movimientos de Zagreo son videos Bink que el motor decodifica en memoria y despues sube a la placa. Entre una cosa
// y la otra se le baja la opacidad a su sombra (shadow.h), para que el contorno no la rodee. Se cambian cuatro punteros
// de la tabla de importaciones del motor; ningun archivo del juego se toca. Es igual en DirectX y en Vulkan.
#pragma once

#include "shadow.h"

#include <windows.h>

#include <atomic>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace hco {

class Movies {
public:
    // Hay algun contorno en pantalla.
    inline static std::atomic<bool> on{false};
    inline static std::atomic<int> frames{0}; // cuantos cuadros se cambiaron

    static bool Install() {
        for (const char *name : {"EngineWin64s.dll", "EngineWin64sv.dll"})
            if (HMODULE engine = GetModuleHandleA(name))
                return ReadSizes(engine) && Hook(engine, "BinkClose", Close, s_close) && Hook(engine, "BinkGoto", Goto, s_goto) &&
                       Hook(engine, "BinkDoFrame", DoFrame, s_doFrame) && Hook(engine, "BinkOpen", Open, s_open);
        return false;
    }

private:
    // Lo que hace falta de bink.h: igual en los .pdb de las dos versiones del motor.
    struct Plane {
        uint8_t *buffer;
        int32_t allocate;
        uint32_t pitch;
    };
    struct Buffers {
        int32_t total;
        uint32_t width, height, colorWidth, colorHeight, frame;
        struct {
            Plane y, cr, cb, a, h;
        } frames[3];
    };
    struct Bink {
        uint32_t width, height;
        uint8_t other[0xA8];
        Buffers *buffers;
    };
    static_assert(offsetof(Bink, buffers) == 0xB0 && sizeof(Plane) == 16 && offsetof(Buffers, frames) == 0x18);
    static constexpr uint32_t kLargest = 600 * 1024; // las escenas a pantalla completa no llevan contorno

    // Lo cambiado en los cuadros de un video. El proximo cuadro se calcula a partir de estos: antes hay que devolverlo.
    using Changes = std::vector<std::pair<uint8_t *, uint8_t>>;

    using OpenFn = Bink *(__stdcall *)(const char *, uint32_t);
    using CloseFn = void(__stdcall *)(Bink *);
    using GotoFn = void(__stdcall *)(Bink *, uint32_t, int32_t);
    using DoFrameFn = int32_t(__stdcall *)(Bink *);
    inline static OpenFn s_open = nullptr;
    inline static CloseFn s_close = nullptr;
    inline static GotoFn s_goto = nullptr;
    inline static DoFrameFn s_doFrame = nullptr;
    inline static std::mutex s_lock;
    inline static std::unordered_map<Bink *, std::shared_ptr<Changes>> s_heroes;

    // El motor abre casi todos los videos ya leidos en memoria, sin nombre: se los reconoce por su tamano exacto.
    static constexpr uint32_t kFromMemory = 0x04000000, kFromHandle = 0x00800000;
    inline static std::unordered_set<uint32_t> s_sizes;

    static bool IsHeroName(const std::string &name) {
        return name.find("Zagreus") != std::string::npos && name.find("VFX") == std::string::npos &&
               name.find("Mask") == std::string::npos && name.find("Fullscreen") == std::string::npos;
    }

    static bool ReadSizes(HMODULE engine) {
        char path[MAX_PATH];
        const DWORD length = GetModuleFileNameA(engine, path, sizeof path);
        if (!length || length >= sizeof path)
            return false;
        std::string folder(path, length);
        for (int up = 0; up < 2; ++up)
            folder.resize(folder.find_last_of("\\/") == std::string::npos ? 0 : folder.find_last_of("\\/"));
        for (const char *movies : {"\\Content\\Movies\\", "\\Content\\Movies\\720p\\"}) { // segun la resolucion
            WIN32_FIND_DATAA file;
            const HANDLE all = FindFirstFileA((folder + movies + "Zagreus*.bik").c_str(), &file);
            if (all == INVALID_HANDLE_VALUE)
                continue;
            do // "*.bik" tambien encuentra los .bik_atlas
                if (IsHeroName(file.cFileName) && file.nFileSizeHigh == 0 && std::string(file.cFileName).ends_with(".bik"))
                    s_sizes.insert(file.nFileSizeLow);
            while (FindNextFileA(all, &file));
            FindClose(all);
        }
        return !s_sizes.empty();
    }

    static bool IsHero(const char *name, uint32_t flags) {
        if (!name || (flags & kFromHandle))
            return false;
        if (!(flags & kFromMemory))
            return IsHeroName(name);
        uint32_t size; // "KB2j" y el tamano del archivo sin estos ocho bytes
        std::memcpy(&size, name + 4, sizeof size);
        return std::memcmp(name, "KB2", 3) == 0 && s_sizes.count(size + 8) != 0;
    }



    static void Restore(Changes &changes) {
        for (const auto &[at, value] : changes)
            *at = value;
        changes.clear();
    }

    static Bink *__stdcall Open(const char *name, uint32_t flags) {
        Bink *bink = s_open(name, flags);
        if (bink) {
            const std::lock_guard<std::mutex> lock(s_lock);
            if (IsHero(name, flags))
                s_heroes[bink] = std::make_shared<Changes>();
            else
                s_heroes.erase(bink);
        }
        return bink;
    }

    static void __stdcall Close(Bink *bink) {
        const std::lock_guard<std::mutex> lock(s_lock);
        s_heroes.erase(bink);
        s_close(bink);
    }

    static void __stdcall Goto(Bink *bink, uint32_t frame, int32_t flags) {
        const std::lock_guard<std::mutex> lock(s_lock);
        const auto it = s_heroes.find(bink);
        if (it != s_heroes.end())
            Restore(*it->second);
        s_goto(bink, frame, flags);
    }

    static int32_t __stdcall DoFrame(Bink *bink) {
        const std::lock_guard<std::mutex> lock(s_lock);
        const auto it = s_heroes.find(bink);
        if (it != s_heroes.end())
            Restore(*it->second);
        const int32_t result = s_doFrame(bink);
        if (it != s_heroes.end() && on)
            Fade(*bink, *it->second);
        return result;
    }

    static void Fade(const Bink &bink, Changes &changes) {
        const Buffers *all = bink.buffers;
        if (!all || !bink.width || !bink.height || all->total < 1 || all->total > 3 ||
            all->frame >= static_cast<uint32_t>(all->total) || uint64_t(bink.width) * bink.height > kLargest || bink.width > all->width || bink.height > all->height)
            return;
        const Plane &y = all->frames[all->frame].y, &a = all->frames[all->frame].a;
        if (!y.buffer || !a.buffer || y.pitch < bink.width || a.pitch < bink.width)
            return;
        thread_local ShadowFinder finder;
        const auto &found = finder.Find(a.buffer, a.pitch, y.buffer, y.pitch, bink.width, bink.height);
        changes.reserve(found.size());
        for (const int at : found) {
            uint8_t *point = a.buffer + at / bink.width * a.pitch + at % bink.width;
            changes.emplace_back(point, *point);
            *point = Faded(*point);
        }
        if (!found.empty())
            ++frames;
    }

    template <typename T> static bool Hook(HMODULE module, const char *name, T replacement, T &original) {
        auto *base = reinterpret_cast<uint8_t *>(module);
        const auto *nt = reinterpret_cast<IMAGE_NT_HEADERS *>(base + reinterpret_cast<IMAGE_DOS_HEADER *>(base)->e_lfanew);
        const auto &table = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
        if (!table.VirtualAddress)
            return false;
        for (auto *dll = reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR *>(base + table.VirtualAddress); dll->Name; ++dll) {
            if (_stricmp(reinterpret_cast<const char *>(base + dll->Name), "bink2w64.dll") != 0 || !dll->OriginalFirstThunk)
                continue;
            auto *names = reinterpret_cast<IMAGE_THUNK_DATA *>(base + dll->OriginalFirstThunk);
            auto *slots = reinterpret_cast<IMAGE_THUNK_DATA *>(base + dll->FirstThunk);
            for (; names->u1.AddressOfData; ++names, ++slots) {
                if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal) ||
                    std::strcmp(reinterpret_cast<IMAGE_IMPORT_BY_NAME *>(base + names->u1.AddressOfData)->Name, name) != 0)
                    continue;
                DWORD before;
                auto **slot = reinterpret_cast<void **>(&slots->u1.Function);
                if (!VirtualProtect(slot, sizeof *slot, PAGE_READWRITE, &before))
                    return false;
                original = reinterpret_cast<T>(*slot);
                InterlockedExchangePointer(slot, reinterpret_cast<void *>(replacement));
                VirtualProtect(slot, sizeof *slot, before, &before);
                return true;
            }
        }
        return false;
    }
};

} // namespace hco
