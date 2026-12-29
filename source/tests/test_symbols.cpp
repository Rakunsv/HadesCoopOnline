// Comprueba, sin abrir Hades, que existen todas las funciones que usa la DLL.
// Busca los nombres igual que HadesModLoader. Solo lee los archivos del juego.
#include <windows.h>

#include <dbghelp.h>

#include <cstdio>
#include <string>

int main(int argc, char **argv) {
    if (argc != 3) {
        std::printf("uso: test_symbols <carpeta x64 o x64Vk> <motor.dll>\n");
        return 2;
    }
    const HANDLE process = GetCurrentProcess();
    const std::string dll = std::string(argv[1]) + "\\" + argv[2];
    SymSetOptions(SYMOPT_DEFERRED_LOADS);
    if (!SymInitialize(process, argv[1], FALSE) ||
        !SymLoadModuleEx(process, nullptr, dll.c_str(), nullptr, 0x180000000ull, 0, nullptr, 0)) {
        std::printf("No se pudo abrir %s (%lu)\n", dll.c_str(), GetLastError());
        return 2;
    }
    int missing = 0;
    auto check = [&](const char *symbol) {
        SYMBOL_INFO_PACKAGE info{};
        info.si.SizeOfStruct = sizeof(SYMBOL_INFO);
        info.si.MaxNameLen = MAX_SYM_NAME;
        const bool found = SymFromName(process, symbol, &info.si) != 0;
        std::printf("%s  %-62s %llX\n", found ? "OK   " : "FALTA", symbol, info.si.Address);
        missing += !found;
    };
#define HCO_RESOLVE(field, symbol) check(symbol)
#define HCO_OPTIONAL HCO_RESOLVE
#define HCO_PLAYERS HCO_RESOLVE
#define HCO_MENU HCO_RESOLVE
#include "../src/symbols.inc"
#include "../src/symbols_menu.inc"
#undef HCO_MENU
#undef HCO_PLAYERS
#undef HCO_OPTIONAL
#undef HCO_RESOLVE
    SymCleanup(process);
    std::printf(missing ? "%d FALTAN\n" : "TODO BIEN\n", missing);
    return missing ? 1 : 0;
}
