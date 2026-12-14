# macOS App Updater

Check or update macOS apps and packages from a single Bash script. Run `./update-all.sh --check-only` for a preview with live lookups.

## Overview

`update-all.sh` is a robust automation script that updates:
- **Homebrew** packages and casks (greedy mode configurable)
- **npm** global packages (updates outdated globals to `@latest`; packages installed with `npm link` are left alone)
- **Mac App Store** applications — check-only, via the iTunes Lookup API (works even where `mas` is broken on recent macOS)
- **Self-updating apps** (Sparkle/Squirrel) — detects them, checks their appcast feeds, and reports apps that must be opened to update
- **Brewfile** support for reproducible setups
- **Application inventory** with cask suggestions
- **macOS system updates** (opt-in, `--with macos`) — check-only via `softwareupdate --list`
- **Optional tools** — pipx, uv, rustup, Bun, pnpm, mise, Fisher, VS Code extensions, Oh My Zsh and MacPorts (check only)

## Features

- ✅ Works on macOS default `/bin/bash` (bash 3.2+)
- ✅ No `sudo` required (avoids repeated prompts)
- ✅ Robust logging with timestamped log files
- ✅ Continues on failures with clear summary report
- ✅ Dry-run mode for testing
- ✅ Quiet mode for minimal console output
- ✅ Optional `brew doctor` and `npm fund` diagnostics
- ✅ Brewfile support for reproducible package management
- ✅ Application inventory with cask suggestions
- ✅ Ensure specific casks are installed
- ✅ Detects Homebrew cask drift where the cask version is newer than the installed `.app` bundle, with opt-in repair
- ✅ App Store update detection without `mas` (iTunes Lookup API)
- ✅ Sparkle/Squirrel self-updater detection with appcast version checks
- ✅ Section filters (`--only` / `--skip`), JSON summary, macOS notifications
- ✅ Lock file against concurrent runs; keeps the Mac awake via `caffeinate`
- ✅ Warns about running casks and can skip them with `--skip-running`

## Prerequisites

Built into macOS and used by the script: `/bin/bash` (3.2+), `curl`, `plutil`, `/usr/libexec/PlistBuddy`, `defaults`, `softwareupdate`.

Sections are skipped (status `MISSING`) when their tool is not installed:

```bash
# Homebrew (brew section, cask drift check, inventory cask suggestions)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Node.js / npm (npm section; node is also used to read npm's JSON output)
brew install node
```

Optional:
- `mas` is **not** required: the App Store check uses the iTunes Lookup API. When `mas` is installed, `mas outdated` is run as an informational cross-check only.
- See [optional managers](#optional-managers) for tools enabled by `--with` or `--only`.

## Installation

### Homebrew

This repository doubles as a tap. Supply the explicit URL on first use.

```bash
brew tap thalesmms/macos-app-updater https://github.com/ThalesMMS/macOS-app-updater.git
brew install thalesmms/macos-app-updater/macos-app-updater
macos-app-updater --check-only
```

Use `macos-app-updater` in place of `./update-all.sh` in the examples below.

### From source

```bash
git clone https://github.com/ThalesMMS/macOS-app-updater.git
cd macOS-app-updater
chmod +x update-all.sh
./update-all.sh --help
```

## Usage

```bash
# Query versions without installing updates
./update-all.sh --check-only --with macos --check-self-updaters

# Review previous runs
./update-all.sh --history --json

# Update selected sections with filters
./update-all.sh --only brew,npm --exclude-casks docker,firefox --skip-running --no-major --no-cleanup --retry 2

# Basic usage
./update-all.sh

# Dry run (preview what would be updated)
./update-all.sh --dry-run

# Quiet mode with brew doctor
./update-all.sh --quiet --doctor

# Use Brewfile for reproducible setup
./update-all.sh --bundle
./update-all.sh --bundle --brewfile ~/.Brewfile

# Ensure specific casks are installed
./update-all.sh --ensure-casks "dropbox,github,whatsapp" --adopt-casks

# Repair casks whose Homebrew receipt is newer than the app in /Applications
./update-all.sh --only brew --repair-cask-drift

# Inventory applications and suggest casks
./update-all.sh --inventory --suggest-casks

# Check App Store + self-updating apps, open the App Store Updates page if needed
./update-all.sh --check-self-updaters --open-appstore

# Run only some sections, with a JSON summary and a notification
./update-all.sh --only brew,npm --json --notify

# Also check for macOS system updates (opt-in, check-only)
./update-all.sh --with macos --open-software-update

# Also update pipx, uv and rustup tools
./update-all.sh --with pipx,uv,rustup

# Show help
./update-all.sh --help
```

## Options

### Core Options
- `--check-only` queries selected sources without upgrading packages, repairing apps, opening UI, running Brewfiles or pruning logs. Homebrew uses available metadata with auto-update disabled. Network lookups and manager caches may still be used.
- `--dry-run` prints planned commands. Local discovery, `brew outdated` and `npm outdated` can still run. App Store, appcast and system lookups are simulated. Choose one preview mode per run.
- `--version` prints the installed version.
- `--history` reads summaries from retained logs, including previews. Add `--json` for an array of full results. Older logs without a summary are ignored.
- `--retry N` retries failed update commands and remote queries up to N extra times (0–999, default 0). A retry can repeat a partially completed command. Bulk upgrades may still fall back to individual packages.
- `--no-major` skips global npm packages, including npm itself, when the latest major differs. Same-major installs use the exact version checked. This does not search for intermediate releases.
- `--quiet`: Minimal console output (still logs to file)
- `--doctor`: Run `brew doctor` for diagnostics
- `--fund`: Run `npm fund` to check package funding
- `--only CSV`: Run only these sections (`brew,npm,mas,selfupdate,inventory,macos,pipx,uv,rustup,bun,pnpm,mise,fish,vscode,omz,macports`). Naming `inventory` or `selfupdate` enables that section. Empty entries and unknown names are rejected.
- `--skip CSV`: Skip these sections (same names as `--only`)
- `--with CSV`: Also run these opt-in sections, which are off by default (`macos,pipx,uv,rustup,bun,pnpm,mise,fish,vscode,omz,macports`). Naming an opt-in section in `--only` also runs it.
- `--json`: Print a machine-readable JSON summary to stdout at the end
- `--notify`: Show a macOS notification with the summary when finished
- `--keep-logs-days N`: Delete update-all logs older than N days (default: 30; `0` keeps all)
- `--no-config`: Ignore the config file (see [Configuration File](#configuration-file))
- `-h, --help`: Show help message

### Homebrew Options
- `--exclude-casks CSV` excludes bare cask tokens from direct installs, upgrades and repairs. It does not filter dependencies or separate update sources.
- `--skip-running` skips detected running casks and avoids reopening running self-updaters. Detection uses bundle names and running processes and is best effort. Quit apps before adopting them.
- With either filter, cask upgrades use explicit names. `--bundle` is incompatible with these filters during updates because Brewfiles control their own installations.
- `--no-cleanup` skips `brew cleanup` and sets `HOMEBREW_NO_INSTALL_CLEANUP=1`.
- `--bundle`: Run `brew bundle` to install missing items from Brewfile
- `--brewfile PATH`: Explicit Brewfile path (used with --bundle)
- `--ensure-casks CSV`: Ensure these casks are installed (comma-separated)
- `--adopt-casks`: When ensuring casks, install with `brew install --cask --adopt` so Homebrew takes over an existing app that is identical to the cask's. If the existing app differs (e.g. another version), the failure is logged together with the `brew install --cask --force <cask>` command to overwrite it explicitly
- `--repair-cask-drift`: Reinstall installed casks when Homebrew's recorded cask version is newer than the actual `.app` bundle version. Without this option, drift is reported as a warning only. Apps that are running are skipped; unwritable apps are moved to `~/.Trash` first when they can be moved without `sudo`.
- `--greedy-mode MODE`: Cask greedy mode — `latest` (default, `--greedy-latest`), `all` (`--greedy`), or `off`. The default no longer reinstalls auto-updating casks; those are covered by the self-updater check instead.

### App Store / Self-Updater Options
- `--open-appstore`: If outdated App Store apps are found, open the App Store Updates page
- `--check-self-updaters`: Detect Sparkle/Squirrel self-updating apps and check their appcast feeds for newer versions
- `--open-self-updaters`: Open outdated self-updating apps so their built-in updaters can run (implies `--check-self-updaters`)

The App Store check is `mas`-independent: it enumerates apps with an App Store receipt and compares local versions against the iTunes Lookup API. It is check-only — `mas upgrade` is unreliable on recent macOS, so installs still go through the App Store app (use `--open-appstore` to jump straight to the Updates page). If Apple's lookup result is older than the installed app, the script reports a stale lookup instead of calling the app up to date.

The JSON summary includes `cask_drift_detected`, `cask_drift_repaired`, `cask_drift_failed`, `app_store_stale_lookup` and `macos_updates_available` counters, plus a `macos` status. With `--json`, stdout carries only the JSON object; logs and command output go to stderr.

### macOS System Update Options
- `--with macos`: Run `softwareupdate --list` and report pending macOS / Command Line Tools updates. Check-only: the script never runs `softwareupdate --install`, which needs `sudo` and may restart the Mac.
- `--open-software-update`: If updates are available, open System Settings → Software Update

### Optional managers

Enable individual sections with `--with` or `--only`. Missing commands report `MISSING`. Where the script has no read-only query it reports `SKIPPED` in check mode. All commands run as your user.

| Section | Update command | Check-only command |
| --- | --- | --- |
| pipx | `pipx upgrade-all` | Skipped |
| uv | `uv tool upgrade --all` | `uv tool list --outdated` |
| rustup | `rustup update` | `rustup check` |
| bun | `bun upgrade` | Skipped |
| pnpm | `pnpm update -g` | `pnpm outdated -g` |
| mise | `mise upgrade` | `mise outdated` |
| fish | `fish -c 'fisher update'` | Skipped |
| vscode | `code --update-extensions` | Skipped |
| omz | `zsh -f "${ZSH:-$HOME/.oh-my-zsh}/tools/upgrade.sh"` | Skipped |
| macports | `port outdated` | `port outdated` |

Run mise from a directory whose configuration you trust. MacPorts uses its local index. Select only the updater responsible for a tool on your machine.

### Summary and automation

The terminal shows section statuses and item details. Set `NO_COLOR=1` to disable color. Detailed command output goes to the log.

`--json` retains the existing status keys and counters, and adds the new section statuses, `version`, `started_at`, `mode` (update, check or dry-run), `duration_seconds`, `exit_code`, `updated`, `pending`, `failed`, `skipped` and `items`. Each item has `section`, `name`, `status`, `current`, `latest` and `reason`. Empty version strings mean unavailable. Versions reflect discovery before the update. Successful commands count as updated for tracked packages, and simulated updates count as pending. Tool-wide upgrades without individual results report a section status only. Check output from uv, pnpm, mise and rustup is stored as a `checked` item when available.

```bash
./update-all.sh --only brew,npm --check-only --json | jq '.items[] | select(.status == "pending")'
```

### Inventory Options
- `--inventory`: List apps in /Applications and ~/Applications and classify (MAS / brew-cask / self-updater / unmanaged)
- `--suggest-casks`: (Requires --inventory) For unmanaged apps, try `brew search --cask` and suggest candidates
- `--suggest-limit N`: Max unmanaged apps to query for suggestions (default: 30)

## Configuration File

To avoid retyping the same options, put defaults in `~/.config/update-all/config` (or `$XDG_CONFIG_HOME/update-all/config`), one option per line. The value is the rest of the line, so paths may contain spaces, and a leading `~/` is expanded. Blank lines and lines starting with `#` are ignored:

```
# ~/.config/update-all/config
--check-self-updaters
--greedy-mode off
--brewfile ~/Dotfiles/Brewfile
--notify
```

Options given on the command line are applied after the file, so they override it (e.g. `--greedy-mode all`). The file is only parsed, never executed. Use `--no-config` to ignore it; the log records which config file was used.

## Exit Codes

- `0`: finished; no update section failed (warnings and missing tools do not fail the run)
- `1`: a section ended with status `FAILED` or the log could not be created. This includes failed network lookups in the App Store section
- `2`: invalid command-line or config-file options
- `3`: another run is already in progress (lock held)

## Logging

All operations are logged to `~/Library/Logs/update-all/update-all_YYYY-MM-DD_HH-MM-SS.log`.

Runs starting in the same second can append a process ID to the filename. Logs older than 30 days are deleted at the start of update runs. Use `--keep-logs-days N` to change the retention, or `--keep-logs-days 0` to keep every log. `--help` and invalid options do not create a log file.

## Versioning & Releases

See [releases](https://github.com/ThalesMMS/macOS-app-updater/releases) and the [changelog](CHANGELOG.md). For maintainers:
- use **Semantic Versioning** tags (`vMAJOR.MINOR.PATCH`)
- stay on **`v0.x` prereleases / early releases** until the script has stronger release confidence
- use prerelease identifiers such as `v0.1.0-beta.1` or `v0.1.0-rc.1` for opt-in testing
- treat any tag that contains `-` as a GitHub **prerelease**
- attach source archives (`.tar.gz`, `.zip`) plus SHA256 sums to each tagged release

Before tagging, update [CHANGELOG.md](CHANGELOG.md) and follow [docs/release-checklist.md](docs/release-checklist.md).

## Security & Privacy

This script:
- Does not collect or transmit personal data
- Logs are stored locally in your user directory
- Network requests include package manager and optional tool queries and updates, the iTunes Lookup API (bundle IDs of installed App Store apps are sent to Apple to look up latest versions), and — with `--check-self-updaters` — the Sparkle appcast URLs declared by your installed apps

## Community Health

For a small utility repo, the goal is lightweight but clear collaboration:

- [Contributing guide](CONTRIBUTING.md)
- [Support and FAQ](SUPPORT.md)
- [Security policy](SECURITY.md)
- [Code of conduct](CODE_OF_CONDUCT.md)
- issue forms and pull request template under `.github/`

Please redact usernames, tokens, private paths, and other sensitive machine details before posting logs publicly.

## License

MIT License - see [LICENSE](LICENSE) file for details.
