# Dixi Tower usage guide

**English** · [Español](uso.md)

## Purpose

How to use Dixi Tower day to day: commands, settings, internals and rules.

## Quick use

Every command has an English and a Spanish name (`launch`/`lanzar`, `status`/`estado`, `stop`/`detener`…). `dixi-tower doctor` checks requirements and installation.

```bash
dixi-tower service install      # panel always on at http://localhost:4310/
dixi-tower service restart      # after changing panel.py or the catalogs
dixi-tower service status       # installed? responding?
dixi-tower service uninstall
dixi-tower panel                # without the service: runs the panel inside tmux
```

On macOS the service is a LaunchAgent (`~/Library/LaunchAgents/com.dixi-project.dixi-tower.plist`): it starts when you log in and launchd restarts it if it crashes, independently of tmux. Its output goes to `~/.dixi-tower/panel.log`, which rotates on its own past 1 MiB (keeping `panel.log.1` to `panel.log.3`). It stores the `PATH` from the moment it was installed; if `tmux`, `git`, `gh` or your engine move, reinstall it.

On Linux and on Windows (WSL2) it is a systemd user service (`~/.config/systemd/user/dixi-tower.service`), enabled to start with your session and restarted if it crashes. It uses `KillMode=process`, so restarting or stopping the panel does not stop the agents running in tmux. It also stores the `PATH` from install time, and logs to `panel.log` in the data folder. On WSL, `service install` also enables lingering (so the service starts without a terminal; if it cannot, it prints the `sudo loginctl enable-linger` command) and adds a "Dixi Tower" entry to the Windows startup apps (`HKCU\…\Run`, visible in Task Manager) that runs `conhost.exe --headless wsl.exe …` at sign-in: it wakes the distribution with no window and keeps it running. It does not use VBScript, which Windows is phasing out. Without systemd (some containers, or WSL with systemd off) it explains what to do; `dixi-tower panel` always works. For Windows setup, see [the manual](manual.md#on-windows-wsl2).

Everything else is done from the panel: launch an agent (**＋ New agent**), watch its console, type to it, send keys and stop it.

From the terminal:

```bash
dixi-tower next <project>                          # pending board tasks
dixi-tower launch <project> <task-id> [--force]    # with a board task
dixi-tower launch <project> free --instruction <file> [--engine E] [--autonomy A]
dixi-tower launch /path/to/folder free --instruction <file>   # a repository from anywhere (absolute path of its root)
dixi-tower launch /path/to/folder free --instruction <file> --init-git   # folder without git: the tower starts git and makes the initial commit
dixi-tower status
dixi-tower show <agent> | say <agent> "<msg>" | stop <agent>
dixi-tower resume <agent>                          # turn a stopped agent back on, resuming its conversation
dixi-tower delete <agent>                          # remove a stopped agent and its worktree
tmux attach -t dixi-tower                          # live consoles
```

After changing the projects folder, `launch <name>` from the CLI uses the project already registered under that name; if in doubt, use the absolute path. The registry stores the real path (symlinks resolved).

## Settings

Changed from the panel: **Settings** in the sidebar (values every new agent starts with, stored in `~/.dixi-tower/config.json`; it has three tabs, **Agents**, **Projects** and **Tasks**) and **Settings** on each agent's card (its own copy, stored in its state file).

| Setting | Options | When it applies |
|---|---|---|
| Engine | `claude` (Claude Code), `codex` (Codex CLI) or one of your own | When the agent is turned on |
| Autonomy | `supervisada` (supervised), `equilibrada` (balanced), `autonoma` (autonomous) | When the agent is turned on |
| After running in your terminal (key `relevo`) | `detalle` (commands and their output), `aviso` (only what ran), `nada` | Right away |
| Console history | lines you can scroll back in the console and terminal (100 to 50,000; 2,000 by default), tmux `history-limit` (the largest of all agents: since tmux 3.8 it belongs to the session and applies live to every window) | Panel view: immediately. tmux 3.8+: when saved; older: when turned on |
| Subagents | allowed or not, and maximum open at a time (1 to 20) | Claude: immediately. Codex: when turned on |
| Weekly and 5-hour session usage limit | percentage of the account; 0 = no limit | Claude: immediately. Codex: shown, not enforced |
| Projects folder (Projects tab, key `carpeta_proyectos`) | a default folder you choose (unsaved, only the environment variable or `~/projects` is suggested), or none (each repository's path is asked for) | Immediately, no panel restart. Wins over the environment variable |
| In-review task limit and board address (Tasks tab, keys `tope_revision` and `tablero`) | number (0 = no limit) and an optional `http(s)://` URL | At launch; the link, on reload |

How autonomy maps to each engine:

| Level | Claude Code | Codex |
|---|---|---|
| Supervised | `--permission-mode manual` | `--sandbox read-only --ask-for-approval on-request` |
| Balanced | `--permission-mode acceptEdits` | `--sandbox workspace-write --ask-for-approval on-request` |
| Autonomous | `--permission-mode auto` | `--approve-for-me` (an automatic reviewer approves) |

In Autonomous the agent also gets the rules in `worker-prompt.autonoma.en.md`: it doesn't ask about or offer the next step of its task (commit, pushing its branch, pull request, tests), it takes it. It only hands you a command when its guard forbids it.

At every level the agent still cannot merge, deploy or read secrets.

Changing a running agent's autonomy doesn't change its current session: its card says so ("…but this session is still Balanced"). To apply it, stop the agent and turn it on again; it resumes the same conversation.

### Engine differences

| | Claude Code | Codex |
|---|---|---|
| Agent rules | `--append-system-prompt` | `-c developer_instructions=…` |
| State in the panel | Hooks on every event: exact | Read from its screen: approval prompts and the state in its footer |
| Own guard (`guardia.py`) | Yes | No: the guard is Codex's sandbox |
| Usage limits | Shown and enforced | Shown (read from its footer), not enforced |
| Commits | No friction | Its sandbox protects `.git`: each commit needs approval, except in autonomous |

Codex support was validated with a real session (Codex 0.167): startup, end-of-turn notice, commit approval, state in the panel and resuming the session.

What to expect with Codex:

- **The first time in each repository it asks you to trust the folder.** Answer from the panel with Enter. Codex stores that decision in its own settings.
- **Each commit asks for approval** in supervised and balanced, because its sandbox protects `.git`. The panel shows the agent as “Needs you”.
- **Its footer shows “1 warning”**: Codex says that, when it receives options on the command line, it does not use its shared background server. It is harmless.
- Dixi Tower turns off Codex's “update available” prompt, which would leave an unattended agent waiting.

## How it works

| Piece | What it does |
|---|---|
| `dixi-tower` | Creates the worktree and the branch, builds the prompt and opens the agent in a window of the `dixi-tower` tmux session |
| `~/.dixi-tower/proyectos.json` | Project registry (repository, base branch and workflow command). A repository in the projects folder, or one launched by absolute path, is registered the first time it is launched (`registro.py`); the key of a path-launched one is its sanitized folder name (`-2`, `-3`… if another repository already uses it). In a folder without git, `registro.py --iniciar-git` first runs `git init` (branch from your `init.defaultBranch`, or `main`) and an initial commit with `git add -A`; `.git/info/exclude` leaves out `.env*`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.keystore`, `*.jks`, `id_rsa*`, `id_ed25519*`, `.npmrc`, `.netrc`, `.pypirc`, `.aws/`, `.ssh/`, `.gnupg/`, `node_modules/`, `.venv/`, `venv/`, `__pycache__/` and `.DS_Store`, even if your `.gitignore` re-includes them with `!`; if you have no `user.name`/`user.email`, the commit uses `Dixi Tower <dixi-tower@example.invalid>` for that commit only, without touching your git configuration |
| `worker-settings.json` | Permissions and hooks injected into the agent with `--settings`, without touching the project repository |
| `worker-prompt.md` | Agent rules: one task, ends in a pull request, never merges or deploys |
| `hooks/estado-hook.py` | Writes `~/.dixi-tower/estado/<agent>.json` on every event and notifies you when the agent stops |
| `config.py` | Global and per-agent settings, and limit checks |
| `arranque.py` | Writes the script that opens or resumes a session for the agent's engine and autonomy |
| `hooks/barra.py` | The agent's status line: stores account usage and the model in `~/.dixi-tower/uso/` and shows your own status line |
| `hooks/control.py` | Before each tool call: enforces usage limits and the subagent cap |
| `hooks/avisos.py` | Desktop notifications: terminal-notifier or osascript on macOS, notify-send on Linux, Windows notifications through PowerShell on WSL |
| `hooks/codex-notify.py` | End of a Codex turn: updates its state and notifies you |
| `comandos.json` | Each engine's own commands, for autocomplete |
| `hooks/guardia.py` | Blocks merge, pushing to the base branch, force push, deploys, writes to AWS and reading secrets |
| `panel.py` | Web panel: reads the state files, git and tmux; texts in `locales/` (es, en, pt, fr, de) |
| `mensajes.py` | Messages of the launcher in English and Spanish, with `locales/mensajes.{pt,fr,de}.json` layers that fall back to English |
| `auto.py`, `relevo.py`, `shell.py`, `propuestos.py` | Auto-continue on `[[dixi:sigo]]`, relay to the agent after the terminal, a terminal per agent and proposed commands |
| `tareas.py`, `estado.py`, `ocupado.py` | Reading `tasks/TASKS.md`, the status table and in-use worktree checks |

## Your own engines

Besides Claude Code and Codex, you can use any agent that runs in a terminal: another CLI, a local model, a script of yours. Define them under the `motores` key of the settings (`config.json` in the data folder):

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

- `comando` opens the session. `{instruccion}` is replaced with the task and `{reglas}` with the agent rules; both are optional.
- `reanudar` is optional: what runs when a stopped agent is turned back on. If missing, `comando` runs with the task “Continue with the previous task”.
- The engine shows up in the panel's selectors and in `--engine <name>`.

With your own engine, Dixi Tower gives you everything that does not depend on the engine: its own worktree and branch, live console, keyboard, lifecycle and an approximate state (from changes on its screen). Autonomy, subagents, usage limits and the own guard do not apply: that depends on what your engine offers.

## Local models (Ollama and LM Studio)

You can use a model running on your machine without losing the tower integration. Claude Code or Codex stay as the engine, so hooks, the end-of-turn mark, auto-continue and the queue keep working; only the model behind them changes. Define them under the `modelos_locales` key of `config.json`:

```json
{
  "modelos_locales": {
    "qwen": {"motor": "claude", "proveedor": "ollama", "modelo": "qwen3-coder:30b"},
    "glm":  {"motor": "claude", "proveedor": "lmstudio", "modelo": "glm-4.7-flash"},
    "oss":  {"motor": "codex",  "proveedor": "ollama", "modelo": "gpt-oss:20b"}
  }
}
```

- `motor`: `claude` or `codex`. `proveedor`: `ollama` (Ollama 0.14 or later) or `lmstudio` (LM Studio 0.4.1 or later). `modelo`: the name as your server serves it.
- `url` is optional: `http://localhost:11434` for Ollama and `http://localhost:1234` for LM Studio by default. **Only an address on this machine is accepted** (`localhost`, `127.0.0.1` or `[::1]`, with no user or path): never a cloud URL or another machine on the network. Codex always uses its provider's default port (`--oss --local-provider`). An invalid entry is ignored.
- Each entry shows up in the engine selectors as “Claude Code · Ollama · qwen3-coder:30b”, and `dixi-tower doctor` tells you whether its server answers.
- With Claude Code, the tower clears the cloud keys as always, then exports `ANTHROPIC_BASE_URL` (the local address) and `ANTHROPIC_AUTH_TOKEN` (`ollama` or `lmstudio`, which is not a key), and passes `--model`.
- A local model does not use your subscription: the account usage limits do not apply to it.

First pull the model (`ollama pull qwen3-coder:30b`) and raise the server context to 32,768 tokens or more (in Ollama, in its settings or with `OLLAMA_CONTEXT_LENGTH`): the default is too short for an agent. Pick a model that is good at tool calling and fits in your memory. Local models do worse than cloud ones on long tasks: try them first on something small.

## Files tab

Next to the Terminal tab, on the right, the **Files** tab shows the tree of the agent's folder (its worktree), hidden files included. A click opens or closes a folder, and the arrow keys move through the tree.

- **Double-click** (or Enter) a file to open it in a large viewer. PDFs and images are view-only; binaries and files over 1 MiB do not open.
- A text file can be **edited and saved** (Save button or Ctrl/⌘+S). Code is colored by language (Python, JavaScript, TypeScript, PHP, shell, Go, Rust, SQL, YAML…). Tab inserts four spaces and Esc closes.
- If the file changed since you opened it (for example, because the agent edited it), it is not overwritten: the viewer tells you and offers to reload it.
- Closing with unsaved changes asks for a second click.
- Only what is inside the agent's folder can be seen: no `..` and no links that point outside.

## Files and paths in the prompt

To tell the agent which file or folder you mean:

- **Drag or paste** files and images onto the text box. For security, a browser never reveals to a page the real path of what is dropped on it, so the panel saves a **copy** in `adjuntos/<agent>/` inside the data folder and inserts the path of that copy. Limit: 25 MB per file. Copies are deleted when the agent is deleted.
- **“Path” button**: opens a browser of your folders and inserts the **real path** of the file or folder you pick, without copying anything. This is how you point to a folder or a large file. It only shows what is inside your home folder and hides files that start with a dot.

Paths with spaces are inserted in quotes.

## Dictation

In the panel you can dictate instead of typing: hold the **space bar** with the box empty, or the **Dictate** button, and release to finish. The text stays in the box for you to review; it is not sent on its own.

It uses the browser's speech recognition, which is **not local**: in Chrome the audio is transcribed on Google's servers, and in Safari Apple processes it. If that is not acceptable for your work, do not use it.

Voice commands with “Dixi” are different: they only use on-device recognition, so they only work in **Chrome**, the recommended browser for the panel. In Safari and Firefox listening does not turn on. Details in the [manual](manual.md).

## Agent rules

Every agent gets the rules in `worker-prompt.md`: one task, one branch, ends in a pull request (or in commits on its branch if the repository has no remote), never merges, deploys or reads secrets.

To add your own, create `~/.dixi-tower/reglas.md`. Its content is appended to every agent's rules the next time it is turned on. Use it for your team's conventions: language of commits, maximum size of a pull request, files that must not be touched.

## Task integration (optional)

Dixi Tower works without any task manager: each agent starts with a free-form instruction and a branch `agente/<summary>-<date>`.

If a project has a `tasks/TASKS.md` in the [sys_task](https://task.dixi-project.com/) format (lines like `- [ ] **Title** <!-- st:id -->`), an integration turns on by itself:

- The **New agent** form offers the pending tasks, by priority.
- The branch is named `st/<id>-<summary>`, the convention sys_task uses to move the card.
- You can set an **in-review task limit** per project in Settings: with more tasks in `[r]` than the limit, no new agent is launched unless forced. It is 0 (off) by default.
- To keep your board one click away, type its address in **Settings › Tasks** (stored as `"tablero": "https://tasks.example.com/"` in `config.json`). The panel then shows an “Open the task board” link; empty, there is no link.

## Slash commands in the panel

Typing `/` in the text box shows autocomplete with the commands that agent understands:

| Source | Where they come from |
|---|---|
| Project | `.claude/commands/**/*.md` and `.claude/skills/*/SKILL.md` in the agent's worktree. Whatever a kit installs in the project, such as the `/dixi.*` commands of dixi-spec-kit, shows up here with no setup |
| Yours | `~/.claude/commands` and `~/.claude/skills` |
| Engine | `comandos.json`: a curated list of Claude Code's and Codex's own commands. No engine exposes this list to a script, so it may not match your installed version exactly |

With Codex only the engine's commands are offered. ↑ ↓ pick, Tab or Enter complete, Esc closes; the command is sent with a second Enter.

## Rules

- **Agent name**: the first agent of a project is named after the project; the next ones, `<project>@2`, `<project>@3`… There are never two agents on the same task.
- **Branches**: with a board task, `st/<id>-<slug>` (moves the card in sys_task); with a free-form instruction, `agente/<slug>-<date>` (moves nothing).
- **Agent lifecycle**: launch → (stop ⇄ resume) → delete. Deleting requires the agent to be stopped and to have no uncommitted files; it removes its worktree and state, and **keeps the branch** with its commits.
- **In-review limit** (only with the task integration): see “Task integration”.
- **Working data** lives in `~/.dixi-tower/` (`estado/`, `run/`, `worktrees/`), outside any repository.

## Phone

A phone is paired with the tower as a remote control; the step-by-step walkthrough is in the [manual](manual.md#12-use-dixi-tower-from-your-phone). These are the pieces.

| Command | What it does |
|---|---|
| `dixi-tower phone pair` | Creates a single-use code (5 minutes, 5 attempts) and shows the link to open on the phone |
| `dixi-tower phone list` | Paired phones, with their id, when they were paired and their last use |
| `dixi-tower phone remove <id>` | Removes a phone; it loses access at once |
| `dixi-tower phone address [<name>\|none]` | Shows, saves or clears the name the phone uses to reach this computer (for example, its Tailscale name) |
| `dixi-tower phone network` | Tells you this computer's Tailscale name and the steps still missing |
| `dixi-tower phone notifications` | Tells you whether the tower can notify with the app closed and how many phones have it turned on |

- **The mobile door** is a listener separate from the panel, on `127.0.0.1:4311`. It is off while no phone is paired and no code is live. It only serves the phone page (`/m/<language>/`) and its API (`/m/api/v1/`); it shares no routes and no token with the panel. Dixi Tower does not publish it: it reaches the phone over your private network, with `tailscale serve --bg 4311`.
- **Credentials.** Each phone has its own. Only its SHA-256 is stored on disk, in `dispositivos.json` inside the data folder, readable only by you. Up to 10 phones.
- **Permissions.** View, write, stop and resume, and read the PR. Merging a PR is off, and the Shell, files and Settings do not exist on the mobile door. Every route checks the permission on the server.
- **Log.** Every action that writes is recorded in `celular.log` (which phone, which action and on which agent), never the text sent.
- **Notifications.** With “Turn on notifications”, the tower sends an empty notification to the push service of the phone's browser (Web Push) when an agent moves to “needs you”, at most one every 30 seconds. It signs it with a key of its own, created with the system's `openssl`. It only talks to the push services of Apple, Google, Mozilla and Windows, and the computer needs internet access.

## Environment variables

The former names (`DIXI_AGENTES_*`, `DIXI_PROYECTOS_DIR`) are still accepted.

| Variable | Default | Purpose |
|---|---|---|
| `DIXI_TOWER_PROJECTS` | `~/projects` | Folder whose repositories can be launched. Only used when no folder is set in Settings › Projects |
| `DIXI_TOWER_HOME` | `~/.dixi-tower` | Data folder: state, settings, startup scripts and worktrees. If only `~/.agentes` exists (earlier installations), that one is used |
| `DIXI_TOWER_PORT` | `4310` | Panel port |
| `DIXI_TOWER_NOTIFY` | `1` | `0` turns notifications off |
| `DIXI_TOWER_LANG` | system language | `en` or `es`: language of messages and help |
| `DIXI_TOWER_SESSION` | `dixi-tower` | Name of the agents' tmux session |
| `DIXI_TOWER_MOBILE` | `1` | `0` disables the mobile door even when phones are paired |
| `DIXI_TOWER_MOBILE_PORT` | `4311` | Port of the mobile door |
| `DIXI_TOWER_MOBILE_HOSTS` | empty | Extra names, separated by commas, accepted for reaching the mobile door |

## Panel security

The panel listens on `127.0.0.1` only, rejects requests whose `Host` header is not local, and requires a token for every action that writes (sending text or keys, opening or closing an agent's terminal and running things in it, stopping, launching, saving attachments). The token is stored in the data folder, readable only by you. Launching by path validates the path on the server: absolute, no control characters, a folder that exists (it is not created), outside the data folder, not your home folder nor a system folder, and either the root of a git repository (with `.git`) or a folder without git (no repositories inside, writable, up to 5,000 files); starting git requires explicit consent from the panel (`iniciar_git: true`) or the terminal (`--init-git`), and happens under a lock so it is never started twice. If your home folder is a repository (dotfiles), every folder inside it counts as a subfolder and is rejected, suggesting the root; the panel calls the launcher without a shell. Anyone who can open the panel can give instructions to your agents: do not expose it through a tunnel or proxy.

## Links

- [README](../README.md)
- [Operations manual](manual.md): step by step, with screenshots
- [Roadmap](../ROADMAP.md)
