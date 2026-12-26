# Guía de uso de Dixi Tower

[English](usage.md) · **Español**

## Propósito

Cómo se usa Dixi Tower día a día: comandos, configuración, piezas internas y reglas.

## Uso rápido

Los comandos tienen nombre en español y en inglés (`lanzar`/`launch`, `estado`/`status`, `detener`/`stop`…). `dixi-tower doctor` revisa requisitos e instalación.

```bash
dixi-tower servicio instalar    # panel siempre encendido en http://localhost:4310/
dixi-tower servicio reiniciar   # tras cambiar panel.py o los catálogos
dixi-tower servicio estado      # ¿instalado? ¿responde?
dixi-tower servicio quitar
dixi-tower panel                # alternativa sin servicio: lo levanta en tmux
```

En macOS el servicio es un LaunchAgent (`~/Library/LaunchAgents/com.dixi-project.dixi-tower.plist`): arranca al iniciar sesión en la Mac y launchd lo relanza si se cae, sin depender de tmux. Su salida va a `~/.dixi-tower/panel.log`, que pasado 1 MiB se rota solo (se guardan `panel.log.1` a `panel.log.3`). Guarda el `PATH` del momento en que se instaló; si cambia dónde viven `tmux`, `git`, `gh` o `claude`, hay que reinstalarlo.

En Linux y en Windows (WSL2) es un servicio de usuario de systemd (`~/.config/systemd/user/dixi-tower.service`), habilitado para arrancar con tu sesión y relanzado si se cae. Usa `KillMode=process`: reiniciar o detener el panel no detiene a los agentes que corren en tmux. También guarda el `PATH` del momento de instalarlo y escribe en `panel.log` de la carpeta de datos. En WSL, `servicio instalar` activa además el *linger* (para que arranque sin abrir una terminal; si no puede, muestra el comando `sudo loginctl enable-linger`) y añade «Dixi Tower» a las aplicaciones de inicio de Windows (`HKCU\…\Run`, visible en el Administrador de tareas), que al iniciar sesión ejecuta `conhost.exe --headless wsl.exe …`: despierta la distribución sin ventana y la mantiene encendida. No usa VBScript, que Windows está retirando. Sin systemd (algunos contenedores, o WSL con systemd apagado) explica qué hacer; `dixi-tower panel` funciona siempre. Para preparar Windows, ver [el manual](manual.es.md#en-windows-wsl2).

Desde el panel se hace todo lo demás: lanzar un agente («＋ Nuevo agente»), ver su consola, escribirle, mandarle teclas y detenerlo.

Por terminal:

```bash
dixi-tower siguiente <proyecto>                    # candidatas del backlog
dixi-tower lanzar <proyecto> <st-id> [--forzar]    # con tarea del tablero
dixi-tower lanzar <proyecto> libre --instruccion <archivo>
dixi-tower lanzar /ruta/carpeta libre --instruccion <archivo>   # un repo de cualquier sitio (ruta absoluta de su raíz)
dixi-tower lanzar /ruta/carpeta libre --instruccion <archivo> --iniciar-git   # carpeta sin git: la torre inicia git y hace el commit inicial
dixi-tower estado
dixi-tower ver <agente> | decir <agente> "<msg>" | detener <agente>
dixi-tower reanudar <agente>                       # encender uno cerrado y retomar su conversación
dixi-tower eliminar <agente>                       # quitar uno cerrado y su worktree
tmux attach -t dixi-tower                          # consolas en vivo
```

Tras cambiar la carpeta de proyectos, `lanzar <nombre>` por CLI usa el proyecto ya registrado con ese nombre; si hay duda, usa la ruta absoluta. El registro guarda la ruta real (sin symlinks).

## Configuración

Se cambia desde el panel: **Configuración** (valores con los que nace cada agente, en `~/.dixi-tower/config.json`; tiene tres pestañas, **Agentes**, **Proyectos** y **Tareas**) y **Ajustes** en la ficha de cada agente (su copia propia, en su archivo de estado).

| Ajuste | Opciones | Cuándo aplica |
|---|---|---|
| Motor | `claude` (Claude Code), `codex` (Codex CLI) o uno propio | Al encender el agente |
| Autonomía | `supervisada`, `equilibrada`, `autonoma` | Al encender el agente |
| Tras ejecutar en tu terminal (clave `relevo`) | `detalle` (comandos y su salida), `aviso` (solo qué se ejecutó), `nada` | De inmediato |
| Historial de la consola | líneas que se pueden subir en la consola y la terminal (100 a 50 000; 2000 por defecto), `history-limit` de tmux (el mayor de todos los agentes: desde tmux 3.8 es de la sesión y se aplica en vivo a todas sus ventanas) | Vista del panel: de inmediato. tmux 3.8+: al guardar; anteriores: al encender |
| Subagentes | permitidos o no, y máximo abiertos a la vez (1 a 20) | Claude: de inmediato. Codex: al encender |
| Límite de uso semanal y de sesión (5 h) | porcentaje de la cuenta; 0 = sin límite | Claude: de inmediato. Codex: se muestra, no se aplica |
| Carpeta de proyectos (pestaña Proyectos, clave `carpeta_proyectos`) | una carpeta por defecto que eliges tú (sin guardar, solo se sugiere la de la variable de entorno o `~/projects`) o ninguna (se pide la ruta de cada repo) | De inmediato, sin reiniciar el panel. Manda sobre la variable de entorno |
| Tope de tareas en revisión y dirección del tablero (pestaña Tareas, claves `tope_revision` y `tablero`) | número (0 = sin tope) y URL `http(s)://` opcional | Al lanzar; el enlace, al recargar |

Cómo se traduce la autonomía en cada motor:

| Nivel | Claude Code | Codex |
|---|---|---|
| Supervisada | `--permission-mode manual` | `--sandbox read-only --ask-for-approval on-request` |
| Equilibrada | `--permission-mode acceptEdits` | `--sandbox workspace-write --ask-for-approval on-request` |
| Autónoma | `--permission-mode auto` | `--approve-for-me` (un revisor automático aprueba) |

En Autónoma, además, el agente recibe las reglas de `worker-prompt.autonoma.md`: no pregunta ni ofrece el siguiente paso de su encargo (commit, push de su rama, pull request, pruebas), lo ejecuta. Solo te entrega un comando cuando su barrera se lo prohíbe.

En los tres niveles el agente sigue sin poder integrar, desplegar ni leer secretos.

Cambiar la autonomía de un agente encendido no cambia su sesión en curso: la ficha lo avisa («…pero esta sesión sigue en Equilibrada»). Para aplicarla, detén el agente y vuelve a encenderlo; retoma la misma conversación.

### Diferencias entre motores

| | Claude Code | Codex |
|---|---|---|
| Reglas del agente | `--append-system-prompt` | `-c developer_instructions=…` |
| Estado en el panel | Hooks en cada evento: exacto | Se lee de su pantalla: avisos de aprobación y el estado de su pie |
| Barrera propia (`guardia.py`) | Sí | No: la barrera es el sandbox de Codex |
| Límites de uso | Se muestran y se aplican | Se muestran (leídos de su pie), pero no se pueden aplicar |
| Commits | Sin fricción | Su sandbox protege `.git`: cada commit pide aprobación, salvo en autónoma |

El soporte de Codex se validó con una sesión real (Codex 0.167): arranque, aviso de fin de turno, aprobación de commits, estado en el panel y retomar la sesión.

Qué esperar con Codex:

- **La primera vez en cada repositorio pide confiar en la carpeta.** Se responde desde el panel con Enter. Codex guarda esa decisión en su propia configuración.
- **Cada commit pide aprobación** en supervisada y equilibrada, porque su sandbox protege `.git`. El panel muestra al agente como «Te necesita».
- **En su pie aparece «1 warning»**: avisa que, al recibir opciones por línea de comandos, no usa su servidor compartido en segundo plano. Es inofensivo.
- Dixi Tower le desactiva el aviso de «actualización disponible», que dejaría esperando a un agente desatendido.

## Cómo funciona

| Pieza | Qué hace |
|---|---|
| `dixi-tower` | Crea el worktree y la rama, arma el prompt y abre el agente en una ventana de la sesión tmux `dixi-tower` |
| `~/.dixi-tower/proyectos.json` | Registro de proyectos (repo, rama base y comando de flujo). Un repo de la carpeta de proyectos, o uno lanzado por su ruta absoluta, se da de alta solo al lanzarlo (`registro.py`); la clave de uno lanzado por ruta es su nombre de carpeta saneado (`-2`, `-3`… si ya la usa otro repo). En una carpeta sin git, `registro.py --iniciar-git` hace antes `git init` (rama de tu `init.defaultBranch` o `main`) y un commit inicial con `git add -A`; `.git/info/exclude` deja fuera `.env*`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.keystore`, `*.jks`, `id_rsa*`, `id_ed25519*`, `.npmrc`, `.netrc`, `.pypirc`, `.aws/`, `.ssh/`, `.gnupg/`, `node_modules/`, `.venv/`, `venv/`, `__pycache__/` y `.DS_Store`, aunque tu `.gitignore` los reincluya con `!`; si no tienes `user.name`/`user.email`, el commit usa `Dixi Tower <dixi-tower@example.invalid>` solo para ese commit, sin tocar tu configuración de git |
| `worker-settings.json` | Permisos y hooks que se inyectan al agente con `--settings`, sin tocar el repo del proyecto |
| `worker-prompt.md` | Reglas del agente: una tarea, termina en PR, nunca integra ni despliega |
| `hooks/estado-hook.py` | Escribe `~/.dixi-tower/estado/<agente>.json` en cada evento y avisa por macOS cuando el agente se detiene |
| `config.py` | Configuración global y por agente, y comprobación de límites |
| `arranque.py` | Escribe el script que abre o retoma la sesión según motor y autonomía |
| `hooks/barra.py` | Barra de estado del agente: guarda el uso de la cuenta y el modelo en `~/.dixi-tower/uso/` y muestra la barra propia del usuario |
| `hooks/control.py` | Antes de cada herramienta: aplica los límites de uso y el tope de subagentes |
| `hooks/avisos.py` | Avisos de escritorio: terminal-notifier u osascript en macOS, notify-send en Linux, notificaciones de Windows con PowerShell en WSL |
| `hooks/codex-notify.py` | Fin de turno de un agente Codex: actualiza su estado y avisa |
| `comandos.json` | Comandos propios de cada motor para el autocompletado |
| `hooks/guardia.py` | Bloquea merge, push a la rama base, force push, deploys, AWS de escritura y lectura de secretos |
| `panel.py` | Panel web: lee los archivos de estado, git y tmux; textos en `locales/` (es, en, pt, fr, de) |
| `mensajes.py` | Mensajes del lanzador en español e inglés, con capas `locales/mensajes.{pt,fr,de}.json` que respaldan en inglés |
| `auto.py`, `relevo.py`, `shell.py`, `propuestos.py` | Auto-continuar con `[[dixi:sigo]]`, relevo al agente tras la terminal, terminal por agente y comandos propuestos |
| `tareas.py`, `estado.py`, `ocupado.py` | Lectura de `tasks/TASKS.md`, tabla de estado y control de worktree en uso |

## Motores propios

Además de Claude Code y Codex, puedes usar cualquier agente que se abra desde la terminal: otro CLI, un modelo local, un guion tuyo. Se definen en la clave `motores` de la configuración (`config.json` en la carpeta de datos):

```json
{
  "motores": {
    "aider": {
      "comando": "aider --message {instruccion}",
      "reanudar": "aider --restore-chat-history"
    }
  }
}
```

- `comando` abre la sesión. `{instruccion}` se sustituye por el encargo y `{reglas}` por las reglas del agente; ambos son opcionales.
- `reanudar` es opcional: lo que se ejecuta al encender de nuevo un agente detenido. Si falta, se usa `comando` con el encargo «Continúa con el encargo anterior».
- El motor aparece en los selectores del panel y en `--engine <nombre>`.

Con un motor propio, Dixi Tower te da lo que no depende del motor: worktree y rama propios, consola en vivo, teclado, ciclo de vida y estado aproximado (por cambios en su pantalla). No aplican la autonomía, los subagentes, los límites de uso ni la barrera propia: eso depende de lo que tu motor ofrezca.

## Modelos locales (Ollama y LM Studio)

Puedes usar un modelo que corre en tu equipo sin perder la integración con la torre. Claude Code o Codex siguen siendo el motor, así que se conservan los hooks, la marca de cierre, auto-continuar y la cola; solo cambia el modelo que tienen detrás. Se definen en la clave `modelos_locales` de `config.json`:

```json
{
  "modelos_locales": {
    "qwen": {"motor": "claude", "proveedor": "ollama", "modelo": "qwen3-coder:30b"},
    "glm":  {"motor": "claude", "proveedor": "lmstudio", "modelo": "glm-4.7-flash"},
    "oss":  {"motor": "codex",  "proveedor": "ollama", "modelo": "gpt-oss:20b"}
  }
}
```

- `motor`: `claude` o `codex`. `proveedor`: `ollama` (Ollama 0.14 o posterior) o `lmstudio` (LM Studio 0.4.1 o posterior). `modelo`: el nombre tal como lo sirve tu servidor.
- `url` es opcional: por defecto `http://localhost:11434` con Ollama y `http://localhost:1234` con LM Studio. **Solo se acepta una dirección de este equipo** (`localhost`, `127.0.0.1` o `[::1]`, sin usuario ni ruta): nunca una URL en la nube ni otra máquina de la red. Codex usa siempre el puerto por defecto de su proveedor (`--oss --local-provider`). Una entrada no válida se ignora.
- Cada entrada aparece en los selectores de motor como «Claude Code · Ollama · qwen3-coder:30b», y `dixi-tower doctor` dice si su servidor responde.
- Con Claude Code, la torre borra las llaves de la nube como siempre y después exporta `ANTHROPIC_BASE_URL` (la dirección local) y `ANTHROPIC_AUTH_TOKEN` (`ollama` o `lmstudio`, que no es una llave), y pasa `--model`.
- Un modelo local no gasta tu suscripción: no se le aplican los límites de uso de la cuenta.

Antes, descarga el modelo (`ollama pull qwen3-coder:30b`) y sube el contexto del servidor a 32 768 tokens o más (en Ollama, en sus ajustes o con `OLLAMA_CONTEXT_LENGTH`): con el valor por defecto el agente se queda corto. Elige un modelo que llame bien a herramientas y que quepa en tu memoria. Los modelos locales rinden menos que los de la nube en tareas largas: pruébalos primero con algo acotado.

## Pestaña Archivos

Junto a la pestaña Terminal, a la derecha, la pestaña **Archivos** muestra el árbol de la carpeta del agente (su worktree), con los archivos ocultos incluidos. Un clic abre o cierra una carpeta y con las flechas se recorre el árbol.

- **Doble clic** (o Intro) en un archivo lo abre en un visor amplio. Los PDF y las imágenes solo se ven; los binarios y los de más de 1 MiB no se abren.
- Un archivo de texto se puede **editar y guardar** (botón Guardar o Ctrl/⌘+S). Si es código, se colorea según su lenguaje (Python, JavaScript, TypeScript, PHP, shell, Go, Rust, SQL, YAML…). Tab inserta cuatro espacios y Esc cierra.
- Si el archivo cambió desde que lo abriste (por ejemplo, porque el agente lo editó), no se sobrescribe: el visor lo avisa y ofrece recargarlo.
- Cerrar con cambios sin guardar pide un segundo clic.
- Solo se puede ver lo que está dentro de la carpeta del agente: ni `..` ni enlaces que apunten fuera.

## Archivos y rutas en el mensaje

Para que el agente sepa de qué archivo o carpeta le hablas:

- **Arrastra o pega** archivos e imágenes sobre la caja de texto. Por seguridad, un navegador nunca le revela a una página la ruta real de lo que se le suelta, así que el panel guarda una **copia** en `adjuntos/<agente>/` de la carpeta de datos e inserta la ruta de esa copia. Límite: 25 MB por archivo. Las copias se borran al eliminar el agente.
- **Botón «Ruta»**: abre un explorador de tus carpetas e inserta la **ruta real** del archivo o carpeta que elijas, sin copiar nada. Es la forma de indicar una carpeta, o un archivo grande. Solo muestra lo que está dentro de tu carpeta personal y oculta los archivos que empiezan por punto.

Las rutas con espacios se insertan entre comillas.

## Dictado

En el panel puedes dictar en vez de escribir: mantén presionada la **barra espaciadora** con la caja vacía, o el botón **Dictar**, y suelta para terminar. El texto queda en la caja para que lo revises; no se envía solo.

Usa el reconocimiento de voz del navegador, que **no es local**: en Chrome el audio se transcribe en servidores de Google y en Safari lo procesa Apple. Si eso no es aceptable para tu trabajo, no lo uses.

Las órdenes por voz con «Dixi» son distintas: solo usan reconocimiento dentro del equipo y por eso solo funcionan en **Chrome**, el navegador recomendado para el panel. En Safari y Firefox la escucha no se activa. Detalles en el [manual](manual.es.md).

## Reglas del agente

Todo agente recibe las reglas de `worker-prompt.md`: un encargo, una rama, termina en un pull request (o en commits en su rama si el repositorio no tiene remoto), nunca integra, despliega ni lee secretos.

Para añadir las tuyas, crea `~/.dixi-tower/reglas.md`. Su contenido se agrega al final de las reglas de cada agente la próxima vez que se enciende. Sirve para convenciones de tu equipo: idioma de los commits, tamaño máximo de un pull request, qué archivos no se tocan.

## Integración con tareas (opcional)

Dixi Tower funciona sin ningún gestor de tareas: cada agente nace con una instrucción libre y una rama `agente/<resumen>-<fecha>`.

Si un proyecto tiene `tasks/TASKS.md` con el formato de [sys_task](https://task.dixi-project.com/) (líneas `- [ ] **Título** <!-- st:id -->`), se activa sola una integración:

- El formulario de «Nuevo agente» ofrece las tareas pendientes, por prioridad.
- La rama se llama `st/<id>-<resumen>`, que es la convención con la que sys_task mueve la tarjeta.
- Se puede fijar un **tope de tareas en revisión** por proyecto en Configuración: con más tareas en `[r]` que el tope, no se lanza un agente nuevo salvo que se fuerce. De fábrica es 0, desactivado.
- Para tener a mano tu tablero, escribe su dirección en **Configuración › Tareas** (se guarda como `"tablero": "https://task.ejemplo.com/"` en `config.json`). El panel muestra entonces el enlace «Abrir el tablero de tareas»; vacía, no aparece.

## Comandos «/» en el panel

Al escribir `/` en la caja de texto aparece el autocompletado con los comandos que ese agente entiende:

| Origen | De dónde salen |
|---|---|
| Del proyecto | `.claude/commands/**/*.md` y `.claude/skills/*/SKILL.md` del worktree del agente. Lo que instala un kit en el proyecto, como los `/dixi.*` de dixi-spec-kit, aparece aquí sin configurar nada |
| Tuyos | `~/.claude/commands` y `~/.claude/skills` |
| Del motor | `comandos.json`: lista curada de comandos propios de Claude Code y de Codex. Ningún motor la entrega a un script, así que puede no coincidir exactamente con la versión instalada |

Con Codex solo se ofrecen los del motor. ↑ ↓ eligen, Tab o Enter completan, Esc cierra; el comando se envía con un segundo Enter.

## Reglas

- **Nombre del agente**: el primero de un proyecto se llama como el proyecto; los siguientes, `<proyecto>@2`, `<proyecto>@3`… Nunca hay dos agentes sobre la misma tarea.
- **Ramas**: con tarea del tablero, `st/<id>-<slug>` (mueve la tarjeta en sys_task); con instrucción libre, `agente/<slug>-<fecha>` (no mueve nada).
- **Ciclo de un agente**: lanzar → (detener ⇄ reanudar) → eliminar. Eliminar exige que esté detenido y sin archivos sin commit; borra su worktree y su estado, y **conserva la rama** con sus commits.
- **Tope en revisión** (solo con la integración de tareas): ver «Integración con tareas».
- **Los datos de trabajo** viven en `~/.dixi-tower/` (`estado/`, `run/`, `worktrees/`), fuera de cualquier repositorio.

## Celular

Un celular se liga a la torre como control remoto; el recorrido paso a paso está en el [manual](manual.es.md#12-usar-dixi-tower-desde-el-celular). Aquí van las piezas.

| Comando | Qué hace |
|---|---|
| `dixi-tower celular ligar` | Crea un código de un solo uso (5 minutos, 5 intentos) y muestra el enlace para abrir en el celular |
| `dixi-tower celular lista` | Celulares ligados, con su id, cuándo se ligaron y su último uso |
| `dixi-tower celular quitar <id>` | Quita un celular; pierde el acceso al momento |
| `dixi-tower celular direccion [<nombre>\|ninguna]` | Muestra, guarda o borra el nombre con el que el celular llega a este ordenador (por ejemplo, el de Tailscale) |
| `dixi-tower celular red` | Dice el nombre de este ordenador en Tailscale y los pasos que faltan |
| `dixi-tower celular avisos` | Dice si la torre puede avisar con la app cerrada y cuántos celulares lo tienen activado |

- **La puerta móvil** es un oyente aparte del panel, en `127.0.0.1:4311`. Está apagada mientras no haya un celular ligado ni un código vigente. Solo sirve la página del celular (`/m/<idioma>/`) y su API (`/m/api/v1/`); no comparte rutas ni el token con el panel. Dixi Tower no la publica: llega al celular por tu red privada, con `tailscale serve --bg 4311`.
- **Credenciales.** Cada celular tiene la suya. En disco solo queda su SHA-256, en `dispositivos.json` dentro de la carpeta de datos, legible solo por ti. Hasta 10 celulares.
- **Permisos.** Ver, escribir, detener y reanudar, y leer el PR. Integrar un PR está apagado, y la Shell, los archivos y los Ajustes no existen en la puerta móvil. Cada ruta comprueba el permiso en el servidor.
- **Registro.** Cada acción que escribe queda en `celular.log` (qué celular, qué acción y sobre qué agente), nunca el texto enviado.
- **Avisos.** Con «Activar avisos», la torre manda un aviso vacío al servicio de avisos del navegador del celular (Web Push) cuando un agente pasa a «te necesita», como mucho uno cada 30 segundos. Lo firma con una clave propia de cada torre, creada con el `openssl` del sistema. Solo habla con los servicios de avisos de Apple, Google, Mozilla y Windows, y el ordenador necesita salida a internet.

## Variables de entorno

Los nombres anteriores (`DIXI_AGENTES_*`, `DIXI_PROYECTOS_DIR`) se siguen aceptando.

| Variable | Por defecto | Para qué |
|---|---|---|
| `DIXI_TOWER_PROJECTS` | `~/projects` | Carpeta cuyos repositorios se pueden lanzar. Solo si no hay una carpeta fijada en Configuración › Proyectos |
| `DIXI_TOWER_HOME` | `~/.dixi-tower` | Carpeta de datos: estado, configuración, scripts de arranque y worktrees. Si solo existe `~/.agentes` (instalaciones anteriores), se usa esa |
| `DIXI_TOWER_PORT` | `4310` | Puerto del panel |
| `DIXI_TOWER_NOTIFY` | `1` | `0` apaga las notificaciones |
| `DIXI_TOWER_LANG` | idioma del sistema | `es` o `en`: idioma de los mensajes y de la ayuda |
| `DIXI_TOWER_SESSION` | `dixi-tower` | Nombre de la sesión tmux de los agentes |
| `DIXI_TOWER_MOBILE` | `1` | `0` desactiva la puerta móvil aunque haya celulares ligados |
| `DIXI_TOWER_MOBILE_PORT` | `4311` | Puerto de la puerta móvil |
| `DIXI_TOWER_MOBILE_HOSTS` | vacío | Nombres adicionales, separados por comas, con los que se acepta llegar a la puerta móvil |

## Seguridad del panel

Escucha solo en `127.0.0.1`, rechaza peticiones cuya cabecera `Host` no sea local y exige un token para toda acción que escribe (enviar texto o teclas, abrir o cerrar la terminal de un agente y ejecutar en ella, detener, lanzar, guardar adjuntos). El token se guarda en la carpeta de datos, legible solo por ti. Lanzar por ruta valida la ruta en el servidor: absoluta, sin caracteres de control, una carpeta que existe (no se crea), fuera de la carpeta de datos, que no sea tu carpeta personal ni una del sistema, y la raíz de un repositorio git (con `.git`) o una carpeta sin git (sin repositorios dentro, con escritura y hasta 5 000 archivos); iniciar git exige el consentimiento explícito del panel (`iniciar_git: true`) o de la terminal (`--iniciar-git`), y se hace bajo un cerrojo que evita iniciarla dos veces. Si tu carpeta personal es un repositorio (dotfiles), toda carpeta dentro de ella cuenta como subcarpeta y se rechaza sugiriendo la raíz; el panel llama al lanzador sin shell. La terminal de un agente es una ventana de tmux en su worktree (validado bajo la carpeta de datos), sin las variables del agente, a la que el panel siempre escribe por id de ventana, sin shell y como texto literal; un comando propuesto solo se envía si está en la última lista detectada de ese agente, sin caracteres de control y con la terminal libre. Quien pueda abrir el panel puede dar instrucciones a los agentes: no lo expongas por túnel ni proxy.

## Links

- [README](../README.es.md)
- [Manual de operación](manual.es.md): paso a paso, con capturas
- [Hoja de ruta](../ROADMAP.md)
