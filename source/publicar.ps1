# Deja en paquete\publicar-<version> lo que se sube a GitHub: instalador, codigo, pagina y notas. No sube nada.
# Antes: build.ps1. Despues: probar.ps1.
param([Parameter(Mandatory)][ValidatePattern('^[\w-]+/[\w.-]+$')][string]$Repositorio, [switch]$SoloTextos)
$ErrorActionPreference = 'Stop'
$h = $PSScriptRoot; $utf8 = New-Object Text.UTF8Encoding $false
$version = (Get-Content "$h\version.txt" -Raw).Trim(); $out = "$h\paquete\publicar-$version"
# Con -SoloTextos usa el instalador que ya se armo y se probo.
if (-not $SoloTextos) {
    # El instalador busca ahi las versiones nuevas.
    [IO.File]::WriteAllText("$h\actualizaciones.txt", "# Donde se publican las versiones nuevas, como usuario/repositorio de GitHub. Vacio: solo mira en Descargas.`r`n$Repositorio`r`n", $utf8)
    Copy-Item "$h\actualizaciones.txt" "$h\dist\HcoOnline" -Force
    & "$h\empaquetar.ps1"
}
New-Item -ItemType Directory -Force $out | Out-Null
$exe = "$out\HadesCoopOnline-$version.exe"; Copy-Item "$h\paquete\HadesCoopOnline-$version.exe" $exe -Force
Copy-Item "$h\github\README.md", "$h\github\README.es.md", "$h\github\LICENSE", "$h\github\FUNDING.yml" $out -Force
$hash = (Get-FileHash $exe).Hash.ToLower()
[IO.File]::WriteAllText("$out\notas.md", [IO.File]::ReadAllText("$h\github\notas.md").Replace('{VERSION}', $version).Replace('{HASH}', $hash), $utf8)
# El codigo: solo lo escrito para este mod.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$zip = "$out\codigo-$version.zip"; if (Test-Path $zip) { Remove-Item -LiteralPath $zip -Confirm:$false }
$files = @(Get-ChildItem "$h\src", "$h\scripts", "$h\base", "$h\tests", "$h\instalador", "$h\github" -Recurse -File) + @(Get-ChildItem $h -File | Where-Object { $_.Extension -in '.ps1', '.md', '.txt' }) + @(Get-ChildItem "$h\paquete\licencias" -File)
$z = [IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    foreach ($f in $files) {
        # El aviso de licencia del mod base lleva el correo publico de su autor, y hay que conservarlo.
        if ([IO.File]::ReadAllText($f.FullName).Replace('<thenormalnij@gmail.com>', '') -match 'C:\\Users\\(?!Persona\\)|@gmail\.') { throw "Tiene datos personales: $($f.FullName)" }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $f.FullName, "hades-coop-online/" + $f.FullName.Substring($h.Length + 1).Replace('\', '/'))
    }
} finally { $z.Dispose() }
Get-ChildItem $out | ForEach-Object { "$($_.Name) $([int]($_.Length / 1KB)) KB" }
"SHA-256 $hash"
