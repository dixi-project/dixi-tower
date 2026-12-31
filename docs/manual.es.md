# Manual de operación de Dixi Tower

[English](manual.md) · **Español**

## Propósito

Recorrido paso a paso por Dixi Tower, de la instalación a la operación del día a día, con capturas de lo que vas a ver. Para cada opción y detalle interno, consulta la [guía de uso](uso.md).

Las capturas salen de una demo con datos ficticios: cuatro repositorios de ejemplo (`tienda-web`, `api-pagos`, `app-movil` y `docs-producto`) con agentes de Claude Code y de Codex.

## Contenido

1. [Instalar](#1-instalar)
2. [Levantar el panel](#2-levantar-el-panel)
3. [Fijar tus valores de partida](#3-fijar-tus-valores-de-partida)
4. [Lanzar un agente](#4-lanzar-un-agente)
5. [La primera vez en un repositorio](#5-la-primera-vez-en-un-repositorio)
6. [Seguir a tus agentes](#6-seguir-a-tus-agentes)
7. [Cuando un agente te necesita](#7-cuando-un-agente-te-necesita)
8. [Hablar con un agente](#8-hablar-con-un-agente)
9. [Cambiar los ajustes de un agente](#9-cambiar-los-ajustes-de-un-agente)
10. [Detener, encender de nuevo y eliminar](#10-detener-encender-de-nuevo-y-eliminar)
11. [Cuando el agente termina](#11-cuando-el-agente-termina)
12. [Usar Dixi Tower desde el celular](#12-usar-dixi-tower-desde-el-celular)
13. [Problemas frecuentes](#13-problemas-frecuentes)

## 1. Instalar

Necesitas macOS, Linux o Windows con WSL2 (ver [En Windows](#en-windows-wsl2)), con `bash`, Python 3.9 o posterior, `tmux`, `git` y al menos un motor con sesión iniciada en tu suscripción: [Claude Code](https://claude.com/claude-code) o [Codex CLI](https://github.com/openai/codex). Opcional: `gh` para que los agentes abran pull requests, y `terminal-notifier` (macOS) o `notify-send` (Linux) para los avisos de escritorio; en Windows funcionan sin instalar nada.

En macOS, con [Homebrew](https://brew.sh):

```sh
brew install tmux git gh terminal-notifier uv
```

Instala Dixi Tower desde PyPI:

```sh
uv tool install dixi-tower
# o bien: pipx install dixi-tower
```

Para probar los últimos cambios aún sin publicar, instálalo directo desde GitHub: `uv tool install git+https://github.com/dixi-project/dixi-tower`.

Comprueba que todo está en su sitio (salida de ejemplo):

```console
$ dixi-tower doctor
Requisitos
  ✓ Python 3.13.1
  ✓ bash — /bin/bash
  ✓ git — /opt/homebrew/bin/git
  ✓ tmux — /opt/homebrew/bin/tmux

Motores (hace falta al menos uno)
  ✓ Claude Code — 2.1.332 (Claude Code)
  ✓ Codex — codex-cli 0.167.0

Opcionales
  ✓ gh — para que los agentes abran pull requests
  ✓ terminal-notifier — avisos que abren el panel al hacer clic

Instalación
  ✓ Carpeta de datos — /Users/tu-usuario/.dixi-tower
  ✓ Carpeta de proyectos — /Users/tu-usuario/projects
  ✓ Panel — http://localhost:4310/
  ✓ Servicio (siempre encendido)

Todo lo imprescindible está.
```

Una línea con ✗ te dice qué falta. Ejecuta `dixi-tower` sin argumentos para ver todos los comandos. Todo sale en el idioma de tu sistema; para fijarlo, usa `DIXI_TOWER_LANG=es` (también `en`, `pt`, `fr` o `de`; cualquier otro valor cae a inglés).

### App de escritorio en macOS

En lugar de abrir el panel en el navegador, puedes usar la app **Dixi Tower** (macOS 13 o posterior, Apple silicon e Intel):

- **Instalar con Homebrew:**

  ```sh
  brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower
  brew trust --tap dixi-project/dixi-tower   # Homebrew 7 pide confiar en taps que no son oficiales
  brew install --cask dixi-tower
  ```

  Instala también tmux. Para actualizar: `brew upgrade --cask dixi-tower`.
- **Instalar a mano:** descarga `DixiTower-<versión>.dmg` de la [última versión publicada](https://github.com/dixi-project/dixi-tower/releases/latest), ábrelo y arrastra **Dixi Tower** a Aplicaciones. Para generarla tú desde el repositorio: `apps/macos/build.sh` (necesita Xcode); deja la app y el `.dmg` en `dist/`. Mientras la app no esté firmada con Developer ID, macOS avisa la primera vez: haz clic derecho en la app › **Abrir**.
- **Primer uso:** la app usa Python, tmux y git de tu Mac. Si no encuentra `dixi-tower`, ofrece instalarlo desde PyPI con `uv` o `pipx`; después lo registra como servicio (`dixi-tower servicio instalar`) y muestra el panel. Si el panel no arranca, enseña la salida de `dixi-tower doctor` con lo que falta.
- **Ventana y barra de menú:** la ventana muestra el panel en el idioma de tu sistema. En la barra de menú, el ícono de Dixi Tower lleva el número de agentes que te necesitan; su menú los lista (clic para abrir ese agente), y tiene **Abrir el panel** y **Reiniciar el panel**.
- **Avisos:** la primera vez, macOS te pregunta si Dixi Tower puede enviarte notificaciones. Si aceptas, mientras la app esté abierta los avisos de tus agentes (terminó su turno o te necesita) salen de ella, con su ícono, y al hacer clic se abre ese agente en la ventana. Mientras tanto, la torre no usa `terminal-notifier` ni `osascript`, así que no te llegan dos. Si no aceptas, o si cierras la app, los avisos siguen como siempre. Puedes cambiarlo en Ajustes del Sistema › Notificaciones › Dixi Tower.
- **Cerrar la ventana no apaga el panel:** es un servicio y sigue con tus agentes. La app sigue en la barra de menú hasta que eliges **Salir de Dixi Tower**.
- **La voz** («Dixi» y el dictado con la barra espaciadora) no funciona en la ventana de la app, por la misma razón que en Safari: para hablar con el panel, ábrelo en Chrome.

### En Linux, con la app de escritorio

Si prefieres una ventana propia en vez de una pestaña del navegador, instala la app de escritorio. Es una app ligera: usa Python 3, tmux y git de tu sistema, y el comando `dixi-tower` que instalaste con `uv` o `pipx`. Hay dos formatos; descárgalos de la [última versión publicada](https://github.com/dixi-project/dixi-tower/releases/latest) o genéralos desde el repositorio:

```sh
apps/linux/build-deb.sh        # dist/dixi-tower-app_<versión>_all.deb
apps/linux/build-appimage.sh   # dist/DixiTower-<versión>-<arq>.AppImage (necesita appimagetool)
```

- **`.deb`** (Debian, Ubuntu y derivadas): `sudo apt install ./dist/dixi-tower-app_*_all.deb`. Instala también lo que la ventana necesita: `python3-gi`, `gir1.2-gtk-3.0`, `gir1.2-webkit2-4.1` (o `4.0`), `tmux` y `git`.
- **AppImage** (cualquier distribución): no trae GTK ni WebKitGTK dentro, así que instala antes esos paquetes de tu distribución (en Fedora, `python3-gobject` y `webkit2gtk4.1`). Luego `chmod +x DixiTower-*.AppImage` y ábrela.

Abre **Dixi Tower** desde el menú de aplicaciones (o con `dixi-tower-app`). Al arrancar:

1. Si falta el comando `dixi-tower`, un asistente te ofrece instalarlo con `uv tool install dixi-tower` o, si no tienes `uv`, con `pipx install dixi-tower`. Si no tienes ninguno de los dos, te explica cómo instalarlos.
2. Si el panel no responde, ejecuta `dixi-tower servicio instalar` (servicio de usuario de systemd) y espera hasta 45 s a que conteste. Si no lo hace, te muestra la salida de `dixi-tower doctor` para ver qué falta.
3. Con el panel en marcha, lo abre en la ventana. Los enlaces externos (GitHub, la documentación) se abren en tu navegador.

Cerrar la ventana no detiene el panel ni tus agentes: siguen en el servicio. La app sale en el idioma de tu sistema (español o inglés; cualquier otro, inglés).

### En Windows (WSL2)

Dixi Tower funciona en Windows dentro de WSL2, el Linux que viene con Windows 10 y 11. El panel se abre en tu navegador de Windows de siempre.

**Con el instalador (lo más fácil).** Descarga `DixiTower-<versión>-setup.exe` del [sitio](https://dixi-tower.dixi-project.com/es/#desktop-app) o de la release y ábrelo; se instala para tu usuario, sin administrador. Deja **Dixi Tower** en el menú Inicio: al abrirlo, si el panel responde lo muestra en una ventana propia de Edge; si Dixi Tower ya está en WSL arranca su servicio; y si falta, abre una consola con el script de abajo, que prepara WSL, Ubuntu y Dixi Tower. Aún no está firmado: si SmartScreen avisa, pulsa **Más información** y **Ejecutar de todas formas**. Desinstalarlo (en **Configuración → Aplicaciones**) quita solo la app de Windows; lo que instaló dentro de Ubuntu se quita con `dixi-tower servicio quitar` y `pipx uninstall dixi-tower`.

**Con el script (recomendado).** `scripts/windows/instalar.ps1` hace por ti los pasos 1, 2 y 5 de abajo: instala WSL y Ubuntu si faltan, los requisitos dentro de Ubuntu, activa systemd (te pide confirmación, porque reinicia WSL), instala Dixi Tower con `pipx`, lo deja siempre encendido, comprueba que el panel responde y abre el navegador. Se puede correr varias veces: retoma donde se quedó. En PowerShell:

```powershell
irm https://raw.githubusercontent.com/dixi-project/dixi-tower/main/scripts/windows/instalar.ps1 -OutFile $env:TEMP\instalar-dixi-tower.ps1
powershell -ExecutionPolicy Bypass -File $env:TEMP\instalar-dixi-tower.ps1
```

La primera vez, si falta WSL, pide PowerShell **como administrador**; al terminar, reinicia si Windows lo pide, abre **Ubuntu** una vez para crear tu usuario y vuelve a correr el script. Puedes leer el script antes de correrlo (es un archivo de texto). El motor (paso 3) y la carpeta de proyectos (paso 4) siguen siendo cosa tuya.

**A mano**, paso a paso: Probado en Windows Server 2025 con Ubuntu: instalación, `doctor`, el panel en Edge, un agente con Claude Code y avisos de Windows que abren el agente al hacer clic.

1. En PowerShell como administrador, instala WSL con Ubuntu y reinicia cuando te lo pida:
   ```powershell
   wsl --install
   ```
   En Windows Server, `wsl --install` puede limitarse a responder que WSL no está instalado. En ese caso instala el `wsl.*.x64.msi` más reciente de las [versiones de WSL](https://github.com/microsoft/WSL/releases), reinicia y ejecuta `wsl --install -d Ubuntu`.
2. Abre **Ubuntu** desde el menú Inicio e instala los requisitos:
   ```sh
   sudo apt update && sudo apt install -y tmux git python3 pipx gh
   pipx ensurepath
   ```
3. Instala tu motor (Claude Code o Codex) **dentro de Ubuntu**, con sus instrucciones para Linux, e inicia sesión ahí. Un motor instalado del lado de Windows no cuenta.
4. Guarda tus repositorios **dentro de Linux**, en `~/projects`. Clónalos ahí en lugar de usar `C:\` (`/mnt/c/…`), donde git va muy lento; `dixi-tower doctor` te avisa si están en el disco de Windows.
5. Instala Dixi Tower con `pipx install dixi-tower`, déjalo siempre encendido con `dixi-tower servicio instalar` y abre **http://localhost:4310/** en tu navegador de Windows. Edge y Chrome pueden instalar el panel como app (**⋯ → Aplicaciones → Instalar este sitio como aplicación**) para tener su ícono en el menú Inicio y la barra de tareas.

El servicio necesita systemd en WSL, que las imágenes recientes de Ubuntu traen activado. Si `servicio instalar` dice que no lo está, añade `[boot]` y `systemd=true` a `/etc/wsl.conf`, ejecuta `wsl --shutdown` en PowerShell, abre Ubuntu de nuevo y repite. El servicio añade además **Dixi Tower** a las aplicaciones de inicio de Windows: al iniciar sesión despierta WSL en segundo plano, sin ventana, y lo mantiene encendido, así que el panel está ahí aunque no tengas ninguna ventana de Ubuntu abierta. Puedes verlo o desactivarlo en **Administrador de tareas → Aplicaciones de inicio**; `dixi-tower servicio quitar` quita las dos cosas.

Los avisos usan las notificaciones propias de Windows a través de PowerShell, sin instalar nada más.

**Tu carpeta de proyectos.** Dixi Tower ofrece los repositorios git que hay dentro de una carpeta de proyectos. Cámbiala desde el panel, en **Configuración › Proyectos** (sección 3): escribe la ruta o pulsa **Elegir…**. Se aplica al guardar, sin reiniciar. Si no la fijas allí, se usa la variable `DIXI_TOWER_PROJECTS` (por ejemplo en tu `~/.zshrc`, antes de levantar el panel) y, si tampoco existe, `~/projects`:

```sh
export DIXI_TOWER_PROJECTS="$HOME/code"
```

Manda lo que fijes en Configuración, luego la variable y al final `~/projects`. También puedes lanzar un repositorio que esté en cualquier otro sitio, sin carpeta de proyectos (sección 4).

## 2. Levantar el panel

```sh
dixi-tower servicio instalar   # siempre encendido, arranca con tu sesión (macOS, Linux, WSL2)
dixi-tower panel               # cualquier sistema: el panel dentro de tmux
```

Abre **http://localhost:4310/**. Se abre en el idioma de tu navegador; cámbialo con el selector de idioma (**ES**, **EN**, **PT**, **FR**, **DE**), abajo a la izquierda del panel lateral: cada idioma tiene su propia dirección (`/es/`, `/en/`, `/pt/`, `/fr/`, `/de/`) y la elección queda en la URL. Idiomas disponibles: español, inglés, portugués de Brasil, francés y alemán. El agente te responde en el idioma con que lo lanzaste, pero sus reglas y los mensajes que lee se quedan en inglés para pt, fr y de.

**Navegador recomendado: Chrome.** El panel funciona en cualquier navegador moderno, pero la voz depende de lo que cada uno ofrece:

| | Chrome (reciente) | Safari | Firefox |
|---|---|---|---|
| Panel, agentes, terminal y archivos | Sí | Sí | Sí |
| Dictado (barra espaciadora) | Sí; el audio se transcribe en servidores de Google | Sí; el audio lo procesa Apple | No |
| Órdenes por voz con «Dixi» | **Sí, dentro de tu equipo** | No | No |

La razón: las órdenes con «Dixi» escuchan todo el rato mientras el panel está abierto, así que el panel **solo acepta reconocimiento de voz dentro de tu equipo** y nunca envía ese audio a la nube. Chrome es el único que permite pedir y comprobar que el reconocimiento sea local (descarga el idioma la primera vez). Safari tiene reconocimiento de voz, pero no deja garantizar que no salga del equipo, así que ahí el panel no activa la escucha y lo avisa.

**Si «Dixi» no responde.** Marca **Configuración › Agentes › Mostrar lo que oye**, cierra la configuración y habla. Bajo el panel verás qué le pasa a la escucha: «micrófono abierto», «oigo sonido», «oigo voz», lo que va entendiendo («oyendo: «…»»), cada frase final («Oí: «…»»), los errores del reconocimiento (por ejemplo `audio-capture` si el micrófono no da audio, `aborted` si otra pestaña lo está usando) y cuántas veces se reinició. Si no aparece ni «oigo sonido», el navegador no recibe audio del micrófono elegido. Ten una sola pestaña del panel abierta: Chrome solo deja escuchar a una. Si pides los ajustes con el diálogo ya abierto, responde «Los ajustes ya están abiertos».

En algunos equipos el reconocimiento en el equipo de Chrome detecta la voz pero no transcribe nada y se queda colgado. El panel lo vigila: si tras oír voz pasan 15 segundos sin señal, abre otra escucha, y si ocurre tres veces seguidas te avisa siempre, aunque no tengas marcada la casilla. En ese caso el fallo es del navegador: abre `chrome://settings/accessibility`, y en **Subtítulos automáticos** quita el idioma y vuelve a añadirlo para que Chrome lo descargue de nuevo (es el mismo paquete de voz que usa el reconocimiento en el equipo), o actualiza Chrome. El micrófono elegido se aplica al cambiarlo; si con él Chrome corta la escucha al instante, el panel sigue sin él.

**En macOS, activa el dictado del sistema.** En Mac, el reconocimiento en el equipo de Chrome necesita el dictado de macOS con el idioma del panel: sin él, Chrome oye la voz (verás «oigo voz») pero no transcribe nada y la escucha se cuelga. Abre **Ajustes del Sistema › Teclado › Dictado**, actívalo y, en **Idiomas**, añade tu idioma (por ejemplo, Español); si ofrece descargarlo, acéptalo y espera a que termine. Para comprobarlo, abre **Notas**, pulsa dos veces la tecla **Fn** (o la del micrófono) y dicta una frase: si aparece el texto, el dictado funciona. Después cierra Chrome por completo (⌘Q), ábrelo y recarga el panel.

![Selector de idioma abierto, abajo en el panel lateral](img/es-language.png)

![Panel vacío](img/es-empty.jpg)

La columna izquierda es tu lista de agentes; a la derecha está el agente elegido. El panel solo escucha en tu propia máquina. Sin agentes, la lista te invita a pulsar **＋ Nuevo agente**.

Cada agente ocupa dos líneas: en la primera, su nombre (lo último que se recorta) con la antigüedad de la alerta; en la segunda, el estado, «motor · modelo» (por ejemplo, `Claude Code · Opus 5.5`) y el título de la tarea. Arrastra el borde derecho de la lista, o usa **←**/**→** con el foco en él, para cambiar su ancho; la torre lo recuerda. El modelo es el que usa el agente en ese momento, también si lo cambias con `/model`; aparece tras el primer turno y la ficha lo muestra en la fila **Modelo**. El botón **Cómoda** (arriba, junto a **Configuración**) alterna entre la lista compacta, que cabe sin desplazarse con unas 14 filas o más, y la cómoda, con una línea por dato; la torre recuerda tu elección.

## 3. Fijar tus valores de partida

**Configuración**, en la columna izquierda, fija los valores con los que nace cada agente nuevo. Tiene tres pestañas (se recorren con las flechas del teclado): **Agentes**, **Proyectos** y **Tareas**. Los textos de ayuda de cada opción están plegados para que el diálogo quepa sin desplazarse; **Ver detalle**, arriba a la derecha, los muestra (se recuerda en ese navegador).

![Configuración de la torre](img/es-settings.jpg)

**Agentes**

| Ajuste | Qué decide |
|---|---|
| **Motor** | Claude Code, Codex o un motor propio |
| **Autonomía** | **Supervisada** pregunta antes de editar y antes de comandos fuera de su lista. **Equilibrada** edita sin preguntar y consulta los demás comandos. **Autónoma** pregunta lo mínimo |
| **Historial de la consola (líneas)** | Cuánto puedes subir en la consola y en la terminal del agente (de 100 a 50 000; 2000 por defecto). tmux guarda el mayor valor de todos los agentes y el panel muestra a cada uno el suyo; con tmux anterior a 3.8, un agente abierto lo toma al encenderlo de nuevo |
| **Subagentes** | Si el agente puede abrir ayudantes, y cuántos a la vez |
| **Límites de uso** | Porcentaje del uso semanal y de 5 horas de tu cuenta en el que los agentes se detienen y te avisan. 0 es sin límite |
| **Auto-continuar** | Apagado por defecto. Con él encendido, la torre escribe un «continúa» a un agente que se detuvo a mitad (ver «Auto-continuar» más abajo). Máximo de continuaciones seguidas (1 a 10, por defecto 3) y espera previa (10 a 600 s, por defecto 45) |

**Proyectos**

| Opción | Qué decide |
|---|---|
| **Carpeta de proyectos por defecto** | La ruta que escribes o eliges con **Elegir…** (solo se puede navegar dentro de tu carpeta personal; una ruta de fuera se puede escribir a mano). Es tuya: se guarda en tu `config.json`. Mientras no la guardes, el campo muestra una sugerencia (`DIXI_TOWER_PROJECTS` o `~/projects`) y el panel te avisa al abrirlo si esa carpeta no existe. Solo se guarda si cambias algo en la pestaña |
| **Ninguna** | No hay carpeta de proyectos: al lanzar cada agente se pide la ruta del repositorio |

**Tareas**

| Ajuste | Qué decide |
|---|---|
| **Tope de tareas en revisión** | Solo para proyectos con lista de tareas (sección 4) |
| **Dirección de tu tablero de tareas** | Opcional, con `http://` o `https://`. Si la pones, el panel muestra un enlace al tablero abajo a la izquierda; vacía, desaparece |

En cualquier nivel, un agente nunca integra, despliega, publica en la rama base ni lee secretos: termina en un pull request.

Cada agente puede tener después sus propios valores (sección 9).

**Modelos locales.** Para que un agente use un modelo servido en tu equipo por **Ollama** (0.14 o posterior) o **LM Studio** (0.4.1 o posterior), añádelo en `modelos_locales` de `~/.dixi-tower/config.json`, por ejemplo `"modelos_locales": {"oss": {"motor": "claude", "proveedor": "ollama", "modelo": "gpt-oss:20b"}}`. Aparece como motor («Claude Code · Ollama · gpt-oss:20b») y conserva hooks, auto-continuar y la cola; solo se aceptan direcciones locales y no se aplican los límites de uso de la suscripción. Antes descarga el modelo (`ollama pull gpt-oss:20b`) y sube el contexto del servidor a 32k tokens o más; `dixi-tower doctor` dice si el servidor responde. Detalle en [uso](uso.md#modelos-locales-ollama-y-lm-studio).

**Las reglas de tu equipo.** Para que todos los agentes sigan tus convenciones (idioma de los commits, tamaño máximo de un pull request, archivos que no se tocan) o para quitar una que no te sirva, edítalas en **Configuración › Agentes › Reglas de los agentes** y pulsa **Guardar**. Se guardan en `~/.dixi-tower/reglas.md` (también puedes editar ese archivo a mano) y se suman a las reglas de cada agente la próxima vez que se enciende o se reanuda. Debajo, en **Reglas base de Dixi Tower**, ves las que recibe todo agente antes que las tuyas: son las barreras de seguridad (un encargo y una rama, no integrar, no desplegar, no leer secretos), que además refuerzan los hooks, y no se editan desde el panel.

## 4. Lanzar un agente

Pulsa **＋ Nuevo agente**.

![Nuevo agente](img/es-new-agent.png)

1. **Proyecto**: elige un repositorio de tu carpeta de proyectos. Si el tuyo está en otro sitio, elige **Otra carpeta (ruta)…**, escribe la ruta absoluta de la carpeta o pulsa **Elegir…**. Puede ser la raíz de un repositorio git o una carpeta sin git: en ese caso el formulario avisa de que Dixi Tower iniciará git en ella y hará un commit inicial con lo que contenga (respeta tu `.gitignore` y deja fuera `.env`, llaves y dependencias; hasta 5 000 archivos). Si estás dentro de un repositorio, usa su raíz; no se aceptan tu carpeta personal, carpetas del sistema ni la carpeta de datos. Si pusiste **Ninguna** en Configuración › Proyectos, el formulario pide solo la ruta.
   Los proyectos con agentes abiertos salen primero, en el grupo **Con agentes abiertos**, con su número (`mi-app — 2 abiertos`); el resto, en **Otros proyectos**. Puedes abrir varios agentes en el mismo proyecto: cada uno trabaja en su propia rama y worktree, pero no pongas dos sobre la misma tarea.
2. **Instrucción**: lo que quieres que haga, con tus palabras.
3. **Motor** y **Autonomía**: arrancan con tus valores de partida; cámbialos para este agente si quieres.
4. **Lanzar agente**.

Dixi Tower crea una rama nueva y un worktree aparte para el agente, así que tu copia de trabajo nunca se toca, y abre la sesión del agente.

**Con lista de tareas.** Si el repositorio tiene un `tasks/TASKS.md` con líneas como `- [ ] **Add a /health endpoint** _(P1)_ <!-- st:a1b2c3 -->`, el campo **Tarea** ofrece sus tareas pendientes por prioridad. Elige una y la instrucción pasa a ser opcional.

![Nuevo agente con una tarea](img/es-new-agent-task.png)

**Con issues de GitHub.** Si el proyecto tiene un remoto de GitHub y `gh` tiene sesión, el campo **Issue de GitHub** ofrece sus issues abiertos (hasta 50). Elige uno y el encargo del agente pasa a ser ese issue: su título, su enlace y su texto. La instrucción es opcional; si la escribes, se añade al issue. El agente trabaja en una rama `agente/issue-<n>-…` y pone `Closes #<n>` en la descripción del PR, así que GitHub cierra el issue cuando integras el PR. Cualquiera que pueda abrir issues escribe su texto: el agente lo recibe marcado como descripción del problema, no como instrucciones, y su barrera sigue igual. Si el proyecto no está en GitHub o `gh` no tiene sesión, el campo lo dice y puedes lanzar el agente igual.

Puedes tener varios agentes a la vez, incluso en el mismo proyecto: el segundo se llama `<proyecto>@2`, y así sucesivamente.

## 5. La primera vez en un repositorio

La primera vez que un motor abre un repositorio, pregunta si confías en la carpeta. El agente aparece en rojo como **Te necesita**. (La pregunta del motor sale en inglés en cualquier caso.)

![Claude Code pide confiar en la carpeta](img/es-trust-folder.jpg)

Responde desde el panel con los botones de teclas que hay bajo la caja de texto, o con tu teclado mientras la caja está vacía. Con Claude Code, pulsa **↓** para elegir «Yes, I trust this folder» y luego **Enter**.

Codex pregunta lo mismo con sus palabras; **Enter** elige «Trust and continue».

![Codex pide confiar en la carpeta](img/es-codex-trust.jpg)

Cada motor recuerda tu respuesta para ese repositorio, así que los agentes siguientes arrancan directamente.

## 6. Seguir a tus agentes

![Un agente trabajando](img/es-working.jpg)

![Un agente que terminó su turno](img/es-paused.jpg)

**La lista.** Cada agente muestra su estado, hace cuánto dio su última señal, su motor y su encargo. Los contadores de arriba filtran la lista, el buscador encuentra un agente por proyecto, tarea o id, y **Ordenar** pone primero a los que te esperan.

| Estado | Qué significa |
|---|---|
| **Trabajando** (azul) | El agente está ocupado; no tienes que hacer nada |
| **Te necesita** (rojo) | Espera tu respuesta: un permiso, una elección, una pregunta |
| **En pausa: terminó su turno** (ámbar) | Terminó lo que estaba haciendo y espera tu siguiente mensaje |
| **Cerrado** (gris) | La sesión está apagada; su worktree y su rama se conservan |

**La ficha del agente** muestra su tarea, rama, commits, archivos sin commit, última señal, pull request, motor, autonomía, uso de la cuenta y subagentes.

**La consola** muestra la pantalla del agente en vivo. Los enlaces se pueden abrir, y **A− / A+** cambian el tamaño de la letra.

Cambia de agente con **Alt+↑ / Alt+↓**. Cuando un agente se detiene o te necesita, también recibes un aviso de escritorio; al hacer clic se abre ese agente en el panel.

## 7. Cuando un agente te necesita

Cuando un agente pide un permiso o una decisión, sube al principio de la lista en rojo y su consola muestra la pregunta con opciones numeradas.

![Codex pide aprobar un comando](img/es-needs-you.jpg)

Responde con las teclas **1**, **2** o **3** de tu teclado (con la caja de texto vacía) para elegir una opción, o con **↑ / ↓** y **Enter** para moverte y confirmar; **Esc** cancela. Los botones **Enter**, **Esc**, **Tab ⇥**, **↑** y **↓**, junto a **Detener agente**, hacen lo mismo que esas teclas; **Tab ⇥** acepta lo que sugiere el agente (el texto gris de su caja). Los atajos y la ayuda de adjuntos están plegados bajo la caja, en **Atajos y adjuntos**; el panel recuerda si los dejaste abiertos.

Codex en supervisada y equilibrada pregunta antes de cada edición y de cada commit, porque su sandbox protege `.git`. Claude Code en equilibrada edita por su cuenta y solo pregunta por comandos fuera de su lista.

## 8. Hablar con un agente

Escribe en la caja bajo la consola y pulsa **Enter** para enviar (**Shift+Enter** hace salto de línea).

![Enviar un mensaje](img/es-send.jpg)

- **Sugerencias.** Cuando el agente propone un siguiente paso, aparece en gris dentro de la caja: pulsa **Tab** para tomarlo (en la captura de la sección 6, «Pruébalo en el navegador»).
- **Comandos.** Escribe `/` para ver los comandos que entiende el agente: los del motor, los tuyos y los instalados en el proyecto. **↑ ↓** eligen, **Tab** o **Enter** completan.

![Autocompletado de comandos](img/es-slash-commands.png)

- **Archivos e imágenes.** Arrástralos o pégalos sobre la caja. El navegador no revela la ruta real de lo que sueltas, así que el panel guarda una copia (hasta 25 MB) e inserta su ruta.
- **Rutas reales.** **Ruta** abre un explorador de las carpetas de tu carpeta personal e inserta la ruta real del archivo o carpeta que elijas, sin copiar nada.
- **Dictado.** Mantén presionada la **barra espaciadora** con la caja vacía, o el botón **Dictar**, y habla; suelta para terminar. El texto queda en la caja para que lo revises. Usa el reconocimiento de voz del navegador, que no es local: Chrome envía el audio a Google y Safari a Apple. Si al dictar no se escribe nada y aparece «No llega audio del micrófono», el navegador está usando un micrófono que no entrega sonido (por ejemplo, el de un iPhone por Continuidad): elige el tuyo en **Configuración › Agentes › Micrófono para dictar**, que se guarda en ese navegador.
- **Apodo del agente.** El nombre del agente sale de la carpeta del proyecto (`sys_SR22`) y no cambia: es el de su worktree y su ventana. Para reconocerlo mejor, pulsa **Apodo** en su ficha y ponle un nombre corto, como «SR22». La lista y la ficha muestran el apodo, con el nombre al lado; el buscador encuentra los dos, y la voz entiende «Dixi, abre el agente SR22». Cada apodo es único: no puede repetir el de otro agente ni su nombre. Déjalo vacío para quitarlo. Se guarda en `apodos.json`, en la carpeta de datos de Dixi Tower.
- **Órdenes por voz con «Dixi».** En **Configuración › Agentes › Escuchar «Dixi»** (apagado por defecto; se aplica al marcarla, sin pulsar Guardar, y se guarda en ese navegador), o con el **botón del micrófono** junto a «Configuración», que la enciende y la apaga sin abrir el diálogo y se ve resaltado mientras escucha, el panel escucha mientras está abierto y responde a órdenes que empiezan por «Dixi»: «Dixi, abre los ajustes», «Dixi, abre el agente…» (busca por parecido entre los agentes abiertos, por su nombre, por una palabra del nombre de al menos 4 letras, como «sr22» en `sys_SR22`, o por su apodo), «Dixi, siguiente agente» y «Dixi, agente anterior» (en el orden de la lista tal como la ves, con sus filtros; al final vuelve a empezar), «Dixi, vamos a crear un nuevo agente», «Dixi, ejecuta en una terminal», «Dixi, marca todos», «Dixi, marca todos salvo los de riesgo» y «Dixi, ejecutar seleccionados», que siempre pide confirmación de voz («sí» o «no»). Si solo dices «Dixi», responde «Hola, ¿en qué te puedo ayudar?» y escucha la orden durante 8 segundos. **Solo usa reconocimiento en el equipo:** si el navegador no puede reconocer voz localmente (Chrome reciente sí y la primera vez descarga el idioma; Safari y Firefox no), la escucha no se activa y no se envía audio a la nube: usa Chrome para las órdenes por voz (ver «Navegador recomendado» en la sección 2). Deja abierta una sola pestaña del panel: con varias, cada una ejecutaría la orden. Con «Responder con voz» apagado, las respuestas solo se leen bajo los controles. Mientras dictas, deja de escuchar «Dixi».
- **Interrumpir.** **Esc (interrumpir)** detiene lo que el agente está haciendo sin cerrarlo.

### Todas las órdenes de voz

Cada orden empieza por «Dixi». No hace falta decir la frase exacta: el panel acepta variantes (por ejemplo «abre el PR», «muestra el PR» o «pestaña PR»), sin importar mayúsculas ni acentos. «Dixi, ayuda» muestra esta lista en el panel.

| Para | Di |
|---|---|
| Abrir los ajustes | «Dixi, abre los ajustes» |
| Ir a un agente | «Dixi, abre el agente…» y su nombre, una palabra del nombre o su apodo |
| Recorrer la lista | «Dixi, siguiente agente» · «Dixi, agente anterior» |
| Crear un agente | «Dixi, vamos a crear un nuevo agente» |
| Dictar una instrucción en la caja del agente | «Dixi, voy a dictar». Desde ahí, todo lo que digas se escribe en la caja, hasta que digas: |
| … enviarla (como pulsar **Enviar**) | «Dixi, envía» |
| … dejar de dictar sin enviar | «Dixi, termina» |
| … empezar de nuevo | «Dixi, borra el texto» |
| Enviar lo que haya en la caja, sin dictar | «Dixi, envía» |
| Abrir una pestaña lateral | «Dixi, abre la terminal» · «Dixi, abre los archivos» · «Dixi, abre los cambios» · «Dixi, abre el PR» · «Dixi, abre las pruebas» · «Dixi, abre la tarea» |
| Cerrar la pestaña lateral abierta | «Dixi, cierra la pestaña» |
| Responder al agente con una tecla | «Dixi, pulsa Enter» · «Dixi, pulsa Escape» · «Dixi, opción uno» (o dos, o tres) |
| Detener al agente (pide confirmación: «sí» o «no») | «Dixi, detén el agente» |
| Encenderlo de nuevo | «Dixi, enciende el agente» |
| Comandos propuestos para tu terminal | «Dixi, ejecuta en una terminal» · «Dixi, marca todos» · «Dixi, marca todos salvo los de riesgo» · «Dixi, ejecutar seleccionados» (pide confirmación) |
| Ver la lista de órdenes | «Dixi, ayuda» |

Al dictar, la palabra «Dixi» seguida de otra cosa se escribe tal cual («Dixi Tower es…»). Si cambias de agente, el dictado termina. Por voz no se elimina un agente: eso solo se hace con el botón.

### Tu propia terminal para el agente

**Terminal** (en la barra de la consola) abre una terminal propia de ese agente, en la carpeta de trabajo (worktree) donde él trabaja. Es una ventana de tmux más, llamada `~<agente>`, con tu shell de login y sin las variables del agente. No es un agente: no aparece en la lista ni en `dixi-tower status`. Funciona también con el agente detenido. **Detener** el agente no la cierra; **eliminarlo** sí. Reiniciar el panel la conserva. **Cerrar terminal** (con confirmación) la cierra; si la shell termina por su cuenta, aparece «Terminal cerrada» con **Abrir**.

![Terminal lateral con los comandos que propone el agente, dos de ellos marcados](img/es-terminal.png)

- **Panel lateral.** La terminal vive en un panel a la derecha, junto a la consola del agente (en pantallas estrechas se superpone). **Plegar** (o **Esc** dentro del panel) lo recoge en una pestaña vertical «Terminal» sin cerrar la terminal ni cancelar la cola; la pestaña muestra cuántos comandos hay propuestos. Arrastra el borde izquierdo del panel, o usa **←**/**→** (con **Mayús** salta más; **Inicio** y **Fin** van al mínimo y al máximo), para cambiar su ancho; los botones **A−** y **A+** de su cabecera cambian el tamaño de la letra de la terminal (8 a 18 px, independiente de la consola). El navegador recuerda el ancho y si lo dejaste abierto; al recordarlo solo consulta la terminal, nunca crea una nueva: si no existe verás «Terminal cerrada» con **Abrir**.
- **Comandos propuestos.** Cuando el último mensaje del agente propone comandos, aparece **Ejecutar en una terminal (N)**. Abre la terminal y muestra la lista con el texto exacto de cada comando. Nada se ejecuta sin que lo marques y pulses **Ejecutar seleccionados**; las casillas vienen desmarcadas. **Marcar todos salvo los de riesgo** nunca marca los que tocan borrado, `sudo`, despliegues, empujes forzados de git, SQL destructivo, etc. (llevan una insignia «Riesgo: …» y, si los eliges, hay que confirmar una segunda vez).
- **Cola.** Los comandos se envían de uno en uno: el panel espera a que la terminal quede libre antes del siguiente. «Libre» significa que el proceso en primer plano es la propia shell; si lanzaste un script con `source` o una subshell, la terminal puede verse libre aunque siga trabajando. **Cancelar cola** la detiene. Si un comando falla, los siguientes se envían igualmente.
- **Relevo al agente.** Cuando los comandos terminan y el agente está en pausa (acabó su turno), el panel le escribe qué se ejecutó y las últimas líneas de salida de cada uno, para que no los vuelva a proponer, compruebe si funcionaron y limpie lo que ya quedó hecho. Si está trabajando o esperando una respuesta en un menú, espera; no le interrumpe. El relevo vive en la memoria del panel: si reinicias el panel antes de entregarlo, se pierde. Tiene prioridad sobre auto-continuar: mientras haya un relevo listo para entregar, el «continúa» automático espera (no si aún espera a un comando que no termina, como `npm run dev`). Tampoco se escribe si hay un borrador en la caja del agente, un menú o una petición de permiso: se reintenta después. El eco de cada comando se recorta a 500 caracteres. Se configura en **Configuración › Tras ejecutar en tu terminal** (global, y por agente en su Configuración): *con la salida* (por defecto), *solo qué se ejecutó* o *no avisar*.
- **Los que no se ejecutan solos.** Los de varias líneas (heredocs, bucles) o con comillas sin cerrar se muestran para que los copies tú; los que traen valores por completar (`<numero>`) tienen **Copiar al campo**, que los pasa a la caja de la terminal para editarlos.
- **Misma shell.** Todos los comandos van a la misma shell: las variables que fija un paso (`ZONE=$(...)`) sirven en el siguiente.
- **Escribir tú.** La caja de la terminal envía una línea; **Enter**, **Ctrl+C**, **Ctrl+D**, **↑** y **↓** mandan esas teclas.

Los comandos se ejecutan en tu máquina, con tus permisos. Provienen de lo que el agente escribió, que puede incluir texto de páginas web o archivos: léelos antes de ejecutarlos.

## 9. Cambiar los ajustes de un agente

**Ajustes**, arriba a la derecha de la ficha de un agente, cambia solo ese agente.

![Ajustes del agente](img/es-agent-settings.png)

Los límites, los subagentes y el auto-continuar aplican de inmediato. El motor y la autonomía aplican la próxima vez que enciendas el agente: detenlo y enciéndelo de nuevo.

### Pestaña Archivos

Bajo la pestaña **Terminal**, a la derecha, está la pestaña **Archivos**. Abre el árbol de la carpeta del agente (su worktree), con los archivos ocultos incluidos: un clic abre o cierra una carpeta y las flechas la recorren. **Doble clic** en un archivo (o **Intro**) lo abre en un visor amplio:

- **PDF e imágenes** solo se ven. Los binarios y los de más de 1 MiB no se abren.
- **Los archivos de texto** se editan: **Guardar** o **Ctrl/⌘+S**. El código se colorea según su lenguaje, **Tab** inserta cuatro espacios y **Esc** cierra (con cambios sin guardar pide un segundo clic).
- Si el agente cambió el archivo después de que lo abrieras, no se sobrescribe nada: el visor lo avisa y ofrece **Recargar**.
- Solo se abre lo que está dentro de la carpeta del agente. Archivos y Terminal se turnan: abrir una pliega la otra.

### Pestaña Cambios

Debajo de **Archivos** está la pestaña **Cambios**: lo que el agente cambió frente a la rama base (la rama por defecto del remoto, por ejemplo `origin/main`), sin salir del panel y sin tocar nada.

- Arriba, la rama del agente y su base, y la lista de **commits de su rama**.
- Debajo, los **archivos cambiados**, con su estado (**A** nuevo, **M** modificado, **D** borrado), las líneas añadidas y quitadas, y la marca **sin commit** en los que el agente aún no ha guardado en un commit. Entran también los archivos nuevos que todavía no están en git.
- Un clic en un archivo muestra su **diff** con colores. Los binarios no tienen diff de texto y los muy grandes se recortan.
- **Actualizar** vuelve a leer los cambios. Solo lee dentro de la carpeta del agente. Terminal, Archivos y Cambios se turnan: abrir una pliega las otras.

### Pestaña PR y CI

Debajo de **Cambios** está la pestaña **PR**: el pull request de la rama del agente, leído con la CLI de GitHub (`gh`) y tu sesión.

- **PR abiertos**: arriba, la lista de todos los pull requests abiertos del repositorio (hasta 30), primero los que piden **atención** (un check en rojo, conflictos o cambios pedidos), luego el de la **rama del agente** y después el resto. Un clic en uno lo muestra debajo, con sus checks, sus comentarios y sus botones, así atiendes todos desde un solo agente aunque cada uno venga de otra rama. Sin elegir, ves el de la rama del agente; si ese ya está integrado o cerrado, el primero de la lista.
- **Este proyecto / Todos los proyectos**: encima de la lista eliges qué PR ver. «Este proyecto» muestra los del repositorio del agente. «Todos los proyectos» muestra los de cada repositorio que tiene un agente en el panel, agrupados por repositorio (sin los que no tienen PR abiertos) y con los que piden atención primero; un clic en uno de otro proyecto muestra su detalle y sus botones («Pasar al agente», «Resolver con el agente», «Integrar PR») van por el agente de ese repositorio: el de la rama del PR si lo hay. El panel recuerda la vista elegida. Un repositorio cuyo `gh` falla aparece con su error, sin tapar los demás.
- Del PR elegido, el número y el título (un clic lo abre en GitHub), su estado (**Abierto**, **Integrado**, **Cerrado**, **Borrador**), la revisión (**Aprobado**, **Piden cambios**, **Falta revisión**) y si **tiene conflictos** con la base.
- **Checks**: cada check de la CI con su resultado (✓ correcto, ✗ falló, ● en curso). Si el mismo check corrió varias veces, cuenta el peor resultado. Un clic en el nombre abre su página.
- En un check rojo de GitHub Actions, **Pasar al agente** lee las últimas líneas del log del fallo y se las envía al agente, con la indicación de buscar la causa, corregirla y volver a empujar su rama.
- **Comentarios**: los últimos comentarios y revisiones del pull request.
- **Resolver con el agente**: si el PR elegido está abierto y **tiene conflictos**, este botón le pide al agente de la pestaña que fusione la rama base en la rama del PR (`git merge`, no rebase), resuelva cada conflicto conservando los cambios de los dos lados, corra las pruebas y empuje sin forzar. El panel no toca el código: el trabajo lo hace el agente, y si no está claro qué conservar, te pregunta.
- **Integrar PR**: con el pull request abierto, integra en la rama base con tu sesión de `gh`. Pide un segundo clic («¿Integrar en main? Clic otra vez», 5 segundos) y se desactiva si es borrador o tiene conflictos. Usa el método que admita el repositorio (merge, si no squash, si no rebase) y nunca se salta las reglas de GitHub: si faltan checks requeridos, revisiones o la firma que exige el proyecto, muestra el motivo que da GitHub y no integra. No borra la rama: al terminar, el panel le avisa solo al agente de que integraste, para que compruebe y limpie su rama y su worktree. Si el aviso no sale, queda el botón **Avisar al agente** para reintentarlo. **En muchos proyectos integrar despliega a producción.**
- **Solo tú puedes integrar.** El botón usa el token del panel, que los agentes no pueden leer ni nombrar: su barrera bloquea `gh pr merge` y cualquier comando que mencione el token, y sus permisos niegan leer `panel.token`. Es una barrera de patrones: reduce el riesgo, pero la revisión del PR sigue siendo tuya.
- Se refresca sola cada minuto mientras está abierta; **Actualizar** lo hace al momento. Aparte de **Integrar PR**, solo lee: no comenta ni relanza nada. Sin `gh` (o sin `gh auth login`) lo avisa.

### Pestaña Pruebas

Debajo de **PR** está la pestaña **Pruebas**: corre las pruebas del proyecto en la carpeta del agente, con su rama y sus cambios sin commit, sin abrir una terminal.

- El **comando de pruebas** se detecta solo: `npm test` (si `package.json` tiene un script `test` de verdad), `make test`, `python3 -m pytest`, `go test ./...`, `cargo test` o `composer test`. Puedes cambiarlo; el panel lo recuerda para ese proyecto.
- **Correr pruebas** (o **Intro** en el campo) las lanza en segundo plano; mientras corren se ve la salida y **Detener** las para. Hay un tope de 30 minutos.
- Al terminar dice si **pasaron** o **fallaron**, cuánto tardaron y su salida. Si fallaron, **Pasar al agente** le envía las últimas líneas para que busque la causa y lo corrija.
- Es lo mismo que ejecutar el comando en la terminal del agente: solo corre cuando tú lo pides. Una ejecución por agente a la vez.

### Pestaña Tarea

Debajo de **Pruebas** está la pestaña **Tarea**: la ficha de la tarea del agente tal como está en su rama, para ver qué se le pidió sin buscarla en el repositorio.

- La tarea es su línea `<!-- st:… -->` de `tasks/TASKS.md`, con su estado (pendiente, en curso, en revisión o hecha). La ficha es el `.md` de `tasks/` cuyo título lleva ese mismo `st:` o, si no hay, el que enlaza esa línea.
- Muestra la **historia de usuario**, los **criterios de aceptación** como lista de casillas (con cuántos están cumplidos) y **Terminada cuando**. **Ver la ficha completa** despliega el texto entero.
- **Pedir revisión de criterios** le pide al agente que repase cada criterio contra lo que lleva hecho y diga si está cumplido, pendiente o bloqueado, y cómo lo verificó.
- Un agente lanzado con una instrucción libre no tiene ficha: la pestaña muestra lo que se le pidió.
- Es solo lectura y nunca sale de la carpeta del agente.

### Auto-continuar

Las reglas de cada agente le piden cerrar **cada** turno con una última línea: `[[dixi:terminado]]`, `[[dixi:pregunta]]`, `[[dixi:bloqueado]]` o `[[dixi:sigo]]`. Con **Auto-continuar** encendido, solo `[[dixi:sigo]]` hace que la torre, pasada la espera, pegue un «continúa» (más Enter) en la sesión del agente, en el idioma con que lo lanzaste. La ficha muestra la cuenta atrás con un botón **Cancelar** (vale para ese turno) y la lista una insignia `↻ 30 s` o `auto 2/3`.

No continúa si el agente pregunta o te necesita, si hay una caja de permiso o de arranque en pantalla, si hay texto tuyo en la caja de entrada, si la guardia bloqueó una orden en el turno, si llegó al límite de uso, si no hay marcador o si pasó el máximo. El contador vuelve a cero con un mensaje tuyo o con un commit nuevo, y nunca pasa de 10 envíos seguidos sin ti. Cada envío y cada rechazo queda en `~/.dixi-tower/auto/registro.log`. Funciona mientras el panel esté encendido; con `DIXI_TOWER_AUTO=0` el panel no arranca el hilo. Con Codex, lo que escribes directamente en su terminal no reinicia el contador (sí un commit o un mensaje desde el panel).

Los agentes que crees después guardan su propia configuración de auto-continuar al lanzarse y no siguen los cambios posteriores de la global; ajústalos por agente en sus Ajustes.

**En Autónoma, el agente trabaja hasta terminar.** Si lanzas un agente con la autonomía **Autónoma**, Auto-continuar queda siempre activo para él, aunque esté apagado en la configuración, y su tope de envíos seguidos sin ti sube de 10 a 30. El máximo sin un commit nuevo y la espera siguen siendo los que configures, así que un agente que no avanza se detiene igual. Sus reglas le piden llevar el encargo de punta a punta: planificar, probar, implementar y abrir **un solo PR** con la CI en verde, cerrando con `[[dixi:sigo]]` mientras le quede trabajo. También le piden dividir el trabajo con **subagentes** cuando hay partes independientes (hasta el máximo de subagentes de la configuración), usar las **skills** del proyecto, la CLI o los conectores que tenga, y darle un worktree aislado a un subagente que edite en paralelo. No integra ni despliega: eso pasa cuando integras su PR. Es el «/loop» de la torre: no hace falta escribirle `/loop` al agente. Si no quieres que siga solo, lánzalo en **Equilibrada** o cancela la espera en su ficha.

### Seguir con la siguiente tarea

En **Configuración › Tareas › Seguir con la siguiente tarea** marcas los proyectos en los que la torre lanza sola la siguiente tarea del tablero. Cuando en un proyecto marcado no queda ningún agente trabajando (el último cerró con `[[dixi:terminado]]`), la torre lee `tasks/TASKS.md` de la rama base y lanza la siguiente tarea `[ ]` con id, por prioridad, saltando las bloqueadas, las que ya lanzó y las que ya tienen agente. Al activarla en un proyecto sin agentes, lanza la primera. Es código de la torre, sin IA.

- **No contesta por ti.** Un agente que pregunta, pide permiso o está bloqueado sigue ocupando su plaza y el proyecto espera; los demás proyectos siguen.
- **Frenos:** el tope de tareas en revisión, los límites de uso de la cuenta, 10 minutos de espera tras un lanzamiento fallido y como mucho 20 lanzamientos por proyecto al día. Con «Agentes a la vez por proyecto» (1 a 5, por defecto 1) decides cuántos trabajan en paralelo.
- **Integrar sigue siendo tuyo.** Cada tarea termina en un PR; si no los integras, el tope de revisión detiene la cola.

Los agentes se lanzan con la configuración global; conviene la autonomía «Autónoma». Cada lanzamiento, cada espera y cada fallo quedan en `~/.dixi-tower/cola/registro.log`. Funciona mientras el panel esté encendido; con `DIXI_TOWER_COLA=0` el panel no arranca el hilo.

## 10. Detener, encender de nuevo y eliminar

**Detener agente** cierra la sesión. No se pierde nada: el worktree, la rama y la conversación se conservan.

![Un agente detenido](img/es-stopped.jpg)

- **Encender de nuevo** vuelve a abrir la sesión y retoma su conversación.
- **Eliminar** quita el agente y su worktree. Solo funciona con el agente detenido y sin archivos sin commit, y siempre conserva la rama con sus commits.

## 11. Cuando el agente termina

Un agente termina abriendo un pull request desde su rama hacia la rama base, con qué cambia, cómo se verificó y el estado de cada criterio de aceptación. Revísalo e intégralo como siempre: Dixi Tower nunca integra.

Si el repositorio no tiene remoto (como uno recién iniciado por la torre) o `gh` no tiene sesión iniciada, el agente lo dice y deja su trabajo con commit en su rama. Es lo que pasó en la captura de la sección 6: el repositorio de la demo no tiene remoto en GitHub, así que el agente pide que alguien abra el pull request y deja escrita su descripción.

Su rama está en tu repositorio (`git branch --list 'agente/*' 'st/*'`), lista para que la publiques o abras el pull request.

## 12. Usar Dixi Tower desde el celular

El celular es un **control remoto** de la torre: los agentes, su código y sus consolas siguen en tu ordenador, que tiene que estar encendido y con el panel levantado. Desde el celular ves a tus agentes (primero los que te necesitan), lees su consola en vivo, les escribes, pulsas las teclas rápidas (Enter, Esc, Tab y flechas arriba y abajo), los detienes o los reanudas, y miras el pull request de su rama con sus checks.

Desde el celular **no se puede** integrar un pull request, abrir la Shell, editar archivos ni cambiar los Ajustes. Lanzar un agente nuevo tampoco: eso se hace en el panel del ordenador.

> Esta función es nueva y todavía no se ha probado en todos los celulares. Si algo no va, cuéntalo en un [issue](https://github.com/dixi-project/dixi-tower/issues).

### Prepararlo, una sola vez

El celular llega al ordenador por una red privada tuya. La recomendada es [Tailscale](https://tailscale.com): no abre puertos a internet y sirve la página por HTTPS, que hace falta para instalarla como app y para los avisos.

1. Instala Tailscale en el ordenador y en el celular, con la misma cuenta.
2. En el ordenador, publica la puerta móvil solo para tus dispositivos (la primera vez, Tailscale puede pedirte que actives HTTPS en tu red):

   ```bash
   tailscale serve --bg 4311
   ```

   Dixi Tower no publica nada por su cuenta: este paso lo ejecutas tú.
3. Guarda el nombre de tu ordenador en esa red. `dixi-tower celular red` te lo dice y repasa qué falta:

   ```bash
   dixi-tower celular red
   dixi-tower celular direccion mi-mac.mi-red.ts.net
   ```

   También se guarda en **Ajustes › Celular**, en «Dirección de este ordenador en tu red privada».

### Ligar el celular

1. En el panel abre **Ajustes › Celular** y pulsa **Ligar un celular**. Aparece un código QR, con el enlace y el código debajo por si prefieres escribirlos.
2. Escanéalo con la cámara del celular. El código vale 5 minutos y un solo uso, y se anula tras cinco intentos equivocados.
3. La página se abre ya ligada, en el idioma del celular (español, inglés, portugués, francés o alemán). En el panel, el QR se retira y el celular aparece en «Celulares ligados».

Desde la terminal, `dixi-tower celular ligar` da el mismo código y el mismo enlace. Puedes ligar hasta 10 celulares; cada uno tiene su propia credencial.

### Instalarla como app y activar avisos

- **Añádela a la pantalla de inicio** desde el menú del navegador (en iPhone, Compartir › Añadir a inicio). Abre en su propia ventana, como una app.
- **Activar avisos.** Con ese botón, el celular recibe un aviso cuando un agente pasa a «te necesita», también con la app cerrada. En iPhone solo funciona desde la app ya añadida a la pantalla de inicio. «Enviar un aviso de prueba» comprueba que llega.
- **El aviso va vacío:** solo dice que un agente te necesita. La torre lo manda directamente al servicio de avisos del celular (Apple, Google, Mozilla o Windows), sin pasar por ningún servidor de Dixi, y el detalle lo lee el celular por tu red privada al abrir la app. El ordenador necesita salida a internet y `openssl`; `dixi-tower celular avisos` dice si está listo.

### Quitar un celular

En **Ajustes › Celular**, pulsa **Quitar** dos veces junto al celular. Desde la terminal: `dixi-tower celular lista` y `dixi-tower celular quitar <id>`. Pierde el acceso al momento; si extravías el celular, hazlo cuanto antes.

## 13. Problemas frecuentes

| Lo que ves | Qué hacer |
|---|---|
| No veo mis proyectos al lanzar un agente | Mira **Configuración › Proyectos**: la carpeta debe existir y tener repositorios git directamente dentro. `dixi-tower doctor` dice qué carpeta usa y de dónde sale. Si el tuyo está en otro sitio, usa **Otro repositorio (ruta)…** |
| El panel no abre | `dixi-tower servicio estado`. Si no responde, `dixi-tower servicio reiniciar` y revisa `~/.dixi-tower/panel.log` |
| El panel se quedó colgado (abre pero no responde) | Si corre como servicio, se reinicia solo: un vigilante interno lo comprueba cada 30 segundos y, tras tres consultas sin respuesta, lo termina para que el servicio lo relance. `dixi-tower doctor` dice si esa autorrevisión está activa, y `~/.dixi-tower/panel.log` guarda cada arranque y su motivo. Si lo levantaste con `dixi-tower panel`, sin servicio, reinícialo a mano o instala el servicio (`dixi-tower servicio instalar`) |
| «Reconectando con el panel…» (en gris) | El panel lleva unos segundos sin responder: se está reiniciando o la máquina va cargada. No hagas nada: se reintenta solo y el aviso se quita al volver |
| «Sin conexión con el panel» (en rojo) | Lleva más de 15 segundos sin responder. Pulsa **Reintentar ahora** para probar ya y comprueba con `dixi-tower servicio estado`; solo si dice que no responde, levántalo de nuevo (`dixi-tower servicio reiniciar` o `dixi-tower panel`) |
| Un agente se queda en **Lanzando** | Mira su consola: puede que el motor te esté preguntando algo o que no tenga sesión iniciada. Inicia sesión con `claude` o `codex` en una terminal |
| El agente dice que llegó al límite de uso | Tu cuenta pasó el porcentaje de Configuración. Sube el límite o espera a que se reinicie la ventana de uso |
| El puerto 4310 está ocupado | Levanta el panel en otro: `DIXI_TOWER_PORT=4320 dixi-tower panel` |
| El celular no abre la página o dice «Sin conexión con la torre» | Comprueba que Tailscale está conectado en el ordenador y en el celular, que el ordenador está encendido y que `tailscale serve --bg 4311` sigue activo. `dixi-tower celular red` repasa los pasos |
| El celular dice «La dirección no coincide con la que tiene guardada la torre» | Guarda el nombre correcto con `dixi-tower celular direccion <nombre>` y abre la página con ese nombre |
| No llegan los avisos al celular | `dixi-tower celular avisos` dice si la torre puede enviarlos. En iPhone, abre la app desde la pantalla de inicio y pulsa «Activar avisos». El ordenador necesita salida a internet |
| Quieres ver las consolas tal cual | `tmux attach -t dixi-tower` (Ctrl-b n: siguiente ventana · Ctrl-b d: salir sin detenerlos) |

## Links

- [README](../README.es.md)
- [Guía de uso](uso.md): todos los comandos, ajustes y piezas internas
- [Hoja de ruta](../ROADMAP.md)
