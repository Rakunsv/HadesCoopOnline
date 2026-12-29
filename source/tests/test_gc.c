// test_gc HeroContext.lua : la limpieza de memoria de Lua 5.2.2 con la tabla del mod base que tiene corrutinas como
// claves debiles. En la 0.7.0 el juego se cerraba solo: una clave sin valor quedaba apuntando a una
// corrutina ya liberada. Aca cada corrutina vive en su propia pagina y al liberarla la pagina desaparece: leerla despues
// corta la prueba en el acto. En el juego pasa solo de a ratos.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

static long cleanups, created, released, frame;
static const char *current = "";
static void *pages[1 << 16]; // cada pagina empieza en un multiplo de 64 KB

static void *Alloc(void *ud, void *p, size_t old, size_t size) {
    (void)ud;
    if (!p && old == LUA_TTHREAD && size) {
        char *page = VirtualAlloc(NULL, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        pages[((size_t)page >> 16) & 0xFFFF] = page;
        created++;
        return page;
    }
    if (p && !size && pages[((size_t)p >> 16) & 0xFFFF] == p) {
        pages[((size_t)p >> 16) & 0xFFFF] = NULL;
        VirtualFree(p, 0, MEM_RELEASE);
        released++;
        return NULL;
    }
    if (!size) { free(p); return NULL; }
    return realloc(p, size);
}

static LONG WINAPI Broken(EXCEPTION_POINTERS *e) {
    printf("FALLA  %s: el juego se cerraria (lee %p, ya liberado; cuadro %ld, limpieza %ld)\n", current,
        (void *)e->ExceptionRecord->ExceptionInformation[1], frame, cleanups);
    fflush(stdout);
    ExitProcess(3);
}

// El personaje se marca antes que la tabla, como en el juego, donde esta en muchos lados; el resto de la memoria hace que
// cada limpieza dure muchos cuadros. Pocas corrutinas: con muchas, la tabla se rearma y descarta sola las claves rotas.
static const char *SETUP =
    "me = {} debug.setmetatable(0, me)\n"
    "for k = 1, 40 do local big = {} for i = 1, 1500 do big[i] = { i } end _G['KEEP' .. k] = big end\n"
    "local waiting = {}\n"
    "local function Work() coroutine.yield() end\n"
    "function Frame(n) if n % 20 ~= 0 then return end\n"
    "  for i = 1, 3 do Before(n, i) local co = coroutine.create(Work) coroutine.resume(co) waiting[#waiting + 1] = co end\n"
    "  while #waiting > 3 do coroutine.resume(table.remove(waiting, 1)) end end\n"
    "function Before() end\n";
static const char *HERO = "Hero = dofile(HERO_FILE)\n";
static const struct { const char *name, *code; } CASES[] = {
    { "sin personaje", "" },
    { "con personaje", "Hero.SetDefaultHero(me)" },
    { "unas con personaje y otras sin", "function Before(n, i) Hero.SetDefaultHero(i == 1 and me or nil) end" },
    { "el personaje aparece y desaparece", "function Before(n) Hero.SetDefaultHero(n % 3000 > 1500 and me or nil) end" },
};

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    setvbuf(stdout, NULL, _IONBF, 0);
    SetUnhandledExceptionFilter(Broken);
    for (int i = 0; i < (int)(sizeof CASES / sizeof CASES[0]); i++) {
        current = CASES[i].name;
        cleanups = created = released = 0;
        lua_State *L = lua_newstate(Alloc, NULL);
        luaL_openlibs(L);
        lua_gc(L, LUA_GCSTOP, 0);
        lua_pushstring(L, argv[1]); lua_setglobal(L, "HERO_FILE");
        if (luaL_dostring(L, SETUP) || luaL_dostring(L, HERO) || luaL_dostring(L, CASES[i].code)) {
            printf("FALLA  %s: %s\n", current, lua_tostring(L, -1));
            return 1;
        }
        for (frame = 1; frame <= 40000; frame++) {
            lua_getglobal(L, "Frame");
            lua_pushinteger(L, frame);
            if (lua_pcall(L, 1, 0, 0)) { printf("FALLA  %s: %s\n", current, lua_tostring(L, -1)); return 1; }
            cleanups += lua_gc(L, LUA_GCSTEP, 20);
        }
        if (cleanups < 50 || released < created * 9 / 10) {
            printf("FALLA  %s: la prueba no limpio bastante (%ld limpiezas, %ld de %ld liberadas)\n", current, cleanups, released, created);
            return 1;
        }
        printf("OK     %s: %ld limpiezas, %ld corrutinas liberadas\n", current, cleanups, released);
        lua_close(L);
    }
    printf("\nTODO BIEN\n");
    return 0;
}