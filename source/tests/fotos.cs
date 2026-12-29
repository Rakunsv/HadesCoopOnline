// Guarda una imagen de cada pantalla del instalador sin abrir ninguna ventana. Uso: fotos.exe <carpeta> <carpeta de un Hades falso>
using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Hco;

static class Photos
{
    [STAThread]
    static void Main(string[] args)
    {
        new Application();
        if (args.Length > 2) Texts.Spanish = args[2] == "es";
        var w = new MainWindow(new Options { Hades = args[1], Test = true });
        var start = typeof(MainWindow).GetMethod("Start", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
        start.Invoke(w, null); Save(w, args[0], "1-inicio");
        var scene = (Scene)((System.Windows.Controls.Border)((FrameworkElement)w.Content).FindName("Art")).Child;
        w.Say("Instalando", "Copiando a la carpeta de Hades", null, null); scene.Open = 0.5; Save(w, args[0], "2-instalando");
        w.Installed(); Save(w, args[0], "3-listo");
        w.AskUninstall(); Save(w, args[0], "4-quitar");
        w.OfferUpdate(new Update { Version = new Version(0, 4, 0), From = @"C:\Users\Persona\Downloads\HadesCoopOnline-0.4.0.exe" }, new Version(0, 3, 1)); Save(w, args[0], "5-version-nueva");
        w.Fail(new Problem("Ya hay otro mod instalado", Texts.T("Usa los mismos archivos que este, así que no cambié nada. Quítalo y vuelve a intentar.") + "\nx64\\Xinput9_1_0.dll " + Texts.T("y {0} más", 43)), delegate { }); Save(w, args[0], "6-error");
        ((System.Windows.Controls.Button)((FrameworkElement)w.Content).FindName("Guide")).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); Save(w, args[0], "7-guia");
        ((System.Windows.Controls.Button)((FrameworkElement)w.Content).FindName("Credits")).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); Save(w, args[0], "8-creditos");
    }

    static void Save(MainWindow w, string folder, string name)
    {
        var content = (FrameworkElement)w.Content;
        content.Measure(new Size(900, 560)); content.Arrange(new Rect(0, 0, 900, 560)); content.UpdateLayout();
        var bitmap = new RenderTargetBitmap(900, 560, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(content);
        var png = new PngBitmapEncoder(); png.Frames.Add(BitmapFrame.Create(bitmap));
        using (var file = File.Create(Path.Combine(folder, name + ".png"))) png.Save(file);
    }
}
