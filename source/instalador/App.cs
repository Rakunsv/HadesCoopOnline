// La ventana del instalador. El trabajo lo hace Core.cs; aca esta lo que se ve y lo que hace cada boton.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Hco
{
    // Lo que este programa se dice a si mismo cuando se vuelve a abrir (con permiso, desde otra carpeta o en su version nueva).
    class Options
    {
        public string Hades, Saves, Backups, At, Language; // Language: "es" o "en", solo para probar
        public bool Update, Uninstall, Go, Test; // Go: ya se confirmo, seguir sin preguntar. Test: sin registro de Windows ni robar el foco
        public int WaitFor;

        public static Options Read(string[] args)
        {
            var o = new Options();
            for (var i = 0; i < args.Length; i++)
            {
                Func<string> next = () => i + 1 < args.Length ? args[++i] : null;
                switch (args[i])
                {
                    case "--hades": o.Hades = next(); break;
                    case "--partidas": o.Saves = next(); break;
                    case "--copias": o.Backups = next(); break;
                    case "--en": o.At = next(); break;
                    case "--idioma": o.Language = next(); break;
                    case "--esperar": int.TryParse(next(), out o.WaitFor); break;
                    case "--actualizar": o.Update = true; break;
                    case "--desinstalar": o.Uninstall = true; break;
                    case "--seguir": o.Go = true; break;
                    case "--prueba": o.Test = true; break;
                }
            }
            return o;
        }

        // Windows separa los argumentos por espacios; una barra al final de la carpeta se comeria la comilla.
        public static string Quote(string text) { return "\"" + text.TrimEnd('\\') + "\""; }
    }

    static class Program
    {
        public static readonly string Self = Assembly.GetExecutingAssembly().Location;

        [STAThread]
        static int Main(string[] args)
        {
            var options = Options.Read(args);
            // Abierto desde el juego, la carpeta actual es la de Hades y no se podria quitar.
            Directory.SetCurrentDirectory(Path.GetTempPath());
            if (options.WaitFor != 0)
                try { using (var p = Process.GetProcessById(options.WaitFor)) p.WaitForExit(30000); } catch (Exception) { }
            bool first;
            using (var only = new Mutex(true, "HadesCoopOnline-instalador", out first))
            {
                if (!first && !options.Test)
                {
                    foreach (var other in Process.GetProcesses().Where(p => p.MainWindowTitle == Update.Product)) SetForegroundWindow(other.MainWindowHandle);
                    return 0;
                }
                new Application { ShutdownMode = ShutdownMode.OnMainWindowClose }.Run(new MainWindow(options));
            }
            return 0;
        }

        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);

        public static byte[] Resource(string name)
        {
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) return Tools.ReadAll(stream, 100 << 20);
        }
    }

    class Link
    {
        public readonly string Text; public readonly Action Action;
        public Link(string text, Action action) { Text = text; Action = action; }
    }

    class MainWindow : Window
    {
        readonly Options options;
        readonly Scene scene = new Scene();
        readonly TextBlock heading, body, placeText;
        readonly Button primary, placeChange;
        readonly Panel place, links;
        Action primaryAction, placeAction;
        Payload payload; Setup setup; string details = "";
        bool busy;

        public MainWindow(Options options)
        {
            this.options = options;
            if (options.Language != null) Texts.Language = options.Language;
            Title = Update.Product;
            Background = new SolidColorBrush(Color.FromRgb(0x1A, 0x15, 0x1E));
            ResizeMode = ResizeMode.CanMinimize; SizeToContent = SizeToContent.WidthAndHeight;
            using (var icon = new MemoryStream(Program.Resource("icono.ico"))) Icon = BitmapFrame.Create(icon, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            using (var xaml = new MemoryStream(Program.Resource("Window.xaml"))) Content = XamlReader.Load(xaml);
            if (Texts.Language == "ko")
            {
                var root = (FrameworkElement)Content;
                root.Language = System.Windows.Markup.XmlLanguage.GetLanguage("ko-KR");
                var korean = new FontFamily("Malgun Gothic, Global User Interface");
                System.Windows.Documents.TextElement.SetFontFamily(root, korean);
                Find<TextBlock>("Heading").FontFamily = korean;
                Find<TextBlock>("ReaderTitle").FontFamily = korean;
            }
            Find<Border>("Art").Child = scene;
            foreach (var name in new[] { "PlaceChange", "Guide", "Credits", "ReaderClose" }) Find<Button>(name).Content = Texts.T((string)Find<Button>(name).Content);
            heading = Find<TextBlock>("Heading"); body = Find<TextBlock>("Body"); placeText = Find<TextBlock>("PlaceText");
            primary = Find<Button>("Primary"); place = Find<Panel>("Place"); links = Find<Panel>("Links"); placeChange = Find<Button>("PlaceChange");
            primary.Click += delegate { if (primaryAction != null) primaryAction(); };
            placeChange.Click += delegate { if (placeAction != null) placeAction(); };
            // Al ir a apretar el boton, el porton se entreabre.
            primary.MouseEnter += delegate { Peek(true); }; primary.MouseLeave += delegate { Peek(false); };
            primary.GotKeyboardFocus += delegate { if (InputWithKeys()) Peek(true); }; primary.LostKeyboardFocus += delegate { Peek(false); };
            Button credits = Find<Button>("Credits"), guide = Find<Button>("Guide");
            credits.Click += delegate { Read(credits, "Créditos y licencias", CreditsText()); };
            guide.Click += delegate { Read(guide, "Cómo se juega", payload == null ? "" : payload.Text(Texts.Spanish ? "guia.txt" : Texts.Language == "ko" ? "guide-ko.txt" : "guide.txt")); };
            Find<Button>("ReaderClose").Click += delegate { CloseReader(); };

            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            var at = (options.At ?? "").Split(','); double x, y;
            if (at.Length == 2 && double.TryParse(at[0], out x) && double.TryParse(at[1], out y)) { WindowStartupLocation = WindowStartupLocation.Manual; Left = x; Top = y; }
            if (options.Test) { ShowActivated = false; ShowInTaskbar = false; }
            SourceInitialized += delegate { ColorTitleBar(); };
            Loaded += delegate { Start(); };
            Closing += (s, e) => { if (busy) e.Cancel = true; }; // son un par de segundos, y mejor no cortarlo
        }

        T Find<T>(string name) where T : class { return (T)((FrameworkElement)Content).FindName(name); }
        static bool InputWithKeys() { return System.Windows.Input.InputManager.Current.MostRecentInputDevice is System.Windows.Input.KeyboardDevice; }

        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
        void ColorTitleBar()
        {
            var window = new WindowInteropHelper(this).Handle;
            int dark = 1, wall = 0x210B1C, text = 0xCCE6F2; // BGR. Windows 10 solo entiende el primero; los otros los ignora
            try { DwmSetWindowAttribute(window, 20, ref dark, 4); DwmSetWindowAttribute(window, 35, ref wall, 4); DwmSetWindowAttribute(window, 36, ref text, 4); }
            catch (Exception) { }
        }

        // ---- Lo que se ve ----

        double doors; // cuanto tiene que quedar abierto el porton en esta pantalla
        void OpenDoors(double to, double seconds = 0.5) { doors = to; Swing(to, seconds); }
        void Peek(bool yes) { if (!busy && doors < 0.5) Swing(yes ? doors + 0.1 : doors, 0.25); }
        void Swing(double to, double seconds)
        {
            if (!SystemParameters.ClientAreaAnimation || !IsVisible) { scene.BeginAnimation(Scene.OpenProperty, null); scene.Open = to; return; }
            scene.BeginAnimation(Scene.OpenProperty, new DoubleAnimation(to, TimeSpan.FromSeconds(seconds)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } });
        }

        internal void Say(string title, string text, string button, Action action, params Link[] more)
        {
            heading.Text = Texts.T(title); body.Text = Texts.T(text);
            body.Visibility = text == "" ? Visibility.Collapsed : Visibility.Visible;
            body.TextAlignment = text.StartsWith("1.") ? TextAlignment.Left : TextAlignment.Center;
            place.Visibility = Visibility.Collapsed;
            primary.Content = Texts.T(button); primaryAction = action;
            primary.Visibility = button == null ? Visibility.Collapsed : Visibility.Visible;
            links.Children.Clear();
            foreach (var item in more)
            {
                var link = item;
                var b = new Button { Content = Texts.T(link.Text), Style = (Style)((FrameworkElement)Content).FindResource("Link"), Margin = new Thickness(0, 0, 26, 0) };
                b.Click += delegate { link.Action(); };
                links.Children.Add(b);
            }
            if (button != null && IsActive) primary.Focus();
        }

        void ShowPlace(string change, Action action)
        {
            place.Visibility = Visibility.Visible;
            placeText.Text = placeText.ToolTip as string != setup.Hades ? setup.Hades : placeText.Text; placeText.ToolTip = setup.Hades;
            placeChange.Visibility = change == null ? Visibility.Collapsed : Visibility.Visible;
            placeAction = action;
        }

        Button readerFrom;
        internal void Read(Button from, string title, string text)
        {
            readerFrom = from;
            Find<TextBlock>("ReaderTitle").Text = Texts.T(title);
            var page = Find<Panel>("ReaderText"); page.Children.Clear();
            foreach (var line in text.Replace("\r", "").Split('\n').Where(l => l.Trim() != "")) page.Children.Add(Line(line.Trim()));
            Find<ScrollViewer>("ReaderScroll").ScrollToTop();
            Find<Border>("Reader").Visibility = Visibility.Visible;
            Find<ScrollViewer>("ReaderScroll").Focus(); // las flechas mueven el texto
        }

        void CloseReader()
        {
            Find<Border>("Reader").Visibility = Visibility.Collapsed;
            readerFrom.Focus();
        }

        // Texto simple: "# " es un titulo, "- " y "1. " son puntos y lo demas, parrafos.
        UIElement Line(string line)
        {
            var bullet = System.Text.RegularExpressions.Regex.Match(line, @"^(-|\d\.) (.+)$");
            if (line.StartsWith("# ")) return new TextBlock { Text = line.Substring(2), FontFamily = heading.FontFamily, FontSize = 22, Foreground = heading.Foreground, Margin = new Thickness(0, 20, 0, 4) };
            var text = new TextBlock { Text = bullet.Success ? bullet.Groups[2].Value : line, FontSize = 17, LineHeight = 23, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 3) };
            if (!bullet.Success) return text;
            var row = new DockPanel();
            row.Children.Add(new TextBlock { Text = bullet.Groups[1].Value == "-" ? "•" : bullet.Groups[1].Value, Width = 22, FontSize = 17, LineHeight = 23, Margin = text.Margin });
            row.Children.Add(text);
            return row;
        }
        string CreditsText()
        {
            var text = new StringBuilder(Texts.T("Mod gratis hecho por fans, sin relación con Supergiant Games ni aprobado por ellos. No incluye archivos del juego.") + "\n\n" +
                Texts.T("Basado en HadesCoopMod, HadesModLoader y HadesMainMenuAPI, de Uladzislau “TheNormalnij” Niakalayevich, con licencia MIT.") + "\n");
            if (payload != null)
                foreach (var name in payload.Files.Keys.Where(k => k.StartsWith(Setup.Mod + "licencias\\")).OrderBy(k => k))
                    text.Append("\n# " + Path.GetFileNameWithoutExtension(name) + "\n" + Paragraphs(payload.Text(name.Substring(Setup.Mod.Length))));
            return text.ToString();
        }

        // Las licencias vienen con los renglones cortados: se unen los de cada parrafo.
        static string Paragraphs(string text)
        {
            return string.Join("\n", text.Replace("\r", "").Split(new[] { "\n\n" }, StringSplitOptions.RemoveEmptyEntries).Select(p => string.Join(" ", p.Split('\n').Select(l => l.Trim('*', '/', '#', ' ', '\t'))).Trim())) + "\n";
        }

        // ---- Pantallas ----

        void Start()
        {
            try
            {
                CleanOldCopies();
                if (payload == null) payload = new Payload(Program.Resource("mod.zip"), Encoding.ASCII.GetString(Program.Resource("mod.sha256")));
                var folder = options.Hades ?? Setup.FolderOf(Program.Self) ?? Setup.Find(Setup.SteamFolders());
                if (folder == null) { AskFolder(); return; }
                Use(folder);
            }
            catch (Problem p) { Fail(p, Start); return; }
            catch (Exception e) { Fail(new Problem("No se pudo abrir el instalador", "Vuelve a descargarlo y ábrelo otra vez.", e), Start); return; }
            if (options.Go) { options.Go = false; if (options.Uninstall) Uninstall(); else Install(); }
            else if (options.Uninstall && setup.GetState().Version != null) AskUninstall();
            else if (options.Update && payload.Version <= (setup.GetState().Version ?? new Version(0, 0))) LookForUpdate();
            else Home();
        }

        void Use(string folder)
        {
            var next = new Setup(folder);
            if (options.Saves != null) next.Saves = options.Saves;
            if (options.Backups != null) next.Backups = options.Backups;
            if (options.Test) next.RegistryName = "";
            next.CheckFolder();
            setup = next;
        }

        void AskFolder()
        {
            OpenDoors(0);
            Say("No encuentro Hades", "Elige la carpeta “Hades” que está dentro de “steamapps\\common”. En Steam: clic derecho en Hades > Administrar > Ver archivos locales.", "Elegir carpeta", ChooseFolder);
        }

        void ChooseFolder()
        {
            using (var dialog = new System.Windows.Forms.FolderBrowserDialog { Description = Texts.T("Carpeta de Hades"), ShowNewFolderButton = false, SelectedPath = setup != null ? setup.Hades : "" })
            {
                if (dialog.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                try { Use(dialog.SelectedPath); Home(); }
                catch (Problem p) { Say(p.Title, p.Message, "Elegir otra carpeta", ChooseFolder); }
            }
        }

        internal void Home()
        {
            State state;
            try { state = setup.GetState(); }
            catch (Exception e) { Fail(new Problem("No pude leer la carpeta de Hades", "Reinicia el PC y vuelve a intentar.", e), Home); return; }
            var update = new Link("Buscar actualización", LookForUpdate); var remove = new Link("Desinstalar", AskUninstall); var repair = new Link("Reparar", Install);
            var broken = state.Missing.Count + state.Changed.Count;
            if (state.Version == null)
            {
                OpenDoors(0);
                Say(Update.Product, "Juega Hades con hasta tres amigos, cada uno en su PC. Antes de instalar se copian tus partidas, y no se cambia ningún archivo del juego.", "Instalar", Install);
                ShowPlace("Cambiar carpeta", ChooseFolder);
            }
            else if (state.Version < payload.Version)
            {
                OpenDoors(0.2);
                Say(Texts.T("Actualiza a la {0}", payload.Version), Texts.T("Tienes la {0}. Se conservan tus partidas y tu color. Tus amigos también tienen que actualizar.", state.Version), "Actualizar", Install, remove);
                ShowPlace(null, null);
            }
            else if (setup.IsInterrupted || (state.Version == payload.Version && broken > 0))
            {
                OpenDoors(0.2);
                Say("El mod está incompleto", broken == 0 ? "La última instalación no terminó." :
                    Texts.T(broken == 1 ? "{0} archivo falta o cambió." : "{0} archivos faltan o cambiaron.", broken) + Texts.T(" Si vuelve a pasar, mira si el antivirus los quitó: Seguridad de Windows > Historial de protección."), "Reparar", Install, remove);
                ShowPlace(null, null);
            }
            else
            {
                OpenDoors(1, 0.9);
                Say("Todo listo", Texts.T("Tienes instalada la versión {0}. En Hades, elige Jugar online en el menú principal.", state.Version), "Abrir Hades", OpenGame,
                    state.Version == payload.Version ? new[] { update, repair, remove } : new[] { update, remove });
                ShowPlace(null, null);
            }
        }

        void Install() { WhenClosed(() => Run("Instalando", () => setup.Install(payload, Program.Self), Installed, Install, false)); }

        internal void Installed()
        {
            OpenDoors(1, 0.9);
            Say("Listo para jugar", "1.  Tus amigos instalan este mismo archivo.\n2.  En Hades, todos eligen Jugar online en el menú principal.\n3.  Uno aprieta F8 e invita. Los demás aceptan en Steam.", "Abrir Hades", OpenGame, new Link("Cerrar", Close));
        }

        internal void AskUninstall()
        {
            OpenDoors(1);
            Say("¿Quitar el mod?", "Se borran solo los archivos que agregó este instalador. Tus partidas quedan como están.", "Desinstalar", Uninstall, new Link("Volver", Home));
        }

        void Uninstall()
        {
            // La copia instalada no puede borrarse a si misma: sigue otra desde la carpeta temporal.
            if (Setup.FolderOf(Program.Self) != null)
            {
                WhenClosed(() =>
                {
                    try
                    {
                        var copy = Path.Combine(Path.GetTempPath(), "hco-instalador-" + Guid.NewGuid().ToString("N").Substring(0, 8), "HadesCoopOnline.exe");
                        Directory.CreateDirectory(Path.GetDirectoryName(copy));
                        File.Copy(Program.Self, copy);
                        Relaunch(copy, "--desinstalar --seguir", false);
                    }
                    catch (Exception e) { Fail(new Problem("No se pudo desinstalar", "No se cambió nada. Vuelve a intentar.", e), Uninstall); }
                });
                return;
            }
            var kept = new List<string>();
            WhenClosed(() => Run("Desinstalando", () => kept = setup.Uninstall(), () => Uninstalled(kept), Uninstall, true));
        }

        internal void Uninstalled(List<string> kept)
        {
            OpenDoors(0, 0.9);
            Say("Mod desinstalado", kept.Count == 0 ? "Hades quedó como antes de instalarlo. La copia de tus partidas sigue en Documentos." :
                Texts.T("Dejé esto porque lo cambiaste después de instalar:") + "\n" + string.Join("\n", kept.Take(2)) + (kept.Count > 2 ? "\n" + Texts.T("y {0} más", kept.Count - 2) : ""), "Cerrar", Close);
        }

        async void LookForUpdate()
        {
            busy = true;
            Say("Buscando una versión nueva", payload.Repository == "" ? "En tu carpeta Descargas" : "En la página del mod y en tu carpeta Descargas", null, null);
            Update best = null; Problem problem = null; var mine = setup.GetState().Version ?? payload.Version;
            await Task.Run(() =>
            {
                try { best = Update.Published(payload.Repository); } catch (Problem p) { problem = p; }
                try { var near = Update.InFolder(Downloads()); if (near != null && (best == null || near.Version > best.Version)) best = near; } catch (Exception) { }
            });
            busy = false;
            if (best != null && best.Version > mine) OfferUpdate(best, mine);
            else if (problem != null) Fail(problem, LookForUpdate);
            else
            {
                Say(payload.Repository == "" ? "No hay una versión nueva en Descargas" : "Tienes la última versión", payload.Repository == "" ?
                    Texts.T("Tienes la {0}. Si te pasan una más nueva, déjala en Descargas y vuelve a buscar, o ábrela directamente.", mine) : Texts.T("Es la {0}.", mine), "Volver", Home);
            }
        }

        internal void OfferUpdate(Update update, Version mine)
        {
            Say(Texts.T("Hay una versión nueva: {0}", update.Version), Texts.T("Tienes la {0}. Tus amigos también tienen que actualizar.", mine) + "\n" + update.From, "Actualizar", () => GetUpdate(update, mine), new Link("Ahora no", Home));
        }

        void GetUpdate(Update update, Version mine)
        {
            var file = update.File;
            Run("Descargando", () =>
            {
                if (file == null) file = update.Download(Path.Combine(Path.GetTempPath(), "hco-instalador-" + Guid.NewGuid().ToString("N").Substring(0, 8)),
                    p => Dispatcher.BeginInvoke((Action)(() => Swing(p, 0.2))));
            }, () => Relaunch(file, "--seguir", false), () => GetUpdate(update, mine), false);
        }

        // ---- Hacer ----

        // Si Hades esta abierto espera a que se cierre y sigue solo.
        void WhenClosed(Action action)
        {
            if (!setup.IsRunning()) { action(); return; }
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            Say("Cierra Hades para seguir", "Cuando se cierre, sigo solo.", "Cancelar", () => { timer.Stop(); Home(); });
            timer.Tick += delegate { if (!setup.IsRunning()) { timer.Stop(); action(); } };
            timer.Start();
        }

        async void Run(string title, Action work, Action done, Action retry, bool closing)
        {
            busy = true;
            Say(title, "Un momento", null, null);
            var from = scene.Open;
            if (setup != null) setup.Progress = (p, step) => Dispatcher.BeginInvoke((Action)(() =>
            {
                if (!busy) return;
                if (step != "") body.Text = Texts.T(step);
                Swing(closing ? from * (1 - p) : p, 0.25);
            }));
            try { await Task.Run(work); busy = false; done(); }
            catch (NeedsPermission) { busy = false; AskPermission(title == "Desinstalando" ? "--desinstalar --seguir" : "--seguir"); }
            catch (Exception e) { busy = false; Fail(e as Problem ?? new Problem("No se pudo terminar", "Hades quedó como estaba. Vuelve a intentar; si se repite, copia los detalles y mándalos.", e), retry); }
        }

        internal void AskPermission(string arguments)
        {
            OpenDoors(0);
            Say("Hace falta tu permiso", "Hades está en una carpeta protegida. Windows te va a preguntar si dejas que este programa la cambie.", "Continuar", () => Relaunch(Program.Self, arguments, true), new Link("Cancelar", Home));
        }

        void Relaunch(string program, string arguments, bool elevated)
        {
            try
            {
                arguments += " --hades " + Options.Quote(setup.Hades) + " --partidas " + Options.Quote(setup.Saves) + " --copias " + Options.Quote(setup.Backups) +
                             " --en " + (int)Left + "," + (int)Top + " --esperar " + Process.GetCurrentProcess().Id + (options.Test ? " --prueba" : "") + (options.Language != null ? " --idioma " + options.Language : "");
                Process.Start(new ProcessStartInfo(program, arguments) { UseShellExecute = true, Verb = elevated ? "runas" : "" }).Dispose();
                Close();
            }
            catch (Win32Exception e) { Fail(new Problem("No se abrió", e.NativeErrorCode == 1223 ? "Dijiste que no, así que no se cambió nada." : "Windows no dejó abrirlo. No se cambió nada.", e), Home); }
        }

        internal void Fail(Problem problem, Action retry)
        {
            OpenDoors(0);
            details = Update.Product + " " + (payload != null ? payload.Version.ToString() : "?") + ", " + Environment.OSVersion.VersionString + "\r\n" + problem.Title + "\r\n" + problem;
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (home != "") details = details.Replace(home, "%USERPROFILE%"); // sin el nombre de la persona
            Say(problem.Title, problem.Message, "Reintentar", retry, new Link("Copiar detalles", () => { try { Clipboard.SetText(details); } catch (Exception) { } }), new Link("Cerrar", Close));
        }

        void OpenGame()
        {
            try { Process.Start("steam://rungameid/1145360").Dispose(); } catch (Exception) { }
            Close();
        }

        // Solo las de hace rato: la de otro instalador que se esta abriendo no arrancaria.
        static void CleanOldCopies()
        {
            foreach (var folder in Directory.GetDirectories(Path.GetTempPath(), "hco-instalador-*"))
                if (DateTime.UtcNow - Directory.GetCreationTimeUtc(folder) > TimeSpan.FromHours(1) && !Program.Self.StartsWith(folder + "\\", StringComparison.OrdinalIgnoreCase))
                    try { Tools.DeleteFolder(folder); } catch (Exception) { } // sigue abierta: la proxima vez
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHGetKnownFolderPath(ref Guid folder, uint flags, IntPtr token, [MarshalAs(UnmanagedType.LPWStr)] out string path);
        static string Downloads()
        {
            var id = new Guid("374DE290-123F-4565-9164-39C4925E467B"); string path;
            SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out path);
            return path;
        }
    }
}
