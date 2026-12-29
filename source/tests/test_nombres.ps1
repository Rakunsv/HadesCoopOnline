# Lee los scripts compilados y busca nombres mal escritos o usados antes de declararlos: Lua no avisa, los toma por
# globales vacias, y el juego se cierra recien cuando alguien llega a esa linea.
param([string]$Hades = 'C:\Program Files (x86)\Steam\steamapps\common\Hades')
$ErrorActionPreference = 'Stop'
$h = Split-Path $PSScriptRoot; $failed = 0
function Read-All($folder, $filter) { (Get-ChildItem $folder -Recurse -Filter $filter | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n" }
function Get-Words($text) { New-Object 'Collections.Generic.HashSet[string]' (, [string[]]@([regex]::Matches($text, '\b[A-Za-z_]\w*') | ForEach-Object { $_.Value })) }

$lua = 'string', 'table', 'math', 'pairs', 'ipairs', 'type', 'tostring', 'tonumber', 'pcall', 'error', 'assert', 'setmetatable', 'getmetatable', 'next', 'select', '_G'
$mods = "$(Split-Path $h)\HadesCoop-release\files\HadesCoop-0.4.3\Content\Mods"
$game = Get-Words ((Read-All "$Hades\Content\Scripts" '*.lua') + (Read-All $mods '*.lua'))
$ours = Read-All "$h\scripts" '*.lua'
$dll = @([regex]::Matches((Read-All "$h\src" '*.cpp'), 'HCO_REGISTER\((\w+)\)') | ForEach-Object { $_.Groups[1].Value })

foreach ($file in Get-ChildItem "$h\scripts" -Filter *.lua) {
    $listing = & "$h\build\luac.exe" -l -l -p $file.FullName
    if ($LASTEXITCODE) { "FALLA  no compila: $($file.Name)"; $failed++; continue }
    $text = [IO.File]::ReadAllText($file.FullName)
    $locals = @([regex]::Matches($text, '(?m)^local (?:function (\w+)|([\w, ]+?)(?:\s*=|\s*--|\s*$))') | ForEach-Object { ($_.Groups[1].Value + $_.Groups[2].Value) -split '\s*,\s*' })
    foreach ($line in $listing) {
        if ($line -notmatch '\[(\d+)\]\s+(GETTABUP|SETTABUP)\s.*_ENV "(\w+)"') { continue }
        $at, $name = $Matches[1], $Matches[3]
        if ($locals -ccontains $name) { "FALLA  $($file.Name):$at usa '$name' antes de declararla"; $failed++ }
        elseif (-not ($name -cin $lua -or $name -cin $dll -or $game.Contains($name) -or $ours -cmatch "function $name\b|(?m)^\s*$name =")) {
            "FALLA  $($file.Name):${at}: no existe '$name'"; $failed++
        }
    }
}
# Todo lo que se muestra tiene su traduccion, con los mismos huecos (%s, %d) y las mismas teclas ({AT}).
function Get-Marks($text) { ([regex]::Matches($text, '%[sd]|\{\w+\}') | ForEach-Object { $_.Value }) -join ' ' }
function Read-Text($path) { [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) }
$english = @{}; $table = Read-Text "$h\scripts\Texts.lua"
foreach ($m in [regex]::Matches($table, '\["((?:[^"\\]|\\.)*)"\]\s*=\s*"((?:[^"\\]|\\.)*)"')) {
    $from, $to = $m.Groups[1].Value, $m.Groups[2].Value
    if ($english.ContainsKey($from)) { "FALLA  repetido en Texts.lua: $from"; $failed++ }
    if ((Get-Marks $from) -cne (Get-Marks $to)) { "FALLA  no coinciden los huecos: $from"; $failed++ }
    $english[$from] = $to
}
# Si un texto se llama igual que uno del juego ("Health"), el juego muestra el suyo.
$ids = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($m in [regex]::Matches((Read-All "$Hades\Content\Game\Text\en" '*.sjson'), '(?m)^\s*Id\s*=\s*"([^"]+)"')) { [void]$ids.Add($m.Groups[1].Value) }
if ($ids.Count -lt 1000) { 'FALLA  no encontre los textos del juego'; $failed++ }
foreach ($text in @($english.Keys) + @($english.Values)) { if ($ids.Contains($text)) { "FALLA  el juego tiene un texto con ese nombre: $text"; $failed++ } }
$used = New-Object 'Collections.Generic.HashSet[string]'
$plain = 'Give', 'Want', 'Gold', 'Health'
foreach ($file in Get-ChildItem "$h\scripts" -Filter *.lua | Where-Object { $_.Name -ne 'Texts.lua' }) {
    $code = (Read-Text $file.FullName) -replace '(?m)^\s*--.*$', ''
    foreach ($m in [regex]::Matches($code, '"((?:[^"\\\r\n]|\\.)*)"')) {
        $value = $m.Groups[1].Value
        if ($english.ContainsKey($value)) { [void]$used.Add($value); continue }
        $line = $code.Substring($code.LastIndexOf("`n", $m.Index) + 1).Split("`n")[0]
        if ($line -match 'HcoLog\(|string\.format\("red=|sin bendicion' -or $value -cin $plain) { continue }
        $inside = [regex]::IsMatch($code.Substring(0, $m.Index), '\bT\([^()"]*$')
        if ($inside -or $value -match '[\u00e1\u00e9\u00ed\u00f3\u00fa\u00f1\u00bf\u00a1]' -and $value.Length -lt 200 -and $value -notmatch '\u00c0|\u00e0') { "FALLA  $($file.Name): falta traducir '$value'"; $failed++ }
    }
}
foreach ($m in [regex]::Matches((Read-Text "$h\src\steam_net.h"), 'SetState\([\w:]+, "([^"]+)"')) {
    if ($english.ContainsKey($m.Groups[1].Value)) { [void]$used.Add($m.Groups[1].Value) } else { "FALLA  steam_net.h: falta traducir '$($m.Groups[1].Value)'"; $failed++ }
}
foreach ($text in $english.Keys) { if (-not $used.Contains($text)) { "FALLA  Texts.lua: nadie usa '$text'"; $failed++ } }
# Lo mismo con el instalador ({0}). Lo que no lleva espacios ni acentos y no es un boton, no se muestra.
$installer = @{}
foreach ($m in [regex]::Matches((Read-Text "$h\instalador\Texts.cs"), '\{ "((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)" \}')) {
    $from, $to = $m.Groups[1].Value, $m.Groups[2].Value
    if (([regex]::Matches($from, '\{\d\}|\\n').Count) -ne ([regex]::Matches($to, '\{\d\}|\\n').Count)) { "FALLA  no coinciden los huecos: $from"; $failed++ }
    $installer[$from] = $to
}
$shown = New-Object 'Collections.Generic.HashSet[string]'
$words = '(?i)[\u00e1\u00e9\u00ed\u00f3\u00fa\u00f1\u00bf\u00a1]|(^| )(el|la|los|las|de|del|que|no|tu|un|una|en|para|con)( |$)'
foreach ($name in 'App.cs', 'Core.cs', 'Scene.cs', 'Window.xaml') {
    $code = (Read-Text "$h\instalador\$name") -replace '(?m)//.*$', '' -replace '(?s)<!--.*?-->', ''
    foreach ($m in [regex]::Matches($code, '"((?:[^"\\\r\n]|\\.)*)"')) {
        $value = $m.Groups[1].Value
        if ($installer.ContainsKey($value)) { [void]$shown.Add($value) }
        elseif ($value -match $words -and $value -notmatch '^\^|^No qued|^Archivo demasiado') { "FALLA  ${name}: falta traducir '$value'"; $failed++ }
    }
}
foreach ($text in $installer.Keys) { if (-not $shown.Contains($text)) { "FALLA  Texts.cs: nadie usa '$text'"; $failed++ } }
if ($failed) { "FALLARON $failed"; exit 1 }
"OK     los $($installer.Count) textos del instalador estan en ingles"
"OK     los $($english.Count) textos del juego estan en ingles"
'OK     todos los nombres que usan los scripts existen'
'TODO BIEN'
