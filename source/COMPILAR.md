# Compilar Hades Co-op Online

En Windows, con PowerShell 5.1. No hace falta Visual Studio. `DISENO.md` explica cómo funciona el mod por dentro.

Estas carpetas van **al lado** de la del código, con estos nombres:

- `tools\zig\zig-x86_64-windows-0.17.1`: el compilador Zig 0.17.1 para Windows, tal como se descarga.
- `HadesCoop-release\files\HadesCoop-0.4.3`: la versión 0.4.3 publicada de HadesCoopMod, descomprimida.
  Los archivos que hubo que corregir están en `base` y reemplazan a los suyos al armar el paquete.
- `HadesCoopMod-src\HadesCoopMod-master` y `HadesModLoader-src\HadesModLoader-master`: el código de esos dos proyectos.

Después, en orden:

1. `build.ps1`: compila la DLL y las pruebas, y deja el mod en `dist`.
2. `empaquetar.ps1`: arma `paquete\HadesCoopOnline-<versión>.exe`.
3. `probar.ps1`: corre todas las pruebas, unos minutos. Necesita Hades de Steam instalado, y solo lee sus archivos.

La versión sale de `version.txt`. `actualizaciones.txt` dice de qué repositorio de GitHub se bajan las versiones nuevas.
