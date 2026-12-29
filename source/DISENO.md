# Hades co-op online: diseño

Estado al 2026-12-26, versión 0.7.0: se juega online por Steam, de 2 a 4 personas, en la misma sala y contra los mismos enemigos y jefes. Con dos se jugó en dos PC reales. La 0.7.0 agrega 3 y 4 jugadores, los efectos de los ataques de los amigos, íconos en el trueque, 120 colores y el instalador nuevo. Se probó con tres y cuatro jugadores simulados sobre los scripts reales de Hades, y dentro del juego real con tres amigos simulados. Falta con 3 y 4 PC reales.

## De 2 a 4 jugadores (hecho)

- En cada PC el jugador 1 es el local y los amigos son del 2 al 4 (`scripts/Friends.lua`). Ese número vale solo ahí: para decidir lo mismo en todos se usa `Order`, que sale de la lista de Steam (el anfitrión es 0).
- El mod base solo sabe de dos: `scripts/MorePlayers.lua` agrega a los otros. El personaje del jugador n es la unidad 40001 − n.
- Cada PC le manda lo suyo a cada uno de los demás. La sala de Steam es para 4 (`kMaxFriends` en `src/protocol.h`).
- Un solo PC es el dueño de los enemigos de cada sala. Si se va, sigue otro.
- Los extras de una sala (fuente de Caronte, cofre, vendedor de bendiciones) los sortea quien elige la sala, y los demás los copian (`scripts/Extras.lua`). Cada partida respeta lo que tiene desbloqueado en la casa, pero no el requisito de haber terminado una fuga: si no, al que juega la primera no le aparecía la fuente.

## Efectos de los amigos (hecho)

- `scripts/FriendEffects.lua`: con la lista de bendiciones de cada amigo se le ponen a su personaje los cambios que hacen a cómo se ven sus armas. Las armas que se disparan solas (rayos, nubes, llamadas) viajan como un número y un lugar.
- No hacen daño ni dejan estados: `scripts/Puppet.lua`. Revisado en el juego real con unas 60 armas contra un enemigo.
- Se apagan en el menú online.

## Dos cosas del orden de los mods

- El mod base envuelve las funciones del juego **después** que el nuestro. Para cambiar lo que hace una de esas envolturas hay que cambiar la función del mod base, no la del juego. Por eso `scripts/Dialogs.lua` cambia `MenuHooks.HookUiControl`: sin eso, `PlayTextLines` no devolvía nada y el regalo a un dios se repetía.
- Lo que revive en una tienda tiene que volver a crear lo que está a la venta: la tienda se arma al entrar, y para un muerto no se arma.

## Salas compartidas (hecho)

- Cada PC avisa en qué sala está, cuál es su próxima y su altura en la fuga, siempre como números (`Session` en `src/protocol.h`).
- Al usar una puerta se espera a los demás. Decide quien va más adelante; si van iguales, el anfitrión. **No hay forma de irse solo**: para seguir sin los demás hay que salir de la sala en el menú online (el aviso lo dice a los 12 s).
- Al salir de la casa también se espera (`Session::kHome`): todos empiezan la fuga a la vez.
- La recompensa es la de la puerta propia, salvo en salas con una fija.
- Quien se queda atrás alcanza al otro con su próxima puerta.
- Tienda: si unos eligen una tienda (`SHOPS`) y otros no, cada grupo va a lo suyo, a la misma altura de la fuga. Ahí no se ven ni comparten enemigos, y se juntan en la puerta siguiente. La tienda antes del jefe es de todos.
- Código: `scripts/SameRoom.lua`.
- Al volver a abrir Steam se intenta recuperar la última sala del invitado durante seis horas. Se guarda solo su identificador de Steam y una fecha; salir desde el menú lo borra. No se copia ningún archivo de partida. Los paquetes de una conexión ya reemplazada no se aplican a la nueva.
- Al cargar un checkpoint anterior, el invitado puede alcanzar la sala activa del anfitrión sin esperar una puerta. La vida y el estado de los enemigos se reciben del dueño por el mecanismo de copias habitual; los desbloqueos y las recompensas siguen siendo locales. Una sala de historia o de obra no desbloqueada no se fuerza.
- `SyncPact` está apagado por defecto. Cuando se habilita solo se superponen consultas de combate al Pacto de un anfitrión vivo, presente y en fuga. No se modifica `GameState` ni la caché local del Pacto.

## Menús, color y trueque (hecho)

- `scripts/Window.lua`: ventanas con los botones y pantallas del propio juego, para que mouse, mando y teclado funcionen igual. Las usan el menú online (`Settings.lua`), las bendiciones (`Boons.lua`) y el trueque (`Trade.lua`). `TrayButtons.lua` agrega dos botones a la lista de bendiciones del juego.
- Las barras de color leen el mouse y la palanca desde la DLL (`HcoMouse`, `HcoStick`).
- Dash de color (`Dash.lua`): `colores.ps1` genera `Content\Game\Animations\ZHcoOnline.sjson`, con los efectos del dash del juego en 36 tonos por 3 intensidades y blanco, y los apagados en 24 tonos por 2 intensidades y 3 brillos, grises y negro. Hereda de los originales, así que conserva formas y tiempos. Viaja solo si está encendido.
  - Los claros son luz que se suma; los apagados se pintan encima (`GroupName = "Standing"`), porque la luz no puede oscurecer. La imagen de la estela es una pincelada negra con vetas blancas: con `AddColor` el color se suma (tiñe el fondo, vetas blancas) y sin él se multiplica (fondo negro, vetas del color). Un destello con color 0,0,0 el motor lo dibuja blanco: los apagados no llevan.
- Contorno (`Look.lua`): el motor rodea lo que tenga opacidad mayor que `Threshold`. La sombra de Zagreo viene pintada en el mismo video, igual de opaca, así que ningún valor la separa. `src/movies.h` cambia cuatro punteros de la tabla de importaciones del motor (`BinkOpen`, `BinkClose`, `BinkGoto`, `BinkDoFrame`) y, con algún contorno puesto, `src/shadow.h` reconoce la sombra en cada cuadro y la baja a 228 de 255, justo debajo del umbral.
  - Antes de decodificar el cuadro siguiente se devuelve lo cambiado, porque Bink parte del anterior.
  - Los videos se abren desde memoria, sin nombre: se reconocen por el tamaño exacto, que es único entre los 1346 de `Content\Movies` y su carpeta `720p`.
  - Revisado sobre los 228 videos de Zagreo en las dos medidas: nunca toca el cuerpo; el peor cuadro cuesta 4 ms en 720p y 10 ms en 1080p, y lo normal es mucho menos.
- Las bendiciones y el trueque viajan en paquetes propios (`src/boons.h`): el nombre como número, la rareza y el nivel. Cada PC calcula los textos con su propio juego.
- **Regla del trueque: cada persona cambia una sola vez por tienda.** Como es de a dos, con 2 o 3 jugadores hay uno por tienda (con 3, uno se queda sin) y con 4 hay dos. Si el amigo no está en una tienda, no gasta el suyo.
- Se ofrece hablando con Caronte, aunque el otro esté en otra sala. Al otro le sale primero una pregunta y, si quiere, la oferta. Cada lado puede poner una bendición, oro y vida, o nada (regalo). Si ya tenés esa bendición, sube un nivel. Lo que se da se quita con `RemoveWeaponTrait`, que reequipa el arma: `RemoveTrait` solo dejaría puesto el dash del dios.
- Cómo se comportan los menús del motor, medido en el juego real:
  - El mando se lee con SDL. En el mando, abrir las bendiciones y "más detalles" son el mismo botón: por eso, dentro de la lista, las del amigo se abren con `Confirm`.
  - Con el mando, el juego busca el botón siguiente avanzando desde el cursor hasta el centro del dibujo. Si no encuentra ninguno llama a `FreeFormSelectFailed`, que se define después de cargar el mod: `Window.CatchSelectFailed` lo envuelve al abrir la primera ventana y elige el más cercano en esa dirección.
  - En la lista de bendiciones del juego, el mando solo llega a los grupos de `ExclusiveInteractGroup`.
  - La zona que se puede tocar es la del dibujo de la animación. Un botón con transparencia 0 no se puede elegir. Los dibujos propios necesitan `Material = "Unlit"`.
- **Nada global con funciones adentro.** Hades guarda en la partida todas las variables globales que no estén en `SaveIgnores`; si una tiene una función, falla al guardar y se cierra.
- **Un cierre por error toca las partidas.** El Bug Reporter de Hades borra los `Profile#.v.sav` de Documentos. Sin esa marca, el juego carga `Profile#_Temp.sav` (la sala a medias) aunque `Profile#.sav` sea más nuevo. Una copia de prueba con las partidas en otra carpeta no lo evita: hay que sacarle `BasecampBugReporter.dll`.
- **Una `local function` se declara antes de usarla.** Si no, Lua busca una global con ese nombre, encuentra `nil` y el error aparece recién al jugar. `tests/test_nombres.ps1` lo revisa en todos los scripts.
- Orden del trueque (`Trade` en `src/boons.h`, 40 bytes): uno propone, el otro acepta, cambia primero quien propuso y después el otro cuando ve que ya cumplió. Si se corta en el medio, nadie pierde una bendición.

## Enemigos compartidos (hecho)

- En cada sala un PC es el dueño de los enemigos: los crea, decide sus ataques y lleva su vida. Normalmente es el anfitrión. El otro tiene una copia de cada uno.
- La copia usa la misma inteligencia del juego, pero no decide nada: espera lo que hace el del dueño (decisión, camino terminado, ataque, salto, esquiva) y lo repite enseguida. Camina detrás de su posición con los pasos del juego. Si el dueño calla 1,5 s, vuelve a pensar sola. Código: `scripts/EnemyActions.lua`.
- Un golpe aturde solo en el PC de quien lo da: el otro recibe cuándo empieza y cuándo termina.
- Un ataque que arranca tarde acorta su aviso (hasta la mitad), para que el golpe salga a la vez.
- Medido con 42 ms de ping y pérdida: la copia ataca unos 90 ms después y a unas 25 unidades de distancia.
- El que sigue manda el daño total que le hizo a cada enemigo; si un mensaje se pierde, el próximo lo trae igual.
- Cada PC decide el daño que recibe su jugador.
- Si el dueño se va, el otro pasa a ser dueño y la pelea sigue.
- Los jefes esperan a los dos y pasan de etapa juntos.
- Dificultad según cuántos pelean (al principio de `scripts/SharedEnemies.lua`): vida ×1,75, ×2,5 y ×3,25; jefes ×1,9, ×2,8 y ×3,7; daño ×1,1, ×1,2 y ×1,3, con 2, 3 y 4.
- Los estados de enemigos compartidos se sincronizan; los encuentros locales, el progreso y los desbloqueos no se copian. El Pacto es local salvo que se habilite la superposición temporal.

## Menú, versión y segundo plano (hecho)

- Botón "Jugar online" en el menú principal (`src/menu.h`, `scripts/Menu.lua`). Si el juego se cierra tres veces al ponerlo, deja de ponerlo y queda la entrada de "Select gamemode".
- La versión se ve arriba a la derecha en la partida y abajo en el menú.
- Con un amigo conectado, el juego no se detiene al perder el foco o minimizar. En Vulkan minimizado el motor no avanza: solo sigue el latido de la conexión, y el amigo te ve "(en pausa)".
- Una partida guardada con el amigo adentro lo traía dos veces y se trababa al cargar en la casa: ahora se carga uno solo.
- El personaje del amigo no atrae recompensas (`Magnetism` 0): escondido lejos, las arrastraba hasta el borde del mapa.
- Una tabla con corrutinas como claves débiles no puede tener valores `nil`: en Lua 5.2 la clave queda apuntando a memoria liberada y el juego se cierra en la limpieza siguiente. El mod base lo hacía al anotar cada corrutina sin personaje; corregido en `base/TN_CoopMod/HeroContext.lua`, y lo comprueba `tests/test_gc.c`.
- Al quitar el personaje de un amigo, lo que ya había tirado sigue volando y avisa sin dueño (`AttackerTable` vacío). El juego da por hecho que el cristal de Zagreus siempre lo tiene y se cierra: `Puppet.lua` ignora esos avisos.
- Crear y quitar a los jugadores 3 y 4 más de 16 veces en la misma sala llena la lista de dibujo del motor y lo cierra. `RemotePlayer.lua` lo intenta hasta 3 veces por sala; entre salas no se acumula (probado en 56 seguidas).
- El personaje del que mira puede quedar escondido sobre lava: no lo daña, pero el juego le quemaba la pantalla entera. Mientras mira, esos filtros no se prenden (`scripts/Spectator.lua`).

## Muerte, revivir y casa (hecho)

- El muerto no recibe premio de sala, salvo tiendas e historias.

- El que muere mira al otro y lo sigue (`scripts/Spectator.lua`). Revive con la mitad de la vida si el otro lo elige en una bendición de un dios (`scripts/ReviveOption.lua`). La fuente que sigue a cada jefe lo revive y lo cura sola.
- La barra de vida del amigo está bajo su nombre (`scripts/FriendBar.lua`). En la casa se ven los dos.

## Instalar, actualizar y quitar

- Un solo programa: `HadesCoopOnline-<versión>.exe` (`instalador/`, C# con lo que ya trae Windows). Lleva el mod adentro. `Core.cs` hace el trabajo, `App.cs` la ventana y `Scene.cs` el dibujo: el portón se abre con el avance y cada cuarto enciende el fuego de un jugador. No usa imágenes del juego.
- Todo o nada: prepara los archivos en `hco-temporal`, anota el plan y recién ahí los mueve. Si falla, si el antivirus quita uno o si se corta la luz, vuelve atrás.
- No pisa archivos de otros mods. Copia las partidas antes, si cambiaron.
- Queda una copia en `Content\Mods\HcoOnline`. El menú del juego la abre con `--actualizar`: busca en GitHub (`actualizaciones.txt`) y en Descargas, y comprueba la huella de lo que baja.
- Nunca se pasa código de un jugador a otro durante la partida.
- Aviso de Windows (SmartScreen): sale porque el programa es poco conocido y no tiene firma. Firmarlo cambia "editor desconocido" por un nombre, pero no quita el aviso enseguida: según Microsoft hacen falta varias semanas y cientos de instalaciones, y la confianza pasa a la versión siguiente solo si lleva la misma firma.
- Opciones de firma (vistas el 2026-12-24): SignPath Foundation, gratis, pide licencia abierta en todo, versión ya publicada, armado comprobable desde el código, verificación en dos pasos y una página con la política de firma; el editor que se ve es "SignPath Foundation". Certum Open Source, 49 €, a nombre real de una persona. Azure Artifact Signing, para personas solo en EE. UU. y Canadá.
- Orden para una versión nueva: `version.txt`, `build.ps1`, `empaquetar.ps1`, `probar.ps1`. Publicar va al final.

## Pruebas

`probar.ps1` corre todo en unos minutos. No abre ventanas si Hades está abierto. Los grupos `copias` y `jefe-…` comparan, enemigo por enemigo, los ataques que ve cada jugador. `tests/test_rooms.cpp` maneja de dos a cuatro juegos con los scripts reales y una conexión con demora y pérdida; `tests/test_nombres.ps1` revisa que exista todo lo que usan los scripts; `tests/combat.lua` hace de motor en las peleas y `tests/test_fights.h` las juega: jefes, jefes menores, las cuatro zonas, supervivencia, dos dioses y muerte.

## Qué queremos

- Invitar a los amigos desde Steam y jugar la misma partida, cada uno en su PC.
- Mismas salas, mismos enemigos y mismos jefes.
- Cada jugador con su propio loot: sus dioses en las puertas y su propia mejora.
- Que se pueda publicar gratis.

## Qué encontramos

| Tema | Resultado |
|---|---|
| Juego | Hades 1 de Steam, build 10929685, con versiones DirectX (`x64`) y Vulkan (`x64Vk`) |
| Símbolos del motor | El juego incluye los `.pdb`; las 15 funciones que usa el mod base existen en las dos versiones |
| Lógica en Lua | Daño (`Combat.lua:723`), cambio de sala (`RoomManager.lua:4991`), IA (`EnemyAI.lua`) y ciclo por cuadro (`Main.lua:611`) |
| Steam | `steam_api64.dll` incluye salas, invitaciones y conexión P2P por la red de Valve |
| Mod base | HadesCoopMod 0.4.3, HadesModLoader y HadesMainMenuAPI, los tres con licencia MIT |
| Loot por jugador | El mod base ya genera recompensas distintas por jugador (`LootRoomDuplicated.lua`) |

## Decisiones

1. **Cada PC corre su propio Hades.** Se envían datos de la partida, no video.
2. **En cada PC, el jugador 1 es quien está sentado ahí y los demás son sus amigos.** Así cada uno conserva su cámara, su interfaz y sus controles.
3. **Cada jugador manda sobre su propio héroe** (posición, ataques, vida). Evita sentir retraso al moverse.
4. **El anfitrión manda sobre el mundo**: qué sala sigue, qué enemigos aparecen, su vida y su IA.
5. **El loot se genera en cada PC** según el progreso de cada uno. Solo se comparte la sala. La puerta del anfitrión decide el destino; el invitado elige su recompensa entre las suyas.
6. **Solo Steam.** La versión de Epic no puede usar estas invitaciones.

## Conexión

- El anfitrión crea una sala de Steam para 4, solo para amigos, y abre el cuadro de invitación.
- El invitado acepta con el juego abierto (aviso `GameLobbyJoinRequested_t`) o cerrado (Steam lo abre con `+connect_lobby <id>`).
- Los datos viajan con `ISteamNetworkingMessages`. No hay que abrir puertos ni pagar servidores.
- El juego ya llama a `SteamAPI_RunCallbacks`. Hay que registrar nuestros avisos con `SteamAPI_RegisterCallback` y **no** usar `SteamAPI_ManualDispatch_Init`, porque rompería los del juego.
- Al conectar se comparan la versión del mod y la del juego. Si no coinciden, se avisa y no se entra.

### Seguridad

- Solo se aceptan mensajes de quien está en la sala.
- Mensajes de formato y tamaño fijos, con todos los valores validados.
- Nunca se ejecuta código ni se cargan tablas Lua recibidas del otro PC.

## Etapa 1: verse y moverse

Alcance: conexión por invitación de Steam y ver al amigo moverse cuando los dos están en el mismo mapa.

Mensaje de estado, unas 30 veces por segundo, sin reenvío si se pierde:
número de secuencia, mapa, posición X/Y, ángulo, si se está moviendo.

Pruebas, en orden:

1. **Fantasma, un solo PC:** el jugador 2 repite tus movimientos con un retraso de 100 ms. Prueba el movimiento remoto sin red.
2. **Conexión:** dos PC, invitación aceptada, versiones comparadas.
3. **Juntos:** los dos en el mismo mapa.

Se da por buena si los dos se ven caminar sin saltos bruscos durante 5 minutos, sin cierres del juego.

Pregunta abierta: mover al héroe remoto con `Unit::MoveInput` (animación natural, menos exacto) o fijando la posición (exacto, puede patinar). La prueba 1 lo decide.

## Etapas siguientes

- **Próxima:** probar la 0.7.0 con 3 y 4 PC reales, sobre todo la conexión, las puertas y las peleas largas.
- **Antes de publicar:** pruebas en más equipos.

## Riesgos

| Riesgo | Cómo lo tratamos |
|---|---|
| Enemigos en lugares distintos en cada PC | El anfitrión manda; el invitado apaga la IA y solo muestra |
| Jefes con fases y cinemáticas | Sincronizar cambios de fase, no cada animación. Uno por uno |
| Menús que pausan el juego | No pausar en online mientras el amigo juega |
| Partida guardada dañada | Copia de seguridad antes de instalar y partida aparte para probar |
| Actualización de Hades | Comprobar la versión al iniciar |

## Créditos

Basado en HadesCoopMod, HadesModLoader y HadesMainMenuAPI, de Uladzislau "TheNormalnij" Niakalayevich, licencia MIT.
Proyecto de fans, sin relación con Supergiant Games. No incluye archivos del juego.
