# Dixi Tower operations manual

**English** · [Español](manual.es.md)

## Purpose

A step-by-step walkthrough of Dixi Tower, from installation to daily operation, with screenshots of what you will see. For every option and internal detail, see the [usage guide](usage.md).

The screenshots come from a demo with made-up data: four sample repositories (`tienda-web`, `api-pagos`, `app-movil` and `docs-producto`) with Claude Code and Codex agents.

## Contents

1. [Install](#1-install)
2. [Start the panel](#2-start-the-panel)
3. [Set your defaults](#3-set-your-defaults)
4. [Launch an agent](#4-launch-an-agent)
5. [The first time in a repository](#5-the-first-time-in-a-repository)
6. [Follow your agents](#6-follow-your-agents)
7. [When an agent needs you](#7-when-an-agent-needs-you)
8. [Talk to an agent](#8-talk-to-an-agent)
9. [Change one agent's settings](#9-change-one-agents-settings)
10. [Stop, turn back on and delete](#10-stop-turn-back-on-and-delete)
11. [When the agent finishes](#11-when-the-agent-finishes)
12. [Use Dixi Tower from your phone](#12-use-dixi-tower-from-your-phone)
13. [Troubleshooting](#13-troubleshooting)

## 1. Install

You need macOS, Linux or Windows with WSL2 (see [On Windows](#on-windows-wsl2)), with `bash`, Python 3.9+, `tmux`, `git` and at least one engine signed in with your subscription: [Claude Code](https://claude.com/claude-code) or [Codex CLI](https://github.com/openai/codex). Optional: `gh` so agents can open pull requests, and `terminal-notifier` (macOS) or `notify-send` (Linux) for desktop notifications; on Windows they work out of the box.

On macOS, with [Homebrew](https://brew.sh):

```sh
brew install tmux git gh terminal-notifier uv
```

Install Dixi Tower from PyPI:

```sh
uv tool install dixi-tower
# or: pipx install dixi-tower
```

To try the latest unreleased changes, install straight from GitHub: `uv tool install git+https://github.com/dixi-project/dixi-tower`.

Check that everything is in place (example output):

```console
$ dixi-tower doctor
Requirements
  ✓ Python 3.13.1
  ✓ bash — /bin/bash
  ✓ git — /opt/homebrew/bin/git
  ✓ tmux — /opt/homebrew/bin/tmux

Engines (at least one is required)
  ✓ Claude Code — 2.1.332 (Claude Code)
  ✓ Codex — codex-cli 0.167.0

Optional
  ✓ gh — so agents can open pull requests
  ✓ terminal-notifier — notifications that open the panel on click

Installation
  ✓ Data folder — /Users/you/.dixi-tower
  ✓ Projects folder — /Users/you/projects
  ✓ Panel — http://localhost:4310/
  ✓ Service (always on)

Everything required is in place.
```

A line with ✗ tells you what is missing. Run `dixi-tower` with no arguments to see every command.

### Desktop app on macOS

Instead of opening the panel in the browser, you can use the **Dixi Tower** app (macOS 13 or later, Apple silicon and Intel):

- **Install with Homebrew:**

  ```sh
  brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower
  brew trust --tap dixi-project/dixi-tower   # Homebrew 7 asks you to trust non-official taps
  brew install --cask dixi-tower
  ```

  It also installs tmux. To update: `brew upgrade --cask dixi-tower`.
- **Install by hand:** download `DixiTower-<version>.dmg` from the [latest release](https://github.com/dixi-project/dixi-tower/releases/latest), open it and drag **Dixi Tower** to Applications. To build it yourself from the repository: `apps/macos/build.sh` (needs Xcode); it leaves the app and the `.dmg` in `dist/`. While the app is not signed with a Developer ID, macOS warns the first time: right-click the app › **Open**.
- **First run:** the app uses your Mac's Python, tmux and git. If it cannot find `dixi-tower`, it offers to install it from PyPI with `uv` or `pipx`; then it registers it as a service (`dixi-tower service install`) and shows the panel. If the panel does not start, it shows the output of `dixi-tower doctor` with what is missing.
- **Window and menu bar:** the window shows the panel in your system language. In the menu bar, the Dixi Tower icon carries the number of agents that need you; its menu lists them (click to open that agent) and has **Open the panel** and **Restart the panel**.
- **Notifications:** the first time, macOS asks whether Dixi Tower may send you notifications. If you allow it, while the app is open your agents' notifications (turn finished or needs you) come from it, with its icon, and clicking one opens that agent in the window. Meanwhile the tower does not use `terminal-notifier` or `osascript`, so you never get two. If you don't allow it, or you quit the app, notifications work as before. You can change it in System Settings › Notifications › Dixi Tower.
- **Closing the window does not stop the panel:** it is a service and keeps running your agents. The app stays in the menu bar until you choose **Quit Dixi Tower**.
- **Voice** (“Dixi” and space-bar dictation) does not work in the app window, for the same reason as in Safari: to talk to the panel, open it in Chrome.

### On Linux, with the desktop app

If you prefer a window of its own over a browser tab, install the desktop app. It is a light app: it uses your system's Python 3, tmux and git, and the `dixi-tower` command you installed with `uv` or `pipx`. There are two formats; download them from the [latest release](https://github.com/dixi-project/dixi-tower/releases/latest) or build them from the repository:

```sh
apps/linux/build-deb.sh        # dist/dixi-tower-app_<version>_all.deb
apps/linux/build-appimage.sh   # dist/DixiTower-<version>-<arch>.AppImage (needs appimagetool)
```

- **`.deb`** (Debian, Ubuntu and derivatives): `sudo apt install ./dist/dixi-tower-app_*_all.deb`. It also installs what the window needs: `python3-gi`, `gir1.2-gtk-3.0`, `gir1.2-webkit2-4.1` (or `4.0`), `tmux` and `git`.
- **AppImage** (any distribution): it does not bundle GTK or WebKitGTK, so install those packages from your distribution first (on Fedora, `python3-gobject` and `webkit2gtk4.1`). Then `chmod +x DixiTower-*.AppImage` and open it.

Open **Dixi Tower** from your applications menu (or with `dixi-tower-app`). On launch:

1. If the `dixi-tower` command is missing, an assistant offers to install it with `uv tool install dixi-tower` or, without `uv`, with `pipx install dixi-tower`. If you have neither, it explains how to get them.
2. If the panel does not respond, it runs `dixi-tower service install` (a systemd user service) and waits up to 45 s for it to answer. If it does not, it shows the output of `dixi-tower doctor` so you can see what is missing.
3. With the panel running, it opens it in the window. External links (GitHub, the docs) open in your browser.

Closing the window does not stop the panel or your agents: they keep running in the service. The app follows your system language (Spanish or English; anything else, English).

### On Windows (WSL2)

Dixi Tower runs on Windows inside WSL2, the Linux that ships with Windows 10 and 11. The panel opens in your usual Windows browser.

**With the installer (easiest).** Download `DixiTower-<version>-setup.exe` from the [website](https://dixi-tower.dixi-project.com/en/#desktop-app) or the release and open it; it installs for your user, without administrator rights. It adds **Dixi Tower** to the Start menu: when you open it, it shows the panel in its own Edge window if the panel responds, starts the service if Dixi Tower is already in WSL, and otherwise opens a console with the script below, which sets up WSL, Ubuntu and Dixi Tower. It is not signed yet: if SmartScreen warns you, click **More info** and **Run anyway**. Uninstalling it (in **Settings → Apps**) removes only the Windows app; what it installed inside Ubuntu is removed with `dixi-tower service uninstall` and `pipx uninstall dixi-tower`.

**With the script (recommended).** `scripts/windows/instalar.ps1` does steps 1, 2 and 5 below for you: it installs WSL and Ubuntu if missing, the requirements inside Ubuntu, turns systemd on (it asks first, because that restarts WSL), installs Dixi Tower with `pipx`, keeps it always on, checks that the panel responds and opens the browser. You can run it again at any time: it picks up where it left off. In PowerShell:

```powershell
irm https://raw.githubusercontent.com/dixi-project/dixi-tower/main/scripts/windows/instalar.ps1 -OutFile $env:TEMP\instalar-dixi-tower.ps1
powershell -ExecutionPolicy Bypass -File $env:TEMP\instalar-dixi-tower.ps1
```

The first time, if WSL is missing, it needs PowerShell **as administrator**; when it finishes, restart if Windows asks, open **Ubuntu** once to create your user and run the script again. You can read the script before running it (it is a text file). The engine (step 3) and the projects folder (step 4) are still up to you.

**By hand**, step by step: Tested on Windows Server 2025 with Ubuntu: installation, `doctor`, the panel in Edge, a Claude Code agent and Windows notifications that open the agent on click.

1. In PowerShell as administrator, install WSL with Ubuntu and restart when asked:
   ```powershell
   wsl --install
   ```
   On Windows Server, `wsl --install` may only answer that WSL is not installed. In that case install the latest `wsl.*.x64.msi` from [WSL's releases](https://github.com/microsoft/WSL/releases), restart, and run `wsl --install -d Ubuntu`.
2. Open **Ubuntu** from the Start menu and install the requirements:
   ```sh
   sudo apt update && sudo apt install -y tmux git python3 pipx gh
   pipx ensurepath
   ```
3. Install your engine (Claude Code or Codex) **inside Ubuntu**, following its Linux instructions, and sign in there. An engine installed on the Windows side does not count.
4. Keep your repositories **inside Linux**, in `~/projects`. Clone them there rather than using `C:\` (`/mnt/c/…`), where git is very slow; `dixi-tower doctor` warns you if they are on the Windows drive.
5. Install Dixi Tower with `pipx install dixi-tower`, keep it always on with `dixi-tower service install` and open **http://localhost:4310/** in your Windows browser. Edge and Chrome can install the panel as an app (**⋯ → Apps → Install this site as an app**) for a Start menu and taskbar icon.

The service needs systemd in WSL, which recent Ubuntu images have on by default. If `service install` says it is off, add `[boot]` and `systemd=true` to `/etc/wsl.conf`, run `wsl --shutdown` in PowerShell, open Ubuntu again and repeat. The service also adds **Dixi Tower** to your Windows startup apps: when you sign in to Windows it wakes WSL in the background, with no window, and keeps it running, so the panel is there even with no Ubuntu window open. You can see or disable it in **Task Manager → Startup apps**; `dixi-tower service uninstall` removes both.

Notifications use Windows' own notifications through PowerShell, with nothing extra to install.

**Your projects folder.** Dixi Tower offers the git repositories inside a projects folder. Change it from the panel, in **Settings › Projects** (section 3): type the path or press **Choose…**. It applies when you save, with no restart. If you do not set it there, the `DIXI_TOWER_PROJECTS` variable is used (for example in your `~/.zshrc`, before starting the panel) and, if that is not set either, `~/projects`:

```sh
export DIXI_TOWER_PROJECTS="$HOME/code"
```

What you set in Settings wins, then the variable, then `~/projects`. You can also launch a repository that lives anywhere else, with no projects folder at all (section 4).

## 2. Start the panel

```sh
dixi-tower service install   # always on, starts with your session (macOS, Linux, WSL2)
dixi-tower panel             # any system: runs the panel inside tmux
```

Open **http://localhost:4310/**. It opens in your browser's language; switch with the language selector (**ES**, **EN**, **PT**, **FR**, **DE**) at the bottom left of the side panel: each language has its own address (`/es/`, `/en/`, `/pt/`, `/fr/`, `/de/`) and the choice is part of the URL. Available languages: Spanish, English, Brazilian Portuguese, French and German. The agent replies to you in the language you launched it with, but its own rules and the messages it reads stay in English for pt, fr and de.

**Recommended browser: Chrome.** The panel works in any modern browser, but voice depends on what each one offers:

| | Chrome (recent) | Safari | Firefox |
|---|---|---|---|
| Panel, agents, terminal and files | Yes | Yes | Yes |
| Dictation (space bar) | Yes; audio is transcribed on Google's servers | Yes; Apple processes the audio | No |
| Voice commands with “Dixi” | **Yes, on your device** | No | No |

The reason: “Dixi” commands listen the whole time the panel is open, so the panel **only accepts on-device speech recognition** and never sends that audio to the cloud. Chrome is the only one that lets a page ask for, and check, local recognition (it downloads the language the first time). Safari has speech recognition but cannot guarantee it stays on the device, so there the panel does not turn listening on and says so.

**If “Dixi” doesn't respond.** Tick **Settings › Agents › Show what it hears**, close the settings and speak. Below the panel you'll see what's happening to listening: “microphone open”, “hearing sound”, “hearing speech”, what it's making out (“hearing: “…””), each final phrase (“I heard: “…””), recognition errors (for example `audio-capture` if the microphone gives no audio, `aborted` if another tab is using it) and how many times it restarted. If not even “hearing sound” appears, the browser isn't getting audio from the chosen microphone. Keep only one panel tab open: Chrome lets only one listen. If you ask for settings while the dialog is already open, it answers “Settings are already open”.

On some machines Chrome's on-device recognition detects speech but transcribes nothing and gets stuck. The panel watches for this: if 15 seconds go by without a signal after hearing speech, it starts listening again, and if that happens three times in a row it always tells you, even with the box unticked. In that case the browser is at fault: open `chrome://settings/accessibility` and, under **Live Caption**, remove the language and add it again so Chrome downloads it again (it is the same speech pack that on-device recognition uses), or update Chrome. The chosen microphone applies as soon as you change it; if Chrome cuts listening off at once with it, the panel carries on without it.

**On macOS, turn on system dictation.** On a Mac, Chrome's on-device recognition needs macOS dictation with the panel's language: without it, Chrome hears your voice (you will see “hearing speech”) but transcribes nothing and listening gets stuck. Open **System Settings › Keyboard › Dictation**, turn it on and, under **Languages**, add your language (for example, Spanish); if it offers to download it, accept and wait until it finishes. To check it, open **Notes**, press the **Fn** key twice (or the microphone key) and dictate a sentence: if the text appears, dictation works. Then quit Chrome completely (⌘Q), open it again and reload the panel.

![Language selector open at the bottom of the side panel](img/en-language.png)

![Empty panel](img/en-empty.jpg)

The left column is your list of agents; the right side shows the selected agent. The panel only listens on your own machine.

Each agent takes two lines: the first has its name (the last thing to be cut off) with the alert age; the second has the status, "engine · model" (for example `Claude Code · Opus 5.5`) and the task title. Drag the right edge of the list, or use **←**/**→** with it focused, to change its width; the tower remembers it. The model is the one the agent is using right now, including after a `/model` change; it appears after the first turn and the agent's details show it in the **Model** row. The **Comfortable** button (at the top, next to **Settings**) switches between the compact list, which fits 14 or more rows without scrolling, and the comfortable one, with one line per item; the tower remembers your choice.

## 3. Set your defaults

**Settings** in the left column sets the values every new agent starts with. It has three tabs (move between them with the arrow keys): **Agents**, **Projects** and **Tasks**. The help text under each option is folded so the dialog fits without scrolling; **Show details**, at the top right, reveals it (remembered in that browser).

![Tower settings](img/en-settings.jpg)

**Agents**

| Setting | What it decides |
|---|---|
| **Engine** | Claude Code, Codex or an engine of your own |
| **Autonomy** | **Supervised** asks before editing and before commands outside its list. **Balanced** edits without asking and checks in for other commands. **Autonomous** asks as little as possible |
| **Console history (lines)** | How far back you can scroll in the agent's console and terminal (100 to 50,000; 2,000 by default). tmux keeps the largest value of all agents and the panel shows each one its own; with tmux older than 3.8, an open agent picks it up when turned back on |
| **Subagents** | Whether the agent may open helpers, and how many at once |
| **Usage limits** | Percentage of your account's weekly and 5-hour usage at which agents stop and tell you. 0 means no limit |
| **Auto-continue** | Off by default. When on, the tower types a "continue" to an agent that stopped midway (see "Auto-continue" below). Maximum consecutive continuations (1 to 10, default 3) and the wait before sending (10 to 600 s, default 45) |

**Projects**

| Option | What it decides |
|---|---|
| **Default projects folder** | The path you type or pick with **Choose…** (browsing is limited to your home folder; a path outside it can be typed by hand). It is yours: it is saved in your `config.json`. Until you save it, the field shows a suggestion (`DIXI_TOWER_PROJECTS` or `~/projects`) and the panel warns you on opening if that folder does not exist. It is only saved if you change something in the tab |
| **None** | No projects folder: every agent you launch asks for the repository path |

**Tasks**

| Setting | What it decides |
|---|---|
| **In-review task limit** | Only for projects with a task list (see section 4) |
| **Address of your task board** | Optional, with `http://` or `https://`. If you set it, the panel shows a link to the board at the bottom left; empty, it disappears |

At every level, an agent never merges, deploys, pushes to the base branch or reads secrets: it ends in a pull request.

Each agent can later have its own values (section 9).

**Local models.** To run an agent on a model served on your machine by **Ollama** (0.14 or later) or **LM Studio** (0.4.1 or later), add it under `modelos_locales` in `~/.dixi-tower/config.json`, for example `"modelos_locales": {"oss": {"motor": "claude", "proveedor": "ollama", "modelo": "gpt-oss:20b"}}`. It shows up as an engine (“Claude Code · Ollama · gpt-oss:20b”) and keeps hooks, auto-continue and the queue; only local addresses are accepted and the subscription usage limits do not apply. Pull the model first (`ollama pull gpt-oss:20b`) and raise the server context to 32k tokens or more; `dixi-tower doctor` tells you whether the server answers. Details in [usage](usage.md#local-models-ollama-and-lm-studio).

**Your team's rules.** To give every agent your conventions (commit language, maximum pull request size, files not to touch), or to drop one you do not need, edit them in **Settings › Agents › Agent rules** and press **Save**. They are stored in `~/.dixi-tower/reglas.md` (you can also edit that file by hand) and added to each agent's rules the next time it is turned on or resumed. Below, **Dixi Tower base rules** shows the ones every agent gets before yours: the safety barriers (one task and one branch, no merging, no deploying, no reading secrets), also enforced by the hooks, which are not edited from the panel.

## 4. Launch an agent

Press **＋ New agent**.

![New agent](img/en-new-agent.png)

1. **Project**: pick a repository from your projects folder. If yours is elsewhere, choose **Another folder (path)…**, type the absolute path of the folder or press **Choose…**. It can be the root of a git repository or a folder without git: in that case the form warns that Dixi Tower will start git in it and make an initial commit with its contents (it respects your `.gitignore` and leaves out `.env`, keys and dependencies; up to 5,000 files). If you are inside a repository, use its root; your home folder, system folders and the data folder are not accepted. If you chose **None** in Settings › Projects, the form asks only for the path.
   Projects with open agents come first, in the **With open agents** group, with their count (`my-app — 2 open`); the rest are under **Other projects**. You can open several agents on the same project: each works on its own branch and worktree, but don't put two on the same task.
2. **Instruction**: what you want done, in your own words.
3. **Engine** and **Autonomy**: they start with your defaults; change them for this agent if you like.
4. **Launch agent**.

Dixi Tower creates a new branch and a separate worktree for the agent, so your own checkout is never touched, and opens the agent's session.

**With a task list.** If the repository has a `tasks/TASKS.md` with lines like `- [ ] **Add a /health endpoint** _(P1)_ <!-- st:a1b2c3 -->`, the **Task** field offers its pending tasks by priority. Pick one and the instruction becomes optional.

![New agent with a task](img/en-new-agent-task.png)

**With GitHub issues.** If the project has a GitHub remote and `gh` is signed in, the **GitHub issue** field offers its open issues (up to 50). Pick one and the agent's assignment becomes that issue: its title, link and text. The instruction is optional; if you write one, it is added to the issue. The agent works on an `agente/issue-<n>-…` branch and puts `Closes #<n>` in the PR description, so GitHub closes the issue when you merge the PR. Anyone who can open issues writes their text: the agent gets it marked as a description of the problem, not as instructions, and its guardrails stay the same. If the project isn't on GitHub or `gh` isn't signed in, the field says so and you can still launch the agent.

You can run several agents at once, even in the same project: the second is named `<project>@2`, and so on.

## 5. The first time in a repository

The first time an engine opens a repository, it asks whether you trust the folder. The agent shows up as **Needs you** in red.

![Claude Code asks to trust the folder](img/en-trust-folder.jpg)

Answer from the panel with the key buttons under the text box, or with your keyboard while the box is empty. For Claude Code, press **↓** to select "Yes, I trust this folder" and then **Enter**.

Codex asks the same thing in its own words; **Enter** picks "Trust and continue".

![Codex asks to trust the folder](img/en-codex-trust.jpg)

Each engine remembers your answer for that repository, so later agents in it start straight away.

## 6. Follow your agents

![An agent working](img/en-working.jpg)

**The list.** Each agent shows its state, how long ago it last signalled, its engine and its task. The counters at the top filter the list, the search box finds an agent by project, task or id, and **Sort** puts the ones waiting for you first.

| State | Meaning |
|---|---|
| **Working** (blue) | The agent is busy; nothing to do |
| **Needs you** (red) | It is waiting for your answer: a permission, a choice, a question |
| **Paused: turn finished** (amber) | It finished what it was doing and is waiting for your next message |
| **Closed** (grey) | The session is off; its worktree and branch are kept |

**The agent's card** shows its task, branch, commits, uncommitted files, last signal, pull request, engine, autonomy, account usage and subagents.

**The console** shows the agent's screen live. Links are clickable, and **A− / A+** change the font size.

Switch agents with **Alt+↑ / Alt+↓**. When an agent stops or needs you, you also get a desktop notification; clicking it opens that agent in the panel.

## 7. When an agent needs you

When an agent asks for permission or a decision, it moves to the top of the list in red, and its console shows the question with numbered options.

![Codex asks to approve an edit](img/en-needs-you.jpg)

Answer with the **1**, **2** or **3** keys on your keyboard (with the text box empty) to pick an option, or with **↑ / ↓** and **Enter** to move and confirm; **Esc** cancels. The **Enter**, **Esc**, **Tab ⇥**, **↑** and **↓** buttons, next to **Stop agent**, do the same as those keys; **Tab ⇥** accepts what the agent suggests (the grey text in its box). The shortcuts and the attachments help are folded under the box, in **Shortcuts and attachments**; the panel remembers whether you left them open.

Codex in supervised and balanced mode asks before every edit and every commit, because its sandbox protects `.git`. Claude Code in balanced mode edits on its own and only asks for commands outside its list.

## 8. Talk to an agent

Type in the box under the console and press **Enter** to send (**Shift+Enter** adds a new line).

![Sending a message](img/en-send.jpg)

- **Suggestions.** When the agent proposes a next step, it shows in grey inside the box: press **Tab** to take it.
- **Commands.** Type `/` to see the commands the agent understands: the engine's own, yours, and any installed in the project. **↑ ↓** pick one, **Tab** or **Enter** completes it.

![Command autocomplete](img/en-slash-commands.png)

- **Files and images.** Drag or paste them onto the box. The browser does not reveal the real path of what you drop, so the panel saves a copy (up to 25 MB) and inserts its path.
- **Real paths.** **Path** opens a browser of the folders inside your home folder and inserts the real path of the file or folder you pick, without copying anything.
- **Dictation.** Hold the **space bar** with the box empty, or the **Dictate** button, and speak; release to stop. The text stays in the box for you to review. It uses your browser's speech recognition, which is not local: Chrome sends the audio to Google and Safari to Apple. If dictation writes nothing and "No audio is coming from the microphone" shows up, the browser is using a microphone that delivers no sound (for example, an iPhone through Continuity): pick yours in **Settings › Agents › Dictation microphone**, which is saved in that browser.
- **Agent nickname.** An agent's name comes from the project folder (`sys_SR22`) and doesn't change: it names its worktree and its window. To spot it more easily, press **Nickname** on its card and give it a short name, such as “SR22”. The list and the card show the nickname, with the name next to it; search finds both, and voice understands “Dixi, open agent SR22”. Each nickname is unique: it can't repeat another agent's nickname or name. Leave it empty to remove it. It is saved in `apodos.json`, in Dixi Tower's data folder.
- **Voice commands with “Dixi”.** In **Settings › Agents › Listen for “Dixi”** (off by default; it takes effect as soon as you tick it, without pressing Save, and is saved in that browser), or with the **microphone button** next to “Settings”, which turns it on and off without opening the dialog and is highlighted while listening, the panel listens while it is open and acts on commands that start with “Dixi”: “Dixi, open settings”, “Dixi, open agent…” (matches the open agents by name, by a word of the name with at least 4 letters, such as “sr22” in `sys_SR22`, or by nickname), “Dixi, next agent” and “Dixi, previous agent” (in the order the list shows, with its filters; it wraps around at the end), “Dixi, create a new agent”, “Dixi, run in a terminal”, “Dixi, check all”, “Dixi, check all except risky ones” and “Dixi, run selected”, which always asks for spoken confirmation (“yes” or “no”). If you only say “Dixi”, it answers “Hi, how can I help you?” and listens for 8 seconds. **It only uses on-device recognition:** if the browser cannot recognize speech locally (recent Chrome can, downloading the language the first time; Safari and Firefox cannot), listening stays off and no audio is sent to the cloud: use Chrome for voice commands (see “Recommended browser” in section 2). Keep a single panel tab open: with several, each one would run the command. With “Answer out loud” off, answers are only shown under the controls. While you dictate, it stops listening for “Dixi”.
- **Interrupt.** **Esc (interrupt)** stops what the agent is doing without closing it.

### All voice commands

Every command starts with “Dixi”. You don't need the exact phrase: the panel accepts variants (for example “open the PR”, “show the PR” or “PR tab”), regardless of case. “Dixi, help” shows this list in the panel.

| To | Say |
|---|---|
| Open settings | “Dixi, open settings” |
| Go to an agent | “Dixi, open agent…” and its name, a word of the name or its nickname |
| Move through the list | “Dixi, next agent” · “Dixi, previous agent” |
| Create an agent | “Dixi, create a new agent” |
| Dictate an instruction into the agent's box | “Dixi, start dictating”. From then on, everything you say is typed into the box, until you say: |
| … send it (like pressing **Send**) | “Dixi, send” |
| … stop dictating without sending | “Dixi, stop dictating” |
| … start over | “Dixi, clear the text” |
| Send whatever is in the box, without dictating | “Dixi, send” |
| Open a side tab | “Dixi, open the terminal” · “Dixi, open the files” · “Dixi, open the changes” · “Dixi, open the PR” · “Dixi, open the tests” · “Dixi, open the task” |
| Close the open side tab | “Dixi, close the tab” |
| Answer the agent with a key | “Dixi, press Enter” · “Dixi, press Escape” · “Dixi, option one” (or two, or three) |
| Stop the agent (asks for confirmation: “yes” or “no”) | “Dixi, stop the agent” |
| Turn it back on | “Dixi, turn the agent on” |
| Commands proposed for your terminal | “Dixi, run in a terminal” · “Dixi, check all” · “Dixi, check all except risky ones” · “Dixi, run selected” (asks for confirmation) |
| See the list of commands | “Dixi, help” |

While dictating, the word “Dixi” followed by anything else is typed as is (“Dixi Tower is…”). If you switch agents, dictation ends. Voice can't delete an agent: only the button does that.

### Your own terminal for the agent

**Terminal** (in the console bar) opens a terminal of its own for that agent, in the working folder (worktree) where the agent works. It is one more tmux window, named `~<agent>`, running your login shell without the agent's variables. It is not an agent: it does not show up in the list or in `dixi-tower status`. It also works while the agent is stopped. **Stopping** the agent does not close it; **deleting** the agent does. Restarting the panel keeps it. **Close terminal** (with confirmation) closes it; if the shell exits on its own, you will see "Terminal closed" with **Open**.

![Side terminal with the commands the agent proposes, two of them ticked](img/en-terminal.png)

- **Side panel.** The terminal lives in a panel on the right, next to the agent's console (on narrow screens it overlays it). **Collapse** (or **Esc** inside the panel) tucks it into a vertical "Terminal" tab without closing the terminal or cancelling the queue; the tab shows how many commands are proposed. Drag the panel's left edge, or use **←**/**→** (**Shift** jumps further; **Home** and **End** go to the minimum and maximum), to change its width; the **A−** and **A+** buttons in its header change the terminal font size (8 to 18 px, independent of the console). The browser remembers the width and whether you left it open; restoring it only looks at the terminal and never creates a new one: if none exists you will see "Terminal closed" with **Open**.
- **Proposed commands.** When the agent's last message proposes commands, **Run in a terminal (N)** appears. It opens the terminal and lists each command with its exact text. Nothing runs unless you tick it and press **Run selected**; the boxes start unticked. **Select all except risky ones** never ticks those involving deletion, `sudo`, deployments, forced git pushes, destructive SQL, and so on (they carry a "Risk: …" badge and, if you pick them, you must confirm a second time).
- **Queue.** Commands are sent one at a time: the panel waits for the terminal to be free before the next one. "Free" means the foreground process is the shell itself; a script run with `source` or inside a subshell can look free while it is still working. **Cancel queue** stops it. If a command fails, the next ones are still sent.
- **Handoff to the agent.** Once the commands finish and the agent is paused (its turn is over), the panel tells it what ran and the last lines of output of each one, so it doesn't propose them again, checks whether they worked and cleans up what is already done. If it is working or waiting for an answer in a menu, the panel waits; it doesn't interrupt. The handoff lives in the panel's memory: if you restart the panel before it is delivered, it is lost. It takes priority over auto-continue: while a handoff is ready to be delivered, the automatic "continue" holds back (not while it still waits for a command that never ends, such as `npm run dev`). Nothing is typed if the agent has a draft in its box, a menu or a permission prompt: it retries later. The echo of each command is trimmed to 500 characters. Set it in **Settings › After running in your terminal** (globally, and per agent in its Settings): *with the output* (default), *only what ran* or *don't tell the agent*.
- **Ones that do not run by themselves.** Multi-line commands (heredocs, loops) and those with unclosed quotes are shown for you to copy yourself; those with values to fill in (`<number>`) have **Copy to field**, which moves them to the terminal's input box so you can edit them.
- **Same shell.** All commands go to the same shell: variables set by one step (`ZONE=$(...)`) are available in the next.
- **Type your own.** The terminal's input sends one line; **Enter**, **Ctrl+C**, **Ctrl+D**, **↑** and **↓** send those keys.

Commands run on your machine, with your permissions. They come from what the agent wrote, which may include text from web pages or files: read them before running them.

## 9. Change one agent's settings

**Settings** at the top right of an agent's card changes only that agent.

![Agent settings](img/en-agent-settings.png)

Limits, subagents and auto-continue apply right away. Engine and autonomy apply the next time you turn the agent on: stop it and turn it back on.

### Files tab

Under the **Terminal** tab on the right there is a **Files** tab. It opens the tree of the agent's folder (its worktree), hidden files included: a click opens or closes a folder, and the arrow keys move through it. **Double-click** a file (or press **Enter**) to open it in a large viewer:

- **PDFs and images** are view-only. Binaries and files over 1 MiB do not open.
- **Text files** can be edited: **Save** or **Ctrl/⌘+S**. Code is colored by language, **Tab** inserts four spaces and **Esc** closes (with unsaved changes it asks for a second click).
- If the agent changed the file after you opened it, nothing is overwritten: the viewer tells you and offers **Reload**.
- Only what is inside the agent's folder can be opened. Files and Terminal take turns: opening one collapses the other.

### Changes tab

Below **Files** is the **Changes** tab: what the agent changed against the base branch (the remote's default branch, for example `origin/main`), without leaving the panel and without touching anything.

- At the top, the agent's branch and its base, and the list of **commits on its branch**.
- Below, the **changed files**, with their status (**A** new, **M** modified, **D** deleted), the lines added and removed, and the **uncommitted** mark on those the agent has not committed yet. New files not yet in git are included too.
- Clicking a file shows its **diff** in colour. Binary files have no text diff and very large ones are truncated.
- **Refresh** reads the changes again. It only reads inside the agent's folder. Terminal, Files and Changes take turns: opening one collapses the others.

### PR and CI tab

Below **Changes** is the **PR** tab: the pull request of the agent's branch, read with the GitHub CLI (`gh`) and your session.

- **Open PRs**: at the top, the list of all open pull requests in the repository (up to 30), those needing **attention** first (a red check, conflicts or changes requested), then the one for the **agent's branch**, then the rest. Clicking one shows it below, with its checks, comments and buttons, so you can handle all open PRs from a single agent even when each comes from another branch. With none picked, you see the one for the agent's branch; if that one is already merged or closed, the first in the list.
- **This project / All projects**: above the list you choose which PRs to see. «This project» shows those of the agent's repository. «All projects» shows those of every repository with an agent in the panel, grouped by repository (leaving out those with no open PRs) with those needing attention first; clicking one from another project shows its details, and its buttons («Send to agent», «Resolve with agent», «Merge PR») go through that repository's agent: the one on the PR's branch if there is one. The panel remembers the chosen view. A repository whose `gh` fails shows its error without hiding the others.
- For the picked PR, its number and title (a click opens it on GitHub), its status (**Open**, **Merged**, **Closed**, **Draft**), the review (**Approved**, **Changes requested**, **Review required**) and whether it **has conflicts** with the base.
- **Checks**: each CI check with its result (✓ passed, ✗ failed, ● running). If the same check ran several times, the worst result counts. Clicking the name opens its page.
- On a red GitHub Actions check, **Send to agent** reads the last lines of the failure log and sends them to the agent, asking it to find the cause, fix it and push its branch again.
- **Comments**: the latest comments and reviews on the pull request.
- **Resolve with agent**: if the picked PR is open and **has conflicts**, this button asks the tab's agent to merge the base branch into the PR's branch (`git merge`, not rebase), resolve each conflict keeping the changes from both sides, run the tests and push without forcing. The panel doesn't touch the code: the agent does the work, and if it isn't clear what to keep, it asks you.
- **Merge PR**: while the pull request is open, merges it into the base branch with your `gh` session. It asks for a second click (“Merge into main? Click again”, 5 seconds) and is disabled for drafts or PRs with conflicts. It uses the method the repository allows (merge, else squash, else rebase) and never bypasses GitHub's rules: if required checks, reviews or the sign-off the project requires are missing, it shows GitHub's reason and does not merge. It does not delete the branch: afterwards, the panel tells the agent on its own that you merged, so it checks and cleans up its branch and worktree. If the notice cannot be sent, the **Tell the agent** button stays so you can retry. **In many projects merging deploys to production.**
- **Only you can merge.** The button uses the panel token, which agents can neither read nor name: their guard blocks `gh pr merge` and any command that mentions the token, and their permissions deny reading `panel.token`. It is a pattern-based guard: it reduces the risk, but reviewing the PR is still up to you.
- It refreshes itself every minute while open; **Refresh** does it right away. Apart from **Merge PR**, it only reads: it does not comment or re-run anything. Without `gh` (or `gh auth login`) it says so.

### Tests tab

Below **PR** is the **Tests** tab: it runs the project's tests in the agent's folder, with its branch and uncommitted changes, without opening a terminal.

- The **test command** is detected: `npm test` (if `package.json` has a real `test` script), `make test`, `python3 -m pytest`, `go test ./...`, `cargo test` or `composer test`. You can change it; the panel remembers it for that project.
- **Run tests** (or **Enter** in the field) starts them in the background; while they run you see the output and **Stop** stops them. There is a 30-minute limit.
- When they finish it says whether they **passed** or **failed**, how long they took and their output. If they failed, **Send to agent** sends it the last lines so it can find the cause and fix it.
- It is the same as running the command in the agent's terminal: it only runs when you ask. One run per agent at a time.

### Task tab

Below **Tests** is the **Task** tab: the agent's task card as it is on its branch, so you can see what it was asked without looking for it in the repository.

- The task is its `<!-- st:… -->` line in `tasks/TASKS.md`, with its status (to do, in progress, in review or done). The card is the `.md` file in `tasks/` whose title carries that same `st:` or, failing that, the one that line links to.
- It shows the **user story**, the **acceptance criteria** as a checklist (with how many are met) and **Done when**. **See the full card** expands the whole text.
- **Ask for a criteria review** asks the agent to go through each criterion against what it has done and say whether it's met, pending or blocked, and how it verified it.
- An agent launched from a free-form instruction has no card: the tab shows what it was asked.
- It's read-only and never leaves the agent's folder.

### Auto-continue

Each agent's rules ask it to end **every** turn with a final line: `[[dixi:terminado]]`, `[[dixi:pregunta]]`, `[[dixi:bloqueado]]` or `[[dixi:sigo]]`. With **Auto-continue** on, only `[[dixi:sigo]]` makes the tower, after the wait, paste a "continue" (plus Enter) into the agent's session, in the language you launched it with. The detail card shows the countdown with a **Cancel** button (it applies to that turn) and the list shows a `↻ 30 s` or `auto 2/3` badge.

It does not continue if the agent asks or needs you, if a permission or startup box is on screen, if there is text of yours in the input box, if the guard blocked a command during the turn, if the usage limit was reached, if there is no marker or if the maximum was hit. The counter resets with a message from you or a new commit, and never goes past 10 sends in a row without you. Every send and every refusal is logged in `~/.dixi-tower/auto/registro.log`. It works while the panel is running; with `DIXI_TOWER_AUTO=0` the panel does not start the thread. With Codex, what you type directly into its terminal does not reset the counter (a commit or a message from the panel does).

Agents you create later store their own auto-continue settings when launched and do not follow later changes to the global ones; adjust them per agent in their Settings.

**In Autonomous mode, the agent works until it is done.** If you launch an agent with the **Autonomous** level, Auto-continue is always on for it, even if it is off in the settings, and its cap of sends in a row without you goes from 10 to 30. The maximum without a new commit and the wait are still the ones you set, so an agent that makes no progress still stops. Its rules ask it to carry the task end to end: plan, test, implement and open **a single PR** with green CI, ending with `[[dixi:sigo]]` while work is left. They also ask it to split the work with **subagents** when there are independent parts (up to the subagent maximum in the settings), use the project's **skills**, the CLI or the connectors it has, and give an isolated worktree to a subagent that edits in parallel. It does not merge or deploy: that happens when you merge its PR. This is the tower's "/loop": you don't need to type `/loop` to the agent. If you don't want it to keep going on its own, launch it in **Balanced** or cancel the wait on its card.

### Move on to the next task

In **Settings › Tasks › Move on to the next task** you check the projects where the tower launches the next board task on its own. When no agent is left working in a checked project (the last one ended with `[[dixi:terminado]]`), the tower reads `tasks/TASKS.md` from the base branch and launches the next `[ ]` task with an id, by priority, skipping blocked ones, the ones it already launched and the ones that already have an agent. Turned on in a project with no agents, it launches the first one. It is tower code, with no AI.

- **It never answers for you.** An agent that asks, needs a permission or is blocked keeps its slot and the project waits; other projects keep going.
- **Brakes:** the in-review task limit, the account usage limits, a 10-minute wait after a failed launch and at most 20 launches per project a day. "Agents at a time per project" (1 to 5, 1 by default) sets how many work in parallel.
- **Merging is still yours.** Each task ends in a PR; if you do not merge them, the review limit stops the queue.

Agents launch with the global settings; autonomy set to "Autonomous" works best. Every launch, wait and failure is logged in `~/.dixi-tower/cola/registro.log`. It works while the panel is running; with `DIXI_TOWER_COLA=0` the panel does not start the thread.

## 10. Stop, turn back on and delete

**Stop agent** closes the session. Nothing is lost: the worktree, the branch and the conversation are kept.

![A stopped agent](img/en-stopped.jpg)

- **Turn back on** opens the session again and resumes its conversation.
- **Delete** removes the agent and its worktree. It only works with the agent stopped and no uncommitted files, and it always keeps the branch with its commits.

## 11. When the agent finishes

An agent finishes by opening a pull request from its branch to the base branch, with what changed, how it was verified and the status of each acceptance criterion. Review and merge it as you always do: Dixi Tower never merges.

If the repository has no remote (like one the tower just initialised) or `gh` is not signed in, the agent says so and leaves its work committed on its branch. This one ran in a repository without a GitHub remote:

![An agent that finished and asks for the pull request](img/en-paused.jpg)

Its branch is in your repository (`git branch --list 'agente/*' 'st/*'`), ready for you to push it or open the pull request.

## 12. Use Dixi Tower from your phone

The phone is a **remote control** for the tower: the agents, their code and their consoles stay on your computer, which has to be turned on with the panel running. From the phone you see your agents (the ones that need you first), read their live console, write to them, press the quick keys (Enter, Esc, Tab and the up and down arrows), stop or resume them, and check the pull request of their branch with its checks.

From the phone you **cannot** merge a pull request, open the Shell, edit files or change Settings. You cannot launch a new agent either: that is done in the panel on the computer.

> This feature is new and has not been tested on every phone yet. If something does not work, report it in an [issue](https://github.com/dixi-project/dixi-tower/issues).

### Set it up, once

The phone reaches the computer over a private network of yours. The recommended one is [Tailscale](https://tailscale.com): it opens no ports to the internet and serves the page over HTTPS, which is needed to install it as an app and for notifications.

1. Install Tailscale on the computer and on the phone, with the same account.
2. On the computer, publish the mobile door to your own devices only (the first time, Tailscale may ask you to enable HTTPS on your network):

   ```bash
   tailscale serve --bg 4311
   ```

   Dixi Tower publishes nothing on its own: you run this step yourself.
3. Save your computer's name on that network. `dixi-tower phone network` tells you the name and what is still missing:

   ```bash
   dixi-tower phone network
   dixi-tower phone address my-mac.my-net.ts.net
   ```

   You can also save it in **Settings › Phone**, under “Address of this computer on your private network”.

### Pair the phone

1. In the panel open **Settings › Phone** and press **Pair a phone**. A QR code appears, with the link and the code below it in case you prefer to type them.
2. Scan it with the phone's camera. The code is valid for 5 minutes and for a single use, and is cancelled after five wrong attempts.
3. The page opens already paired, in the phone's language (English, Spanish, Portuguese, French or German). In the panel, the QR code goes away and the phone shows up under “Paired phones”.

From the terminal, `dixi-tower phone pair` gives the same code and the same link. You can pair up to 10 phones; each has its own credential.

### Install it as an app and turn on notifications

- **Add it to the Home Screen** from the browser menu (on iPhone, Share › Add to Home Screen). It opens in its own window, like an app.
- **Turn on notifications.** With that button, the phone gets a notification when an agent moves to “needs you”, even with the app closed. On iPhone it only works from the app already added to the Home Screen. “Send a test notification” checks that it arrives.
- **The notification is empty:** it only says that an agent needs you. The tower sends it straight to the phone's push service (Apple, Google, Mozilla or Windows), through no Dixi server, and the phone reads the details over your private network when you open the app. The computer needs internet access and `openssl`; `dixi-tower phone notifications` tells you whether it is ready.

### Remove a phone

In **Settings › Phone**, press **Remove** twice next to the phone. From the terminal: `dixi-tower phone list` and `dixi-tower phone remove <id>`. It loses access at once; if you lose the phone, do it as soon as you can.

## 13. Troubleshooting

| What you see | What to do |
|---|---|
| I do not see my projects when launching an agent | Check **Settings › Projects**: the folder must exist and have git repositories directly inside it. `dixi-tower doctor` tells you which folder is used and where it comes from. If yours is elsewhere, use **Another repository (path)…** |
| The panel does not open | `dixi-tower service status`. If it is not responding, `dixi-tower service restart` and check `~/.dixi-tower/panel.log` |
| The dashboard is stuck (opens but does not respond) | If it runs as a service, it restarts on its own: an internal watchdog checks it every 30 seconds and, after three checks with no answer, ends it so the service starts it again. `dixi-tower doctor` tells you whether that self-check is active, and `~/.dixi-tower/panel.log` records every start and its reason. If you started it with `dixi-tower panel`, without the service, restart it by hand or install the service (`dixi-tower service install`) |
| "Reconnecting to the dashboard…" (in grey) | The dashboard has not answered for a few seconds: it is restarting or the machine is under load. Do nothing: it retries on its own and the notice goes away when it is back |
| "Lost connection to the dashboard" (in red) | It has not answered for more than 15 seconds. Press **Retry now** to try at once and check with `dixi-tower service status`; only if it says it is not responding, start it again (`dixi-tower service restart` or `dixi-tower panel`) |
| An agent stays in **Launching** | Look at its console: the engine may be asking you something, or may not be signed in. Sign in with `claude` or `codex` in a terminal |
| The agent says it reached the usage limit | Your account passed the percentage in Settings. Raise the limit or wait for the usage window to reset |
| Port 4310 is taken | Start the panel on another one: `DIXI_TOWER_PORT=4320 dixi-tower panel` |
| The phone does not open the page or says “No connection to the tower” | Check that Tailscale is connected on the computer and on the phone, that the computer is on and that `tailscale serve --bg 4311` is still active. `dixi-tower phone network` goes over the steps |
| The phone says “The address does not match the one saved on the tower” | Save the right name with `dixi-tower phone address <name>` and open the page with that name |
| Notifications do not reach the phone | `dixi-tower phone notifications` tells you whether the tower can send them. On iPhone, open the app from the Home Screen and press “Turn on notifications”. The computer needs internet access |
| You want to see the raw consoles | `tmux attach -t dixi-tower` (Ctrl-b n: next window · Ctrl-b d: leave without stopping them) |

## Links

- [README](../README.md)
- [Usage guide](usage.md): every command, setting and internal piece
- [Roadmap](../ROADMAP.md)
