# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versioning policy follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-14

### Added
- Live `--check-only` queries, `--exclude-casks`, `--skip-running`, `--no-major`, `--no-cleanup`, `--retry N`, `--version` and log-backed `--history`.
- Optional Bun, pnpm, mise, Fisher, VS Code extension and Oh My Zsh updates, plus MacPorts checks.
- Compact terminal results with `NO_COLOR` support, duration, item counts and per-item JSON with versions and failure details.
- Homebrew tap in the public repository and release downloads with SHA256 checksums.
- `mas`-independent App Store update detection: apps with an App Store receipt are compared against the iTunes Lookup API (with storefront-country detection and US fallback). Optional `--open-appstore` opens the App Store Updates page when outdated apps are found.
- Self-updater section (`--check-self-updaters`): detects Sparkle and Squirrel/Electron apps, checks Sparkle appcast feeds for newer stable versions, and reports apps that must be opened to update. `--open-self-updaters` launches outdated apps so their built-in updaters can run.
- Section filters `--only CSV` / `--skip CSV` (`brew,npm,mas,selfupdate,inventory`); unknown section names are rejected.
- `--json` machine-readable summary and `--notify` macOS notification on completion.
- `--greedy-mode latest|all|off` for cask upgrades.
- Lock file to prevent concurrent runs (with stale-lock recovery) and `caffeinate` to keep the Mac awake during a run.
- Warning when a cask about to be upgraded has its app currently running.
- `SELF-UPDATER` classification in the inventory (Sparkle/Squirrel apps).
- CI workflow: ShellCheck, the bats test suite on macOS with the system `/bin/bash` 3.2, and a `--dry-run --json` smoke test.
- bats-core test suite (`tests/`) with fixtures for appcast feeds, iTunes lookups, `npm outdated` and `softwareupdate` output. The script can now be sourced without side effects (everything runs from `main`).
- Initial release-prep scaffolding for future tagged releases.
- A maintainer release checklist with explicit gating criteria for the first stable release and manual packaging steps (source archives plus SHA256 checksums).
- Opt-in sections enabled with `--with CSV`: `macos` (check-only `softwareupdate --list`, with `--open-software-update`), `pipx` (`pipx upgrade-all`), `uv` (`uv tool upgrade --all`) and `rustup` (`rustup update`). Their statuses (and `macos_updates_available`) are included in the summary and `--json`.
- Optional config file `${XDG_CONFIG_HOME:-~/.config}/update-all/config` with default options (one per line; command-line options override it; `--no-config` ignores it).
- Log retention: logs older than 30 days are deleted at startup; `--keep-logs-days N` changes it (`0` keeps all).

### Changed
- Explicit `--only inventory` and `--only selfupdate` enable those sections. Filtered cask updates run by name and reject `--bundle` during upgrades.
- Any failed section now returns exit 1, including macOS checks. Log creation failures also return 1. Concurrent log filenames can include a process ID.
- The App Store section no longer requires `mas`; when `mas` is installed, `mas outdated` is still run as an informational cross-check only.
- Cask upgrades now default to `--greedy-latest` instead of `--greedy`: auto-updating casks are no longer reinstalled by brew (use `--greedy-mode all` to restore the old behavior).
- npm: only outdated globals are updated (from `npm outdated -g --json`), and packages installed with `npm link` are skipped instead of being replaced by the registry version.
- `--adopt-casks` uses `brew install --cask --adopt` instead of `--force`; when the existing app differs, the failure is logged with the explicit `--force` command.
- App Store lookups are batched (up to 50 bundle IDs per request, US fallback only for IDs missing from the local storefront) and parsed with `plutil`.
- Sparkle appcasts are parsed per item: items on a `sparkle:channel` (betas) and items whose `sparkle:minimumSystemVersion` is newer than the running macOS are ignored.
- `brew --prefix` is resolved once per run instead of several times per cask.
- With `--json`, logs and command output go to stderr so stdout carries only the JSON object.
- `--help` and invalid options no longer create an empty log file; parse errors are reported on stderr.

### Fixed
- Missing option values cannot consume `--dry-run`. Empty section filters are rejected.
- Failed Homebrew queries, failed npm self-updates, missing apps after repair and invalid App Store responses are reported as failures.
- Fixed inventory detection of symlinked cask apps.
- Inventory counters were computed in a pipeline subshell, so `--suggest-limit` was not enforced across directories and the unmanaged-app count was lost.
- Version comparisons treat trailing `.0` segments as insignificant (e.g. `26` == `26.0`), and prerelease appcast entries (beta/daily/nightly) no longer masquerade as the latest stable version.
- A value-taking option given without a value (e.g. `--only` as the last argument) looped forever; it now exits 2.
- A non-numeric `--suggest-limit` aborted the run with "unbound variable"; it is now rejected at parse time.
- The formulae step ran plain `brew upgrade`, which also upgrades casks before the running-app warning; it now runs `brew upgrade --formula`.
- An App Store app whose local version is empty or not comparable (e.g. `Build 5898`) was reported as outdated.
- Running-app detection passed app names to `pgrep` as a regex, so names with characters such as `+` or `(` could be missed.
- `--ensure-casks` logged commands comma-joined (`brew,install,--cask,...`).
