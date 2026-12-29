// Los textos del instalador. En el codigo estan en español; con Windows en otro idioma salen en ingles.
// La ventana traduce sola lo que recibe; solo lo que lleva un dato adentro va con Texts.T("... {0}", dato).
// tests\test_nombres.ps1 avisa si falta alguna traduccion.
using System.Collections.Generic;
using System.Globalization;

namespace Hco
{
    public static class Texts
    {
        public static bool Spanish = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "es";

        public static string T(string text, params object[] args)
        {
            string english;
            if (!Spanish && text != null && English.TryGetValue(text, out english)) text = english;
            return args.Length > 0 ? string.Format(text, args) : text;
        }

        static readonly Dictionary<string, string> English = new Dictionary<string, string>
        {
            // Botones
            { "Instalar", "Install" },
            { "Desinstalar", "Uninstall" },
            { "Actualizar", "Update" },
            { "Reparar", "Repair" },
            { "Cerrar", "Close" },
            { "Volver", "Back" },
            { "Cancelar", "Cancel" },
            { "Continuar", "Continue" },
            { "Reintentar", "Try again" },
            { "Ahora no", "Not now" },
            { "Abrir Hades", "Open Hades" },
            { "Elegir carpeta", "Choose folder" },
            { "Elegir otra carpeta", "Choose another folder" },
            { "Cambiar carpeta", "Change folder" },
            { "Buscar actualización", "Check for updates" },
            { "Copiar detalles", "Copy details" },
            { "Cómo se juega", "How to play" },
            { "Créditos y licencias", "Credits and licenses" },

            // Pantallas
            { "Juega Hades con hasta tres amigos, cada uno en su PC. Antes de instalar se copian tus partidas, y no se cambia ningún archivo del juego.",
              "Play Hades with up to three friends, each on your own PC. Your saves are backed up before installing, and no game files are changed." },
            { "Actualiza a la {0}", "Update to {0}" },
            { "Tienes la {0}. Se conservan tus partidas y tu color. Tus amigos también tienen que actualizar.",
              "You have {0}. Your saves and your color are kept. Your friends need to update too." },
            { "El mod está incompleto", "The mod is incomplete" },
            { "La última instalación no terminó.", "The last installation didn't finish." },
            { "{0} archivo falta o cambió.", "{0} file is missing or changed." },
            { "{0} archivos faltan o cambiaron.", "{0} files are missing or changed." },
            { " Si vuelve a pasar, mira si el antivirus los quitó: Seguridad de Windows > Historial de protección.",
              " If it happens again, check whether your antivirus removed them: Windows Security > Protection history." },
            { "Todo listo", "All set" },
            { "Tienes instalada la versión {0}. En Hades, elige Jugar online en el menú principal.",
              "Version {0} is installed. In Hades, choose Play online in the main menu." },
            { "Listo para jugar", "Ready to play" },
            { "1.  Tus amigos instalan este mismo archivo.\n2.  En Hades, todos eligen Jugar online en el menú principal.\n3.  Uno aprieta F8 e invita. Los demás aceptan en Steam.",
              "1.  Your friends install this same file.\n2.  In Hades, everyone chooses Play online in the main menu.\n3.  One presses F8 and invites. The others accept in Steam." },
            { "¿Quitar el mod?", "Remove the mod?" },
            { "Se borran solo los archivos que agregó este instalador. Tus partidas quedan como están.",
              "Only the files this installer added are deleted. Your saves stay as they are." },
            { "Mod desinstalado", "Mod uninstalled" },
            { "Hades quedó como antes de instalarlo. La copia de tus partidas sigue en Documentos.",
              "Hades is back to how it was before installing. The backup of your saves is still in Documents." },
            { "Dejé esto porque lo cambiaste después de instalar:", "This was left in place because you changed it after installing:" },
            { "y {0} más", "and {0} more" },
            { "No encuentro Hades", "Can't find Hades" },
            { "Elige la carpeta “Hades” que está dentro de “steamapps\\common”. En Steam: clic derecho en Hades > Administrar > Ver archivos locales.",
              "Choose the “Hades” folder inside “steamapps\\common”. In Steam: right-click Hades > Manage > Browse local files." },
            { "Carpeta de Hades", "Hades folder" },
            { "Cierra Hades para seguir", "Close Hades to continue" },
            { "Cuando se cierre, sigo solo.", "This will continue on its own once it closes." },
            { "Hace falta tu permiso", "Your permission is needed" },
            { "Hades está en una carpeta protegida. Windows te va a preguntar si dejas que este programa la cambie.",
              "Hades is in a protected folder. Windows will ask whether this program may change it." },

            // Mientras trabaja
            { "Instalando", "Installing" },
            { "Desinstalando", "Uninstalling" },
            { "Descargando", "Downloading" },
            { "Un momento", "One moment" },
            { "Copiando tus partidas", "Backing up your saves" },
            { "Preparando los archivos", "Preparing the files" },
            { "Copiando a la carpeta de Hades", "Copying to the Hades folder" },
            { "Quitando los archivos del mod", "Removing the mod's files" },

            // Version nueva
            { "Buscando una versión nueva", "Checking for a new version" },
            { "En tu carpeta Descargas", "In your Downloads folder" },
            { "En la página del mod y en tu carpeta Descargas", "On the mod's page and in your Downloads folder" },
            { "No hay una versión nueva en Descargas", "There's no new version in Downloads" },
            { "Tienes la última versión", "You have the latest version" },
            { "Tienes la {0}. Si te pasan una más nueva, déjala en Descargas y vuelve a buscar, o ábrela directamente.",
              "You have {0}. If you get a newer one, put it in Downloads and check again, or just open it." },
            { "Es la {0}.", "It's {0}." },
            { "Hay una versión nueva: {0}", "There's a new version: {0}" },
            { "Tienes la {0}. Tus amigos también tienen que actualizar.", "You have {0}. Your friends need to update too." },

            // Problemas
            { "No se pudo abrir el instalador", "The installer couldn't open" },
            { "Vuelve a descargarlo y ábrelo otra vez.", "Download it again and open it once more." },
            { "Este archivo está dañado", "This file is damaged" },
            { "No se descargó completo. Vuelve a descargarlo y ábrelo otra vez.", "It didn't download completely. Download it again and open it once more." },
            { "No pude leer la carpeta de Hades", "Couldn't read the Hades folder" },
            { "Reinicia el PC y vuelve a intentar.", "Restart your PC and try again." },
            { "No se pudo desinstalar", "Couldn't uninstall" },
            { "No se cambió nada. Vuelve a intentar.", "Nothing was changed. Try again." },
            { "No se pudo terminar", "Couldn't finish" },
            { "Hades quedó como estaba. Vuelve a intentar; si se repite, copia los detalles y mándalos.",
              "Hades was left as it was. Try again; if it keeps happening, copy the details and send them." },
            { "No se abrió", "It didn't open" },
            { "Dijiste que no, así que no se cambió nada.", "You said no, so nothing was changed." },
            { "Windows no dejó abrirlo. No se cambió nada.", "Windows didn't allow it to open. Nothing was changed." },
            { "Esa carpeta no es la de Hades", "That isn't the Hades folder" },
            { "Elige la carpeta “Hades” que está dentro de “steamapps\\common”.", "Choose the “Hades” folder inside “steamapps\\common”." },
            { "Este Hades no es el de Steam", "This isn't the Steam version of Hades" },
            { "El mod usa Steam para conectarse con tus amigos. No funciona con la versión de Epic ni con otras.",
              "The mod uses Steam to connect with your friends. It doesn't work with the Epic version or any other." },
            { "A Hades le faltan archivos", "Hades is missing files" },
            { "En Steam: clic derecho en Hades > Propiedades > Archivos instalados > Verificar. Después vuelve a intentar.",
              "In Steam: right-click Hades > Properties > Installed Files > Verify. Then try again." },
            { "Hades está abierto", "Hades is open" },
            { "Ciérralo y vuelve a intentar.", "Close it and try again." },
            { "No hay espacio en el disco", "There's no disk space left" },
            { "Libera un poco y vuelve a intentar. Hades quedó como estaba.", "Free some up and try again. Hades was left as it was." },
            { "El antivirus bloqueó un archivo", "Your antivirus blocked a file" },
            { "Hades quedó como estaba. Mira en Seguridad de Windows > Historial de protección cuál fue.",
              "Hades was left as it was. Check which one in Windows Security > Protection history." },
            { "Otro programa está usando un archivo", "Another program is using a file" },
            { "Hades quedó como estaba. Reinicia el PC y vuelve a intentar.", "Hades was left as it was. Restart your PC and try again." },
            { "Ya hay otro mod instalado", "Another mod is already installed" },
            { "Usa los mismos archivos que este, así que no cambié nada. Quítalo y vuelve a intentar.",
              "It uses the same files as this one, so nothing was changed. Remove it and try again." },
            { "No pude copiar tus partidas", "Couldn't back up your saves" },
            { "No se instaló nada. Cierra Hades y Steam, y vuelve a intentar.", "Nothing was installed. Close Hades and Steam, and try again." },
            { "No pude ver si hay una versión nueva", "Couldn't check for a new version" },
            { "Revisa tu conexión a internet y vuelve a intentar.", "Check your internet connection and try again." },
            { "Se cortó la descarga", "The download was interrupted" },
            { "No se cambió nada. Revisa tu conexión y vuelve a intentar.", "Nothing was changed. Check your connection and try again." },
            { "La descarga no es de fiar", "The download can't be trusted" },
            { "El archivo no coincide con el publicado. No se cambió nada.", "The file doesn't match the published one. Nothing was changed." },

            // Otros
            { "Hades - copia de seguridad", "Hades - save backup" },
            { "Proyecto de fans, sin relación con Supergiant Games", "Fan project, not affiliated with Supergiant Games" },
            { "Mod gratis hecho por fans, sin relación con Supergiant Games ni aprobado por ellos. No incluye archivos del juego.",
              "Free fan-made mod, not affiliated with or endorsed by Supergiant Games. It includes no game files." },
            { "Basado en HadesCoopMod, HadesModLoader y HadesMainMenuAPI, de Uladzislau “TheNormalnij” Niakalayevich, con licencia MIT.",
              "Based on HadesCoopMod, HadesModLoader and HadesMainMenuAPI, by Uladzislau “TheNormalnij” Niakalayevich, under the MIT license." },
        };
    }
}
