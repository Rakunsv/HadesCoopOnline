# Arma ZHcoOnline.sjson: las piezas de los menus y el dash del juego en todos los colores. El dash son variantes de
# sus propios efectos, hechas como las que el juego usa para cada dios: solo cambia el color. Los nombres los arma
# scripts\Dash.lua.
param([Parameter(Mandatory)][string]$Destino)
$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
function Num([double]$v) { $v.ToString('0.0###', $culture) }
function Rgb([double]$h, [double]$s) {
    $h = ($h - [math]::Floor($h)) * 6
    # Con [double] en cada numero: si no, PowerShell elige la version entera de Min y Max y redondea.
    $rgb = foreach ($n in 5, 3, 1) {
        [double]$k = ($n + $h) % 6
        1 - $s * [math]::Max([double]0, [math]::Min([double]1, [math]::Min($k, [double](4 - $k))))
    }
    , $rgb
}
$text = New-Object Text.StringBuilder
[void]$text.Append("{`r`n  Animations = [`r`n")
function Add-Animation([string]$name, [string]$from, [string[]]$lines) {
    [void]$text.Append("    {`r`n      Name = `"$name`"`r`n      InheritFrom = `"$from`"`r`n")
    foreach ($l in $lines) { [void]$text.Append("      $l`r`n") }
    [void]$text.Append("    }`r`n")
}
# Las piezas de los menus: imagenes que el juego ya tiene. Sin "Unlit" se verian con la luz de la sala, a la mitad de
# brillo. La zona donde se puede pulsar un boton es la medida de su animacion y no cambia al estirarlo despues: por
# eso hay una por cada medida que usa scripts\Window.lua.
function Add-Piece([string]$name, [string]$file, [double]$x = 1, [double]$y = 1) {
    [void]$text.Append("    {`r`n      Name = `"$name`"`r`n      FilePath = `"$file`"`r`n      Type = `"ConstantNoUpdate`"`r`n")
    [void]$text.Append("      EndFrame = 1`r`n      NumFrames = 1`r`n      StartFrame = 1`r`n      Material = `"Unlit`"`r`n")
    if ($x -ne 1 -or $y -ne 1) { [void]$text.Append("      ScaleX = $(Num $x)`r`n      ScaleY = $(Num $y)`r`n") }
    [void]$text.Append("    }`r`n")
}
$flat = 'Backgrounds\rectangle_01' # 480 x 270
Add-Piece 'HcoPlano' $flat
foreach ($s in (28, 26), (70, 70), (84, 84), (640, 40), (554, 40), (304, 44)) { Add-Piece "HcoPlano$($s[0])x$($s[1])" $flat ($s[0] / 480) ($s[1] / 270) }
foreach ($s in (304, 50), (460, 50), (460, 56)) {
    Add-Piece "HcoBoton$($s[0])x$($s[1])" 'GUI\Shell\button' ($s[0] / 283) ($s[1] / 76)
    Add-Piece "HcoBotonSobre$($s[0])x$($s[1])" 'GUI\Shell\button_highlight' ($s[0] / 283) ($s[1] / 76)
}
Add-Piece 'HcoMarcoMedio' 'GUI\Shell\Box_HalfScreen'
Add-Piece 'HcoMarcoEntero' 'GUI\Shell\Box_FullScreen'
Add-Piece 'HcoMarcoBajo' 'GUI\Shell\background_confirm'
Add-Piece 'HcoSi' 'GUI\Shell\settings_toggle_on'
Add-Piece 'HcoNo' 'GUI\Shell\settings_toggle_off'
Add-Piece 'HcoLinea' 'GUI\HorizontalDividerLong'
function Color-Line($c) { "Color = { Red = $(Num $c[0]) Green = $(Num $c[1]) Blue = $(Num $c[2]) }" }
# $v: el brillo. Los efectos del juego suman luz, y asi un color oscuro casi no se ve y el negro nada: con brillo menor
# que 1 se pintan encima, como hace el juego con las estelas oscuras de Ares y Atenea.
function Add-Color([string]$key, [double]$h, [double]$s, [double]$v = 1) {
    # La estela: el color elegido, uno vecino en el piso y uno mas claro en el centro, como la original.
    $main = Rgb $h $s; $flat = Rgb ($h + 0.02) $s; $light = Rgb ($h + 0.05) ($s * 0.45)
    $paint = @()
    if ($v -ge 1) {
        Add-Animation "HcoTrailFlash_$key" 'BlinkTrailFlash' @(
            "StartRed = $(Num $light[0])", "StartGreen = $(Num $light[1])", "StartBlue = $(Num $light[2])",
            "EndRed = $(Num $main[0])", "EndGreen = $(Num $main[1])", "EndBlue = $(Num $main[2])")
        Add-Animation "HcoTrailLight_$key" 'BlinkTrailVerticalA' @("ChildAnimation = `"HcoTrailFlash_$key`"", (Color-Line $light))
        Add-Animation "HcoTrailFlat_$key" 'BlinkTrailFlat' @("ChildAnimation = `"HcoTrailLight_$key`"", (Color-Line $flat))
        Add-Animation "HcoTrail_$key" 'BlinkTrailVerticalB' @("ChildAnimation = `"HcoTrailFlat_$key`"", (Color-Line $main))
    } else {
        # Los apagados no llevan destello: el negro el motor lo dibuja blanco. La imagen es una pincelada negra con vetas
        # blancas. AddColor le suma el color: tine el fondo y deja las vetas blancas, bien para los medios. Sin el lo
        # multiplica: fondo negro y vetas del color, sin nada de blanco, para los oscuros.
        $main = @($main | ForEach-Object { $_ * $v }); $flat = @($flat | ForEach-Object { $_ * $v * 0.8 })
        $paint = 'AddColor = false', 'GroupName = "Standing"'
        Add-Animation "HcoTrailFlat_$key" 'BlinkTrailFlat' (@('ChildAnimation = "null"', (Color-Line $flat)) + $paint)
        $add = if ($v -ge 0.5) { 'AddColor = true' } else { 'AddColor = false' }
        Add-Animation "HcoTrail_$key" 'BlinkTrailVerticalB' @("ChildAnimation = `"HcoTrailFlat_$key`"", (Color-Line $main), $add, 'GroupName = "Standing"')
    }
    # Artemisa conserva sus hojas y Atenea su escudo, que avisa que devuelve disparos.
    Add-Animation "HcoTrailArtemis_$key" 'BlinkTrailVerticalB-Artemis' (@(, (Color-Line $main)) + $paint)
    $grey = @("Saturation = $(Num ($s - 1))")
    if ($v -lt 1) { $grey += "Value = $(Num ($v - 1))" }
    Add-Animation "HcoTrailShield_$key" 'BlinkTrail-Athena' (@("Hue = $(Num ($h - 0.13))") + $grey)
    Add-Animation "HcoTrailAthena_$key" 'BlinkTrail-AthenaDark' @(, "ChildAnimation = `"HcoTrailShield_$key`"")
    # Las llamas del cuerpo son un video: se les gira el tono. El original es naranja, 0.05.
    $video = @('EndFrame = 60', 'StartFrame = 1', "Hue = $(Num ($h - 0.05))") + $grey
    $frames = @('EndFrame = 60', 'StartFrame = 1')
    Add-Animation "HcoDashFlames_$key" 'ZagreusDashNoCollideVFX' $video
    Add-Animation "HcoDashEndFlames_$key" 'ZagreusDashCollideVFX' $video
    Add-Animation "HcoDashEnd_$key" 'ZagreusDashCollide' (@("ChildAnimation = `"HcoDashEndFlames_$key`"") + $frames)
    $body = @("ChainTo = `"HcoDashEnd_$key`"", "ChildAnimation = `"HcoDashFlames_$key`"") + $frames
    Add-Animation "HcoDash_$key" 'ZagreusDashNoCollide' $body
    Add-Animation "HcoDashAthena_$key" 'ZagreusDashNoCollide_Athena' $body
}
for ($hue = 0; $hue -lt 48; $hue++) {
    Add-Color "$hue-4" ($hue / 48) 1
    Add-Color "$hue-3" ($hue / 48) 0.74
    Add-Color "$hue-2" ($hue / 48) 0.5
    Add-Color "$hue-1" ($hue / 48) 0.27
}
Add-Color 'blanco' 0 0
# Los apagados: el numero final es el brillo, con los cortes de Brightness en Dash.lua.
$dark = @{ 4 = 0.78; 3 = 0.57; 2 = 0.37; 1 = 0.18 }
foreach ($level in 4, 3, 2, 1) {
    for ($hue = 0; $hue -lt 36; $hue++) {
        Add-Color "$hue-2-$level" ($hue / 36) 1 $dark[$level]
        Add-Color "$hue-1-$level" ($hue / 36) 0.45 $dark[$level]
    }
    Add-Color "gris$level" 0 0 $dark[$level]
}
Add-Color 'negro' 0 0 0
[void]$text.Append("  ]`r`n}")
[IO.File]::WriteAllText($Destino, $text.ToString(), (New-Object Text.UTF8Encoding $false))
Write-Output "Menus y colores del dash: $([math]::Round((Get-Item $Destino).Length / 1KB)) KB"
