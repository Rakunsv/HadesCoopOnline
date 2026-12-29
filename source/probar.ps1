# Ejecuta todas las pruebas a la vez. No toca la carpeta de Hades: solo lee sus DLL.
param([string]$Hades = 'C:\Program Files (x86)\Steam\steamapps\common\Hades', [string]$Temp = $env:TEMP,
      [ValidateRange(1, 64)][int]$Parallel = 8, [string]$Paquete = "")
$ErrorActionPreference = 'Stop'
$h = $PSScriptRoot; $b = "$h\build"
if (-not $Paquete) { $Paquete = "$h\paquete" }
$exe = "$Paquete\HadesCoopOnline-$((Get-Content "$h\version.txt" -Raw).Trim()).exe" # antes: build.ps1 y empaquetar.ps1
# Copia en una ruta corta: Lua no abre archivos con rutas de mas de 260 letras.
$short = Join-Path $Temp ('hco-prueba-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$tn = "$short\TN_CoopMod"
New-Item -ItemType Directory -Force $short | Out-Null
Copy-Item "$(Split-Path $h)\HadesCoop-release\files\HadesCoop-0.4.3\Content\Mods\TN_CoopMod" $tn -Recurse
Copy-Item "$h\base\TN_CoopMod\*" $tn -Force
New-Item -ItemType Directory -Force "$short\Game\Animations" | Out-Null # donde el mod busca los colores del dash
Copy-Item "$h\dist\ZHcoOnline.sjson" "$short\Game\Animations"
# Dos, tres y cuatro jugadores con los scripts reales del juego: ver test_rooms.cpp y test_fights.h
$rooms = 'cuatropelea', 'trespelea', 'cuatrojefe', 'tresjefe', 'cuatrotrueque', 'trestrueque', 'cuatro', 'tres', 'extras', 'efectos', 'jefe-A_Boss01', 'jefe-B_Boss01', 'jefe-C_Boss01', 'jefe-D_Boss01', 'ausente', 'copias', 'copias2', 'copias3', 'copias4', 'furias', 'zonas2', 'dioses', 'jefes', 'final', 'fuga', 'especiales', 'historias', 'superficie', 'reconexion', 'pacto', 'muerte', 'zonas', 'casos', 'pelea', 'menus', 'ingles', 'bendiciones', 'tienda', 'trueque', 'menores', 'menores2', 'menores3'
foreach ($part in @('fantasma', 'online', 'reconexion2-restart') + @($rooms | ForEach-Object { "${_}1"; "${_}2"; if ($_ -match '^(tres|cuatro)') { "${_}3"; "${_}4" } })) {
    Copy-Item "$h\dist\HcoOnline" "$short\$part\HcoOnline" -Recurse -Force
}
$runs = [ordered]@{
    'nombres'    = @('powershell.exe', "-NoProfile -NonInteractive -File `"$h\tests\test_nombres.ps1`" -Hades `"$Hades`"")
    'movimiento' = @("$b\test_core.exe", '')
    'memoria'    = @("$b\test_gc.exe", "`"$tn\HeroContext.lua`"")
    'steam'      = @("$b\test_steam.exe", "`"$b\steam_api64.dll`"")
    'DirectX'    = @("$b\test_symbols.exe", "`"$Hades\x64`" EngineWin64s.dll")
    'Vulkan'     = @("$b\test_symbols.exe", "`"$Hades\x64Vk`" EngineWin64sv.dll")
    'menu DirectX' = @("$b\test_menu.exe", "`"$Hades\x64`" EngineWin64s.dll")
    'menu Vulkan' = @("$b\test_menu.exe", "`"$Hades\x64Vk`" EngineWin64sv.dll")
    'fantasma'   = @("$b\test_mod.exe", "`"$short\fantasma\HcoOnline`" `"$tn`" `"$h\tests`" `"$b\steam_api64.dll`" fantasma")
    'online'     = @("$b\test_mod.exe", "`"$short\online\HcoOnline`" `"$tn`" `"$h\tests`" `"$b\steam_api64.dll`" online")
}
# Abre la ventana del instalador, y eso le sacaria la pantalla a quien este jugando.
$playing = [bool](Get-Process -Name Hades -ErrorAction SilentlyContinue)
if ($playing) { 'Hades esta abierto: no se prueba la ventana del instalador.' } else {
    foreach ($language in 'es', 'en', 'ko') { $runs["ventana $language"] = @('powershell.exe', "-NoProfile -NonInteractive -File `"$h\tests\test_ventana.ps1`" -Programa `"$exe`" -Temp `"$Temp`" -Idioma $language") }
}
foreach ($part in 'cortes', 'bajadas', 'basico', 'problemas') { $runs["instalador: $part"] = @("$b\test_instalador.exe", "`"$b\mod.zip`" `"$exe`" `"$Temp`" $part") }
foreach ($part in $rooms) { # las mas largas van primero
    $runs[$part] = @("$b\test_rooms.exe", "`"$short\${part}`" `"$tn`" `"$h\tests`" `"$b\steam_api64.dll`" `"$Hades\Content\Scripts`" $part")
}
# Unas pocas a la vez: miden tiempos, y con el PC sobrecargado darian fallas que no son.
$most = [math]::Min($Parallel, [math]::Max(1, [int]$env:NUMBER_OF_PROCESSORS))
$busy = (1..3 | ForEach-Object { (Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average; Start-Sleep -Milliseconds 500 } | Measure-Object -Average).Average
if ($playing -or $busy -gt 30) { $most = [math]::Max(1, [math]::Floor($most / 2)); "PC ocupado ($([int]$busy)%): $most pruebas a la vez." }
$queue = [Collections.ArrayList]@($runs.Keys); $running = @{}; $codes = @{}; $times = @{}
while ($queue.Count -or $running.Count) {
    while ($queue.Count -and $running.Count -lt $most) {
        $k = $queue[0]; $queue.RemoveAt(0)
        $a = @{ FilePath = $runs[$k][0]; NoNewWindow = $true; PassThru = $true; RedirectStandardOutput = "$b\run_$($k.Replace(': ', '_')).txt"; RedirectStandardError = "$b\err_$($k.Replace(': ', '_')).txt" }
        if ($runs[$k][1]) { $a.ArgumentList = $runs[$k][1] }
        $p = Start-Process @a
        [void]$p.Handle # sin esto PowerShell 5.1 no guarda el codigo de salida
        $running[$k] = @{ Process = $p; Since = Get-Date }
    }
    Start-Sleep -Milliseconds 100
    foreach ($k in @($running.Keys)) {
        $p = $running[$k].Process; $seconds = ((Get-Date) - $running[$k].Since).TotalSeconds
        if ($p.HasExited) { $codes[$k] = $p.ExitCode } elseif ($seconds -gt 150) { $p.Kill(); $codes[$k] = 'SIN TERMINAR' } else { continue }
        $times[$k] = [int]$seconds
        $running.Remove($k)
    }
}
$failed = 0
foreach ($k in $runs.Keys) {
    "=== ${k}: codigo $($codes[$k]) ($($times[$k]) s)"
    if ($codes[$k] -ne 0) { $failed++ }
    Get-Content "$b\run_$($k.Replace(': ', '_')).txt" -Encoding UTF8
    Get-Content "$b\err_$($k.Replace(': ', '_')).txt" -Encoding UTF8
}
Remove-Item -LiteralPath $short -Recurse -Force -Confirm:$false
if ($failed) { "RESULTADO: fallaron $failed grupos"; exit 1 } else { 'RESULTADO: TODO BIEN' }
