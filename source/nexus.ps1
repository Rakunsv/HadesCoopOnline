# Deja en paquete\nexus-<version> el zip para Nexus Mods. No sube nada.
# Nexus no permite programas que se actualizan por internet, asi que este instalador va sin repositorio y solo mira en Descargas.
# El instalador de GitHub queda como estaba.
$ErrorActionPreference = 'Stop'
$h = $PSScriptRoot; $utf8 = New-Object Text.UTF8Encoding $false
$version = (Get-Content "$h\version.txt" -Raw).Trim(); $name = "HadesCoopOnline-$version.exe"; $out = "$h\paquete\nexus-$version"
New-Item -ItemType Directory -Force "$out\zip" | Out-Null
$keep = "$out\github.exe"; Copy-Item "$h\paquete\$name" $keep -Force
try {
    [IO.File]::WriteAllText("$h\dist\HcoOnline\actualizaciones.txt", "# Vacio: solo mira en Descargas.`r`n", $utf8)
    & "$h\empaquetar.ps1" | Out-Null
    Copy-Item "$h\paquete\$name" "$out\zip\$name" -Force
} finally {
    Copy-Item "$h\actualizaciones.txt" "$h\dist\HcoOnline" -Force
    Copy-Item $keep "$h\paquete\$name" -Force; Remove-Item -LiteralPath $keep -Confirm:$false
}
Copy-Item "$h\github\LICENSE" "$out\zip\LICENSE.txt" -Force
Copy-Item "$h\github\nexus-readme.txt" "$out\zip\README.txt" -Force
$zip = "$out\HadesCoopOnline-$version-Nexus.zip"; if (Test-Path $zip) { Remove-Item -LiteralPath $zip -Confirm:$false }
Compress-Archive -Path "$out\zip\*" -DestinationPath $zip
"$zip $([int]((Get-Item $zip).Length / 1KB)) KB"
