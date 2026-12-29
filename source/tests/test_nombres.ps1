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
    # El cargador reserva tellg() bytes y lee en modo texto: CRLF deja bytes nulos al final.
    $source = [IO.File]::ReadAllText($file.FullName)
    if ($source.Contains("`r") -or $source.Contains([char]0)) { "FALLA  $($file.Name): Lua del mod debe ser UTF-8 con LF"; $failed++ }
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
function Read-Translations($source, $name, $pattern, $marker) {
    $block = [regex]::Match($source, $marker).Groups[1].Value
    if (-not $block) { Write-Host "FALLA  falta la tabla $name"; $script:failed++ }
    $table = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($m in [regex]::Matches($block, $pattern)) {
        $from, $to = $m.Groups[1].Value, $m.Groups[2].Value
        if ($table.ContainsKey($from)) { Write-Host "FALLA  repetido en $name - $from"; $script:failed++ }
        $table[$from] = $to
    }
    return ,$table
}
function Compare-Languages($base, $other, $name) {
    foreach ($key in $base.Keys) {
        if (-not $other.ContainsKey($key)) { "FALLA  falta en $name - $key"; $script:failed++ }
        elseif ($other[$key] -notmatch '[\uAC00-\uD7A3]' -and $key -cne '%d de %d') { "FALLA  sin coreano en $name - $key"; $script:failed++ }
    }
    foreach ($key in $other.Keys) {
        if (-not $base.ContainsKey($key)) { "FALLA  clave adicional en $name - $key"; $script:failed++ }
    }
}
$luaTable = Read-Text "$h\scripts\Texts.lua"
$luaEntry = '\["((?:[^"\\]|\\.)*)"\]\s*=\s*"((?:[^"\\]|\\.)*)"'
$english = Read-Translations $luaTable 'ENGLISH' $luaEntry '(?ms)^local ENGLISH = \{(.*?)^\}'
$ko = Read-Translations $luaTable 'KOREAN' $luaEntry '(?ms)^local KOREAN = \{(.*?)^\}'
Compare-Languages $english $ko 'KOREAN'
foreach ($table in @($english, $ko)) {
    foreach ($key in $table.Keys) {
        if ((Get-Marks $key) -cne (Get-Marks $table[$key])) { "FALLA  no coinciden los huecos: $key"; $failed++ }
    }
}
# Comprueba el mapa UTF-8 de caracteres del SpriteFont instalado, no una fuente de Windows.
# XNBw v6 sin compresion: una textura, dos listas de rectangulos y la lista de caracteres.
function Read-FontGlyphs($path) {
    $stream = [IO.File]::OpenRead($path)
    try {
        $reader = [IO.BinaryReader]::new($stream, [Text.UTF8Encoding]::new($false, $true))
        if ([Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -cne 'XNBw' -or $reader.ReadByte() -ne 6 -or $reader.ReadByte() -ne 0) {
            throw 'cabecera XNB de la fuente coreana desconocida'
        }
        $stream.Position = 22
        $images = $reader.ReadInt32()
        if ($images -lt 1 -or $images -gt 12) { throw 'cantidad de imagenes XNB invalida' }
        for ($i = 0; $i -lt $images; $i++) {
            $length = $reader.ReadInt32()
            if ($length -lt 0 -or $length -gt $stream.Length - $stream.Position) { throw 'tamano de imagen XNB invalido' }
            $stream.Position += $length
        }
        function Read-FontCount {
            $count = 0
            for ($shift = 0; $shift -le 14; $shift += 7) {
                $byte = $reader.ReadByte()
                $count = $count -bor (($byte -band 127) -shl $shift)
                if ($byte -lt 128) { return $count }
            }
            throw 'cantidad de elementos XNB invalida'
        }
        $count = Read-FontCount
        $stream.Position += 16 * $count
        if ((Read-FontCount) -ne $count) { throw 'listas de rectangulos XNB distintas' }
        $stream.Position += 16 * $count
        if ((Read-FontCount) -ne $count) { throw 'lista de caracteres XNB incompleta' }
        $glyphs = $reader.ReadChars($count)
        if ($glyphs.Length -ne $count) { throw 'fuente coreana incompleta' }
        return ,([Collections.Generic.HashSet[char]]::new([char[]]$glyphs))
    } finally { $stream.Dispose() }
}
try {
    $glyphs = Read-FontGlyphs "$Hades\Content\Win\Fonts\ko\Default.xnb"
    $hangul = [regex]::Matches(($ko.Values -join ''), '[\uAC00-\uD7A3]').Value | Sort-Object -Unique
    foreach ($letter in $hangul) {
        if (-not $glyphs.Contains([char]$letter)) { "FALLA  falta un glifo coreano en Default.xnb - U+{0:X4}" -f [int][char]$letter; $failed++ }
    }
    "OK     $($hangul.Count) silabas coreanas comprobadas en la fuente del juego"
} catch {
    "FALLA  no se pudo comprobar la fuente coreana: $_"; $failed++
}
# Si un texto se llama igual que uno del juego ("Health"), el juego muestra el suyo.
$ids = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($m in [regex]::Matches((Read-All "$Hades\Content\Game\Text\en" '*.sjson'), '(?m)^\s*Id\s*=\s*"([^"]+)"')) { [void]$ids.Add($m.Groups[1].Value) }
if ($ids.Count -lt 1000) { 'FALLA  no encontre los textos del juego'; $failed++ }
foreach ($text in @($english.Keys) + @($english.Values) + @($ko.Values)) { if ($ids.Contains($text)) { "FALLA  el juego tiene un texto con ese nombre: $text"; $failed++ } }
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
$installerSource = Read-Text "$h\instalador\Texts.cs"
$csEntry = '\{ "((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)" \}'
$installer = Read-Translations $installerSource 'English' $csEntry '(?ms)Dictionary<string, string> English\s*=\s*new Dictionary<string, string>\s*\{(.*?)^\s*\};'
$installerKo = Read-Translations $installerSource 'Korean' $csEntry '(?ms)Dictionary<string, string> Korean\s*=\s*new Dictionary<string, string>\s*\{(.*?)^\s*\};'
Compare-Languages $installer $installerKo 'Korean'
foreach ($table in @($installer, $installerKo)) {
    foreach ($key in $table.Keys) {
        $marks = '(\{\d+\}|\\n)'
        $from = ([regex]::Matches($key, $marks).Value | Sort-Object) -join ' '
        $to = ([regex]::Matches($table[$key], $marks).Value | Sort-Object) -join ' '
        if ($from -cne $to) { "FALLA  no coinciden los huecos: $key"; $failed++ }
    }
}
if ((Read-Text "$h\instalador\guide-ko.txt") -notmatch '[\uAC00-\uD7A3]') { 'FALLA  la guia coreana no tiene texto coreano'; $failed++ }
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
"OK     los $($installer.Count) textos del instalador estan en ingles y coreano"
"OK     los $($english.Count) textos del juego estan en ingles y coreano"
'OK     todos los nombres que usan los scripts existen'
'TODO BIEN'
