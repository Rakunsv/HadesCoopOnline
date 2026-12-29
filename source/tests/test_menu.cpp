// Prueba el boton del menu principal con el motor real de Hades, sin abrir el juego: carga su DLL en este
// proceso, le arma un menu de mentira con botones de verdad y usa el mismo codigo que el mod.
#include "../src/menu.h"

#include <dbghelp.h>

#include <cstdio>
#include <cstdlib>
#include <vector>

namespace {

int g_failed = 0, g_clicks = 0, g_backs = 0;
void Check(bool ok, const char *what) {
    std::printf("%s  %s\n", ok ? "OK   " : "FALLA", what);
    std::fflush(stdout);
    g_failed += !ok;
}

HANDLE g_process;
DWORD64 g_base = 0;
template <typename T> bool Find(T &target, const char *symbol) {
    SYMBOL_INFO_PACKAGE info{};
    info.si.SizeOfStruct = sizeof(SYMBOL_INFO);
    info.si.MaxNameLen = MAX_SYM_NAME;
    if (!SymFromName(g_process, symbol, &info.si)) {
        std::printf("FALTA %s\n", symbol);
        return false;
    }
    target = reinterpret_cast<T>(info.si.Address);
    return true;
}

LONG WINAPI OnCrash(EXCEPTION_POINTERS *e) {
    // Donde, con los nombres del motor: el lugar exacto y lo que parece haberlo llamado.
    std::printf("FALLA  se cerro de golpe: %lX\n", e->ExceptionRecord->ExceptionCode);
    const auto show = [](DWORD64 at) {
        SYMBOL_INFO_PACKAGE info{};
        info.si.SizeOfStruct = sizeof(SYMBOL_INFO);
        info.si.MaxNameLen = MAX_SYM_NAME;
        DWORD64 offset = 0;
        if (at >= g_base && at < g_base + 0x2000000 && SymFromAddr(g_process, at, &offset, &info.si))
            std::printf("    %s+0x%llX\n", info.si.Name, offset);
    };
    show(reinterpret_cast<DWORD64>(e->ExceptionRecord->ExceptionAddress));
    const auto *stack = reinterpret_cast<const DWORD64 *>(e->ContextRecord->Rsp);
    for (int i = 0; i < 120; ++i)
        show(stack[i]);
    std::fflush(stdout);
    TerminateProcess(GetCurrentProcess(), 3);
    return EXCEPTION_EXECUTE_HANDLER;
}

void *g_top = nullptr;
int g_updates = 0, g_languages = 0;

} // namespace

int main(int argc, char **argv) {
    if (argc != 3) {
        std::printf("uso: test_menu <carpeta x64 o x64Vk> <motor.dll>\n");
        return 2;
    }
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    SetUnhandledExceptionFilter(OnCrash);
    const std::string dll = std::string(argv[1]) + "\\" + argv[2];
    HMODULE engine = LoadLibraryExA(dll.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!engine) {
        std::printf("No se pudo cargar %s (%lu)\n", dll.c_str(), GetLastError());
        return 2;
    }
    SetUnhandledExceptionFilter(OnCrash);
    g_base = reinterpret_cast<DWORD64>(engine);
    g_process = GetCurrentProcess();
    SymSetOptions(SYMOPT_DEFERRED_LOADS);
    if (!SymInitialize(g_process, argv[1], FALSE) ||
        !SymLoadModuleEx(g_process, nullptr, dll.c_str(), nullptr, reinterpret_cast<DWORD64>(engine), 0, nullptr, 0)) {
        std::printf("No se pudieron leer los nombres (%lu)\n", GetLastError());
        return 2;
    }
    hco::MenuEngine e{};
    bool ok = true;
#define HCO_MENU(field, symbol) ok = Find(e.field, symbol) && ok
#include "../src/symbols_menu.inc"
#undef HCO_MENU
    Check(ok, "estan todas las funciones");
    if (!ok)
        return 1;

    // Sin el juego abierto no hay letras cargadas: se le da una vacia.
    uint8_t *getFont = nullptr;
    alignas(16) static uint8_t font[0x4000];
    DWORD before;
    if (Find(getFont, "sgg::Fonts::SubSystem::GetFont") && VirtualProtect(getFont, 16, PAGE_EXECUTE_READWRITE, &before)) {
        const uint8_t code[] = {0x48, 0xB8, 0, 0, 0, 0, 0, 0, 0, 0, 0xC3}; // mov rax, font; ret
        const void *address = font;
        std::memcpy(getFont, code, sizeof code);
        std::memcpy(getFont + 2, &address, sizeof address);
    }

    using M = hco::MainMenu;
    // Lo que no es de los botones se reemplaza: aqui no hay juego.
    e.MainMenu_Update = [](void *, float, void *) { ++g_updates; };
    e.MainMenu_OnLanguageChanged = [](void *) { ++g_languages; };
    e.GetTopMenuScreen = [](void *, bool) { return g_top; };
    std::vector<void *> table(e.MainMenu_vftable, e.MainMenu_vftable + 26);
    void *realUpdate = nullptr;
    Find(realUpdate, "sgg::MainMenuScreen::Update");
    Check(table[3] == realUpdate, "la tabla del menu tiene su Update en el lugar esperado");
    for (void *&slot : table)
        slot = nullptr;
    table[3] = reinterpret_cast<void *>(e.MainMenu_Update);
    table[23] = reinterpret_cast<void *>(e.MainMenu_OnLanguageChanged);
    e.MainMenu_vftable = table.data();

    alignas(16) static uint8_t menu[0x588], manager[0x1D0];
    M::At<void *>(menu, M::kScreenManager) = manager;
    auto *components = menu + M::kComponents;
    auto newButton = [&](hco::MenuPoint at) {
        void *b = (*e.aligned_malloc)(M::kButtonSize, 8);
        std::memset(b, 0xCD, M::kButtonSize); // memoria sucia, como la del juego
        e.Button_ctor(b, menu);
        e.Button_SetLocation(b, &at);
        e.Vector_push(components, &b);
        return b;
    };
    void *play = newButton({120, 520}), *exit = newButton({120, 800}), *last = newButton({0, 0});
    Check(true, "el motor crea sus botones en este proceso");
    void *text = (*e.aligned_malloc)(M::kTextBoxSize, 8);
    std::memset(text, 0xCD, M::kTextBoxSize);
    const hco::MenuPoint zero{0, 0};
    e.TextBox_ctor(text, &zero);
    e.Vector_push(components, &text);
    M::At<void *>(menu, M::kPlayButton) = play;
    M::At<void *>(menu, M::kExitButton) = exit;


    M mine;
    Check(mine.Install(e, [] { ++g_clicks; }, [] { ++g_backs; }), "se cambian las dos funciones del menu");
    using Update = void (*)(void *, float, void *);
    auto frame = [&] { reinterpret_cast<Update>(table[3])(menu, 0.016f, nullptr); };
    g_top = menu;
    frame();
    Check(g_updates == 1 && !mine.Button(), "sin textos no agrega nada, y el menu sigue funcionando");
    mine.SetTexts("Jugar online", "Hades Co-op Online 0.0.0");
    frame();
    void *button = mine.Button(), *corner = mine.Corner();
    Check(button && corner, "agrega el boton y la version");
    if (!button || !corner)
        return 1;
    void **begin = M::At<void **>(components, 0), **end = M::At<void **>(components, 8);
    Check(end - begin == 6 && begin[0] == play && begin[1] == button && begin[2] == corner && begin[3] == exit &&
              begin[4] == last && begin[5] == text,
          "quedan justo antes que el boton de salir, y no se pierde ninguno");
    const auto at = [](void *c) { return M::At<hco::MenuPoint>(c, M::kLocation); };
    Check(at(button).x == 120 && at(button).y == 800 && at(exit).y == 885 && at(corner).x == 120 && at(corner).y == 1036, "cada uno en su lugar");
    Check(M::At<void *>(button, 0x840) == menu + M::kContainer && M::At<void *>(corner, 0x840) == menu + M::kContainer,
          "pertenecen al menu");
    struct EngineText { // eastl::string: hasta 23 letras van adentro, y el ultimo byte dice cuantas faltan
        union {
            struct { const char *begin; uint64_t size, capacity; } heap;
            char inside[24];
        };
    };
    void (*getText)(void *box, EngineText *out) = nullptr;
    Find(getText, "sgg::GUIComponentTextBox::GetText");
    const auto textOf = [&](void *box) {
        EngineText t{};
        getText(box, &t);
        return t.inside[23] & 0x80 ? std::string(t.heap.begin, t.heap.size) : std::string(t.inside);
    };
    const std::string shown = textOf(M::At<void *>(button, 0xA40)), version = textOf(corner);
    std::printf("       \"%s\" y \"%s\"\n", shown.c_str(), version.c_str());
    Check(shown == "Jugar online" && version == "Hades Co-op Online 0.0.0", "dicen lo que tienen que decir");
    frame();
    frame();
    Check(mine.Button() == button && M::At<void **>(components, 8) - M::At<void **>(components, 0) == 6, "no se repite en cada cuadro");
    reinterpret_cast<void (*)(void *)>(table[23])(menu);
    Check(g_languages == 1, "cambiar el idioma llama al juego y vuelve a poner los textos");

    // Lo que hace el juego al apretarlo: recorre la lista y llama a cada una.
    struct Callback {
        void *storage[2];
        void *manager;
        void (*invoke)(const void *);
    };
    auto **calls = &M::At<Callback *>(button, M::kOnActivated);
    for (Callback *c = calls[0]; c != calls[1]; ++c)
        c->invoke(c);
    Check(g_clicks == 1, "apretarlo avisa una vez");
    g_top = manager;
    frame();
    Check(g_backs == 0, "con otra pantalla encima espera");
    g_top = menu;
    frame();
    frame();
    Check(g_backs == 1, "al volver sin jugar avisa una vez");

    // El juego destruye el menu al entrar a la partida: los libera con sus propias funciones.
    using Destroy = void *(*)(void *, unsigned);
    for (void *c : {button, corner, exit, play, last, text}) {
        void **own = M::At<void **>(c, 0);
        reinterpret_cast<Destroy>(own[48])(c, 0);
    }
    Check(true, "el juego los puede destruir");
    M::At<void *>(components, 0) = M::At<void *>(components, 8) = nullptr;

    // Otro menu distinto al esperado: no se toca.
    alignas(16) static uint8_t strange[0x588];
    M::At<void *>(strange, M::kScreenManager) = manager;
    reinterpret_cast<Update>(table[3])(strange, 0.016f, nullptr);
    Check(mine.Button() == button, "un menu que no reconoce lo deja como esta");

    std::printf(g_failed ? "%d FALLAN\n" : "TODO BIEN\n", g_failed);
    std::fflush(stdout);
    TerminateProcess(GetCurrentProcess(), g_failed ? 1 : 0); // sin los cierres del motor
}
