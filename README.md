<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/dixi-project/dixi-tower/main/docs/assets/logo-dark.svg">
    <img src="https://raw.githubusercontent.com/dixi-project/dixi-tower/main/docs/assets/logo-light.svg" alt="Dixi Tower" width="420">
  </picture>
</p>

<p align="center"><strong>A local control tower for your coding agents.</strong></p>

# Dixi Tower

**English** · [Español](https://github.com/dixi-project/dixi-tower/blob/main/README.es.md) · **[Website](https://dixi-tower.dixi-project.com/en/)** · **[Operations manual](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md)**

## Purpose

When you run several coding agents at once, in different repositories, it is hard to know which one is working, which one finished and which one is waiting for your answer. Dixi Tower puts them all in one place.

Dixi Tower is a local control tower for coding agents. It launches coding-agent sessions on your own machine (Claude Code, Codex, or any agent you run from a terminal), each in its own git worktree and branch, and lets you watch and steer all of them from one web panel at `http://localhost:4310/`.

It runs on the subscription you already have: no API keys, no cloud service, nothing leaves your machine except what the agents themselves do.

> **Status: alpha.** Tested on macOS with Claude Code and Codex, and on Linux (Debian 12). On Windows it runs inside WSL2, tested on Windows Server 2025 with Ubuntu. The always-on service works on all three (launchd on macOS, systemd on Linux and WSL2). See the [roadmap](https://github.com/dixi-project/dixi-tower/blob/main/ROADMAP.md).

## What you get

- **One panel for every agent**: search, filter by state, sort by who is waiting for you.
- **Live console** of each agent, with clickable links and keyboard control (arrows, Enter, Esc, Tab, 1–3).
- **Slash-command autocomplete**: the engine's commands, your own, and the ones installed in the project (for example the `/dixi.*` commands of [dixi-spec-kit](https://github.com/dixi-project/dixi-spec-kit)).
- **Full session lifecycle**: launch, stop, turn back on (resuming the conversation) and delete.
- **Bring your own agent**: besides Claude Code and Codex, define any terminal agent as an engine.
- **Files and paths in the prompt**: drag or paste files and images, or pick a folder, and its path is inserted for the agent.
- **A terminal per agent**: open a terminal in the agent's working folder and run the commands it proposes, after you tick and confirm them.
- **Terminal in a side panel**: each agent's terminal sits in a panel you resize by dragging its edge, with **A−**/**A+** for the font size.
- **Relay to the agent**: what you run from the panel out of the commands the agent proposed goes back to the agent (what ran and, if you want, the output), so it does not repeat them; what you type by hand is not relayed; set it in Settings.
- **Auto-continue** (off by default): if the agent ends its turn with `[[dixi:sigo]]`, the tower sends a "continue" after a wait you can cancel, up to a maximum. In **Autonomous** it is always on: the agent works until it is done and leaves a single PR. Only with Claude Code and Codex, not custom engines.
- **Model per agent and a compact list**: each agent shows its model (`Claude Code · Opus 5.5`) and the list uses two lines per agent (or the **Comfortable** density).
- **Dictation**: hold the space bar to speak instead of typing (uses your browser's speech recognition).
- **Voice commands with “Dixi”** (off by default; the microphone button next to Settings turns listening on and off): “Dixi, open settings”, “Dixi, open agent…” (by name or by the agent's nickname), “Dixi, next agent”, “Dixi, start dictating” and “Dixi, send”, “Dixi, open the changes” (or the PR, tests, terminal…), “Dixi, press Enter”, “Dixi, run in a terminal”, “Dixi, check all except risky ones”, “Dixi, run selected” (with confirmation); “Dixi, help” lists them all. On-device recognition only, audio never goes to the cloud; that is why it works in **Chrome**, the recommended browser (Safari cannot guarantee local recognition).
- **Files tab**: the tree of the agent's folder, hidden files included; double-click opens a viewer (PDFs and images) or an editor with syntax colors that never overwrites the agent's changes.
- **Changes tab**: the commits on the agent's branch and the files it changed against the base, with each diff, without leaving the panel.
- **PR and CI tab**: the status of the agent's pull request, its checks and comments; on a red check, “Send to agent” sends it the failure log so it can fix it; **Merge PR** merges it from the panel, with confirmation.
- **Tests tab**: runs the project's tests in the agent's folder with one click (the command is detected) and, if they fail, sends the output to the agent.
- **Task tab**: the agent's task card, with its acceptance criteria as a checklist and a button to ask it to review them.
- **Console history you choose**: from 100 to 50,000 lines (2,000 by default), in Settings › Agents for everyone and in each agent's settings, so you can scroll back through long sessions.
- **Per-project task queue** (off by default): when an agent delivers, the tower launches the next task on the board, with brakes (in-review limit, usage limits, daily maximum).
- **Local models**: Claude Code or Codex on top of an **Ollama** or **LM Studio** model on your machine, keeping hooks, auto-continue and the queue. Local addresses only.
- **Per-agent settings**: engine, autonomy level (supervised, balanced or autonomous), subagents allowed and how many, and account-usage limits.
- **Launch in any folder**: give its path; if it does not use git, the tower asks before running `git init` and an initial commit.
- **Open projects up front**: "New agent" groups the projects that already have open agents first.
- **Settings in tabs**: Agents, Projects and Tasks; the projects folder and the task board change without restarting the panel.
- **Panel in five languages**: Spanish, English, Brazilian Portuguese, French and German, with a selector and one URL per language.
- **Your own rules**: in Settings › Agents you add your own rules for every agent; they're added to the base rules, which you can read but not edit.
- **Guardrails**: an agent never merges, deploys, pushes to the base branch or reads secrets. It ends in a pull request (or in commits on its branch if the repository has no remote).

## Requirements

- macOS, Linux, or Windows with WSL2 ([how](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md#on-windows-wsl2); on Windows, the `scripts/windows/instalar.ps1` script sets it all up); `bash`, Python 3.9 or later (standard library only)
- `tmux` and `git`
- At least one engine: [Claude Code](https://claude.com/claude-code) or [Codex CLI](https://github.com/openai/codex) signed in with your subscription, or your own
- Optional: `gh` (pull requests), `terminal-notifier` on macOS or `notify-send` on Linux (desktop notifications)

## Quickstart

Install from [PyPI](https://pypi.org/project/dixi-tower/) with [uv](https://docs.astral.sh/uv/) or pipx:

```sh
uv tool install dixi-tower
# or: pipx install dixi-tower
```

To try the latest unreleased changes, install straight from GitHub: `uv tool install git+https://github.com/dixi-project/dixi-tower`.

**Desktop app** (optional): if you prefer a window of its own over the browser, download from the [latest release](https://github.com/dixi-project/dixi-tower/releases/latest) the `.dmg` for macOS (signed and notarized) or the `.deb` or AppImage for Linux. On macOS also with Homebrew: `brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower && brew install --cask dixi-tower`. On first launch it installs `dixi-tower` if missing and starts the panel. See the [manual](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md).

Then:

```sh
dixi-tower doctor               # check requirements
dixi-tower service install      # panel always on at http://localhost:4310/ (macOS, Linux, WSL2)
dixi-tower panel                # or: run the panel inside tmux (any system)
```

Open the panel and click **＋ New agent**. Pick a repository from your projects folder (`~/projects` by default; change it in Settings › Projects or with `DIXI_TOWER_PROJECTS`) or give the path of any other one, type an instruction and launch.

> **Step by step, with screenshots:** the [operations manual](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md) covers installation, setup and daily use.

Run `dixi-tower` with no arguments to list every command. The panel interface is available in Spanish, English, Brazilian Portuguese, French and German (selector in the footer, or `DIXI_TOWER_LANG=es|en|pt|fr|de`). The CLI help (`dixi-tower` with no arguments) is in English and Spanish (English for the other languages); its messages also come in Portuguese, French and German, falling back to English; what is aimed at the agent is in English.

## How it works

Each agent is an interactive session of the engine inside a window of the `dixi-tower` tmux session. Dixi Tower injects permissions, hooks and rules from outside, so the project repository is never modified. Hooks report each agent's state to `~/.dixi-tower/`, and the panel reads those files, git and tmux.

New to Dixi Tower? The [operations manual](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md) walks you through installation, setup and daily use, with screenshots. The full reference (commands, settings, internals, security of the panel) is in [docs/usage.md](https://github.com/dixi-project/dixi-tower/blob/main/docs/usage.md).

## Security

The panel listens on `127.0.0.1` only, rejects requests whose `Host` header is not local, and requires a token for every action that writes. Anyone who can open the panel can give instructions to your agents: do not expose it through a tunnel or proxy.

## License

[MIT](https://github.com/dixi-project/dixi-tower/blob/main/LICENSE) © 2026 Dixi Project.

## Links

- [Roadmap](https://github.com/dixi-project/dixi-tower/blob/main/ROADMAP.md)
- [Changelog](https://github.com/dixi-project/dixi-tower/blob/main/CHANGELOG.md)
- [Operations manual](https://github.com/dixi-project/dixi-tower/blob/main/docs/manual.md)
- [Usage guide](https://github.com/dixi-project/dixi-tower/blob/main/docs/usage.md)
