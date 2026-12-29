// Instala, repara, actualiza y quita el mod. No sabe nada de la ventana: la usan App.cs y tests\test_instalador.cs.
// Regla principal: o queda todo instalado, o Hades queda como estaba. Tambien si se corta la luz a la mitad.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace Hco
{
    // Un problema con su explicacion para la persona.
    public class Problem : Exception
    {
        public readonly string Title;
        public Problem(string title, string text, Exception cause = null) : base(text, cause) { Title = title; }
    }

    // Windows no deja escribir en la carpeta de Hades: hay que pedir permiso de administrador.
    public class NeedsPermission : Exception { }

    public static class Tools
    {
        public static string Hash(byte[] data)
        {
            using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "");
        }

        public static string HashFile(string path)
        {
            using (var sha = SHA256.Create())
            using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                return BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
        }

        public static bool Same(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

        public static Version ParseVersion(string text)
        {
            var m = Regex.Match(text ?? "", @"^\s*v?(\d{1,4}\.\d{1,4}\.\d{1,4})(\.0)?\s*$");
            return m.Success ? new Version(m.Groups[1].Value) : null;
        }

        public static byte[] ReadAll(Stream stream, long limit)
        {
            var result = new MemoryStream();
            var buffer = new byte[65536];
            for (int n; (n = stream.Read(buffer, 0, buffer.Length)) > 0;)
            {
                result.Write(buffer, 0, n);
                if (result.Length > limit) throw new InvalidDataException("Archivo demasiado grande");
            }
            return result.ToArray();
        }

        // Llega al disco antes de seguir: si se corta la luz, lo anotado es cierto.
        public static void Write(string path, byte[] data)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            using (var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                file.Write(data, 0, data.Length);
                file.Flush(true);
            }
        }

        public static void Delete(string path)
        {
            if (!File.Exists(path)) return;
            File.SetAttributes(path, FileAttributes.Normal);
            File.Delete(path);
        }

        public static void DeleteFolder(string path)
        {
            if (!Directory.Exists(path)) return;
            foreach (var file in Directory.GetFiles(path, "*", SearchOption.AllDirectories)) Delete(file);
            Directory.Delete(path, true);
        }
    }

    // Lo que trae este programa adentro: los archivos del mod, con su ruta dentro de la carpeta de Hades.
    public class Payload
    {
        public readonly Dictionary<string, byte[]> Files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        public readonly Version Version;
        public readonly string Repository; // usuario/repositorio de GitHub donde salen las versiones, o vacio

        public Payload(byte[] zip, string sha256)
        {
            if (!Tools.Same(Tools.Hash(zip), (sha256 ?? "").Trim())) throw Damaged();
            using (var archive = new ZipArchive(new MemoryStream(zip)))
                foreach (var entry in archive.Entries)
                {
                    var name = entry.FullName.Replace('/', '\\');
                    if (name.EndsWith("\\")) continue;
                    if (!Setup.IsAllowed(name)) throw Damaged();
                    using (var stream = entry.Open()) Files[name] = Tools.ReadAll(stream, 50 << 20);
                }
            Version = Tools.ParseVersion(Text("version.txt"));
            if (Version == null || !Files.ContainsKey(Setup.Mod + "HcoNet.dll")) throw Damaged();
            Repository = Text("actualizaciones.txt").Split('\n').Select(l => l.Trim())
                .FirstOrDefault(l => Regex.IsMatch(l, @"^[\w-]{1,39}/[\w.-]{1,100}$")) ?? "";
        }

        public string Text(string name)
        {
            byte[] data;
            if (!Files.TryGetValue(Setup.Mod + name, out data)) return "";
            using (var reader = new StreamReader(new MemoryStream(data), Encoding.UTF8)) return reader.ReadToEnd();
        }

        static Problem Damaged()
        {
            return new Problem("Este archivo está dañado", "No se descargó completo. Vuelve a descargarlo y ábrelo otra vez.");
        }
    }

    public class State
    {
        public Version Version; // null: no esta instalado
        public readonly List<string> Missing = new List<string>(), Changed = new List<string>();
    }

    public class Setup
    {
        public const string Mod = @"Content\Mods\HcoOnline\", Program = Mod + "HadesCoopOnline.exe";
        const string ManifestName = "hco-instalado.json", Work = "hco-temporal";
        static readonly string[] Written = { Mod + "hco.log", Mod + "hco-config.txt", Mod + "hco-reconnect.txt", Mod + "hco-reconnect.txt.part" }; // los crea el mod al jugar

        class Entry { public string Path, Hash; public bool Old; }
        class Manifest { public bool CreatedMods; public readonly List<Entry> Files = new List<Entry>(); }

        public readonly string Hades;
        public string Saves, Backups;
        public string RegistryName = "HadesCoopOnline"; // vacio: no aparece en las aplicaciones de Windows
        public Action<double, string> Progress = delegate { };
        public Action<string> Moving = delegate { }; // antes de poner cada archivo (pruebas)

        public Setup(string hades)
        {
            Hades = Path.GetFullPath(hades).TrimEnd('\\');
            var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            Saves = Path.Combine(documents, @"Saved Games\Hades");
            Backups = Path.Combine(documents, Texts.T("Hades - copia de seguridad"));
        }

        string At(string path) { return Path.Combine(Hades, path); }
        string New(string path) { return Path.Combine(Hades, Work, "nuevo", path); }
        string Old(string path) { return Path.Combine(Hades, Work, "viejo", path); }
        string PlanPath { get { return Path.Combine(Hades, Work, "plan.json"); } }

        // Los colores del dash. El juego solo lee los efectos de su propia carpeta, y este archivo es nuestro.
        const string Art = @"Content\Game\Animations\ZHcoOnline.sjson";

        // Solo se toca esto. La lista de lo instalado es un archivo que cualquiera puede cambiar.
        public static bool IsAllowed(string path)
        {
            return !path.Split('\\').Any(p => p == ".." || p == "." || p == "") && path.IndexOfAny(new[] { ':', '/' }) < 0 &&
                   (Regex.IsMatch(path, @"^(x64|x64Vk)\\[^\\]+$", RegexOptions.IgnoreCase) ||
                    path.Equals(Art, StringComparison.OrdinalIgnoreCase) ||
                    path.StartsWith(@"Content\Mods\", StringComparison.OrdinalIgnoreCase));
        }

        // ---- Encontrar Hades ----

        public static IEnumerable<string> SteamFolders()
        {
            foreach (var key in new[] { @"HKEY_CURRENT_USER\Software\Valve\Steam", @"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", @"HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam" })
                foreach (var name in new[] { "SteamPath", "InstallPath" })
                {
                    var value = Registry.GetValue(key, name, null) as string;
                    if (!string.IsNullOrWhiteSpace(value)) yield return value;
                }
            yield return @"C:\Program Files (x86)\Steam";
        }

        // Steam anota en libraryfolders.vdf las bibliotecas que hay en otros discos. Devuelve null si no esta.
        public static string Find(IEnumerable<string> steamFolders)
        {
            foreach (var folder in steamFolders)
            {
                var libraries = new List<string> { folder.Replace('/', '\\').TrimEnd('\\') };
                try
                {
                    foreach (var line in File.ReadAllLines(libraries[0] + @"\steamapps\libraryfolders.vdf"))
                    {
                        var m = Regex.Match(line, "^\\s*\"path\"\\s+\"(.+)\"\\s*$");
                        if (m.Success) libraries.Add(m.Groups[1].Value.Replace(@"\\", @"\").TrimEnd('\\'));
                    }
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                foreach (var library in libraries)
                    if (File.Exists(library + @"\steamapps\common\Hades\x64\Hades.exe")) return library + @"\steamapps\common\Hades";
            }
            return null;
        }

        // La carpeta de Hades si el programa es el que quedo instalado con el mod; si no, null.
        public static string FolderOf(string program)
        {
            if (!program.EndsWith("\\" + Program, StringComparison.OrdinalIgnoreCase)) return null;
            var folder = program.Substring(0, program.Length - Program.Length - 1);
            return File.Exists(folder + @"\x64\Hades.exe") ? folder : null;
        }

        public void CheckFolder()
        {
            if (!File.Exists(At(@"x64\Hades.exe")))
                throw new Problem("Esa carpeta no es la de Hades", "Elige la carpeta “Hades” que está dentro de “steamapps\\common”.");
            if (!File.Exists(At(@"x64\steam_api64.dll")))
                throw new Problem("Este Hades no es el de Steam", "El mod usa Steam para conectarse con tus amigos. No funciona con la versión de Epic ni con otras.");
            if (!File.Exists(At(@"x64\EngineWin64s.dll")) || !File.Exists(At(@"x64\EngineWin64s.pdb")) || !Directory.Exists(At(@"Content\Scripts")))
                throw new Problem("A Hades le faltan archivos", "En Steam: clic derecho en Hades > Propiedades > Archivos instalados > Verificar. Después vuelve a intentar.");
        }

        public bool IsRunning()
        {
            foreach (var process in Process.GetProcessesByName("Hades"))
                using (process)
                    try
                    {
                        if (process.HasExited) continue;
                        if (process.MainModule.FileName.StartsWith(Hades + "\\", StringComparison.OrdinalIgnoreCase)) return true;
                    }
                    catch (Exception) { return true; } // no se puede saber cual es: se supone que es este
            return false;
        }

        // ---- Que hay instalado ----

        Manifest ReadManifest()
        {
            var result = new Manifest();
            if (!File.Exists(At(ManifestName))) return result;
            try
            {
                var data = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(File.ReadAllText(At(ManifestName)));
                result.CreatedMods = data.ContainsKey("creoMods") && data["creoMods"] as bool? == true;
                foreach (var item in ((object[])data["archivos"]).Cast<Dictionary<string, object>>())
                {
                    var path = (string)item["ruta"];
                    if (IsAllowed(path)) result.Files.Add(new Entry { Path = path, Hash = (string)item["sha256"], Old = item.ContainsKey("viejo") });
                }
            }
            catch (Exception e)
            {
                if (e is IOException || e is UnauthorizedAccessException) throw;
                return new Manifest(); // ilegible: como si no estuviera
            }
            return result;
        }

        static byte[] WriteManifest(Manifest m)
        {
            var files = m.Files.OrderBy(f => f.Path, StringComparer.OrdinalIgnoreCase).Select(f =>
            {
                var item = new Dictionary<string, object> { { "ruta", f.Path }, { "sha256", f.Hash } };
                if (f.Old) item["viejo"] = true;
                return item;
            }).ToArray();
            return Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(new Dictionary<string, object> { { "creoMods", m.CreatedMods }, { "archivos", files } }));
        }

        public State GetState()
        {
            var state = new State();
            var manifest = ReadManifest();
            if (manifest.Files.Count == 0 && !File.Exists(At(Mod + "HcoNet.dll"))) return state;
            foreach (var file in manifest.Files.Where(f => !f.Old))
                if (!File.Exists(At(file.Path))) state.Missing.Add(file.Path);
                else if (!Tools.Same(Tools.HashFile(At(file.Path)), file.Hash)) state.Changed.Add(file.Path);
            var version = At(Mod + "version.txt");
            state.Version = (File.Exists(version) ? Tools.ParseVersion(File.ReadAllText(version)) : null) ?? new Version(0, 2, 0); // la prueba 2 no lo traia
            return state;
        }

        // ---- Todo o nada ----

        // Prepara los archivos nuevos en hco-temporal, anota el plan y recien entonces los mueve a su lugar.
        // Mientras exista plan.json el cambio no termino, y Recover lo deshace.
        void Apply(Dictionary<string, byte[]> add, List<string> remove, bool createdMods)
        {
            double done = 0, total = add.Count * 2 + remove.Count + 1;
            foreach (var file in add)
            {
                Tools.Write(New(file.Key), file.Value);
                Progress(++done / total, "Preparando los archivos");
            }
            var plan = add.Keys.Concat(remove).Select(p => new Dictionary<string, object> { { "ruta", p }, { "estaba", File.Exists(At(p)) } }).ToArray();
            var text = new JavaScriptSerializer().Serialize(new Dictionary<string, object> { { "creoMods", createdMods }, { "archivos", plan } });
            Tools.Write(PlanPath + ".tmp", Encoding.UTF8.GetBytes(text));
            File.Move(PlanPath + ".tmp", PlanPath);
            try
            {
                foreach (var path in add.Keys.Concat(remove))
                {
                    Moving(path);
                    if (File.Exists(At(path)))
                    {
                        Directory.CreateDirectory(Path.GetDirectoryName(Old(path)));
                        File.Move(At(path), Old(path));
                    }
                    if (add.ContainsKey(path))
                    {
                        Directory.CreateDirectory(Path.GetDirectoryName(At(path)));
                        File.Move(New(path), At(path));
                    }
                    Progress(++done / total, add.Count > 0 ? "Copiando a la carpeta de Hades" : "Quitando los archivos del mod");
                }
                foreach (var file in add)
                    if (!File.Exists(At(file.Key)) || !Tools.Same(Tools.HashFile(At(file.Key)), Tools.Hash(file.Value)))
                        throw new FileNotFoundException("No quedó bien copiado", At(file.Key));
            }
            catch (Exception)
            {
                Recover();
                throw;
            }
            Tools.Delete(PlanPath); // desde aca esta hecho
            try { Tools.DeleteFolder(At(Work)); } catch (Exception) { } // lo que quede se borra la proxima vez
        }

        public bool IsInterrupted { get { return File.Exists(PlanPath); } }

        // Deshace un cambio que no llego a terminar. Se puede repetir sin problema.
        public void Recover()
        {
            if (!Directory.Exists(At(Work))) return;
            if (File.Exists(PlanPath))
            {
                var plan = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(File.ReadAllText(PlanPath));
                var paths = new List<string>();
                foreach (var item in ((object[])plan["archivos"]).Cast<Dictionary<string, object>>().Reverse())
                {
                    var path = (string)item["ruta"];
                    if (path != ManifestName && !IsAllowed(path)) continue;
                    paths.Add(path);
                    if (File.Exists(Old(path)))
                    {
                        Tools.Delete(At(path));
                        Directory.CreateDirectory(Path.GetDirectoryName(At(path)));
                        File.Move(Old(path), At(path));
                    }
                    else if (!(bool)item["estaba"]) Tools.Delete(At(path));
                    // Si estaba y no hay copia, no se llego a tocar.
                }
                RemoveEmpty(paths, (bool)plan["creoMods"]);
                Tools.Delete(PlanPath);
            }
            try { Tools.DeleteFolder(At(Work)); } catch (Exception) { }
        }

        void RemoveEmpty(IEnumerable<string> paths, bool createdMods)
        {
            const string mods = @"Content\Mods";
            var folders = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var path in paths)
                for (var folder = Path.GetDirectoryName(path); folder.Length > mods.Length && folder.StartsWith(mods + "\\", StringComparison.OrdinalIgnoreCase); folder = Path.GetDirectoryName(folder))
                    folders.Add(folder);
            if (createdMods) folders.Add(mods);
            foreach (var folder in folders.OrderByDescending(f => f.Length))
                if (Directory.Exists(At(folder)) && !Directory.EnumerateFileSystemEntries(At(folder)).Any())
                    try { Directory.Delete(At(folder)); } catch (IOException) { }
        }

        void CheckReady()
        {
            CheckFolder();
            if (IsRunning()) throw new Problem("Hades está abierto", "Ciérralo y vuelve a intentar.");
            try
            {
                foreach (var folder in new[] { Hades, At("x64"), At("Content") })
                {
                    var probe = Path.Combine(folder, "hco-permiso.tmp");
                    File.WriteAllText(probe, "");
                    File.Delete(probe);
                }
            }
            catch (UnauthorizedAccessException) { throw new NeedsPermission(); }
            Recover();
        }

        // Los errores de disco, dichos de forma que sirvan.
        static Problem Explain(Exception e)
        {
            var code = e.HResult & 0xFFFF;
            if (e is Problem) return (Problem)e;
            if (code == 112 || code == 39) return new Problem("No hay espacio en el disco", "Libera un poco y vuelve a intentar. Hades quedó como estaba.", e);
            if (code == 225 || code == 226 || e is FileNotFoundException)
                return new Problem("El antivirus bloqueó un archivo", "Hades quedó como estaba. Mira en Seguridad de Windows > Historial de protección cuál fue.", e);
            if (code == 32 || code == 33 || code == 5)
                return new Problem("Otro programa está usando un archivo", "Hades quedó como estaba. Reinicia el PC y vuelve a intentar.", e);
            return new Problem("No se pudo terminar", "Hades quedó como estaba. Vuelve a intentar; si se repite, copia los detalles y mándalos.", e);
        }

        // ---- Instalar y quitar ----

        // program: este mismo .exe, que queda junto al mod para actualizar y desinstalar.
        public void Install(Payload payload, string program)
        {
            CheckReady();
            try
            {
                var previous = ReadManifest();
                var ours = new HashSet<string>(previous.Files.Select(f => f.Path), StringComparer.OrdinalIgnoreCase);
                var files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                foreach (var file in payload.Files)
                {
                    files[file.Key] = file.Value;
                    if (file.Key.StartsWith(@"x64\", StringComparison.OrdinalIgnoreCase) && File.Exists(At(@"x64Vk\Hades.exe")))
                        files["x64Vk" + file.Key.Substring(3)] = file.Value;
                }
                files[Program] = File.ReadAllBytes(program);

                var manifest = new Manifest { CreatedMods = previous.CreatedMods || !Directory.Exists(At(@"Content\Mods")) };
                var add = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var foreign = new List<string>();
                foreach (var file in files)
                {
                    var hash = Tools.Hash(file.Value);
                    var exists = File.Exists(At(file.Key));
                    var same = exists && Tools.Same(Tools.HashFile(At(file.Key)), hash);
                    var mine = ours.Contains(file.Key) || file.Key.StartsWith(Mod, StringComparison.OrdinalIgnoreCase);
                    if (exists && !mine)
                    {
                        // Igual al nuestro: lo puso otra instalacion del mismo mod base. Sirve, y no es nuestro para quitarlo.
                        if (!same) foreign.Add(file.Key);
                        continue;
                    }
                    manifest.Files.Add(new Entry { Path = file.Key, Hash = hash });
                    if (!same) add[file.Key] = file.Value;
                }
                if (foreign.Count > 0)
                    throw new Problem("Ya hay otro mod instalado", Texts.T("Usa los mismos archivos que este, así que no cambié nada. Quítalo y vuelve a intentar.") + "\n" +
                        foreign[0] + (foreign.Count > 1 ? " " + Texts.T("y {0} más", foreign.Count - 1) : ""));

                // Lo que traia una version anterior y ya no hace falta. Si lo cambiaron, se deja.
                var remove = new List<string>();
                foreach (var file in previous.Files.Where(f => !files.ContainsKey(f.Path) && File.Exists(At(f.Path))))
                    if (Tools.Same(Tools.HashFile(At(file.Path)), file.Hash)) remove.Add(file.Path);
                    else manifest.Files.Add(new Entry { Path = file.Path, Hash = file.Hash, Old = true });

                Progress(0, "Copiando tus partidas");
                BackUp();
                add[ManifestName] = WriteManifest(manifest);
                Apply(add, remove, manifest.CreatedMods && previous.Files.Count == 0);
                RemoveEmpty(remove, false);
            }
            catch (UnauthorizedAccessException e) { throw Explain(e); }
            catch (IOException e) { throw Explain(e); }
            Register(payload.Version);
            Progress(1, "");
        }

        // Devuelve los archivos que dejo porque alguien los cambio despues de instalar.
        public List<string> Uninstall()
        {
            CheckReady();
            var kept = new List<string>();
            try
            {
                var manifest = ReadManifest();
                var remove = new List<string>();
                foreach (var file in manifest.Files.Where(f => File.Exists(At(f.Path))))
                    if (Tools.Same(Tools.HashFile(At(file.Path)), file.Hash)) remove.Add(file.Path);
                    else kept.Add(file.Path);
                remove.AddRange(Written.Where(p => File.Exists(At(p)) && !remove.Contains(p)));
                if (File.Exists(At(ManifestName))) remove.Add(ManifestName);
                Apply(new Dictionary<string, byte[]>(), remove, false);
                RemoveEmpty(remove, manifest.CreatedMods);
            }
            catch (UnauthorizedAccessException e) { throw Explain(e); }
            catch (IOException e) { throw Explain(e); }
            Unregister();
            Progress(1, "");
            return kept;
        }

        // ---- Partidas ----

        static Dictionary<string, string> Hashes(string folder)
        {
            return Directory.GetFiles(folder, "*", SearchOption.AllDirectories)
                .ToDictionary(f => f.Substring(folder.Length + 1), Tools.HashFile, StringComparer.OrdinalIgnoreCase);
        }

        // Copia las partidas y comprueba la copia. Si la ultima ya es igual, no hace otra.
        void BackUp()
        {
            if (!Directory.Exists(Saves)) return;
            var saves = Path.GetFullPath(Saves).TrimEnd('\\');
            var original = Hashes(saves);
            if (original.Count == 0) return;
            Directory.CreateDirectory(Backups);
            var last = Directory.GetDirectories(Backups).Where(d => Regex.IsMatch(Path.GetFileName(d), @"^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d$")).OrderBy(d => d, StringComparer.Ordinal).LastOrDefault();
            if (last != null && Equal(original, Hashes(last))) return;
            var target = Path.Combine(Backups, DateTime.Now.ToString("yyyy-MM-dd_HH-mm-ss"));
            foreach (var path in original.Keys)
            {
                var from = Path.Combine(saves, path); var to = Path.Combine(target, path);
                Directory.CreateDirectory(Path.GetDirectoryName(to));
                File.Copy(from, to, true);
            }
            if (!Equal(original, Hashes(target)))
                throw new Problem("No pude copiar tus partidas", "No se instaló nada. Cierra Hades y Steam, y vuelve a intentar.");
        }

        static bool Equal(Dictionary<string, string> a, Dictionary<string, string> b)
        {
            return a.Count == b.Count && a.All(f => b.ContainsKey(f.Key) && b[f.Key] == f.Value);
        }

        // ---- Lista de aplicaciones de Windows ----

        const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\";

        void Register(Version version)
        {
            if (string.IsNullOrEmpty(RegistryName)) return;
            try
            {
                using (var key = Registry.CurrentUser.CreateSubKey(UninstallKey + RegistryName))
                {
                    key.SetValue("DisplayName", "Hades Co-op Online (mod)");
                    key.SetValue("DisplayVersion", version.ToString());
                    key.SetValue("Publisher", Texts.T("Proyecto de fans, sin relación con Supergiant Games"));
                    key.SetValue("DisplayIcon", At(Program));
                    key.SetValue("InstallLocation", Hades);
                    key.SetValue("UninstallString", "\"" + At(Program) + "\" --desinstalar");
                    key.SetValue("NoModify", 1);
                    key.SetValue("NoRepair", 1);
                }
            }
            catch (Exception) { } // es una comodidad: sin esto el mod funciona igual
        }

        void Unregister()
        {
            if (string.IsNullOrEmpty(RegistryName)) return;
            try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKey + RegistryName, false); } catch (Exception) { }
        }
    }

    // Una version mas nueva: en la pagina de descargas o en la carpeta Descargas.
    public class Update
    {
        public const string Product = "Hades Co-op Online";
        public Version Version;
        public string File, Url, Hash, From;

        public static Update InFolder(string folder)
        {
            Update best = null;
            if (!Directory.Exists(folder)) return null;
            foreach (var file in Directory.GetFiles(folder, "HadesCoopOnline*.exe"))
                try
                {
                    var info = FileVersionInfo.GetVersionInfo(file); // solo lee: no lo ejecuta
                    var version = Tools.ParseVersion(info.ProductVersion);
                    if (info.ProductName == Product && version != null && (best == null || version > best.Version))
                        best = new Update { Version = version, File = file, From = file };
                }
                catch (IOException) { }
            return best;
        }

        // Lo ultimo publicado. La huella la da GitHub y se comprueba al descargar. api y web solo cambian en las pruebas.
        public static Update Published(string repository, string api = "https://api.github.com", string web = "https://github.com")
        {
            if (string.IsNullOrEmpty(repository)) return null;
            string json;
            try { using (var response = Get(api + "/repos/" + repository + "/releases/latest")) json = Encoding.UTF8.GetString(Tools.ReadAll(response.GetResponseStream(), 4 << 20)); }
            catch (WebException e)
            {
                var response = e.Response as HttpWebResponse;
                if (response != null && response.StatusCode == HttpStatusCode.NotFound) return null; // todavia no hay ninguna
                throw new Problem("No pude ver si hay una versión nueva", "Revisa tu conexión a internet y vuelve a intentar.", e);
            }
            try
            {
                var release = (Dictionary<string, object>)new JavaScriptSerializer { MaxJsonLength = 8 << 20 }.DeserializeObject(json);
                var version = Tools.ParseVersion((string)release["tag_name"]);
                var asset = ((object[])release["assets"]).Cast<Dictionary<string, object>>()
                    .FirstOrDefault(a => Regex.IsMatch((string)a["name"], @"^HadesCoopOnline-[\w.-]+\.exe$"));
                if (version == null || asset == null) return null;
                var url = (string)asset["browser_download_url"]; var digest = asset["digest"] as string ?? "";
                if (!url.StartsWith(web + "/" + repository + "/releases/download/", StringComparison.Ordinal) || !Regex.IsMatch(digest, "^sha256:[0-9a-f]{64}$"))
                    throw Untrusted(null);
                return new Update { Version = version, Url = url, Hash = digest.Substring(7), From = web + "/" + repository };
            }
            catch (Exception e) { if (e is Problem) throw; throw Untrusted(e); }
        }

        // Descarga a una carpeta nueva y devuelve el archivo, ya comprobado.
        public string Download(string folder, Action<double> progress)
        {
            byte[] data;
            try
            {
                using (var response = Get(Url))
                using (var stream = response.GetResponseStream())
                {
                    var result = new MemoryStream(); var buffer = new byte[65536];
                    for (int n; (n = stream.Read(buffer, 0, buffer.Length)) > 0;)
                    {
                        result.Write(buffer, 0, n);
                        if (result.Length > 100 << 20) throw Untrusted(null);
                        if (response.ContentLength > 0) progress((double)result.Length / response.ContentLength);
                    }
                    data = result.ToArray();
                }
            }
            catch (Exception e)
            {
                if (e is Problem) throw;
                throw new Problem("Se cortó la descarga", "No se cambió nada. Revisa tu conexión y vuelve a intentar.", e);
            }
            if (!Tools.Same(Tools.Hash(data), Hash)) throw Untrusted(null);
            var path = Path.Combine(folder, "HadesCoopOnline-" + Version + ".exe");
            Tools.Write(path, data);
            return path;
        }

        static HttpWebResponse Get(string url)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var request = (HttpWebRequest)WebRequest.Create(url);
            request.UserAgent = "HadesCoopOnline"; // GitHub pide uno; no dice nada de la persona
            request.Timeout = request.ReadWriteTimeout = 20000;
            var response = (HttpWebResponse)request.GetResponse();
            if (url.StartsWith("https:") && response.ResponseUri.Scheme != "https") { response.Close(); throw Untrusted(null); }
            return response;
        }

        static Problem Untrusted(Exception cause)
        {
            return new Problem("La descarga no es de fiar", "El archivo no coincide con el publicado. No se cambió nada.", cause);
        }
    }
}
