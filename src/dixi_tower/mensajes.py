"""Mensajes del lanzador y sus programas auxiliares, en es, en, pt, fr y de.

El idioma sale de DIXI_TOWER_LANG o, si no está, del idioma del sistema
(LC_ALL, LC_MESSAGES, LANG): el prefijo de dos letras si es uno de IDIOMAS, inglés
en otro caso. pt, fr y de viven en locales/mensajes.<idioma>.json y respaldan por
clave en inglés; lo dirigido al agente no se traduce.

Como programa, para los guiones de bash:
  mensajes.py <clave> [nombre=valor ...]
"""
import json
import os
import sys

IDIOMAS = ("es", "en", "pt", "fr", "de")
DIR = os.path.dirname(os.path.abspath(__file__))

CATALOGO = {
    # Lanzador
    "opcion_desconocida": ("Opción desconocida: {op}", "Unknown option: {op}"),
    "proyecto_desconocido": ("Proyecto desconocido: {p} (registrados: {lista})", "Unknown project: {p} (registered: {lista})"),
    "sin_actualizar": ("Aviso: no pude actualizar {base} desde origin; uso la copia local.",
                       "Warning: could not update {base} from origin; using the local copy."),
    "revision_sin_tope": ("En revisión [r]: {n} (sin tope)", "In review [r]: {n} (no limit)"),
    "revision_tope": ("En revisión [r]: {n} (tope {tope})", "In review [r]: {n} (limit {tope})"),
    "tope_superado": ("{p} tiene {n} tareas en revisión y tu tope es {tope}. Para lanzarlo de todos modos, marca «Lanzar aunque el proyecto supere su tope» (o usa --forzar). El tope se cambia en Configuración; 0 lo desactiva.",
                      "{p} has {n} tasks in review and your limit is {tope}. To launch anyway, tick “Launch even if the project is over its in-review limit” (or use --force). Change the limit in Settings; 0 turns it off."),
    "falta_instruccion": ("Sin tarea del tablero hace falta una instrucción.", "Without a board task, an instruction is required."),
    "tarea_ocupada": ("Esa tarea ya tiene un agente vivo en {p}; elige otra tarea o detén ese agente.",
                      "That task already has a running agent in {p}; pick another task or stop that agent."),
    "lanzado": ("Agente lanzado: {ag} · {id} · {rama}", "Agent launched: {ag} · {id} · {rama}"),
    "worktree": ("Worktree: {wt}", "Worktree: {wt}"),
    "sin_ventana": ("No hay ventana viva para {ag}", "No running window for {ag}"),
    "detenido": ("Detenido: {ag} (el worktree y la rama se conservan)", "Stopped: {ag} (worktree and branch are kept)"),
    "desconocido": ("No conozco al agente {ag}.", "Unknown agent: {ag}."),
    "ya_encendido": ("El agente {ag} ya está encendido.", "Agent {ag} is already running."),
    "reanudado": ("Agente reanudado: {ag}", "Agent resumed: {ag}"),
    "encendido_no_eliminar": ("El agente {ag} está encendido: detenlo antes de eliminarlo.", "Agent {ag} is running: stop it before deleting it."),
    "worktree_fuera": ("El worktree no está dentro de {dir}; no lo borro: {wt}", "The worktree is not inside {dir}; not deleting it: {wt}"),
    "sin_commit": ("No lo elimino: tiene {n} archivos sin commit en {wt}. Haz commit o descártalos primero.",
                   "Not deleting it: {n} uncommitted files in {wt}. Commit or discard them first."),
    "git_no_quita": ("git no pudo quitar el worktree {wt}.", "git could not remove the worktree {wt}."),
    "eliminado": ("Eliminado: {ag}. La rama {rama} se conserva en el repositorio.", "Deleted: {ag}. Branch {rama} is kept in the repository."),
    "attach": ("tmux attach -t {s}    (Ctrl-b n: siguiente ventana · Ctrl-b d: salir sin detenerlos)",
               "tmux attach -t {s}    (Ctrl-b n: next window · Ctrl-b d: leave without stopping them)"),
    "panel_corriendo": ("El panel ya está corriendo.", "The panel is already running."),
    "panel_url": ("Panel: {url}", "Panel: {url}"),
    "servicio_sin_soporte": ("El servicio automático existe en macOS, Linux y Windows con WSL2. En este sistema usa: dixi-tower panel",
                             "The always-on service exists on macOS, Linux and Windows with WSL2. On this system use: dixi-tower panel"),
    "servicio_sin_systemd": ("El servicio siempre encendido usa systemd y aquí no está disponible. Levanta el panel con: dixi-tower panel",
                             "The always-on service uses systemd, which is not available here. Start the panel with: dixi-tower panel"),
    "servicio_sin_systemd_wsl": ("WSL no tiene systemd activado. Añade en /etc/wsl.conf:\n  [boot]\n  systemd=true\nluego, en PowerShell, `wsl --shutdown`, abre Ubuntu de nuevo y repite: dixi-tower service install",
                                 "systemd is not enabled in WSL. Add to /etc/wsl.conf:\n  [boot]\n  systemd=true\nthen, in PowerShell, run `wsl --shutdown`, open Ubuntu again and repeat: dixi-tower service install"),
    "servicio_linger": ("Para que el panel arranque sin abrir una terminal, ejecuta una vez: sudo loginctl enable-linger {u}",
                        "For the panel to start without opening a terminal, run once: sudo loginctl enable-linger {u}"),
    "servicio_wsl_inicio": ("Windows despertará WSL al iniciar sesión, y el panel seguirá encendido aunque cierres Ubuntu.",
                            "Windows will wake WSL when you sign in, and the panel stays on even if you close Ubuntu."),
    "servicio_wsl_sin_inicio": ("No pude añadir Dixi Tower al inicio de Windows: el panel se apagará al cerrar Ubuntu.",
                                "Could not add Dixi Tower to Windows startup: the panel will stop when you close Ubuntu."),
    "servicio_instalado": ("Servicio instalado. Panel: {url}", "Service installed. Panel: {url}"),
    "servicio_sin_respuesta": ("El servicio se instaló pero el panel no responde; revisa {log}",
                               "The service was installed but the panel does not respond; check {log}"),
    "servicio_quitado": ("Servicio quitado. Para levantar el panel a mano: dixi-tower panel",
                         "Service removed. To start the panel by hand: dixi-tower panel"),
    "panel_reiniciado": ("Panel reiniciado: {url}", "Panel restarted: {url}"),
    "panel_no_responde": ("El panel no responde; revisa {log}", "The panel does not respond; check {log}"),
    "servicio_si": ("Servicio: instalado ({plist})", "Service: installed ({plist})"),
    "servicio_no": ("Servicio: no instalado", "Service: not installed"),
    "panel_si": ("Panel: responde en {url}", "Panel: responding at {url}"),
    "panel_no": ("Panel: no responde", "Panel: not responding"),
    "uso_servicio": ("Uso: dixi-tower servicio instalar|quitar|reiniciar|estado",
                     "Usage: dixi-tower service install|uninstall|restart|status"),
    # Encargo que recibe el agente al nacer
    "encargo_tarea": ("Tarea st:{id} — {titulo}", "Task st:{id} — {titulo}"),
    "encargo_registro": ("Su registro en tasks/TASKS.md:", "Its entry in tasks/TASKS.md:"),
    "encargo_indicaciones": ("Indicaciones adicionales:", "Additional instructions:"),
    "encargo_rama": ("Ya estás en la rama {rama} (worktree propio, base {ref}).",
                     "You are already on branch {rama} (your own worktree, based on {ref})."),
    "encargo_sin_remoto": ("Este repositorio no tiene remoto: deja todo commiteado en tu rama, sin fusionarlo en la base, y cierra con un mensaje que diga qué cambia, cómo se verificó y el estado de cada criterio.",
                           "This repository has no remote: leave everything committed on your branch, without merging it into the base, and finish with a message saying what changes, how it was verified and the status of each criterion."),
    "encargo_ficha": ("Si el registro apunta a una ficha, léela antes de empezar.",
                      "If the entry points to a spec file, read it before you start."),
    # Límites de uso (los ve el agente y el panel)
    "limite_texto": ("uso {nombre} en {valor}% (límite {tope}%)", "{nombre} usage at {valor}% (limit {tope}%)"),
    "limite_semana": ("semanal", "weekly"),
    "limite_sesion": ("de sesión", "5-hour session"),
    # Hooks: lo que lee el agente cuando se le bloquea algo
    "h_limite": ("Límite de uso alcanzado: {motivo}. No ejecutes más herramientas: detente y dile a la persona, "
                 "en un mensaje breve, en qué punto quedó el trabajo. Puede subir el límite de este agente desde el panel.",
                 "Usage limit reached: {motivo}. Do not run any more tools: stop and tell the person, in one short "
                 "message, where the work stands. They can raise this agent's limit from the panel."),
    "h_sin_subagentes": ("Este agente no tiene autorizado usar subagentes: haz el trabajo tú mismo.",
                         "This agent is not allowed to use subagents: do the work yourself."),
    "h_workflow": ("Los flujos multiagente no están autorizados con un tope de {max} subagentes: usa subagentes individuales.",
                   "Multi-agent workflows are not allowed with a cap of {max} subagents: use individual subagents."),
    "h_tope_subagentes": ("Ya hay {n} subagentes abiertos y el máximo autorizado es {max}: espera a que termine alguno "
                          "o haz esta parte tú mismo.",
                          "There are already {n} subagents open and the allowed maximum is {max}: wait for one to "
                          "finish or do this part yourself."),
    "h_bloqueado": ("Bloqueado por la barrera de agentes locales: {motivo}.", "Blocked by the local agent guard: {motivo}."),
    "g_merge": ("integrar un PR es de una persona", "merging a PR is a person's job"),
    "g_aprobar": ("aprobar un PR es de una persona", "approving a PR is a person's job"),
    "g_force": ("force push prohibido", "force push is not allowed"),
    "g_base": ("no se publica en la rama base: solo en la rama del agente", "no pushing to the base branch: only to the agent's own branch"),
    "g_desplegar": ("desplegar no es del agente", "deploying is not the agent's job"),
    "g_iac": ("aplicar infraestructura no es del agente", "applying infrastructure is not the agent's job"),
    "g_publicar": ("publicar paquetes no es del agente", "publishing packages is not the agent's job"),
    "g_borrado": ("borrado catastrófico", "catastrophic deletion"),
    "g_secretos": ("no se leen secretos; mira .env.example", "secrets are not read; look at .env.example"),
    "g_ddl": ("DDL destructivo", "destructive DDL"),
    "g_aws": ("AWS solo en lectura", "AWS is read-only"),
    "g_panel": ("el token del panel es de la persona: sus acciones (como integrar un PR) no son del agente",
                "the panel token belongs to the person: its actions (such as merging a PR) are not the agent's"),
    # Avisos de escritorio
    "aviso_titulo": ("Agente {ag}", "Agent {ag}"),
    "aviso_fin": ("terminó su turno", "finished its turn"),
    "aviso_necesita": ("te necesita", "needs you"),
    # Programas auxiliares
    "valor_invalido": ("Valor inválido para {clave}: {valor} (opciones: {ops})", "Invalid value for {clave}: {valor} (options: {ops})"),
    "worktree_no_existe": ("El worktree de este agente ya no existe: {wt}", "This agent's worktree no longer exists: {wt}"),
    "motor_no_definido": ("El motor «{motor}» ya no está definido en la configuración.", "The engine “{motor}” is no longer defined in the settings."),
    "continua": ("Continúa con el encargo anterior.", "Continue with the previous task."),
    "no_es_repo": ("No es un repositorio git dentro de {raiz}: {nombre}", "Not a git repository inside {raiz}: {nombre}"),
    "ruta_sin_git_cli": ("La carpeta {ruta} no es un repositorio git. Para que Dixi Tower inicie git en ella y haga un primer commit con su contenido, repite el comando con --iniciar-git.",
                         "The folder {ruta} is not a git repository. For Dixi Tower to start git in it and make a first commit with its contents, repeat the command with --init-git."),
    "commit_inicial": ("Commit inicial (Dixi Tower)", "Initial commit (Dixi Tower)"),
    "sin_carpeta_proyectos": ("No hay carpeta de proyectos y «{nombre}» no está registrado: pasa la ruta absoluta del repositorio (dixi-tower lanzar /ruta/al/repo …).",
                              "There is no projects folder and “{nombre}” is not registered: pass the repository's absolute path (dixi-tower launch /path/to/repo …)."),
    "sin_rama_base": ("No pude determinar la rama base de {nombre}", "Could not determine the base branch of {nombre}"),
    "registrado": ("Registrado {nombre} (rama base {base})", "Registered {nombre} (base branch {base})"),
    "tarea_no_encontrada": ("No hay tarea con st:{id} en la rama base", "No task with st:{id} on the base branch"),
    "candidatas": ("({n} candidatas en backlog con id; se muestran hasta 15)", "({n} backlog candidates with an id; showing up to 15)"),
    # Tabla de estado
    "sin_agentes": ("Sin agentes lanzados todavía.", "No agents launched yet."),
    "e_lanzando": ("lanzando", "launching"),
    "e_trabajando": ("trabajando", "working"),
    "e_en_pausa": ("EN PAUSA (terminó turno)", "PAUSED (turn finished)"),
    "e_te_necesita": ("TE NECESITA", "NEEDS YOU"),
    "e_cerrado": ("cerrado", "closed"),
    "ventana_cerrada": ("la ventana ya no existe", "the window no longer exists"),
    "hace": ("hace {t}", "{t} ago"),
    "instruccion_libre": ("instrucción libre", "free-form instruction"),
    "fila_tarea": ("    tarea : {tarea}  {titulo}", "    task  : {tarea}  {titulo}"),
    "fila_rama": ("    rama  : {rama}  ·  {commits} commits  ·  {sucios} archivos sin commit",
                  "    branch: {rama}  ·  {commits} commits  ·  {sucios} uncommitted files"),
    "fila_ultimo": ("    último: {detalle}", "    latest: {detalle}"),
    # Respuestas del panel
    "p_proyecto_invalido": ("Proyecto inválido.", "Invalid project."),
    "p_carpeta_invalida": ("La carpeta no es válida: usa una ruta absoluta de una carpeta que exista, o déjala vacía.",
                           "The folder is not valid: use the absolute path of an existing folder, or leave it empty."),
    "p_tablero_invalido": ("La dirección del tablero no es válida: debe empezar por http:// o https://, sin espacios.",
                           "The board address is not valid: it must start with http:// or https:// and have no spaces."),
    "p_reglas_largas": ("Las reglas son demasiado largas (máximo 20 000 caracteres).",
                        "The rules are too long (20,000 characters at most)."),
    "p_ruta_invalida": ("La ruta no es válida: usa la ruta absoluta de una carpeta que exista.",
                        "The path is not valid: use the absolute path of a folder that exists."),
    "p_ruta_en_datos": ("Esa ruta está dentro de la carpeta de datos de Dixi Tower.", "That path is inside Dixi Tower's data folder."),
    "p_ruta_sin_git": ("Esa carpeta no es un repositorio git. Confirma que Dixi Tower inicie git en ella para lanzar el agente.",
                       "That folder is not a git repository. Confirm that Dixi Tower should start git in it to launch the agent."),
    "p_ruta_no_existe": ("Esa carpeta no existe; Dixi Tower no crea carpetas.", "That folder does not exist; Dixi Tower does not create folders."),
    "p_ruta_casa": ("No uses tu carpeta personal entera como proyecto: elige una carpeta dentro de ella.",
                    "Do not use your whole home folder as a project: pick a folder inside it."),
    "p_ruta_sistema": ("Esa es una carpeta del sistema; elige la carpeta de un proyecto tuyo.",
                       "That is a system folder; pick the folder of a project of yours."),
    "p_ruta_contiene_datos": ("Esa carpeta contiene la carpeta de datos de Dixi Tower; elige una más específica.",
                              "That folder contains Dixi Tower's data folder; pick a more specific one."),
    "p_ruta_subcarpeta": ("Esa carpeta está dentro de un repositorio git; usa su raíz: {raiz}",
                          "That folder is inside a git repository; use its root: {raiz}"),
    "p_ruta_contiene_repos": ("Esa carpeta contiene otros repositorios git; elige uno de ellos o una carpeta sin repositorios.",
                              "That folder contains other git repositories; pick one of them or a folder without repositories."),
    "p_ruta_carpeta_proyectos": ("Esa es tu carpeta de proyectos, no un proyecto; elige una carpeta dentro de ella.",
                                 "That is your projects folder, not a project; pick a folder inside it."),
    "p_ruta_sin_escritura": ("No hay permiso de escritura en esa carpeta, y Dixi Tower necesita escribir para iniciar git.",
                             "There is no write permission on that folder, and Dixi Tower needs to write to start git."),
    "p_ruta_grande": ("La carpeta tiene más de {n} archivos: demasiados para un primer commit automático. Inicia git tú mismo o elige una carpeta más pequeña.",
                      "The folder has more than {n} files: too many for an automatic first commit. Start git yourself or pick a smaller folder."),
    "p_git_init_fallo": ("No se pudo iniciar git en la carpeta ({motivo}); no se dejó ningún cambio.",
                         "Could not start git in the folder ({motivo}); no changes were left behind."),
    "p_tarea_invalida": ("Tarea inválida.", "Invalid task."),
    "p_instruccion_invalida": ("Instrucción inválida.", "Invalid instruction."),
    "p_lanzar_lento": ("El lanzamiento tardó demasiado; revisa el estado en la lista.", "Launching took too long; check the agent list."),
    "p_lanzar_fallo": ("No se pudo lanzar el agente.", "The agent could not be launched."),
    "p_agente_desconocido": ("Agente desconocido.", "Unknown agent."),
    "p_lento": ("La operación tardó demasiado.", "The operation took too long."),
    "p_fallo": ("No se pudo completar la operación.", "The operation could not be completed."),
    "p_config_invalida": ("Configuración inválida.", "Invalid settings."),
    "p_fuera_de_casa": ("Solo se pueden explorar carpetas dentro de tu carpeta personal.", "Only folders inside your home folder can be browsed."),
    "p_sin_lectura": ("No se puede leer esa carpeta.", "That folder cannot be read."),
    "p_sin_ventana": ("Agente desconocido o sin ventana.", "Unknown agent or no running window."),
    "p_tecla": ("Tecla no permitida.", "Key not allowed."),
    "p_peticion": ("Petición inválida.", "Invalid request."),
    "p_term_sin_worktree": ("Este agente no tiene una carpeta de trabajo válida donde abrir la terminal.",
                            "This agent has no valid working folder to open the terminal in."),
    "p_term_no_abre": ("No se pudo abrir la terminal.", "The terminal could not be opened."),
    "p_term_cerrada": ("La terminal no está abierta.", "The terminal is not open."),
    "p_term_ocupada": ("La terminal está ocupada con otro comando.", "The terminal is busy with another command."),
    "auto_texto": ("[Dixi Tower · auto {n}/{max}] Continúa con el encargo. Si ya terminaste, ciérralo como indican tus reglas; si necesitas una decisión, pregúntala. Acaba el turno con tu línea de estado.",
                   "[Dixi Tower · auto {n}/{max}] Continue with the task. If you are already done, close it as your rules say; if you need a decision, ask for it. End the turn with your status line."),
    "p_term_ya_no": ("Ese comando ya no aparece entre los propuestos por el agente.", "That command is no longer among the agent's proposals."),
    # Celulares ligados (celular.py)
    "celular_uso": ("Uso: dixi-tower celular ligar | lista | quitar <id> | direccion [<nombre>|ninguna] | red | avisos",
                    "Usage: dixi-tower phone pair | list | remove <id> | address [<name>|none] | network | notifications"),
    "celular_avisos_listos": ("Avisos con la app cerrada: listos (este ordenador tiene openssl). Celulares que los tienen activados: {n}.\n"
                              "Se activan en el celular, con el botón «Activar avisos» de la página. El ordenador necesita salida a internet para enviarlos.",
                              "Notifications while the app is closed: ready (this computer has openssl). Phones with them turned on: {n}.\n"
                              "Turn them on from the phone, with the \"Turn on notifications\" button on the page. The computer needs internet access to send them."),
    "celular_avisos_sin_openssl": ("Avisos con la app cerrada: no disponibles, porque este ordenador no tiene openssl. Celulares que los tienen activados: {n}.\n"
                                   "Con la app abierta el celular sigue avisando.",
                                   "Notifications while the app is closed: not available, because this computer has no openssl. Phones with them turned on: {n}.\n"
                                   "With the app open the phone still alerts you."),
    "celular_codigo": ("Código para ligar un celular (vale {min} min, un solo uso):", "Code to pair a phone (valid {min} min, single use):"),
    "celular_puerta": ("Puerta móvil: {url} (el panel la enciende en unos segundos)", "Mobile door: {url} (the panel turns it on within a few seconds)"),
    "celular_sin_dispositivos": ("Ningún celular ligado.", "No phone paired."),
    "celular_fila": ("{id}  {nombre} · ligado {alta} · último uso {uso}", "{id}  {nombre} · paired {alta} · last used {uso}"),
    "celular_quitado": ("Celular quitado: {id}", "Phone removed: {id}"),
    "celular_no_existe": ("No hay ningún celular con el id {id}.", "No phone with id {id}."),
    "celular_nombre_generico": ("Celular", "Phone"),
    "celular_enlace": ("Enlace para abrir en el celular: {url}", "Link to open on the phone: {url}"),
    "celular_sin_direccion": ("Sin dirección pública: el enlace solo abre en este ordenador. Mira «dixi-tower celular red».",
                              "No address set: the link only opens on this computer. See “dixi-tower phone network”."),
    "celular_direccion_actual": ("Dirección pública de la puerta móvil: {host}", "Public address of the mobile door: {host}"),
    "celular_direccion_guardada": ("Dirección guardada: {host}", "Address saved: {host}"),
    "celular_direccion_borrada": ("Dirección borrada: la puerta móvil solo responde en este ordenador.",
                                  "Address removed: the mobile door only answers on this computer."),
    "celular_direccion_invalida": ("Esa dirección no vale. Escribe solo el nombre del equipo, por ejemplo mi-mac.mi-red.ts.net.",
                                   "That address is not valid. Type only the machine name, for example my-mac.my-net.ts.net."),
    "celular_red_falta": ("Tailscale no está instalado en este ordenador (o no está en el PATH).",
                          "Tailscale is not installed on this computer (or is not in the PATH)."),
    "celular_red_nombre": ("Este ordenador en tu red privada de Tailscale: {host}", "This computer on your private Tailscale network: {host}"),
    "celular_red_sin_nombre": ("Tailscale está instalado, pero no dio el nombre de este ordenador. Comprueba que la sesión está iniciada.",
                               "Tailscale is installed but did not report this computer's name. Check that you are signed in."),
    "celular_red_ejemplo": ("<nombre-del-equipo>.<tu-red>.ts.net", "<machine-name>.<your-net>.ts.net"),
    "celular_red": ("Para usar Dixi Tower desde el celular por tu red privada:\n"
                    "  1. Instala Tailscale en este ordenador y en el celular, con la misma cuenta.\n"
                    "  2. Publica la puerta móvil solo para tus dispositivos:  tailscale serve --bg {puerto}\n"
                    "  3. Guarda el nombre del equipo:  dixi-tower celular direccion {host}\n"
                    "  4. Liga el celular:  dixi-tower celular ligar  (o Ajustes › Celular en el panel)\n"
                    "Dixi Tower no publica nada por su cuenta: el paso 2 lo ejecutas tú.",
                    "To use Dixi Tower from your phone over your private network:\n"
                    "  1. Install Tailscale on this computer and on the phone, with the same account.\n"
                    "  2. Publish the mobile door to your own devices only:  tailscale serve --bg {puerto}\n"
                    "  3. Save the machine name:  dixi-tower phone address {host}\n"
                    "  4. Pair the phone:  dixi-tower phone pair  (or Settings › Phone in the panel)\n"
                    "Dixi Tower publishes nothing on its own: you run step 2 yourself."),
    # Relevo al agente tras ejecutar sus comandos propuestos (relevo.py)
    "relevo_cabecera": ("[Dixi Tower] La persona ejecutó en tu terminal estos comandos que propusiste:",
                        "[Dixi Tower] The person ran these commands you proposed in your terminal:"),
    "relevo_salida": ("   Salida (últimas líneas):", "   Output (last lines):"),
    "relevo_sin_salida": ("   (sin salida)", "   (no output)"),
    "relevo_cierre_aviso": ("No los vuelvas a proponer. No te paso su salida: compruébalo tú si lo necesitas (estado del repo, de la CI o del servicio), sigue con tu encargo y limpia lo que ya quedó hecho.",
                            "Don't propose them again. Their output is not included: check for yourself if you need to (repo, CI or service status), carry on with your task and clean up what is already done."),
    "relevo_cierre": ("No los vuelvas a proponer. Comprueba en la salida si funcionaron, sigue con tu encargo y limpia lo que ya quedó hecho (tareas, ramas, worktrees, pasos pendientes).",
                      "Don't propose them again. Check the output to see whether they worked, carry on with your task and clean up what is already done (tasks, branches, worktrees, pending steps)."),
}


def _capa(i):
    try:
        with open(os.path.join(DIR, "locales", f"mensajes.{i}.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


CAPAS = {i: _capa(i) for i in IDIOMAS[2:]}


def idioma(forzado=None):
    if forzado in IDIOMAS:
        return forzado
    valor = (os.environ.get("DIXI_TOWER_LANG") or os.environ.get("LC_ALL")
             or os.environ.get("LC_MESSAGES") or os.environ.get("LANG") or "")
    prefijo = valor.lower()[:2]
    return prefijo if prefijo in IDIOMAS else "en"


def t(_clave, _idioma=None, /, **valores):
    """Mensaje `_clave` en el idioma del usuario (o en `_idioma`, si se indica)."""
    es, en = CATALOGO[_clave]
    i = idioma(_idioma if _idioma in IDIOMAS else None)
    texto = es if i == "es" else CAPAS.get(i, {}).get(_clave, en)
    try:
        return texto.format(**valores)
    except (KeyError, IndexError):
        return texto


if __name__ == "__main__":
    pares = dict(a.split("=", 1) for a in sys.argv[2:] if "=" in a)
    print(t(sys.argv[1], **pares))
