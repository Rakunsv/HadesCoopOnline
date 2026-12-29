# Arma paquete\HadesCoopOnline-<version>.exe con lo ya compilado en dist: un solo archivo que instala, actualiza y quita
# el mod. Usa el compilador de C# que trae Windows. No toca la carpeta de Hades.
param([string]$Destino = '', [string]$Temp = $env:TEMP) # Destino: carpeta del .exe; vacio, la carpeta paquete
$ErrorActionPreference = 'Stop'
$h = $PSScriptRoot; $root = Split-Path $h
$release = "$root\HadesCoop-release\files\HadesCoop-0.4.3"
$version = (Get-Content "$h\version.txt" -Raw).Trim()
if (-not $Destino) { $Destino = "$h\paquete" }
$exe = "$Destino\HadesCoopOnline-$version.exe"
$net = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
$work = Join-Path $Temp ('hco-paquete-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$out = "$work\mod"; $ours = "$out\Content\Mods\HcoOnline"
try {
    New-Item -ItemType Directory -Force "$out\x64", "$ours\licencias", "$out\Content\Game\Animations" | Out-Null
    Copy-Item "$release\x64\*.dll" "$out\x64"
    Copy-Item "$release\Content\Mods\*" "$out\Content\Mods" -Recurse
    Copy-Item "$h\base\*" "$out\Content\Mods" -Recurse -Force # los archivos del mod base que hubo que corregir
    Copy-Item "$h\dist\HcoOnline\*" $ours -Exclude *.log, *.lib, *.pdb, hco-config.txt
    Copy-Item "$h\instalador\guia.txt", "$h\instalador\guide.txt", "$h\instalador\guide-ko.txt" $ours
    Copy-Item "$h\dist\ZHcoOnline.sjson" "$out\Content\Game\Animations"
    Copy-Item "$root\HadesCoopMod-src\HadesCoopMod-master\LICENSE.txt" "$ours\licencias\HadesCoopMod.txt"
    Copy-Item "$root\HadesCoopMod-src\HadesCoopMod-master\libs\EASTL-forge1.51\LICENSE" "$ours\licencias\EASTL.txt"
    Copy-Item "$root\HadesModLoader-src\HadesModLoader-master\LICENSE.txt" "$ours\licencias\HadesModLoader.txt"
    Copy-Item "$h\paquete\licencias\*.txt" "$ours\licencias" # Detours y json, que usa HadesModLoader
    # Mismo autor y mismo texto que la de HadesCoopMod.
    Copy-Item "$root\HadesCoopMod-src\HadesCoopMod-master\LICENSE.txt" "$ours\licencias\HadesMainMenuAPI.txt"
    $lua = [IO.File]::ReadAllText((Get-ChildItem "$root\HadesCoopMod-src\HadesCoopMod-master\libs\lua-5.2.2" -Recurse -Filter lua.h | Select-Object -First 1).FullName)
    [IO.File]::WriteAllText("$ours\licencias\Lua.txt", $lua.Substring($lua.LastIndexOf('/*', $lua.IndexOf('Permission is hereby granted'))).Split('#')[0].Trim())

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($out, "$work\mod.zip")
    [IO.File]::WriteAllText("$work\mod.sha256", (Get-FileHash "$work\mod.zip").Hash)
    [IO.File]::WriteAllText("$work\Version.cs", @"
using System.Reflection;
[assembly: AssemblyTitle("Hades Co-op Online: mod installer")]
[assembly: AssemblyProduct("Hades Co-op Online")]
[assembly: AssemblyDescription("Installs, updates and removes the Hades Co-op Online mod")]
[assembly: AssemblyCompany("Fan project, not affiliated with Supergiant Games")]
[assembly: AssemblyCopyright("MIT License")]
[assembly: AssemblyVersion("$version.0")]
[assembly: AssemblyInformationalVersion("$version")]
"@)
    $common = @('/nologo', '/codepage:65001', '/optimize+', '/platform:anycpu', '/warn:4', '/warnaserror+', "/lib:$net\WPF",
        '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll', '/r:System.Web.Extensions.dll', '/r:System.Windows.Forms.dll',
        '/r:PresentationFramework.dll', '/r:PresentationCore.dll', '/r:WindowsBase.dll', '/r:System.Xaml.dll', '/r:UIAutomationTypes.dll',
        "/resource:$work\mod.zip,mod.zip", "/resource:$work\mod.sha256,mod.sha256", "/resource:$h\instalador\Window.xaml,Window.xaml", "/resource:$h\instalador\icono.ico,icono.ico")
    $source = "$h\instalador\App.cs", "$h\instalador\Core.cs", "$h\instalador\Scene.cs", "$h\instalador\Texts.cs"
    $builds = @(
        , ($common + '/target:winexe' + "/win32icon:$h\instalador\icono.ico" + "/win32manifest:$h\instalador\app.manifest" + "/out:$work\HadesCoopOnline.exe" + $source + "$work\Version.cs")
        , ($common + '/target:exe' + '/main:Photos' + "/out:$work\fotos.exe" + $source + "$h\tests\fotos.cs")
        , (@('/nologo', '/codepage:65001', '/r:System.IO.Compression.dll', '/r:System.Web.Extensions.dll', '/target:exe', "/out:$work\test_instalador.exe", "$h\instalador\Core.cs", "$h\instalador\Texts.cs", "$h\tests\test_instalador.cs"))
    )
    foreach ($b in $builds) { & "$net\csc.exe" @b; if ($LASTEXITCODE) { throw 'No compilo el instalador' } }

    # Nada con el nombre de usuario ni rutas de este PC. Como palabra suelta: podria ser parte de otra.
    $private = @(@(Get-ChildItem $out -Recurse -File) + (Get-Item "$work\HadesCoopOnline.exe") | Where-Object {
            $bytes = [IO.File]::ReadAllBytes($_.FullName)
            ([Text.Encoding]::ASCII.GetString($bytes) + [Text.Encoding]::Unicode.GetString($bytes)) -match "(?i)(?<![a-z])($([regex]::Escape($env:USERNAME))|$([regex]::Escape($env:COMPUTERNAME)))(?![a-z])|C:\\Users\\"
        })
    if ($private.Count) { throw "Hay datos de este PC en: $($private.Name -join ', ')" }

    New-Item -ItemType Directory -Force "$h\build" | Out-Null
    Copy-Item "$work\mod.zip", "$work\fotos.exe", "$work\test_instalador.exe" "$h\build" -Force # para las pruebas
    Copy-Item "$work\HadesCoopOnline.exe" $exe -Force
    Write-Output "Paquete: $exe ($([math]::Round((Get-Item $exe).Length / 1MB, 1)) MB, $(@(Get-ChildItem $out -Recurse -File).Count) archivos adentro)"
} finally {
    if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force -Confirm:$false }
}
