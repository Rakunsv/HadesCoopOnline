# Compila la DLL y las pruebas a la vez, y arma la carpeta del mod en dist\HcoOnline.
# No toca la carpeta de Hades.
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here
$zig = (Get-ChildItem "$root\tools\zig" -Directory | Select-Object -First 1).FullName + '\zig.exe'
$lua = "$root\HadesCoopMod-src\HadesCoopMod-master\libs\lua-5.2.2\src"
$env:ZIG_GLOBAL_CACHE_DIR = "$root\tools\zig-cache"
$env:ZIG_LOCAL_CACHE_DIR = "$root\tools\zig-cache"

$dist = "$here\dist\HcoOnline"; $out = "$here\build"
New-Item -ItemType Directory -Force $dist, $out | Out-Null

$cpp = '-target x86_64-windows-gnu -O2 -std=c++20 -Wall -Wextra'
$luaFiles = (Get-ChildItem $lua -Filter *.c | Where-Object { $_.Name -notin 'lua.c', 'luac.c' } | ForEach-Object { "`"$($_.FullName)`"" }) -join ' '
$jobs = [ordered]@{
    'HcoNet.dll'   = "c++ $cpp -shared -s -Wl,--out-implib,`"$out\HcoNet.lib`" -o`"$dist\HcoNet.dll`" `"$here\src\main.cpp`""
    'test_core'    = "c++ $cpp -o `"$out\test_core.exe`" `"$here\tests\test_core.cpp`""
    'test_symbols' = "c++ $cpp -o `"$out\test_symbols.exe`" `"$here\tests\test_symbols.cpp`" -ldbghelp"
    'test_menu'    = "c++ $cpp -o `"$out\test_menu.exe`" `"$here\tests\test_menu.cpp`" -ldbghelp"
    'steam_falso'  = "c++ $cpp -shared -s -Wl,--out-implib,`"$out\steam_falso.lib`" -o `"$out\steam_api64.dll`" `"$here\tests\fake_steam.cpp`""
    'test_steam'   = "c++ $cpp -o `"$out\test_steam.exe`" `"$here\tests\test_steam.cpp`""
    'lua'          ="cc -target x86_64-windows-gnu -O2 -w -shared -DLUA_BUILD_AS_DLL -Wl,--out-implib,`"$out\lua_test.lib`" -o `"$out\lua_test.dll`" $luaFiles"
}
function Start-Zig($name, $arguments) {
    $p = Start-Process $zig -ArgumentList $arguments -NoNewWindow -PassThru -RedirectStandardError "$out\$name.log"
    [void]$p.Handle # sin esto PowerShell 5.1 no guarda el codigo de salida
    $p
}
function Wait-Zig($name, $p) {
    $p.WaitForExit()
    $log = Get-Content "$out\$name.log" -Raw
    if ($log) { Write-Output "--- $name"; Write-Output $log }
    if ($p.ExitCode -ne 0) { throw "No compilo: $name (codigo $($p.ExitCode))" }
    Write-Output "compilado: $name"
}
# Lua es codigo ajeno que no cambia: con compilarlo una vez alcanza, y test_mod ya no tiene que esperarlo.
$testMod = "c++ $cpp -DLUA_BUILD_AS_DLL -I`"$lua`" -o `"$out\test_mod.exe`" `"$here\tests\test_mod.cpp`" `"$out\lua_test.lib`" -lwinmm"
$testRooms = $testMod.Replace('test_mod.', 'test_rooms.')
$testGc = "cc -target x86_64-windows-gnu -O2 -Wall -Wextra -DLUA_BUILD_AS_DLL -I`"$lua`" -o `"$out\test_gc.exe`" `"$here\tests\test_gc.c`" `"$out\lua_test.lib`""
if (-not (Test-Path "$out\luac.exe")) { $jobs['luac'] = "cc -target x86_64-windows-gnu -O2 -w -o `"$out\luac.exe`" $luaFiles `"$lua\luac.c`"" }
$luaReady = (Test-Path "$out\lua_test.lib") -and (Test-Path "$out\lua_test.dll")
if ($luaReady) { $jobs.Remove('lua'); $jobs['test_mod'] = $testMod; $jobs['test_rooms'] = $testRooms; $jobs['test_gc'] = $testGc }
$running = [ordered]@{}
foreach ($j in $jobs.GetEnumerator()) { $running[$j.Key] = Start-Zig $j.Key $j.Value }
foreach ($r in $running.GetEnumerator()) { Wait-Zig $r.Key $r.Value }
if (-not $luaReady) {
    $mod, $rooms, $gc = (Start-Zig 'test_mod' $testMod), (Start-Zig 'test_rooms' $testRooms), (Start-Zig 'test_gc' $testGc)
    Wait-Zig 'test_mod' $mod; Wait-Zig 'test_rooms' $rooms; Wait-Zig 'test_gc' $gc
}

& "$here\colores.ps1" -Destino "$here\dist\ZHcoOnline.sjson"
Copy-Item "$here\scripts\*", "$here\version.txt", "$here\actualizaciones.txt" $dist -Force
Write-Output "Mod armado en $dist"
