# Registro de cambios

## Propósito

Cambios de Dixi Tower por versión. El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/).

## [Sin publicar]

### Añadido

- **Celular, primera parte (base, todavía sin página).** Un celular se podrá ligar a la torre como control remoto. Esta entrega deja la base: `celular.py` (código de emparejamiento de un solo uso, 128 bits, 5 minutos y 5 intentos; credencial propia por dispositivo, de la que en disco solo queda el SHA-256, en `dispositivos.json` con permisos 0600; permisos por dispositivo, con «integrar PR» apagado; registro en `celular.log`) y `puerta.py`, la «puerta móvil»: un oyente aparte del panel, en `127.0.0.1:4311`, que solo sirve `/m/api/v1/` (`emparejar`, `sesion` y `agentes`) y está apagado mientras no haya nada ligado. Comando `dixi-tower celular ligar | lista | quitar <id>`. Los nombres de la red privada se declaran en `celular_hosts` o en `DIXI_TOWER_MOBILE_HOSTS`; `DIXI_TOWER_MOBILE=0` la desactiva. Faltan la página móvil, Ajustes › Celular y los avisos (siguientes entregas).
- **Celular, segunda parte: manejar un agente por la API.** La puerta móvil suma, bajo `/m/api/v1/agentes/<agente>`: la ficha (rama, tarea, commits y archivos sin commit), la consola en texto con sondeo largo (`consola?desde=<marca>&espera=<s>`, hasta 25 s, responde 304 si no cambió), `texto`, `tecla`, `detener`, `reanudar` y el PR de la rama con sus checks (solo lectura). Cada ruta comprueba en el servidor el permiso del dispositivo (`ver`, `escribir`, `controlar` o `pr`); con cookie, las escrituras exigen `Origin` propio; al panel solo le llegan las claves que arma la puerta, y cada escritura queda en `celular.log` sin el texto.
- **Celular, tercera parte: la página móvil y ligar con QR.** En el panel, **Ajustes › Celular** crea el código de un solo uso y lo muestra como código QR (con el enlace y el código debajo, para escribirlos a mano), lista los celulares ligados y permite quitarlos con un segundo clic. El QR se genera en la torre con un codificador propio (`qr.py`, sin dependencias nuevas). Al escanearlo se abre la **página móvil** (`/m/es/`, `/m/en/`, `/m/pt/`, `/m/fr/`, `/m/de/`; `/m/` redirige según el idioma del navegador): agentes con los que te necesitan primero, consola en vivo, caja para escribir, teclas rápidas, detener (con segundo toque), reanudar y el PR con sus checks. La página no lleva datos ni credenciales, prohíbe código y estilos en línea (CSP estricta) y pinta la consola como texto. `dixi-tower celular direccion <nombre>` guarda el nombre con el que el celular llega al ordenador y `dixi-tower celular red` dice qué falta para publicarla por Tailscale; la torre no publica nada por su cuenta. Las escrituras con cookie aceptan el `Origin` de cualquier nombre permitido de la puerta, porque el proxy de la red privada puede entregar el `Host` local. Pendiente: lanzar un agente desde el celular, instalarla como app y los avisos.
- **Celular, cuarta parte: se instala como app y avisa con la app cerrada.** La página móvil trae manifest, íconos y un service worker (`/m/sw.js`), así que se añade a la pantalla de inicio y abre como una app; el service worker guarda solo la carcasa, nunca datos de la API. El botón «Activar avisos» suscribe el celular a Web Push: cuando un agente pasa a «te necesita», la torre manda un aviso **vacío** directamente al servicio de avisos del navegador (Apple, Google, Mozilla o Windows), firmado con una clave propia de cada torre (VAPID); no pasa por ningún servidor de Dixi, y el celular lee el detalle por la red privada al abrir la app. Sin dependencias nuevas: la clave y la firma las hace el `openssl` del sistema (`avisos.py`); si falta, solo hay avisos con la app abierta (vibración al llegar un agente que te necesita). La torre solo habla con los servicios de avisos conocidos y no manda más de un aviso cada 30 s. Nuevo `dixi-tower celular avisos`. El ordenador necesita salida a internet para enviarlos. Falta por verificar en un iPhone real.
- **Celular, quinta parte: documentado y anunciado.** El manual (español e inglés) tiene la sección nueva «12. Usar Dixi Tower desde el celular»: preparar la red privada con Tailscale, ligar con el QR, instalarla en la pantalla de inicio, activar avisos y quitar un celular; «Problemas frecuentes» pasa a ser la sección 13 y suma tres filas del celular. La guía de uso documenta el comando `dixi-tower celular`, la puerta móvil y las variables `DIXI_TOWER_MOBILE`, `DIXI_TOWER_MOBILE_PORT` y `DIXI_TOWER_MOBILE_HOSTS`. El sitio suma la tarjeta «Tus agentes desde el celular» (con la insignia «en desarrollo» hasta que salga en PyPI) y, en la comparativa, «Remoto o móvil» de Dixi Tower pasa de «No» a «Parcial»: es una página web por tu red privada, no una app de las tiendas ni un servicio en la nube.

### Cambiado

- **Integrar PR avisa solo al agente.** Tras integrar un PR desde la pestaña PR, el panel le escribe al agente que ya quedó integrado, para que compruebe y limpie su rama y su worktree, sin que tengas que pulsar «Avisar al agente» ni escribírselo. El botón solo aparece si el aviso no pudo salir, para reintentar.
- La CI de cada PR construye el `.deb` y la AppImage como la Release, instala el `.deb` con apt, lo arranca en modo `--paso`, lo desinstala y arranca la AppImage (trabajo `app-linux`, prueba `tests/linux-paquetes.sh`). Los paquetes del PR quedan como artefacto `app-linux-prueba`. La descarga de appimagetool pasa a `apps/linux/descargar-appimagetool.sh`, compartida con la Release.

### Corregido

- **La terminal de un agente decía «no tiene una carpeta de trabajo válida».** El estado del agente guardaba como carpeta de trabajo el directorio donde estuviera su shell; si el agente hacía `cd` a la raíz del proyecto, la torre perdía su worktree y la terminal del panel se negaba a abrir. Ahora la carpeta es la que fijó el lanzador, y un estado ya dañado se repara solo con el worktree de la rama del agente.
- **La barra espaciadora podía dejar de escribir espacios en la caja del agente.** La barra también sirve para dictar, y mientras el panel creía que dictaba descartaba la tecla. Si el dictado no terminaba (se perdía el momento de soltar la barra al cambiar de ventana, o el reconocimiento de voz nunca avisaba), la caja se quedaba sin espacios hasta recargar. Ahora una pulsación nueva de la barra, perder el foco o pasar 2 s sin que el reconocimiento termine apagan el dictado.

## [0.5.14] — 2026-12-22

### Añadido

- Instalador de Windows (`DixiTower-<versión>-setup.exe`, Inno Setup): se instala por usuario, sin administrador, y deja «Dixi Tower» en el menú Inicio. Al abrirlo muestra el panel en una ventana propia de Edge; si el panel no responde arranca el servicio dentro de WSL, y si falta Dixi Tower abre `instalar.ps1` para preparar WSL, Ubuntu y `dixi-tower`. Se construye en cada release (trabajo `app-windows`), se prueba en la CI de cada PR en una máquina Windows (compilar, instalar, lanzar y desinstalar) y el sitio lo ofrece junto a las demás apps cuando la release lo trae. Aún sin firmar: SmartScreen puede avisar.

## [0.5.13] — 2026-12-21

### Añadido

- Pestaña PR: «Este proyecto / Todos los proyectos». La segunda vista muestra los PR abiertos de cada repositorio con un agente en el panel, agrupados y con los que piden atención primero; el detalle y los botones de un PR de otro proyecto van por el agente de ese repositorio. «Pasar al agente» ahora también va por el agente del PR elegido.

## [0.5.12] — 2026-12-21

### Cambiado

- La Release construye la app de macOS en una máquina Intel (`macos-15-intel`): las arm64 de GitHub se quedaban sin capacidad y cancelaban el trabajo sin asignarle máquina. La app sigue siendo universal (Apple Silicon e Intel), y la CI la compila también en esa máquina en cada PR.

### Corregido

- La pestaña PR ya no muestra «No se pudo leer el pull request» cuando el worktree del agente está en HEAD separado: lo trata como «sin PR de la rama» y sigue mostrando la lista de PR abiertos.

## [0.5.11] — 2026-12-21

### Añadido

- **«Resolver con el agente» en la pestaña PR.** Con un PR abierto y con conflictos, el botón le pide al agente que fusione la rama base en la del PR (`git merge`, no rebase), resuelva los conflictos conservando los dos lados, corra las pruebas y empuje sin forzar. El panel no toca el código.
- **Pestaña PR con todos los PR abiertos.** Arriba, la lista de los pull requests abiertos del repositorio, primero los que piden atención (checks en rojo, conflictos o cambios pedidos); un clic muestra ese PR con sus checks, comentarios, «Pasar al agente» e «Integrar PR». Sin elegir, la pestaña abre el PR de la rama del agente, o el primero de la lista si ese ya está integrado: ya no se queda en un PR cerrado cuando el agente abrió otro desde otra rama.

### Cambiado

- La comparativa del sitio pasa «Issues externos» de Dixi Tower de «No» a «Parcial»: desde la 0.5.10 los issues de GitHub sirven de encargo; no hay integración con Linear ni Jira.

## [0.5.10] — 2026-12-20

### Cambiado

- La comparativa del sitio ya no tiene la sección «Notas»: cada nota va plegada dentro de su celda (se abre al pulsar «nota»), en lugar de un enlace a una lista al final. La página pesa unos 6 KB menos.
- La comparativa del sitio corrige «Revisión de diffs» de Dixi Tower a «Sí» (la pestaña Cambios del panel, desde el 2 de diciembre) y añade tres criterios, con fuentes consultadas el 19 de diciembre para los trece productos: control por voz, barreras fijas del agente y local sin cuenta.

### Añadido

- **Issues de GitHub como encargos.** En «Nuevo agente», el campo **Issue de GitHub** ofrece los issues abiertos del proyecto (con `gh`). Al elegir uno, el encargo del agente es ese issue (título, enlace y texto, marcado como dato y no como instrucciones) y el agente pone `Closes #N` en su PR para que GitHub lo cierre al integrarlo. La instrucción pasa a ser opcional.
- El sitio público ofrece la app de escritorio en la sección «Instalar», en los cinco idiomas: descarga directa del `.dmg` de macOS, el `.deb` y la AppImage de Linux, y los comandos de Homebrew. Los enlaces apuntan a la última release que tiene las apps, y la release vuelve a publicar el sitio al adjuntarlas.

## [0.5.9] — 2026-12-19

### Añadido

- Avisos nativos en la app de macOS: con la app abierta y con permiso de notificaciones, los avisos de los agentes (fin de turno o te necesita) salen de ella, con su ícono, y el clic abre ese agente en la ventana. Mientras tanto, la torre no usa `terminal-notifier` ni `osascript`; si la app se cierra o no tiene permiso, los avisos siguen como antes. Nueva ruta `GET /api/avisos-app` (solo Host local y con la cabecera `X-Dixi-App`).
- Cask de Homebrew para la app de macOS, con este repositorio como tap: `brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower` y `brew install --cask dixi-tower` (instala también tmux). Cada versión publicada abre sola un PR que actualiza la versión y el sha256 de la cask.

### Corregido

- La cask declara macOS 13 o posterior con `depends_on macos: :ventura`: Homebrew avisaba al cargarla porque el formato de texto `">= :ventura"` está obsoleto desde su versión 5.1.11. La prueba de la cask ya no deja su tap temporal en `~/.homebrew/trust.json`.

## [0.5.8] — 2026-12-15

### Añadido

- App de escritorio para macOS (`apps/macos`, macOS 13 o posterior, universal): una ventana con el panel y el ícono de Dixi Tower en la barra de menú con el número de agentes que te necesitan y su lista. Al abrirla, si el panel no responde lo registra como servicio; si falta `dixi-tower`, ofrece instalarlo con `uv` o `pipx`, y si el panel no arranca muestra `dixi-tower doctor`. Cerrar la ventana no apaga el panel. `apps/macos/build.sh` genera la app y el `.dmg`.
- `GET /api/resumen`: cuántos agentes vivos te necesitan y cuáles, para la barra de menú de la app.
- Cada versión publicada adjunta las apps de escritorio a su release de GitHub: el `.dmg` de macOS, firmado con Developer ID y notarizado si están los secretos `MACOS_*` del repositorio (si no, con firma ad hoc y un aviso), y el `.deb` y la AppImage de Linux. La release se crea aunque una app falle; relanzar su trabajo la adjunta.
- App de escritorio para Linux (GTK + WebKitGTK, `.deb` y AppImage) en `apps/linux/`: abre el panel en su propia ventana, arranca el servicio si el panel no responde y, si falta `dixi-tower`, un asistente ofrece instalarlo con `uv` o `pipx` y muestra `dixi-tower doctor`. Usa Python, tmux y git del sistema; cerrar la ventana no detiene el panel.

## [0.5.7] — 2026-12-07

### Añadido

- Botón **Integrar PR** en la pestaña PR: integra el pull request del agente en la rama base desde el panel, con un segundo clic de confirmación, el método que admita el repositorio y sin saltarse las reglas de GitHub. Después, **Avisar al agente** le pide que compruebe y limpie.

### Cambiado

- En **Autónoma**, el agente trabaja hasta terminar: Auto-continuar queda siempre activo para esa sesión (hasta 30 envíos seguidos sin ti, con el mismo máximo sin un commit nuevo) y sus reglas le piden llevar el encargo de punta a punta hasta un solo PR, dividiendo el trabajo con subagentes y usando las skills, la CLI o los conectores del proyecto.

### Corregido

- El aviso al agente de lo que ejecutaste en «Tu terminal» se quedaba sin entregar en tres casos que ahora se resuelven:
  - cuando Claude Code compactaba la conversación en reposo, el agente quedaba marcado como «trabajando»; ahora la compactación no cambia su estado;
  - cuando un turno se cortaba por un error de la API sin cerrar del todo; ahora, tras 90 s de pantalla quieta, sin «esc to interrupt» y con la caja vacía, el agente cuenta como en pausa;
  - cuando la terminal del comando se cerraba, el aviso esperaba 24 h; ahora se entrega sin la salida.

### Seguridad

- La barrera de los agentes bloquea cualquier comando que nombre el token del panel, y sus permisos niegan leer `panel.token`: así un agente no puede usar las acciones del panel, como integrar, por su cuenta.

## [0.5.6] — 2026-12-05

### Añadido

- Apodo para cada agente: un nombre corto y único (por ejemplo «SR22» para `sys_SR22`) que se pone con el botón «Apodo» de su ficha. La lista, la ficha, el buscador y la voz lo reconocen; el nombre del agente no cambia.
- Órdenes de voz para todo lo que se hace dentro de un agente: dictar una instrucción en su caja («Dixi, voy a dictar» y, al terminar, «Dixi, envía», «Dixi, termina» o «Dixi, borra el texto»), enviar, abrir las pestañas Terminal, Archivos, Cambios, PR, Pruebas y Tarea, cerrarlas, pulsar Enter, Escape u opción 1, 2 o 3, detener el agente (con confirmación), encenderlo de nuevo y «Dixi, ayuda». El manual las lista todas.

### Cambiado

- En Autónoma, el agente ya no se queda «preguntando» mientras espera que integres su PR: con la CI en verde y solo la integración pendiente, cierra como terminado. Y corre él los comandos locales que su barrera no bloquea (reinstalar desde el repositorio, reiniciar un servicio local, `git pull --ff-only`) en vez de pasártelos.
- Publicar una versión ya no necesita una etiqueta a mano: al integrar el PR que cambia la versión, la CI crea la etiqueta `v<versión>`, publica en TestPyPI y, con tu aprobación del entorno `pypi`, en PyPI, y crea la release de GitHub con sus notas.
- «Dixi, abre el agente…» también reconoce al agente por una palabra de su nombre de al menos 4 letras («sr22» en `sys_SR22`), y en español entiende «la gente» por «el agente», como lo transcribe a veces el dictado.
- El manual explica que en macOS «Dixi» necesita el dictado del sistema con el idioma del panel (Ajustes del Sistema › Teclado › Dictado): sin él, Chrome oye la voz pero no transcribe.

## [0.5.5] — 2026-12-03

### Añadido

- Botón del micrófono junto a «Configuración» para activar o desactivar la escucha de «Dixi» sin abrir el diálogo. Se ve resaltado mientras escucha y va a la par con la casilla «Escuchar «Dixi»».

### Corregido

- El aviso de que Chrome oye pero no transcribe mandaba a una página de Chrome que no existe. Ahora lleva a `chrome://settings/accessibility` (Subtítulos automáticos), donde se quita y se vuelve a añadir el idioma.

## [0.5.4] — 2026-12-03

### Añadido

- «Mostrar lo que oye» enseña también qué le pasa a la escucha de «Dixi»: micrófono abierto, sonido y voz detectados, el texto provisional mientras hablas, los errores del reconocimiento y los reinicios. Sirve para saber por qué una orden no llega sin abrir la consola del navegador.

### Corregido

- La escucha de «Dixi» ya no se queda muda para siempre cuando el reconocimiento en el equipo de Chrome detecta voz pero no transcribe ni termina (visto en Chrome 158 en macOS): tras 15 s sin señal abre otra escucha y, tras tres seguidas, avisa de que el navegador oye pero no transcribe. Si la pista del micrófono elegido hace que Chrome aborte al instante, sigue sin ella.

### Cambiado

- El micrófono de Configuración se aplica al elegirlo, sin pulsar Guardar.
- «Dixi, abre los ajustes» con el diálogo de ajustes ya abierto responde «Los ajustes ya están abiertos» en vez de no hacer nada.

## [0.5.3] — 2026-12-02

### Añadido

- Pestaña **Pruebas** en el panel lateral: corre las pruebas del proyecto en la carpeta del agente con un comando que se detecta solo (`npm test`, `make test`, `pytest`, `go test`, `cargo test`, `composer test`) y se recuerda por proyecto; en segundo plano, con salida, botón para detenerlas y tope de 30 minutos. Si fallan, «Pasar al agente» le envía la salida.
- Pestaña **Tarea** en el panel lateral: la ficha de la tarea del agente (su línea `st:` de `tasks/TASKS.md` y su `.md` en `tasks/`), leída de su rama, con la historia de usuario, los criterios de aceptación como lista de casillas con su avance y «Terminada cuando». «Pedir revisión de criterios» le pide al agente el estado de cada uno. Con instrucción libre muestra lo pedido.
- Pestaña **PR y CI** en el panel lateral: el pull request de la rama del agente (estado, revisión, conflictos), cada check de la CI con su resultado y los últimos comentarios, leídos con `gh`. En un check rojo de GitHub Actions, «Pasar al agente» le envía las últimas líneas del log del fallo para que lo corrija. Solo lectura; se refresca cada minuto mientras está abierta.
- Pestaña **Cambios** en el panel lateral, junto a Terminal y Archivos: la rama del agente frente a su base (`origin/HEAD`, `origin/main`…), los commits de su rama y los archivos cambiados (nuevos, modificados y borrados, con líneas añadidas y quitadas y la marca «sin commit»), con el diff de cada uno en colores. Solo lectura y dentro del worktree del agente.
- Script de instalación para Windows, `scripts/windows/instalar.ps1` (Windows PowerShell 5.1 o posterior, en español o inglés según Windows): instala WSL y Ubuntu si faltan, los requisitos dentro de Ubuntu, activa systemd con confirmación, instala o actualiza Dixi Tower con `pipx`, lo deja como servicio, espera al panel, muestra `doctor` y lo abre. Se puede correr varias veces. Explicado en el manual (sección «En Windows»).
- Reglas de los agentes administrables desde **Configuración › Agentes**: un editor con las reglas propias de la instalación (`reglas.md`) para añadir, cambiar o quitar reglas, que se suman a las de cada agente al encenderlo o reanudarlo, y, de solo lectura, las reglas base de Dixi Tower en el idioma del panel. `/api/accion` admite cuerpos de hasta 64 KiB para que quepan.

### Cambiado

- Caja del agente más compacta: la ayuda del teclado y de los adjuntos queda plegada bajo la caja («Atajos y adjuntos», se recuerda si la abres), los botones 1, 2 y 3 desaparecen (las teclas 1, 2 y 3 del teclado siguen eligiendo la opción del menú) y «Detener agente» va junto a las teclas en vez de en el extremo derecho.
- Las casillas «Escuchar «Dixi»» y «Responder con voz» se aplican al marcarlas, como «Mostrar lo que oye»: antes había que pulsar Guardar, y quien la marcaba y cerraba el diálogo se quedaba sin escucha.

## [0.5.2] — 2026-12-02

### Añadido

- Órdenes de voz «Dixi, siguiente agente» y «Dixi, agente anterior» (en los cinco idiomas): abren el agente de al lado en la lista tal como se ve, con sus filtros y orden, y al llegar al final vuelven a empezar. Antes «Dixi, abre el siguiente agente» buscaba un agente llamado «siguiente».
- Cuando no entiende una orden de voz, el panel muestra también lo que oyó («Oí: «…»»), para ver si el reconocimiento transcribió otra cosa. Las órdenes de ajustes aceptan el singular («Dixi, abre ajuste»).
- Casilla «Mostrar lo que oye» en Configuración › Agentes (se aplica al marcarla y se guarda en el navegador): bajo los controles aparece cada frase que transcribe el navegador, aunque no empiece por «Dixi», para revisar el reconocimiento.

### Cambiado

- Documentación: Chrome es el navegador recomendado y se explica por qué. Las órdenes por voz con «Dixi» solo aceptan reconocimiento dentro del equipo, y Chrome es el único que permite pedirlo y comprobarlo; en Safari y Firefox la escucha no se activa. Tabla por navegador en el manual (sección 2), aviso de que la casilla se activa al pulsar Guardar y de dejar una sola pestaña del panel.
- Configuración de la torre y Ajustes del agente más compactos: el diálogo es más ancho (720 px), los textos de ayuda quedan plegados tras «Ver detalle» (se recuerda en el navegador) y algunos campos van de dos en dos. En una pantalla de portátil ya cabe entero sin desplazarse.

### Corregido

- Las pestañas Agentes, Proyectos y Tareas de la configuración volvían a ir en fila: la regla de las pestañas Terminal y Archivos (0.5.0) las apilaba en columna.
- Tras responder en voz alta (por ejemplo, el saludo al decir solo «Dixi»), la escucha de órdenes no se retomaba si Chrome no avisaba del final de la frase: ya no oía «abre los ajustes». Ahora la frase queda referenciada mientras suena y, si el aviso no llega, la escucha se retoma igualmente por tiempo.

## [0.5.1] — 2026-12-02

### Añadido

- Historial de la consola configurable (Configuración › Agentes y Ajustes de cada agente): de 100 a 50 000 líneas, 2000 por defecto. tmux guarda el mayor valor de todos los agentes (desde tmux 3.8 el `history-limit` es de la sesión y se aplica en vivo a todas sus ventanas) y la consola y la terminal del panel muestran a cada agente su propio historial; antes el panel enseñaba solo las últimas 150 líneas más la pantalla. Con tmux anterior a 3.8, un agente abierto lo toma al encenderlo de nuevo.

### Corregido

- Las pruebas que abren agentes (`smoke.sh`, `configuracion.sh`, `carpeta-sin-git.sh`, `panel-idiomas.sh`, `archivos.sh` e `historial.sh`) usan su propio servidor tmux (`TMUX_TMPDIR` temporal) y lo apagan al terminar: correrlas en un equipo con Dixi Tower ya no toca los agentes abiertos ni depende del PATH con que arrancó el tmux de la persona.
- `tests/servicio.sh` se niega a correr fuera de Linux y donde ya hay un servicio instalado o una sesión tmux `dixi-tower`, aunque tenga `CI=true` o `DIXI_TOWER_PROBAR_SERVICIO=1`: reemplazaría el servicio y apagaría los agentes.

## [0.5.0] — 2026-12-01

### Añadido

- Órdenes por voz con «Dixi» (Configuración › Agentes, apagado por defecto y guardado en el navegador): abrir los ajustes, abrir un agente por su nombre, crear un agente, ejecutar en una terminal, marcar todos (o salvo los de riesgo) y ejecutar los seleccionados, con confirmación de voz. Con solo «Dixi» saluda y escucha 8 s. Responde con la voz del sistema (se puede apagar). Solo reconocimiento en el equipo: sin él no se activa y nunca envía audio a la nube. Se pausa mientras dictas.
- `panel.log` se rota solo: al arrancar el panel y cada hora, si pasa de 1 MiB su contenido pasa a `panel.log.1` (las copias anteriores se corren hasta `panel.log.3`, y la más vieja se borra) y el archivo se vacía en su sitio, porque launchd y systemd lo tienen abierto en modo añadir. Antes crecía sin límite.
- Cola de tareas por proyecto (Configuración › Tareas › Seguir con la siguiente tarea, apagada por defecto). En los proyectos marcados, cuando ningún agente queda trabajando porque el último cerró con `[[dixi:terminado]]`, la torre lanza la siguiente tarea `[ ]` con id del tablero, por prioridad y saltando las bloqueadas, las ya lanzadas y las que tienen agente. No contesta preguntas: un agente que pregunta, pide permiso o está bloqueado sigue ocupando su plaza. Frenos: tope de tareas en revisión, límites de uso, espera de 10 min tras un fallo y 20 lanzamientos por proyecto al día; de 1 a 5 agentes a la vez por proyecto. Registro en `cola/registro.log`; `DIXI_TOWER_COLA=0` apaga el hilo.
- Modelos locales con Ollama o LM Studio (clave `modelos_locales` de `config.json`). Claude Code o Codex siguen siendo el motor, con sus hooks, la marca de cierre, auto-continuar y la cola; la torre los apunta al servidor de este equipo (`ANTHROPIC_BASE_URL` y `--model` en Claude Code, `--oss --local-provider` en Codex). Solo se aceptan direcciones locales, nunca la nube; no se aplican los límites de la suscripción. Aparecen en los selectores como «Claude Code · Ollama · modelo» y `dixi-tower doctor` dice si su servidor responde.
- Pestaña **Archivos** junto a la Terminal: árbol del worktree del agente con los ocultos incluidos; doble clic abre un visor (PDF e imágenes solo de lectura) y los archivos de texto se editan y guardan, con color de sintaxis para el código. No sobrescribe si el archivo cambió desde que se abrió y no deja salir de la carpeta del agente.

### Cambiado

- La portada del sitio, en los cinco idiomas, tiene una tarjeta para la autorrevisión del panel publicada en 0.4.0: «Se recupera solo».

### Corregido

- El dictado ya no falla en silencio cuando el navegador usa un micrófono que no entrega audio (p. ej. el de un iPhone por Continuidad, que Chrome puede tomar como predeterminado). En Configuración › Agentes se elige el micrófono para dictar, guardado en ese navegador, y si una sesión de voz termina sola sin recibir audio el panel lo avisa.
- La sugerencia del agente (el texto atenuado de su caja) ya se detecta también cuando tiene varias palabras: Claude Code pinta cada palabra en su propio bloque atenuado y el panel solo aceptaba uno, así que esas sugerencias no aparecían en la caja ni se pegaban con Tab. Nuevo botón «Tab ⇥» entre las teclas, que envía Tab a la terminal del agente para aceptar su sugerencia allí.

## [0.4.0] — 2026-11-30

### Añadido

- Autorrevisión del panel. Un vigilante interno consulta al propio panel cada 30 s; si deja de responder tres veces seguidas y corre como servicio (launchd o systemd), lo termina para que el servicio lo relance. Sin servicio solo lo anota. No reinicia en los dos primeros minutos tras arrancar y se apaga con `DIXI_TOWER_WATCHDOG=0`. Las instalaciones de Linux anteriores deben repetir `dixi-tower servicio instalar` para activarlo; en macOS se activa solo.
- `GET /api/salud`: versión, pid, tiempo encendido y si hay servicio que lo relance.
- `panel.log` registra cada arranque (fecha, versión, puerto y pid), el motivo si no pudo abrir el puerto y lo que haga el vigilante. Antes quedaba vacío.
- `dixi-tower doctor` muestra la versión que corre el panel, cuánto lleva encendido y si la autorrevisión está activa.
- Sitio público en cinco idiomas: se suman `/pt/` (portugués de Brasil), `/fr/` y `/de/`, con comparativa en `/pt/comparativo/`, `/fr/comparatif/` y `/de/vergleich/`. Cada página lleva `hreflang` recíproco con `x-default`, `og:locale` con sus cuatro alternos y un selector compacto sin JavaScript (`<details data-selector-idioma>`) que enlaza a la misma página en cada idioma; la raíz detecta los cinco. Cada idioma tiene su propia captura de la portada, con el panel en ese idioma y datos de ejemplo, y los manuales enlazados siguen en inglés (con la etiqueta «en inglés» traducida). El HTML ya no escapa el apóstrofo, para que las páginas en francés quepan en 60 KB.

### Cambiado

- Panel de agentes estrecho: los filtros por estado (Todos, Te necesitan, En pausa, Trabajando, Cerrados) bajan a otra línea en vez de esconderse con scroll horizontal; «Configuración» y «☰» bajan juntos cuando no caben al lado de «Nuevo agente», y el selector de orden ya no se sale del panel.
- La tabla de la comparativa ya no repite `data-criterio` en cada celda: el criterio lo da la cabecera de su columna. Cada página pesa unos 3,4 KB menos y la de francés queda lejos del tope de 60 KB.
- El sitio marca como publicadas las funciones de 0.3.0 (terminal lateral, carpeta en cualquier ruta con git init con consentimiento y ajustes) y quita la insignia «En desarrollo» de la comparativa. Si ninguna función queda sin publicar, la portada omite el bloque de instalación desde GitHub.

### Corregido

- El aviso «Sin conexión con el panel» ya no salta por un fallo suelto. Si los fallos siguen 3 s aparece «Reconectando con el panel…» en gris, y solo a los 15 s el aviso rojo con la instrucción. Un reinicio normal del panel, que dura un instante, ya no muestra nada.
- Los comandos propuestos que reinician o quitan el propio panel (`dixi-tower servicio reiniciar|instalar|quitar`, `launchctl kickstart|bootout` y `systemctl restart|stop` sobre el servicio) llevan la etiqueta de riesgo «reinicia este panel», así que «Marcar todos salvo los de riesgo» no los selecciona.
- El relevo al agente y la marca «enviado» de los comandos propuestos sobreviven a un reinicio del panel. Antes vivían solo en memoria: si el comando ejecutado reiniciaba el propio panel (p. ej. `dixi-tower servicio reiniciar`), el agente no recibía qué se ejecutó y el comando volvía a aparecer como pendiente. Ahora se guardan en `relevo.json` y `enviados.json` de la carpeta de datos antes de enviar el comando, y el panel los recupera al arrancar.

### Documentación

- README y guías de uso al día con 0.3.0: auto-continuar, relevo al agente, terminal lateral, modelo por agente, panel en cinco idiomas (la ayuda del CLI sigue en español e inglés; sus mensajes también en pt/fr/de, con respaldo a inglés), y las tarjetas del sitio de relevo, auto-continuar y modelo por agente en los cinco idiomas.

## [0.3.0] — 2026-11-29

### Añadido

- Panel en cinco idiomas: español, inglés, portugués de Brasil (`/pt/`), francés (`/fr/`) y alemán (`/de/`), con selector compacto en el pie (`<details data-selector-idioma>`, enlaces reales con `lang` y `hreflang`, endónimos desde cada catálogo), `hreflang` para los cinco más `x-default`, y la raíz `/` que redirige según `Accept-Language` (`fr-CA` → `/fr/`; sin coincidencia, `/es/`). `mensajes.IDIOMAS` es la única lista; `mensajes.idioma()` acepta `pt_BR`, `fr_CA`, `de_AT`…; los mensajes que lee la persona tienen capas `locales/mensajes.{pt,fr,de}.json` con respaldo por clave a inglés, y las reglas del agente y sus avisos de hooks siguen en inglés (`worker-prompt.en.md` le pide responder en el idioma de `DIXI_TOWER_LANG`). `X-Idioma` fuera de la lista cae a español; `comandos.json` trae pt, fr y de y respalda en inglés; el dictado usa `voz_locale` del catálogo. Pruebas: `tests/panel-idiomas.sh` y `tests/idiomas_catalogos.py`.
- Ajustes del panel: en la lista de agentes el nombre ocupa la primera línea (con la antigüedad) y estado, motor · modelo y tarea la segunda (`.m` y `.t` a 11 px); la terminal lateral tiene **A−**/**A+** para su letra (`torre.sh.letra`, independiente de `torre.letra`); la ayuda del teclado y de los adjuntos es más discreta con contraste AA; y la barra de agentes se redimensiona arrastrando su borde o con el teclado (240 px hasta dejar 420 px a la consola; `torre.lado.ancho`), con un `separador()` compartido con el de la terminal. Pruebas: `tests/ajustes-panel.sh`.
- El relevo no se escribe si el agente tiene un borrador en su caja, un menú o una petición de permiso (se reintenta), y solo retiene a auto-continuar cuando está listo para entregarse (`relevo.listo`): un comando que no termina ya no lo bloquea 24 h; al retener queda `relevo` en `auto/registro.log`. Pruebas: `tests/relevo-pantalla.sh`.
- El relevo tiene prioridad sobre auto-continuar (`auto.retener`, enlazado al importar el panel): con un relevo por entregar no se envía el «continúa» y el pendiente se conserva. El eco de cada comando del relevo se recorta a 500 caracteres y el mensaje reserva el cierre para no pasar de 7000. Pruebas: `tests/relevo-integracion.sh`.
- «Nuevo agente › Proyecto» agrupa los proyectos con agentes abiertos (con estado y ventana viva) en **Con agentes abiertos**, con su número (`mi-app — 2 abiertos`), y deja el resto en **Otros proyectos**; sin agentes abiertos la lista queda como antes. Una ayuda recuerda que varios agentes pueden compartir proyecto, cada uno en su rama y worktree. Pruebas: `tests/proyectos-abiertos.sh`.
- Auto-continuar (apagado por defecto, en Configuración › Agentes y por agente): la torre pega un «continúa» localizado a un agente de Claude Code o Codex que cierra su turno con `[[dixi:sigo]]`, tras una espera cancelable (45 s) y hasta un máximo (3; tope duro de 10 sin intervención tuya). Nunca ante pregunta, caja de permiso, caja de entrada con texto, bloqueo de la guardia, límite de uso o falta de marcador; solo pega el texto y pulsa Enter. Las reglas de los agentes piden cerrar cada turno con `[[dixi:terminado|pregunta|bloqueado|sigo]]`; los hooks guardan `fin_turno`, `ultimo_humano` y `auto/<agente>.bloqueo`; el hilo vive en el panel (`DIXI_TOWER_AUTO=0` lo apaga) y deja `auto/<agente>.json` y `auto/registro.log`. La ficha muestra la cuenta atrás con **Cancelar** y la lista una insignia. La notificación «waiting for your input» ya no cancela la espera, un pegado fallido no pulsa Enter, la espera se cuenta desde el fin del turno y el registro rota a 1 MB. Pruebas: `tests/auto-continuar.sh` y `tests/auto-continuar-robustez.sh`.
- Modelo de cada agente en la lista y la ficha (`Claude Code · Opus 5.5`, `Codex · gpt-5.5`): `barra.py` lo guarda junto al motor, el panel lo lee del pie de Codex y `codex-notify.py` lo recupera del historial de Codex si el pie no lo trae. Los motores propios no tienen modelo. Pruebas: `tests/modelo.sh`.
- Interruptor de densidad de la lista (**Cómoda**): compacta por defecto (dos líneas por agente) o cómoda; se recuerda en el navegador.
- Comandos propuestos: insignia de riesgo «variable sensible» cuando un comando asigna o exporta `PATH`, `LD_*`, `DYLD_*`, `PYTHONPATH`, `NODE_OPTIONS`, `BASH_ENV`, `ENV`, `PROMPT_COMMAND` o nombres terminados en `_KEY`, `_TOKEN`, `_SECRET` o `_PASSWORD`.
- Sitio público estático en español e inglés (`site/`), con generador propio (`site/build.py`), pruebas (`tests/sitio`) y publicación en GitHub Pages al integrar en `main` (`.github/workflows/sitio.yml`). Los pasos de despliegue están en `site/README.md`.
- Comparativa en el sitio público (`/es/comparativa/` y `/en/comparison/`): Dixi Tower frente a otros orquestadores de agentes y a las ofertas nativas, con fuente y fecha por dato, notas, límites de Dixi Tower y metodología. Los datos viven en `site/data/comparativa.json` y los textos en `site/locales/comparativa.{es,en}.json`; el build valida el esquema. Plantilla para proponer correcciones: `.github/ISSUE_TEMPLATE/correccion-comparativa.yml`.
- Ajuste **Tras ejecutar en tu terminal** (clave `relevo`, global y por agente): avisar al agente con la salida de los comandos (por defecto), solo con qué se ejecutó, o no avisarle.
- **Relevo al agente**: tras ejecutar desde el panel comandos que el agente propuso, cuando terminan y el agente está en pausa, el panel le escribe qué se ejecutó y las últimas líneas de salida de cada uno, para que siga y limpie lo que ya quedó hecho. No escribe con el agente trabajando ni esperando en un menú. Pruebas: `tests/relevo.sh`.
- Autonomía **Autónoma** sin preguntas: el agente recibe reglas propias (`worker-prompt.autonoma.md` / `.en.md`) para no preguntar ni ofrecer el siguiente paso de su encargo (commit, push de su rama, pull request, pruebas) y ejecutarlo; solo entrega un comando cuando su barrera lo prohíbe. Integrar y desplegar siguen siendo de la persona.
- La ficha del agente avisa cuando su autonomía configurada no es la de la sesión en curso y explica cómo aplicarla (detener y volver a encender). El estado guarda `autonomia_sesion`; para sesiones anteriores se lee del guion de arranque.
- Una terminal propia por agente (botón **Terminal**): una ventana de tmux `~<agente>` con tu shell de login en el worktree del agente y sin sus variables. No cuenta como agente; detener el agente no la cierra y eliminarlo sí.
- **Ejecutar en una terminal (N)**: el panel detecta los comandos que el agente propone en su último mensaje, los muestra con su texto exacto (con insignia de riesgo cuando borran, despliegan o reescriben historia) y solo los envía a la terminal tras marcarlos y confirmar, en cola de uno en uno. Pruebas: `tests/terminal.sh` y `tests/propuestos/`.
- Configuración con pestañas (**Agentes**, **Proyectos** y **Tareas**), accesibles con teclado.
- La carpeta de proyectos se elige en Configuración › Proyectos (con explorador «Elegir…»), se aplica sin reiniciar el panel y manda sobre `DIXI_TOWER_PROJECTS`. También puede quedar en «ninguna».
- Lanzar un repositorio de cualquier sitio por su ruta absoluta: desde el panel («Otro repositorio (ruta)…») y desde la terminal (`dixi-tower launch /ruta/al/repo …`). La ruta se valida en el servidor.
- La dirección del tablero de tareas se edita en Configuración › Tareas.
- Aviso de primera vez en la página principal cuando no has guardado una carpeta de proyectos y la sugerida no existe; su botón abre Configuración › Proyectos.
- Pruebas de lo anterior (`tests/configuracion.sh`, `tests/aviso-carpeta.sh`) en la integración continua.
- Lanzar un agente en una carpeta sin git: tras un aviso en el panel (o con `--iniciar-git`/`--init-git` en la terminal), la torre inicia git, hace un commit inicial con el contenido (respeta `.gitignore`; deja fuera `.env`, llaves, credenciales y dependencias, aunque tu `.gitignore` las reincluya; hasta 5 000 archivos) y sigue el flujo normal. Si el commit falla, deshace el `git init`. Sin identidad de git usa `Dixi Tower <dixi-tower@example.invalid>` solo en ese commit.
- Validaciones de la carpeta con mensaje propio: no existe, es tu carpeta personal o del sistema, contiene la carpeta de datos, es subcarpeta de un repo (se sugiere la raíz), contiene repos, es la carpeta de proyectos, sin permiso de escritura o demasiado grande.
- Un agente en un repositorio sin remoto deja su trabajo commiteado en su rama y cierra con un mensaje, en vez de un pull request.
- Pruebas de lo anterior (`tests/carpeta-sin-git.sh`) en la integración continua.

### Cambiado

- La lista de agentes es compacta por defecto: dos líneas (~44 px) por agente en vez de ~73 px, con el estado siempre escrito y la ficha completa en el `title`.
- La terminal del agente pasa a un panel lateral plegable y redimensionable (arrastre y teclado) que comparte ancho con la consola y se superpone en pantallas estrechas. Recuerda el ancho y si estaba abierto sin crear terminales al restaurarse; plegar no cierra la terminal ni cancela la cola, y Esc pliega solo dentro del panel.
- **Ejecutar seleccionados** con comandos de riesgo: tras el primer clic el botón se pone en rojo y espera el segundo 10 s (antes 6 s y solo cambiaba el texto, así que parecía que no hacía nada).
- Lanzar por ruta rechaza también repositorios existentes en la carpeta personal en sí, en carpetas del sistema (p. ej. bajo `/usr`) o en la carpeta de datos.
- Configuración › Proyectos: un solo campo «Carpeta de proyectos por defecto» prellenado con una sugerencia, sin la opción «Usar la predeterminada»; la carpeta solo se guarda si cambias algo en la pestaña.
- Guardar la configuración global conserva las claves que el panel no gestiona (motores propios, tablero, carpeta y cualquier otra).
- `dixi-tower doctor` dice de dónde sale la carpeta de proyectos.
- `dixi-tower next` imprime su salida de una vez.
- Las capturas de Configuración y de Nuevo agente de los manuales quedan desactualizadas.

### Corregido

- Con Codex, el panel sobrescribía el archivo de uso entero (y sin archivo temporal) cada vez que leía el pie; ahora lee, actualiza y escribe de forma atómica, y conserva las claves que no son suyas.
- Comandos propuestos: una asignación con sustituciones anidadas cientos de veces (`A=$(A=$(…))`) ya no provoca un error de recursión; el margen de corte es exacto, así que un token que cabía entero no se pega al anterior.
- Comandos propuestos: ya no se inserta un espacio en un token que la terminal partió a mitad (`{"Name ":` o `dixi-tower.dixi-project.co m`); las asignaciones en línea propia (`ZONE=$(...)`) se detectan como paso; y los comandos con comillas sin cerrar se muestran para copiar en vez de poder enviarse.
- Al hacer clic en un agente, la consola y su ficha se quedaban en negro y el panel dejaba de refrescarse: el script elegía el agente inicial antes de preparar la terminal por agente y se caía al cargar la página. El arranque ahora va al final del script.

## [0.2.0] — 2026-11-28

### Añadido

- Servicio siempre encendido en Linux y en Windows con WSL2 (`dixi-tower service install`), con systemd de usuario. Reiniciar el panel no detiene a los agentes. En Windows, una entrada en las aplicaciones de inicio despierta WSL al iniciar sesión, sin ventana, y lo mantiene encendido, así que el panel sigue en `http://localhost:4310/` sin ninguna ventana de Ubuntu abierta.
- Prueba del servicio con systemd (`tests/servicio.sh`) en la integración continua.

## [0.1.0] — 2026-11-28

Primera versión como proyecto propio. Nació dentro de un repositorio interno de Dixi y se separó para poder liberarlo.

### Añadido

- Lanzador de agentes en tmux, cada uno en su worktree y su rama.
- Panel web local con consola en vivo, teclado, enlaces y autocompletado de comandos «/».
- Ciclo de la sesión: lanzar, detener, encender de nuevo y eliminar.
- Varios agentes por proyecto.
- Configuración global y por agente: motor (Claude Code o Codex), autonomía, subagentes y límites de uso.
- Barrera de seguridad y hooks de estado para Claude Code.
- Panel como servicio de macOS.
- Motores propios: cualquier agente de terminal se puede definir como motor.
- Dictado en el panel, con el reconocimiento de voz del navegador.
- Archivos y rutas en el mensaje: arrastrar o pegar archivos (se guarda una copia) y explorador de carpetas para insertar rutas reales.
- Comandos, ayuda y mensajes en inglés y en español, según el idioma del sistema; `dixi-tower doctor`.
- Prueba de humo (`tests/smoke.sh`) y prueba en Linux con Docker (`tests/linux.sh`).
- Linux: avisos de escritorio con `notify-send`.
- Logo, imagen social e ícono del panel.
- Manual de operación con capturas, en inglés y en español (`docs/manual.md`, `docs/manual.es.md`).
- Reglas del agente en inglés (`worker-prompt.en.md`).
- Publicación en PyPI (`uv tool install dixi-tower`) con Trusted Publishing, sin tokens guardados: primero en TestPyPI y, con aprobación, en PyPI.
- Integración continua: prueba de humo en Ubuntu y macOS, desde el repositorio y contra el wheel instalado (`tests/wheel.sh`), y prueba en Debian con Docker.
- Windows a través de WSL2, probado en Windows Server 2025 con Ubuntu: guía en el manual, `doctor` reconoce WSL y avisa si los proyectos están en el disco de Windows, y los avisos de escritorio usan las notificaciones de Windows.

### Cambiado

- La versión vive solo en `src/dixi_tower/__init__.py`; `pyproject.toml` la lee de ahí.
- La instalación recomendada es desde PyPI; la de GitHub queda para probar cambios sin publicar.
- El enlace al tablero de tareas del panel es opcional: se configura con la clave `tablero`.
- Textos del panel pensados para quien empieza: el mensaje sin agentes indica el botón «＋ Nuevo agente» y el contador «Agentes activos» pasa a «Trabajando».
- Las reglas del agente ya no dan por hecho la forma de trabajar de Dixi; cada instalación añade las suyas en `~/.agentes/reglas.md`.
- El tope de tareas en revisión pasa a la configuración y viene desactivado; su mensaje explica cómo saltarlo.
- El registro de proyectos vive en `~/.agentes/proyectos.json`, no dentro del paquete.

### Corregido

- Con Codex, el panel mostraba «Trabajando» mientras esperaba una aprobación; ahora lee su pantalla y muestra «Te necesita».
- Con Codex, un evento interno podía guardar un id de sesión equivocado y romper «encender de nuevo».
- Con Codex, un aviso de actualización dejaba esperando al agente.
- `dixi-tower decir` no enviaba el mensaje a Codex.
- `dixi-tower detener` decía «Detenido» aunque el agente no existiera.
- `dixi-tower panel` ignoraba `DIXI_TOWER_HOME`, `DIXI_TOWER_PROJECTS` y `DIXI_TOWER_SESSION` si tmux ya estaba corriendo.
- Con Claude Code, el panel mostraba «Lanzando» mientras Claude pedía confiar en la carpeta; ahora muestra «Te necesita».
- Con Codex, el uso de la cuenta decía «no disponible» antes de que Codex lo informara.
- Un título largo se cortaba a mitad de palabra; ahora se corta en un espacio y termina en «…».
- El encargo, las reglas, los bloqueos de la barrera y de los límites, y los avisos de escritorio estaban solo en español; ahora siguen el idioma del usuario.
- `doctor` y la ayuda ignoraban `DIXI_TOWER_LANG`.
- Cambiar el `#agente` de la dirección (por ejemplo, al hacer clic en un aviso) no cambiaba de agente si el panel ya estaba abierto.
- Con Codex, el uso de la cuenta mostraba un límite que no se puede hacer cumplir.
- Dos encargos libres lanzados en el mismo minuto chocaban al compartir carpeta y rama.

### Conocido

- En Linux no hay servicio siempre encendido: el panel se levanta con `dixi-tower panel`.

## Links

- [Hoja de ruta](ROADMAP.md)
