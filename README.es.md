<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo-light.svg" alt="Dixi Tower" width="420">
  </picture>
</p>

<p align="center"><strong>Una torre de control local para tus agentes de código.</strong></p>

# Dixi Tower

[English](README.md) · **Español** · **[Sitio web](https://dixi-tower.dixi-project.com/es/)** · **[Manual de operación](docs/manual.es.md)**

## Propósito

Cuando trabajas con varios agentes de código a la vez, en distintos repositorios, es difícil saber cuál está trabajando, cuál terminó y cuál espera tu respuesta. Dixi Tower los reúne en un solo lugar.

Dixi Tower es una torre de control local para agentes de código. Lanza sesiones de agentes de código en tu propia máquina (Claude Code, Codex o cualquier agente que abras desde la terminal), cada una en su worktree y su rama de git, y te deja verlas y dirigirlas todas desde un panel web en `http://localhost:4310/`.

Funciona con la suscripción que ya tienes: sin llaves de API, sin servicio en la nube, y nada sale de tu máquina salvo lo que hagan los propios agentes.

> **Estado: alfa.** Probado en macOS con Claude Code y Codex, y en Linux (Debian 12). En Windows corre dentro de WSL2, probado en Windows Server 2025 con Ubuntu. El servicio siempre encendido funciona en los tres (launchd en macOS, systemd en Linux y WSL2). Ver la [hoja de ruta](ROADMAP.md).

## Qué ofrece

- **Un panel para todos los agentes**: búsqueda, filtro por estado y orden por quién te está esperando.
- **Consola en vivo** de cada agente, con enlaces clicables y control por teclado (flechas, Enter, Esc, Tab, 1–3).
- **Autocompletado de comandos «/»**: los del motor, los tuyos y los instalados en el proyecto (por ejemplo los `/dixi.*` de [dixi-spec-kit](https://github.com/dixi-project/dixi-spec-kit)).
- **Ciclo completo de la sesión**: lanzar, detener, encender de nuevo (retomando la conversación) y eliminar.
- **Trae tu propio agente**: además de Claude Code y Codex, define como motor cualquier agente de terminal.
- **Archivos y rutas en el mensaje**: arrastra o pega archivos e imágenes, o elige una carpeta, y su ruta se inserta para el agente.
- **Una terminal por agente**: abre una terminal en la carpeta de trabajo del agente y ejecuta los comandos que propone, solo después de que los marques y confirmes.
- **Terminal en un panel lateral**: la terminal de cada agente va en un panel que redimensionas arrastrando su borde, con **A−**/**A+** para el tamaño de la letra.
- **Relevo al agente**: lo que ejecutas desde el panel de los comandos que propuso el agente vuelve al agente (qué se ejecutó y, si quieres, la salida), para que no los repita; lo que tecleas a mano no se releva; se configura en Configuración.
- **Auto-continuar** (apagado por defecto): si el agente cierra su turno con `[[dixi:sigo]]`, la torre le envía un «continúa» tras una espera que puedes cancelar, hasta un máximo. En **Autónoma** queda siempre activo: el agente trabaja hasta terminar y deja un solo PR. Solo con Claude Code y Codex, no con motores propios.
- **Modelo por agente y lista compacta**: cada agente muestra su modelo (`Claude Code · Opus 5.5`) y la lista usa dos líneas por agente (o la densidad **Cómoda**).
- **Dictado**: mantén presionada la barra espaciadora para hablar en vez de escribir (usa el reconocimiento de voz del navegador).
- **Órdenes por voz con «Dixi»** (apagado por defecto; el botón del micrófono junto a Configuración enciende y apaga la escucha): «Dixi, abre los ajustes», «Dixi, abre el agente…» (por su nombre o por el apodo que le pongas), «Dixi, siguiente agente», «Dixi, voy a dictar» y «Dixi, envía», «Dixi, abre los cambios» (o el PR, las pruebas, la terminal…), «Dixi, pulsa Enter», «Dixi, ejecuta en una terminal», «Dixi, marca todos salvo los de riesgo», «Dixi, ejecutar seleccionados» (con confirmación); «Dixi, ayuda» las lista todas. Solo reconocimiento en el equipo, nunca envía audio a la nube; por eso funciona en **Chrome**, el navegador recomendado (Safari no permite garantizar que el reconocimiento sea local).
- **Pestaña Archivos**: el árbol de la carpeta del agente, con los ocultos; doble clic abre un visor (PDF e imágenes) o un editor con color de sintaxis que no pisa los cambios del agente.
- **Pestaña Cambios**: los commits de la rama del agente y los archivos que cambió frente a la base, con el diff de cada uno, sin salir del panel.
- **Pestaña PR y CI**: el estado del pull request del agente, sus checks y comentarios; en un check rojo, «Pasar al agente» le envía el log del fallo para que lo corrija; **Integrar PR** lo integra desde el panel, con confirmación.
- **Pestaña Pruebas**: corre las pruebas del proyecto en la carpeta del agente con un clic (el comando se detecta solo) y, si fallan, le pasa la salida al agente.
- **Pestaña Tarea**: la ficha de la tarea del agente, con sus criterios de aceptación como lista de casillas y un botón para pedirle que los revise.
- **Historial de la consola a tu medida**: de 100 a 50 000 líneas (2000 por defecto), en Configuración › Agentes para todos y en los Ajustes de cada agente, para subir hasta el principio de las sesiones largas.
- **Cola de tareas por proyecto** (apagada por defecto): cuando el agente entrega, la torre lanza la siguiente tarea del tablero, con frenos (tope en revisión, límites de uso, máximo diario).
- **Modelos locales**: Claude Code o Codex sobre un modelo de **Ollama** o **LM Studio** en tu equipo, sin perder hooks, auto-continuar ni la cola. Solo direcciones locales.
- **Ajustes por agente**: motor, nivel de autonomía (supervisada, equilibrada o autónoma), subagentes permitidos y cuántos, y límites de uso de la cuenta.
- **Lanzar en cualquier carpeta**: indica su ruta; si no usa git, la torre pregunta antes de hacer `git init` y un commit inicial.
- **Proyectos abiertos a la vista**: «Nuevo agente» agrupa primero los proyectos que ya tienen agentes abiertos.
- **Configuración por pestañas**: Agentes, Proyectos y Tareas; la carpeta de proyectos y el tablero de tareas se cambian sin reiniciar el panel.
- **Panel en cinco idiomas**: español, inglés, portugués de Brasil, francés y alemán, con selector y una URL por idioma.
- **Reglas a tu medida**: en Configuración › Agentes añades tus propias reglas para todos los agentes; se suman a las reglas base, que se ven de solo lectura.
- **Barreras**: un agente nunca integra, despliega, publica en la rama base ni lee secretos. Termina en un pull request (o en commits en su rama si el repo no tiene remoto).

## Requisitos

- macOS, Linux o Windows con WSL2 ([cómo](docs/manual.es.md#en-windows-wsl2); en Windows, el script `scripts/windows/instalar.ps1` lo prepara todo); `bash`, Python 3.9 o posterior (solo biblioteca estándar)
- `tmux` y `git`
- Al menos un motor: [Claude Code](https://claude.com/claude-code) o [Codex CLI](https://github.com/openai/codex) con sesión iniciada en tu suscripción, o el tuyo
- Opcional: `gh` (pull requests), `terminal-notifier` en macOS o `notify-send` en Linux (avisos de escritorio)

## Inicio rápido

Instálalo desde [PyPI](https://pypi.org/project/dixi-tower/) con [uv](https://docs.astral.sh/uv/) o pipx:

```sh
uv tool install dixi-tower
# o bien: pipx install dixi-tower
```

Para probar los últimos cambios aún sin publicar, instálalo directo desde GitHub: `uv tool install git+https://github.com/dixi-project/dixi-tower`.

**App de escritorio** (opcional): si prefieres una ventana propia en lugar del navegador, descarga de la [última versión](https://github.com/dixi-project/dixi-tower/releases/latest) el `.dmg` para macOS (firmado y notarizado) o el `.deb` o la AppImage para Linux. En macOS también con Homebrew: `brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower && brew install --cask dixi-tower`. Al abrirla instala `dixi-tower` si falta y arranca el panel. Ver el [manual](docs/manual.es.md).

Después:

```sh
dixi-tower doctor               # revisa requisitos
dixi-tower servicio instalar    # panel siempre encendido en http://localhost:4310/ (macOS, Linux, WSL2)
dixi-tower panel                # o bien: el panel dentro de tmux (cualquier sistema)
```

Abre el panel y pulsa **＋ Nuevo agente**. Elige un repositorio de tu carpeta de proyectos (`~/projects` por defecto; se cambia en Configuración › Proyectos o con `DIXI_TOWER_PROJECTS`) o indica la ruta de cualquier otro, escribe una instrucción y lánzalo.

> **Paso a paso, con capturas:** el [manual de operación](docs/manual.es.md) cubre la instalación, la configuración y el uso diario.

Ejecuta `dixi-tower` sin argumentos para ver todos los comandos. La interfaz del panel está en español, inglés, portugués de Brasil, francés y alemán (selector en el pie; o `DIXI_TOWER_LANG=es|en|pt|fr|de`). La ayuda del CLI (`dixi-tower` sin argumentos) está en español e inglés (en inglés para los demás idiomas); sus mensajes también en portugués, francés y alemán, con respaldo a inglés; lo que va dirigido al agente, en inglés.

## Cómo funciona

Cada agente es una sesión interactiva del motor dentro de una ventana de la sesión tmux `dixi-tower`. Dixi Tower inyecta permisos, hooks y reglas desde fuera, así que el repositorio del proyecto nunca se modifica. Los hooks reportan el estado de cada agente en `~/.dixi-tower/`, y el panel lee esos archivos, git y tmux.

¿Primera vez? El [manual de operación](docs/manual.es.md) te lleva por la instalación, la configuración y el uso diario, con capturas. La referencia completa (comandos, configuración, piezas internas y seguridad del panel) está en [docs/uso.md](docs/uso.md).

## Seguridad

El panel escucha solo en `127.0.0.1`, rechaza peticiones cuya cabecera `Host` no sea local y exige un token para toda acción que escribe. Quien pueda abrir el panel puede dar instrucciones a tus agentes: no lo expongas por túnel ni proxy.

## Licencia

[MIT](LICENSE) © 2026 Dixi Project.

## Links

- [Hoja de ruta](ROADMAP.md)
- [Registro de cambios](CHANGELOG.md)
- [Manual de operación](docs/manual.es.md)
- [Guía de uso](docs/uso.md)
