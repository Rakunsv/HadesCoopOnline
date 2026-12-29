// Prueba instalador\Core.cs con un Hades falso y una pagina de descargas falsa en este mismo PC.
// No toca el Hades real ni sale a internet. Uso: test_instalador.exe <mod.zip> <programa.exe> <carpeta temporal> <basico | problemas | cortes | bajadas>
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading;
using Microsoft.Win32;
using Hco;

static class TestInstaller
{
    static int failed;
    static string root, program;
    static byte[] zip;

    static void Check(bool ok, string name)
    {
        if (!ok) failed++;
        Console.WriteLine((ok ? "OK     " : "FALLO  ") + name);
    }

    static string Fails(Action action)
    {
        try { action(); return ""; }
        catch (NeedsPermission) { return "permiso"; }
        catch (Problem p) { return p.Title; }
    }

    static Payload Load(byte[] data) { return new Payload(data, Tools.Hash(data)); }

    // El mismo mod con otra version, un archivo cambiado y, si se pide, uno menos.
    static byte[] Repack(string version, string without = null, string extra = null)
    {
        var copy = new MemoryStream();
        copy.Write(zip, 0, zip.Length);
        using (var archive = new ZipArchive(copy, ZipArchiveMode.Update, true))
        {
            Func<string, ZipArchiveEntry> find = n => archive.Entries.First(e => e.FullName.Replace('\\', '/') == n);
            find("Content/Mods/HcoOnline/version.txt").Delete();
            using (var w = new StreamWriter(archive.CreateEntry("Content/Mods/HcoOnline/version.txt").Open())) w.Write(version);
            var menu = find("Content/Mods/HcoOnline/Menu.lua"); menu.Delete();
            using (var w = new StreamWriter(archive.CreateEntry("Content/Mods/HcoOnline/Menu.lua").Open())) w.Write("-- " + version);
            if (without != null) find(without).Delete();
            if (extra != null) using (var w = new StreamWriter(archive.CreateEntry(extra).Open())) w.Write("x");
        }
        return copy.ToArray();
    }

    static string Text(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        File.WriteAllText(path, text);
        return path;
    }

    static Setup Fake(string name, bool vulkan = true)
    {
        var folder = Path.Combine(root, name);
        foreach (var file in new[] { @"x64\Hades.exe", @"x64\steam_api64.dll", @"x64\EngineWin64s.dll", @"x64\EngineWin64s.pdb", @"Content\Scripts\Main.lua", @"Content\Game\Animations\ZagreusVFX.sjson" })
            Text(Path.Combine(folder, "Hades", file), file);
        if (vulkan) Text(Path.Combine(folder, @"Hades\x64Vk\Hades.exe"), "exe");
        Text(Path.Combine(folder, @"partidas\Profile1.sav"), "partida");
        Text(Path.Combine(folder, @"partidas\otra\Profile2.sav"), "partida 2");
        return Open(folder);
    }

    static Setup Open(string folder)
    {
        return new Setup(Path.Combine(folder, "Hades")) { Saves = Path.Combine(folder, "partidas"), Backups = Path.Combine(folder, "copias"), RegistryName = "" };
    }

    static string Snapshot(string folder)
    {
        return string.Join("\n", Directory.GetFileSystemEntries(folder, "*", SearchOption.AllDirectories).OrderBy(p => p, StringComparer.Ordinal)
            .Select(p => p.Substring(folder.Length) + (File.Exists(p) ? " " + Tools.HashFile(p) : "")));
    }

    static string At(Setup s, string path) { return Path.Combine(s.Hades, path); }

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false); Texts.Spanish = true;
        zip = File.ReadAllBytes(args[0]); program = args[1];
        if (args.Length > 4) // un instalador al que se le corta la luz antes de mover el archivo numero N
        {
            var victim = Open(args[2]); int count = 0, stop = int.Parse(args[4]);
            victim.Moving = delegate { if (count++ == stop) Process.GetCurrentProcess().Kill(); };
            if (args[3] == "quitar") victim.Uninstall(); else victim.Install(Load(args[3] == "poner" ? zip : Repack("7.0.1", "Content/Mods/HcoOnline/Look.lua")), program);
            return 0;
        }
        root = Path.Combine(args[2], "ins-" + Guid.NewGuid().ToString("N").Substring(0, 6));
        try
        {
            switch (args[3])
            {
                case "basico": Basics(); break;
                case "problemas": Problems(); break;
                case "cortes": PowerCuts(); break;
                case "bajadas": Finding(); Updates(); break;
                default: throw new ArgumentException(args[3]);
            }
        }
        finally { Tools.DeleteFolder(root); }
        Console.WriteLine(failed > 0 ? failed + " FALLOS" : "TODO BIEN");
        return failed > 0 ? 1 : 0;
    }

    static void Basics()
    {
        var s = Fake("basico"); var before = Snapshot(s.Hades);
        Check(s.GetState().Version == null, "al principio no hay nada instalado");
        s.Install(Load(zip), program);
        var need = new[] { @"x64\Xinput9_1_0.dll", @"x64Vk\HadesModCore.dll", @"Content\Mods\HcoOnline\HcoNet.dll", @"Content\Mods\HcoOnline\HadesCoopOnline.exe", @"Content\Mods\HcoOnline\SharedEnemies.lua", @"Content\Game\Animations\ZHcoOnline.sjson", @"Content\Mods\TN_CoopMod\hooks\RunHooks.lua", @"Content\Mods\TN_MainMenuApi\init.lua", @"Content\Mods\HcoOnline\licencias\HadesCoopMod.txt" };
        Check(need.All(p => File.Exists(At(s, p))), "archivos en su lugar, tambien para Vulkan");
        Check(!Directory.GetFiles(s.Hades, "*", SearchOption.AllDirectories).Any(f => f.EndsWith(".log") || f.EndsWith(".ps1") || f.EndsWith(".tmp") || f.Contains("hco-temporal") || f.EndsWith("hco-config.txt")), "sin archivos sobrantes");
        var state = s.GetState();
        Check(state.Version == Load(zip).Version && state.Missing.Count + state.Changed.Count == 0, "dice la version instalada y que esta completa");
        var copies = Directory.GetDirectories(s.Backups);
        Check(copies.Length == 1 && File.ReadAllText(copies[0] + @"\otra\Profile2.sav") == "partida 2", "partidas copiadas");

        Text(At(s, Setup.Mod + "hco-config.txt"), "color = FF00AA"); Text(At(s, Setup.Mod + "hco.log"), "log");
        Text(At(s, Setup.Mod + "hco-reconnect.txt"), "123 456");
        Text(At(s, Setup.Mod + "hco-reconnect.txt.part"), "123");
        s.Install(Load(zip), program);
        Check(Directory.GetDirectories(s.Backups).Length == 1, "si las partidas no cambiaron no hace otra copia");
        Text(s.Saves + @"\Profile1.sav", "partida mas avanzada"); Thread.Sleep(1100);
        s.Install(Load(Repack("7.0.1", "Content/Mods/HcoOnline/Look.lua")), program);
        Check(s.GetState().Version == new Version(7, 0, 1) && File.ReadAllText(At(s, Setup.Mod + "Menu.lua")) == "-- 7.0.1", "actualiza encima");
        Check(!File.Exists(At(s, Setup.Mod + "Look.lua")), "quita lo que la version nueva ya no trae");
        Check(File.ReadAllText(At(s, Setup.Mod + "hco-config.txt")) == "color = FF00AA", "conserva tu color");
        Check(File.ReadAllText(At(s, Setup.Mod + "hco-reconnect.txt")) == "123 456", "conserva el identificador al reparar o actualizar");
        Check(Directory.GetDirectories(s.Backups).Length == 2, "si jugaste, copia las partidas otra vez");

        File.Delete(At(s, @"x64\HadesModCore.dll")); File.AppendAllText(At(s, Setup.Mod + "Online.lua"), "-- roto");
        state = s.GetState();
        Check(state.Missing.Count == 1 && state.Changed.Count == 1, "nota un archivo que falta y otro cambiado");
        s.Install(Load(zip), program); state = s.GetState();
        Check(state.Missing.Count + state.Changed.Count == 0, "reparar lo arregla");
        Check(s.Uninstall().Count == 0 && Snapshot(s.Hades) == before, "despues de desinstalar queda identico al original");

        s.Install(Load(zip), program);
        File.AppendAllText(At(s, @"Content\Mods\TN_CoopMod\config.lua"), "-- editado");
        Check(s.Uninstall().Single().EndsWith("config.lua") && File.Exists(At(s, @"Content\Mods\TN_CoopMod\config.lua")), "al desinstalar deja un archivo que editaste");
        Check(File.ReadAllText(s.Saves + @"\Profile1.sav") == "partida mas avanzada", "las partidas originales no cambian");

        // Instalado con los .bat de la prueba 2 o la 0.3.0: otra lista, con BOM, y archivos que ya no existen.
        var old = Fake("vieja"); before = Snapshot(old.Hades);
        var files = new Dictionary<string, string> { { @"x64\Xinput9_1_0.dll", "vieja" }, { Setup.Mod + "HcoNet.dll", "vieja" }, { Setup.Mod + "actualizar.ps1", "vieja" } };
        foreach (var f in files) Text(At(old, f.Key), f.Value);
        File.WriteAllText(At(old, "hco-instalado.json"), "{\r\n \"creoMods\":  true,\r\n \"archivos\":  [" + string.Join(",", files.Select(f => "{\"ruta\": \"" + f.Key.Replace("\\", "\\\\") + "\", \"sha256\": \"" + Tools.Hash(Encoding.UTF8.GetBytes(f.Value)) + "\"}")) + "]\r\n}", new UTF8Encoding(true));
        Check(old.GetState().Version == new Version(0, 2, 0), "reconoce la prueba 2");
        old.Install(Load(zip), program);
        Check(old.GetState().Version == Load(zip).Version && !File.Exists(At(old, Setup.Mod + "actualizar.ps1")), "actualiza desde los .bat anteriores");
        old.Uninstall();
        Check(Snapshot(old.Hades) == before, "y se quita sin dejar nada");

        // Aparece en las aplicaciones de Windows. Con otro nombre, para no tocar la instalacion real.
        var r = Fake("registro"); r.RegistryName = "HadesCoopOnline-prueba-" + Path.GetFileName(root);
        var key = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Uninstall\" + r.RegistryName;
        r.Install(Load(zip), program); var command = Registry.GetValue(key, "UninstallString", null) as string;
        r.Uninstall();
        Check(command == "\"" + At(r, Setup.Program) + "\" --desinstalar" && Registry.GetValue(key, "UninstallString", null) == null, "aparece en las aplicaciones de Windows y se va al desinstalar");
    }

    static void Problems()
    {
        var s = Fake("problemas");
        Text(At(s, @"x64\Xinput9_1_0.dll"), "ajeno"); var before = Snapshot(s.Hades);
        Check(Fails(() => s.Install(Load(zip), program)) == "Ya hay otro mod instalado" && Snapshot(s.Hades) == before, "si hay otro mod, no toca nada");
        File.WriteAllBytes(At(s, @"x64\Xinput9_1_0.dll"), Load(zip).Files[@"x64\Xinput9_1_0.dll"]); before = Snapshot(s.Hades);
        s.Install(Load(zip), program); s.Uninstall();
        Check(Snapshot(s.Hades) == before, "si ya estaba el mismo mod base, lo usa y no se lo lleva");
        File.Delete(At(s, @"x64\Xinput9_1_0.dll"));

        s.Install(Load(zip), program); before = Snapshot(s.Hades);
        using (new FileStream(At(s, Setup.Mod + "Menu.lua"), FileMode.Open, FileAccess.Read, FileShare.Read))
            Check(Fails(() => s.Install(Load(Repack("7.0.1")), program)) == "Otro programa está usando un archivo", "avisa si un archivo esta en uso");
        Check(Snapshot(s.Hades) == before && s.GetState().Changed.Count == 0, "y deja la version anterior entera");
        s.Moving = p => { if (p.EndsWith("Menu.lua")) File.Delete(At(s, @"hco-temporal\nuevo\" + p)); };
        Check(Fails(() => s.Install(Load(Repack("7.0.1")), program)) == "El antivirus bloqueó un archivo" && Snapshot(s.Hades) == before, "si el antivirus quita un archivo, vuelve atras");
        s.Moving = delegate { };

        var bad = (byte[])zip.Clone(); bad[bad.Length / 2] ^= 1;
        Check(Fails(() => new Payload(bad, Tools.Hash(zip))) == "Este archivo está dañado", "nota un archivo mal descargado");
        foreach (var path in new[] { "Content/Mods/../../afuera.txt", "C:/afuera.txt", "Content/Scripts/Main.lua", "Content/Game/Animations/ZagreusVFX.sjson", "x64/a/b.dll" })
            Check(Fails(() => Load(Repack("7.0.1", null, path))) == "Este archivo está dañado", "no acepta " + path);

        // La lista de lo instalado, cambiada para que borre otra cosa.
        var victim = Text(Path.Combine(root, @"problemas\ajeno.txt"), "ajeno");
        var hash = Tools.HashFile(victim); var main = Tools.HashFile(At(s, @"Content\Scripts\Main.lua"));
        File.WriteAllText(At(s, "hco-instalado.json"), "{\"creoMods\":false,\"archivos\":[{\"ruta\":\"..\\\\ajeno.txt\",\"sha256\":\"" + hash + "\"},{\"ruta\":\"Content\\\\Scripts\\\\Main.lua\",\"sha256\":\"" + main + "\"}]}");
        s.Uninstall();
        Check(File.Exists(victim) && File.Exists(At(s, @"Content\Scripts\Main.lua")), "una lista cambiada no borra archivos ajenos");

        var folder = Fake("carpeta");
        File.Delete(At(folder, @"x64\EngineWin64s.pdb")); Check(Fails(folder.CheckFolder) == "A Hades le faltan archivos", "avisa si a Hades le faltan archivos");
        File.Delete(At(folder, @"x64\steam_api64.dll")); Check(Fails(folder.CheckFolder) == "Este Hades no es el de Steam", "avisa si no es el de Steam");
        File.Delete(At(folder, @"x64\Hades.exe")); Check(Fails(folder.CheckFolder) == "Esa carpeta no es la de Hades", "avisa si la carpeta no es");

        // Hades abierto: un programa con ese nombre, en esa carpeta.
        var open = Fake("abierto");
        var stub = Text(Path.Combine(root, "wait-only.cs"), "class Stub { static void Main() { System.Threading.Thread.Sleep(60000); } }");
        var csc = Path.Combine(System.Runtime.InteropServices.RuntimeEnvironment.GetRuntimeDirectory(), "csc.exe");
        using (var compiler = Process.Start(new ProcessStartInfo(csc, "/nologo /target:winexe /out:\"" + At(open, @"x64\Hades.exe") + "\" \"" + stub + "\"")
            { UseShellExecute = false, CreateNoWindow = true })) {
            compiler.WaitForExit();
            if (compiler.ExitCode != 0) throw new InvalidOperationException("No compilo el Hades simulado");
        }
        before = Snapshot(open.Hades);
        var game = Process.Start(new ProcessStartInfo(At(open, @"x64\Hades.exe")) { UseShellExecute = false, CreateNoWindow = true });
        try { Check(Fails(() => open.Install(Load(zip), program)) == "Hades está abierto" && Snapshot(open.Hades) == before, "no instala con Hades abierto"); }
        finally { game.Kill(); game.WaitForExit(); }

        // Una carpeta donde Windows no deja escribir.
        var closed = Fake("cerrada"); before = Snapshot(closed.Hades);
        var info = new DirectoryInfo(closed.Hades); var rule = new System.Security.AccessControl.FileSystemAccessRule(System.Security.Principal.WindowsIdentity.GetCurrent().User, System.Security.AccessControl.FileSystemRights.CreateFiles, System.Security.AccessControl.AccessControlType.Deny);
        var acl = info.GetAccessControl(); acl.AddAccessRule(rule); info.SetAccessControl(acl);
        try { Check(Fails(() => closed.Install(Load(zip), program)) == "permiso", "si falta permiso, lo pide"); }
        finally { acl.RemoveAccessRule(rule); info.SetAccessControl(acl); }
        Check(Snapshot(closed.Hades) == before, "y no deja nada a medias");
    }

    static void PowerCuts()
    {
        var self = Process.GetCurrentProcess().MainModule.FileName;
        var modes = new[] { "poner", "subir", "quitar" };
        var names = new[] { "al instalar", "al actualizar", "al desinstalar" };
        for (var m = 0; m < modes.Length; m++)
        {
            var s = Fake("corte-" + modes[m]); var folder = Path.GetDirectoryName(s.Hades);
            if (m > 0) s.Install(Load(zip), program);
            var before = Snapshot(s.Hades); int good = 0, cut = 0;
            foreach (var stop in m == 1 ? new[] { 0, 1, 2, 3 } : new[] { 0, 1, 2, 5, 30, 60 })
            {
                using (var p = Process.Start(new ProcessStartInfo(self, string.Join(" ", new[] { zipPath(), program, folder, modes[m], stop.ToString() }.Select(a => "\"" + a + "\""))) { UseShellExecute = false, CreateNoWindow = true }))
                    if (!p.WaitForExit(20000)) { p.Kill(); continue; }
                var again = Open(folder);
                if (again.IsInterrupted) cut++;
                again.Recover();
                if (Snapshot(s.Hades) == before) good++;
            }
            var all = m == 1 ? 4 : 6;
            Check(cut >= 3 && good == all, "si se corta la luz " + names[m] + ", vuelve atras (" + good + " de " + all + " momentos)");
        }
    }
    static string zipPath() { return Path.GetFullPath(Environment.GetCommandLineArgs()[1]); }

    static void Finding()
    {
        var steam = Path.Combine(root, "Steam"); var other = Path.Combine(root, @"Otro disco\Juegos ñ");
        Text(other + @"\steamapps\common\Hades\x64\Hades.exe", "exe");
        Text(steam + @"\steamapps\libraryfolders.vdf", "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"" + steam.Replace("\\", "\\\\") + "\"\n\t}\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\"" + other.Replace("\\", "\\\\") + "\"\n\t}\n}");
        Check(Setup.Find(new[] { Path.Combine(root, "nada"), steam.Replace('\\', '/') }) == other + @"\steamapps\common\Hades", "encuentra Hades en otro disco");
        Check(Setup.Find(new[] { Path.Combine(root, "nada") }) == null, "dice si no esta");
        var hades = other + @"\steamapps\common\Hades";
        Check(Setup.FolderOf(hades + "\\" + Setup.Program) == hades && Setup.FolderOf(root + @"\HadesCoopOnline.exe") == null, "sabe si es la copia instalada");
    }

    static void Updates()
    {
        var down = Path.Combine(root, "bajadas"); Directory.CreateDirectory(down);
        Text(down + @"\HadesCoopOnline-9.9.9.exe", "no soy un programa");
        // An executable we built for the tests, not a renamed Windows binary.
        File.Copy(System.Reflection.Assembly.GetExecutingAssembly().Location, down + @"\HadesCoopOnline-8.8.8.exe");
        Check(Update.InFolder(down) == null, "en Descargas ignora los que no son el mod");
        File.Copy(program, down + @"\HadesCoopOnline-0.0.1 (1).exe");
        var found = Update.InFolder(down);
        Check(found != null && found.Version == Load(zip).Version, "en Descargas reconoce el mod por dentro, no por el nombre");

        var data = File.ReadAllBytes(program); var hash = Tools.Hash(data).ToLower();
        var web = "http://localhost:" + new Random().Next(20000, 40000); var json = ""; var served = data;
        var listener = new HttpListener(); listener.Prefixes.Add(web + "/"); listener.Start();
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                while (true)
                {
                    var c = listener.GetContext(); var path = c.Request.Url.AbsolutePath;
                    var body = path == "/repos/prueba/mod/releases/latest" ? Encoding.UTF8.GetBytes(json) : path.EndsWith(".exe") ? served : null;
                    if (body == null) c.Response.StatusCode = 404; else { c.Response.ContentLength64 = body.Length; c.Response.OutputStream.Write(body, 0, body.Length); }
                    c.Response.Close();
                }
            }
            catch (Exception) { }
        });
        Func<string, string, string> release = (url, digest) => "{\"tag_name\":\"v7.0.2\",\"assets\":[{\"name\":\"codigo-7.0.2.zip\",\"browser_download_url\":\"x\",\"digest\":null},{\"name\":\"HadesCoopOnline-7.0.2.exe\",\"browser_download_url\":\"" + url + "\",\"digest\":\"sha256:" + digest + "\"}]}";
        var good = web + "/prueba/mod/releases/download/v7.0.2/HadesCoopOnline-7.0.2.exe";
        json = release(good, hash);
        var update = Update.Published("prueba/mod", web, web); double last = 0;
        Check(update.Version == new Version(7, 0, 2), "ve la version publicada");
        Check(Tools.HashFile(update.Download(Path.Combine(root, "nueva"), p => last = p)) == hash.ToUpper() && last == 1, "la descarga y la comprueba");
        served = new byte[] { 1, 2, 3 };
        Check(Fails(() => update.Download(Path.Combine(root, "mala"), delegate { })) == "La descarga no es de fiar" && !Directory.Exists(Path.Combine(root, "mala")), "rechaza una descarga alterada");
        json = release(web + "/otro/mod/HadesCoopOnline-7.0.2.exe", hash);
        Check(Fails(() => Update.Published("prueba/mod", web, web)) == "La descarga no es de fiar", "rechaza un archivo de otra pagina");
        json = "<html>";
        Check(Fails(() => Update.Published("prueba/mod", web, web)) == "La descarga no es de fiar", "rechaza una respuesta que no entiende");
        Check(Update.Published("prueba/vacio", web, web) == null && Update.Published("", web, web) == null, "si no hay nada publicado, lo dice sin error");
        listener.Stop();
        Check(Fails(() => Update.Published("prueba/mod", web, web)) == "No pude ver si hay una versión nueva", "avisa si no hay conexion");
    }
}
