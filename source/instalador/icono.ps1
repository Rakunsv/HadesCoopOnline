# Dibuja icono.ico: la calavera del porton (Scene.cs). Solo hace falta si se cambia el dibujo.
param([string]$Salida = "$PSScriptRoot\icono.ico")
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase
function Get-Brush([string]$color) { $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($color)); $b.Freeze(); $b }
$images = foreach ($size in 16, 24, 32, 48, 64, 256) {
    $visual = New-Object Windows.Media.DrawingVisual
    $d = $visual.RenderOpen()
    $d.PushTransform((New-Object Windows.Media.ScaleTransform ($size / 32), ($size / 32)))
    $ink = Get-Brush '#09050B'; $edge = New-Object Windows.Media.Pen $ink, 1.6; $edge.LineJoin = 'Round'; $edge.Freeze()
    $d.DrawRoundedRectangle((Get-Brush '#A3121C'), $null, (New-Object Windows.Rect 0, 0, 32, 32), 5, 5)
    if ($size -ge 32) { # de cerca, un borde de oro
        $gold = New-Object Windows.Media.Pen (Get-Brush '#E2A63A'), 1.4; $gold.Freeze()
        $d.DrawRoundedRectangle($null, $gold, (New-Object Windows.Rect 1.6, 1.6, 28.8, 28.8), 3.6, 3.6)
    }
    $d.DrawGeometry((Get-Brush '#AE9C7C'), $edge, [Windows.Media.Geometry]::Parse('M10.5,20 L11.3,27.6 C14,29 18,29 20.7,27.6 L21.5,20 Z'))
    $d.DrawGeometry((Get-Brush '#E8DCC2'), $edge, [Windows.Media.Geometry]::Parse('M4.6,14 C3.8,1.6 28.2,1.6 27.4,14 C27.6,18.2 25.6,19.6 23.6,21 L22.8,24 C19,25.6 13,25.6 9.2,24 L8.4,21 C6.4,19.6 4.4,18.2 4.6,14 Z'))
    foreach ($eye in 'M14.4,15.6 C14,12.4 10.6,10.4 7.4,11.6 C6.2,14.6 7.8,18.8 11,18.8 C13.2,18.8 14.4,17.6 14.4,15.6 Z', 'M17.6,15.6 C18,12.4 21.4,10.4 24.6,11.6 C25.8,14.6 24.2,18.8 21,18.8 C18.8,18.8 17.6,17.6 17.6,15.6 Z') { $d.DrawGeometry($ink, $null, [Windows.Media.Geometry]::Parse($eye)) }
    foreach ($x in 10.6, 21.4) { $d.DrawEllipse((Get-Brush '#FF5A1F'), $null, (New-Object Windows.Point $x, 15), 1.7, 1.7) }
    $d.DrawGeometry($ink, $null, [Windows.Media.Geometry]::Parse('M16,17.8 L14.4,21.4 L17.6,21.4 Z'))
    if ($size -ge 32) { foreach ($x in 13.4, 16, 18.6) { $d.DrawLine($edge, (New-Object Windows.Point $x, 24.6), (New-Object Windows.Point $x, 27.8)) } }
    $d.Pop(); $d.Close()
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = New-Object IO.MemoryStream; $png.Save($stream)
    @{ Size = $size; Data = $stream.ToArray() }
}
$out = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$images.Count)
$offset = 6 + 16 * $images.Count
foreach ($i in $images) {
    $side = [byte]($i.Size % 256)
    $w.Write($side); $w.Write($side); $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$i.Data.Length); $w.Write([uint32]$offset); $offset += $i.Data.Length
}
foreach ($i in $images) { $w.Write([byte[]]$i.Data) }
[IO.File]::WriteAllBytes($Salida, $out.ToArray())
