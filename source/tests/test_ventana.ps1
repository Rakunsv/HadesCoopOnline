# Usa el instalador de verdad, apretando sus botones, sobre un Hades falso. La ventana queda fuera de la pantalla y sin foco.
# Recorre: instalar, abrir la copia instalada como hace el juego, reparar, esperar a que se cierre Hades y desinstalar.
param([Parameter(Mandatory = $true)][string]$Programa, [string]$Temp = $env:TEMP, [string]$Idioma = 'es')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$env:COMPLUS_NoGuiFromShim = '1' # si no arranca, que no salga un cartel de Windows
$script:failed = 0; $script:started = @()
$say = if ($Idioma -eq 'es') {
    @{ Install = 'Instalar'; Ready = '^Listo para jugar$'; Close = 'Cerrar'; Broken = 'incompleto'; Repair = 'Reparar'; Version = 'versi'; Ask = 'Quitar el mod'; Remove = 'Desinstalar'; Wait = '^Cierra Hades'; Removed = '^Mod desinstalado$' }
} else {
    @{ Install = 'Install'; Ready = '^Ready to play$'; Close = 'Close'; Broken = 'incomplete'; Repair = 'Repair'; Version = 'version'; Ask = 'Remove the mod'; Remove = 'Uninstall'; Wait = '^Close Hades'; Removed = '^Mod uninstalled$' }
}
$f = Join-Path $Temp ('ven-' + [guid]::NewGuid().ToString('N').Substring(0, 6)); $hf = "$f\Mi Hades"; $mod = "$hf\Content\Mods\HcoOnline"
foreach ($file in 'x64\Hades.exe', 'x64\steam_api64.dll', 'x64\EngineWin64s.dll', 'x64\EngineWin64s.pdb', 'Content\Scripts\Main.lua', 'Content\Game\Animations\ZagreusVFX.sjson') {
    New-Item -ItemType Directory -Force (Split-Path "$hf\$file") | Out-Null; 'x' | Set-Content "$hf\$file"
}
New-Item -ItemType Directory "$f\partidas" | Out-Null; 'partida' | Set-Content "$f\partidas\Profile1.sav"
function Test-Case($ok, $name) { if ($ok) { "OK     $name" } else { $script:failed++; "FALLO  $name (se ve: $script:seen)" } }
function Get-Snapshot { (Get-ChildItem $hf -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName + $(if (-not $_.PSIsContainer) { (Get-FileHash $_.FullName).Hash }) }) -join "`n" }
$common = "--hades `"$hf`" --partidas `"$f\partidas`" --copias `"$f\copias`" --en -6000,200 --prueba --idioma $Idioma"
function Open-Program($path, $more) { $p = Start-Process $path -ArgumentList "$more $common" -PassThru; $script:started += $p; $p }
function Get-Window([int]$id) {
    $condition = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $id
    [Windows.Automation.AutomationElement]::RootElement.FindFirst('Children', $condition)
}
function Find-Named($window, $property, $value) { $window.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition $property, $value)) }
# Espera a que el titulo de la pantalla sea el que tiene que ser.
function Wait-Screen([int]$id, [string]$pattern, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds); $script:seen = 'nada'
    while ((Get-Date) -lt $until) {
        try {
            $w = Get-Window $id
            if ($w) { $script:seen = (Find-Named $w ([Windows.Automation.AutomationElement]::AutomationIdProperty) 'Heading').Current.Name; if ($script:seen -match $pattern) { return $true } }
        } catch { }
        Start-Sleep -Milliseconds 100
    }
    $false
}
function Push-Button([int]$id, [string]$text) {
    $b = $null # con varias ventanas a la vez, Windows a veces tarda un instante en encontrarla
    for ($i = 0; -not $b -and $i -lt 30; $i++) {
        $w = Get-Window $id
        if ($w) { $b = Find-Named $w ([Windows.Automation.AutomationElement]::NameProperty) $text }
        if (-not $b) { Start-Sleep -Milliseconds 100 }
    }
    if (-not $b) { throw "No esta el boton $text (se ve: $script:seen)" }
    $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
# La ventana que sigue cuando el programa se vuelve a abrir solo.
function Get-Next([int]$old) {
    for ($i = 0; $i -lt 100; $i++) {
        $n = Get-CimInstance Win32_Process -Filter "Name LIKE 'HadesCoopOnline%'" | Where-Object { $_.ProcessId -ne $old -and $_.CommandLine -like "*$hf*" } | Select-Object -First 1
        if ($n) { $p = Get-Process -Id $n.ProcessId; $script:started += $p; return $p }
        Start-Sleep -Milliseconds 100
    }
    throw 'No se volvio a abrir'
}
$game = $null
try {
    $before = Get-Snapshot
    $p = Open-Program $Programa ''
    Test-Case (Wait-Screen $p.Id '^Hades Co-op Online$') 'abre y ofrece instalar'
    Push-Button $p.Id $say.Install
    Test-Case ((Wait-Screen $p.Id $say.Ready) -and (Test-Path "$mod\HcoNet.dll") -and (Test-Path "$mod\HadesCoopOnline.exe")) 'instala'
    Push-Button $p.Id $say.Close; Test-Case ($p.WaitForExit(5000)) 'se cierra'

    Remove-Item "$mod\Menu.lua" -Confirm:$false
    $p = Open-Program "$mod\HadesCoopOnline.exe" ''
    Test-Case (Wait-Screen $p.Id $say.Broken) 'la copia instalada nota que falta un archivo'
    Push-Button $p.Id $say.Repair
    Test-Case ((Wait-Screen $p.Id $say.Ready) -and (Test-Path "$mod\Menu.lua")) 'y lo repara'
    Push-Button $p.Id $say.Close; [void]$p.WaitForExit(5000)

    # Como se vuelve a abrir la version nueva cuando ya se acepto actualizar.
    '0.2.9' | Set-Content "$mod\version.txt"
    $p = Open-Program $Programa '--seguir'
    Test-Case ((Wait-Screen $p.Id $say.Ready) -and (Get-Content "$mod\version.txt") -ne '0.2.9') 'actualiza sin volver a preguntar'
    Push-Button $p.Id $say.Close; [void]$p.WaitForExit(5000)

    # Como lo abre el juego, con Hades abierto y sin version nueva en Descargas (o con la que haya).
    Copy-Item "$env:WINDIR\System32\ping.exe" "$hf\x64\Hades.exe" -Force
    $game = Start-Process "$hf\x64\Hades.exe" -ArgumentList '-n 90 127.0.0.1' -WindowStyle Hidden -PassThru
    $p = Open-Program "$mod\HadesCoopOnline.exe" '--actualizar'
    Test-Case (Wait-Screen $p.Id $say.Version) 'desde el juego busca una version nueva'
    Stop-Process -Id $p.Id -Force -Confirm:$false; [void]$p.WaitForExit(5000)

    $p = Open-Program "$mod\HadesCoopOnline.exe" '--desinstalar'
    Test-Case (Wait-Screen $p.Id $say.Ask) 'pregunta antes de quitar'
    Push-Button $p.Id $say.Remove
    Test-Case ((Wait-Screen $p.Id $say.Wait) -and (Test-Path "$mod\HcoNet.dll")) 'con Hades abierto espera'
    $game.Kill(); [void]$game.WaitForExit(5000)
    $n = Get-Next $p.Id
    Test-Case (Wait-Screen $n.Id $say.Removed) 'cuando se cierra, sigue solo y desinstala'
    'x' | Set-Content "$hf\x64\Hades.exe"
    Test-Case ((Get-Snapshot) -eq $before) 'Hades queda como al principio'
    Push-Button $n.Id $say.Close; [void]$n.WaitForExit(5000)
} finally {
    if ($game -and -not $game.HasExited) { $game.Kill() }
    foreach ($p in $script:started) { if (-not $p.HasExited) { try { $p.Kill(); [void]$p.WaitForExit(3000) } catch { } } }
    Remove-Item -LiteralPath $f -Recurse -Force -Confirm:$false
}
if ($script:failed) { "$($script:failed) FALLOS"; exit 1 } else { 'TODO BIEN' }
