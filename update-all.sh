#!/usr/bin/env bash
# update-all.sh
#
# Scope (only):
#   1) Homebrew:
#        - brew update
#        - (optional) brew bundle (install missing items from a Brewfile)
#        - (optional) ensure specific casks are installed (and optionally "adopt" existing /Applications apps)
#        - upgrade formulae (brew upgrade --formula; plain "brew upgrade" also upgrades casks)
#        - upgrade casks (greedy mode configurable: latest|all|off)
#        - cleanup
#        - (optional) doctor
#   2) npm globals: update outdated top-level global packages to @latest (skips npm-linked ones)
#   3) App Store: check-only. Enumerates apps with a _MASReceipt and compares local
#      versions against the iTunes Lookup API (mas-independent; 'mas upgrade' is
#      unreliable on recent macOS). Optionally opens the App Store Updates page.
#   4) (optional) Self-updaters: detect Sparkle/Squirrel apps, check their appcast
#      feeds for newer versions, and report apps that must be opened to update.
#   5) (optional) Inventory /Applications and suggest matching brew casks for unmanaged apps
#   6) (opt-in, --with macos) macOS system updates: check-only 'softwareupdate --list'
#   7) Optional user-level managers and MacPorts checks (see --help).
#
# Design goals:
# - Works on macOS default /bin/bash (bash 3.2).
# - No sudo (to avoid repeated prompts and system-level side effects).
# - Robust logging to a timestamped logfile.
# - Continue on failures and report a clear summary at the end.
#
# The script can be sourced (e.g. by the bats tests in tests/) without side
# effects: everything that runs happens in main(), called at the bottom.

VERSION=0.1.0
START_SECONDS=$SECONDS
SCRIPT_NAME="$(basename "$0")"
START_TS="$(date '+%Y-%m-%d_%H-%M-%S')"
LOG_DIR="${HOME}/Library/Logs/update-all"
LOG_FILE="${LOG_DIR}/update-all_${START_TS}.log"

DRY_RUN=0
CHECK_ONLY=0
SHOW_HISTORY=0
RETRIES=0
EXCLUDE_CASKS=""
SKIP_RUNNING=0
NO_MAJOR=0
NO_CLEANUP=0
COMPACT=0
ITEMS=""
ITEM_LINES=""
UPDATED=0
PENDING=0
FAILED=0
SKIPPED=0
QUIET=0
RUN_BREW_DOCTOR=0
RUN_NPM_FUND=0

# New options
RUN_BREW_BUNDLE=0
BREWFILE_PATH=""
ENSURE_CASKS_CSV=""
ADOPT_CASKS=0
REPAIR_CASK_DRIFT=0
RUN_INVENTORY=0
RUN_SUGGEST_CASKS=0
SUGGEST_LIMIT=30
KEEP_LOGS_DAYS=30

# Cask greedy mode: latest (--greedy-latest), all (--greedy), off (no flag).
# Default 'latest': auto-updating casks (Chrome, etc.) update themselves and are
# covered by the self-updater check instead of being reinstalled by brew.
GREEDY_MODE="latest"
RUN_SELF_UPDATERS=0
OPEN_SELF_UPDATERS=0
OPEN_APPSTORE=0
ONLY_SECTIONS=""
SKIP_SECTIONS=""
WITH_SECTIONS=""
OPEN_SOFTWARE_UPDATE=0
JSON_OUTPUT=0
NOTIFY=0

STATUS_BREW="SKIPPED"
STATUS_BREW_BUNDLE="SKIPPED"
STATUS_BREW_DOCTOR="SKIPPED"
STATUS_NPM="SKIPPED"
STATUS_MAS="SKIPPED"
STATUS_SELFUPDATE="SKIPPED"
STATUS_INVENTORY="SKIPPED"
STATUS_MACOS="SKIPPED"
STATUS_PIPX="SKIPPED"
STATUS_UV="SKIPPED"
STATUS_RUSTUP="SKIPPED"
STATUS_BUN="SKIPPED"
STATUS_PNPM="SKIPPED"
STATUS_MISE="SKIPPED"
STATUS_FISH="SKIPPED"
STATUS_VSCODE="SKIPPED"
STATUS_OMZ="SKIPPED"
STATUS_MACPORTS="SKIPPED"

MAS_OUTDATED_COUNT=0
APPSTORE_STALE_LOOKUP_COUNT=0
SELF_OUTDATED_COUNT=0
SELF_UNKNOWN_COUNT=0
CASK_DRIFT_DETECTED=0
CASK_DRIFT_REPAIRED=0
CASK_DRIFT_FAILED=0
MACOS_UPDATES_COUNT=0

# Default options read from the config file (see load_config).
CONFIG_FILE=""
CONFIG_ARGS=()

# Filled once by main(); see brew_prefix.
BREW_PREFIX=""
# Running macOS version (sw_vers), filled by main(); used to skip appcast items
# that require a newer macOS.
MACOS_VERSION=""

ts() { date '+%Y-%m-%d %H:%M:%S'; }

log() {
  local msg="$*"
  printf "[%s] %s\n" "$(ts)" "$msg" >> "$LOG_FILE"
  if [[ "$QUIET" -eq 0 && "$COMPACT" -eq 0 ]]; then
    printf "%s\n" "$msg"
  fi
}

hr() { log "------------------------------------------------------------"; }

have_cmd() { command -v "$1" >/dev/null 2>&1; }

trim() {
  # Trim leading/trailing whitespace (bash 3.2 compatible)
  local s="$*"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf "%s" "$s"
}

# Discard partial output from failed attempts.
query() {
  local attempt=0 out rc
  while :; do
    if out="$("$@" 2>>"$LOG_FILE")"; then
      printf '%s' "$out"
      return 0
    else
      rc=$?
    fi
    [[ "$attempt" -lt "$RETRIES" ]] || return "$rc"
    attempt=$((attempt + 1))
    log "Retry $attempt/$RETRIES: $1 (exit $rc)" >&2
  done
}

run_cmd() {
  local desc="$1" rc attempt=0
  shift
  hr
  log "$desc"
  log "CMD: $*"
  if [[ "$DRY_RUN" = 1 ]]; then
    log "DRY-RUN: command not executed."
    return 0
  fi
  while :; do
    rc=0
    if [[ "$COMPACT" = 1 && "$QUIET" = 0 && -t 1 ]]; then printf '  %s…\n' "$desc"; fi
    if [[ "$QUIET" = 1 || "$COMPACT" = 1 ]]; then
      "$@" >>"$LOG_FILE" 2>&1 || rc=$?
    else
      "$@" 2>&1 | tee -a "$LOG_FILE" || rc="${PIPESTATUS[0]}"
    fi
    [[ "$rc" != 0 && "$attempt" -lt "$RETRIES" ]] || return "$rc"
    attempt=$((attempt + 1))
    log "Retry $attempt/$RETRIES: $desc (exit $rc)"
  done
}

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [options]

Core options:
  --dry-run                 Preview commands without applying updates
  --check-only              Query available updates without installing or opening apps
  --version                 Show script version
  --history                 Read retained summaries (supports --json)
  --retry N                 Retry failed commands N extra times (default: 0)
  --no-major                Skip npm packages whose latest version changes major
  --quiet                   Minimal console output (still logs to file)
  --doctor                  Run 'brew doctor' (off by default)
  --fund                    Run 'npm fund' at the end of npm section (off by default)
  --only CSV                Run only these sections ($ALL_SECTIONS)
  --skip CSV                Skip these sections (same names as --only)
  --with CSV                Also run these opt-in sections ($OPTIN_SECTIONS)
  --json                    Print a machine-readable JSON summary to stdout at the end
  --notify                  Show a macOS notification with the summary when finished
  --keep-logs-days N        Delete update-all logs older than N days (default: $KEEP_LOGS_DAYS; 0 keeps all)
  --no-config               Ignore the config file ($(config_file_path))

Homebrew coverage boosters:
  --exclude-casks CSV       Skip these casks during ensure, upgrade and repair
  --skip-running            Skip running cask apps and self-updater launches
  --no-cleanup              Skip brew cleanup and disable automatic cleanup
  --bundle                  If a Brewfile is found (or provided), run 'brew bundle' to install missing items
  --brewfile PATH           Explicit Brewfile path (used with --bundle)
  --ensure-casks CSV        Ensure these casks are installed (comma-separated), e.g. "dropbox,github,whatsapp"
  --adopt-casks             When ensuring casks, use 'brew install --cask --adopt' to take over identical existing apps
  --repair-cask-drift       Reinstall installed casks when Homebrew's version is newer than the actual .app bundle
  --greedy-mode MODE        Cask greedy mode: latest (default; --greedy-latest), all (--greedy), off

App Store / self-updaters:
  --open-appstore           If outdated App Store apps are found, open the App Store Updates page
  --check-self-updaters     Detect Sparkle/Squirrel self-updating apps and check their feeds for updates
  --open-self-updaters      Open outdated self-updating apps so their built-in updaters can run (implies --check-self-updaters)

macOS system updates (opt-in: --with macos):
  --open-software-update    If macOS updates are available, open System Settings > Software Update

Inventory / suggestions:
  --inventory               List apps in /Applications and ~/Applications and classify (MAS / brew-cask / self-updater / unmanaged)
  --suggest-casks           (Requires --inventory) For unmanaged apps, try 'brew search --cask' and suggest candidates
  --suggest-limit N         Max unmanaged apps to query for suggestions (default: $SUGGEST_LIMIT)

  -h, --help                Show help

Config file (optional; default options, one per line, e.g. "--greedy-mode off";
command-line options override it):
  $(config_file_path)

Log file:
  $LOG_FILE

Examples:
  ./$SCRIPT_NAME
  ./$SCRIPT_NAME --doctor --fund
  ./$SCRIPT_NAME --bundle
  ./$SCRIPT_NAME --bundle --brewfile ~/.Brewfile
  ./$SCRIPT_NAME --ensure-casks "dropbox,github,whatsapp" --adopt-casks
  ./$SCRIPT_NAME --inventory --suggest-casks
  ./$SCRIPT_NAME --check-self-updaters --open-appstore
  ./$SCRIPT_NAME --only brew,npm
  ./$SCRIPT_NAME --with macos
  ./$SCRIPT_NAME --with pipx,uv,rustup
  ./$SCRIPT_NAME --only brew,npm --check-only --json
  ./$SCRIPT_NAME --with bun,pnpm,mise,fish,vscode,omz,macports
EOF
}

config_file_path() {
  printf "%s/update-all/config" "${XDG_CONFIG_HOME:-$HOME/.config}"
}

load_config() {
  # Usage: load_config "$@" -- read default options from the config file into
  # CONFIG_ARGS, unless --no-config is among the arguments. Each non-blank line
  # that does not start with '#' is an option, optionally followed by its value
  # (the rest of the line, so values may contain spaces; a leading ~/ is
  # expanded). The file is parsed, never sourced.
  CONFIG_FILE=""
  CONFIG_ARGS=()
  local a
  for a in "$@"; do
    [[ "$a" == "--no-config" ]] && return 0
  done
  local file line opt val
  file="$(config_file_path)"
  [[ -f "$file" ]] || return 0
  CONFIG_FILE="$file"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(trim "$line")"
    [[ -z "$line" || "$line" == \#* ]] && continue
    opt="${line%%[[:space:]]*}"
    val="$(trim "${line#"$opt"}")"
    CONFIG_ARGS+=("$opt")
    if [[ -n "$val" ]]; then
      [[ "$val" == \~/* ]] && val="${HOME}/${val#\~/}"
      CONFIG_ARGS+=("$val")
    fi
  done < "$file"
}

OPTIN_SECTIONS="macos,pipx,uv,rustup,bun,pnpm,mise,fish,vscode,omz,macports"
ALL_SECTIONS="brew,npm,mas,selfupdate,inventory,$OPTIN_SECTIONS"

die_usage() {
  # The log file does not exist yet while parsing, so report on stderr.
  printf "%s\n" "$1" >&2
  usage >&2
  exit 2
}

require_value() {
  [[ -n "${2:-}" && "$2" != -* && "${2//[[:space:],]/}" != "" ]] || die_usage "Missing value for $1"
}

csv_has() {
  # Usage: csv_has <csv> <name>  (whitespace around entries is ignored)
  local csv=",${1//[[:space:]]/},"
  [[ "$csv" == *",${2},"* ]]
}

validate_sections() {
  # Usage: validate_sections <option> <csv> <valid csv>
  local opt="$1" valid="$3" s
  [[ -n "$2" ]] || return 0
  [[ "${2//[[:space:]]/}," != *,,* ]] || die_usage "Empty entry in $opt"
  local -a names
  IFS=, read -r -a names <<< "$2"
  for s in ${names[@]+"${names[@]}"}; do
    s="$(trim "$s")"
    [[ -n "$s" ]] || die_usage "Empty entry in $opt"
    csv_has "$valid" "$s" || die_usage "Unknown section '$s' in $opt (valid: $valid)"
  done
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) DRY_RUN=1; shift ;;
      --check-only) CHECK_ONLY=1; shift ;;
      --version) printf '%s\n' "$VERSION"; exit 0 ;;
      --history) SHOW_HISTORY=1; shift ;;
      --no-major) NO_MAJOR=1; shift ;;
      --skip-running) SKIP_RUNNING=1; shift ;;
      --no-cleanup) NO_CLEANUP=1; shift ;;
      --exclude-casks) require_value "$1" "${2:-}"; EXCLUDE_CASKS="$2"; shift 2 ;;
      --retry)
        require_value "$1" "${2:-}"
        [[ "$2" =~ ^[0-9]{1,3}$ ]] || die_usage "Invalid --retry: '$2' (expected 0-999)"
        RETRIES=$((10#$2))
        shift 2 ;;
      --quiet) QUIET=1; shift ;;
      --doctor) RUN_BREW_DOCTOR=1; shift ;;
      --fund) RUN_NPM_FUND=1; shift ;;

      --bundle) RUN_BREW_BUNDLE=1; shift ;;
      --brewfile) require_value "$1" "${2:-}"; BREWFILE_PATH="$2"; shift 2 ;;
      --ensure-casks) require_value "$1" "${2:-}"; ENSURE_CASKS_CSV="$2"; shift 2 ;;
      --adopt-casks) ADOPT_CASKS=1; shift ;;
      --repair-cask-drift) REPAIR_CASK_DRIFT=1; shift ;;

      --inventory) RUN_INVENTORY=1; shift ;;
      --suggest-casks) RUN_SUGGEST_CASKS=1; shift ;;
      --suggest-limit)
        require_value "$1" "${2:-}"
        case "$2" in
          ''|*[!0-9]*) die_usage "Invalid --suggest-limit: '$2' (expected a non-negative integer)" ;;
        esac
        SUGGEST_LIMIT=$((10#$2))
        shift 2 ;;

      --only) require_value "$1" "${2:-}"; ONLY_SECTIONS="$2"; shift 2 ;;
      --skip) require_value "$1" "${2:-}"; SKIP_SECTIONS="$2"; shift 2 ;;
      --with) require_value "$1" "${2:-}"; WITH_SECTIONS="$2"; shift 2 ;;
      --open-software-update) OPEN_SOFTWARE_UPDATE=1; shift ;;
      --json) JSON_OUTPUT=1; shift ;;
      --no-config) shift ;;  # handled by load_config
      --keep-logs-days)
        require_value "$1" "${2:-}"
        case "$2" in
          ''|*[!0-9]*) die_usage "Invalid --keep-logs-days: '$2' (expected a non-negative integer)" ;;
        esac
        KEEP_LOGS_DAYS=$((10#$2))
        shift 2 ;;
      --notify) NOTIFY=1; shift ;;
      --greedy-mode)
        require_value "$1" "${2:-}"
        GREEDY_MODE="$2"
        case "$GREEDY_MODE" in
          all|latest|off) ;;
          *) die_usage "Invalid --greedy-mode: '$GREEDY_MODE' (use: latest, all, off)" ;;
        esac
        shift 2 ;;
      --open-appstore) OPEN_APPSTORE=1; shift ;;
      --check-self-updaters) RUN_SELF_UPDATERS=1; shift ;;
      --open-self-updaters) RUN_SELF_UPDATERS=1; OPEN_SELF_UPDATERS=1; shift ;;

      -h|--help) usage; exit 0 ;;
      *) die_usage "Unknown option: $1" ;;
    esac
  done

  validate_sections --only "$ONLY_SECTIONS" "$ALL_SECTIONS"
  validate_sections --skip "$SKIP_SECTIONS" "$ALL_SECTIONS"
  validate_sections --with "$WITH_SECTIONS" "$OPTIN_SECTIONS"
  if csv_has "$ONLY_SECTIONS" inventory; then RUN_INVENTORY=1; fi
  if csv_has "$ONLY_SECTIONS" selfupdate; then RUN_SELF_UPDATERS=1; fi
  if [[ "$EXCLUDE_CASKS" == */* ]]; then die_usage "Use bare cask names in --exclude-casks"; fi
  if [[ "$RUN_BREW_BUNDLE" = 1 && ( -n "$EXCLUDE_CASKS" || "$SKIP_RUNNING" = 1 ) && "$CHECK_ONLY" = 0 ]]; then
    die_usage "--bundle cannot enforce --exclude-casks or --skip-running"
  fi
}

prune_old_logs() {
  [[ "$KEEP_LOGS_DAYS" -eq 0 ]] && return 0
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "DRY-RUN: would delete update-all logs older than $KEEP_LOGS_DAYS days in $LOG_DIR."
    return 0
  fi
  find "$LOG_DIR" -maxdepth 1 -type f -name 'update-all_*.log' -mtime +"$KEEP_LOGS_DAYS" -delete 2>/dev/null || true
}

########################################
# Lock file (prevent concurrent runs) + keep the Mac awake
########################################
LOCK_DIR="${TMPDIR:-/tmp}/update-all.lock"

acquire_lock() {
  if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    local old_pid
    old_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
      COMPACT=0 log "Another $SCRIPT_NAME run (pid $old_pid) is in progress. Exiting."
      exit 3
    fi
    log "Removing stale lock left by pid '${old_pid:-unknown}'."
    rm -rf "$LOCK_DIR"
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
      COMPACT=0 log "Could not acquire lock at $LOCK_DIR. Exiting."
      exit 3
    fi
  fi
  printf "%s" "$$" > "$LOCK_DIR/pid"
  trap 'rm -rf "$LOCK_DIR"' EXIT
}

########################################
# Shared helpers: sections, versions, bundle metadata
########################################
section_enabled() {
  # Usage: section_enabled <name from ALL_SECTIONS>
  local name="$1"
  if [[ -n "${ONLY_SECTIONS//[[:space:]]/}" ]]; then
    csv_has "$ONLY_SECTIONS" "$name" || csv_has "$WITH_SECTIONS" "$name" || return 1
  elif csv_has "$OPTIN_SECTIONS" "$name"; then
    csv_has "$WITH_SECTIONS" "$name" || return 1
  fi
  if [[ -n "${SKIP_SECTIONS//[[:space:]]/}" ]]; then
    csv_has "$SKIP_SECTIONS" "$name" && return 1
  fi
  return 0
}

ver_gt() {
  # Returns 0 if version $1 is strictly greater than $2.
  # Trailing .0 segments are insignificant (26 == 26.0).
  local a="$1" b="$2"
  while [[ "$a" == *.0 ]]; do a="${a%.0}"; done
  while [[ "$b" == *.0 ]]; do b="${b%.0}"; done
  [[ "$a" == "$b" ]] && return 1
  [[ "$(printf '%s\n%s\n' "$a" "$b" | sort -V | tail -n 1)" == "$a" ]]
}

ver_comparable() {
  # Both versions must start with a digit for sort -V to mean anything
  # (guards against formats like 'Build 5898' vs '2025.9.2').
  printf "%s" "$1" | grep -qE '^[0-9]' && printf "%s" "$2" | grep -qE '^[0-9]'
}

list_apps() {
  # Top-level .app bundles in /Applications and ~/Applications, sorted, one per line.
  find /Applications "${HOME}/Applications" -maxdepth 1 -type d -name "*.app" 2>/dev/null | sort
}

cask_latest_version_dir() {
  # Name of the most recently modified version dir in a Caskroom/<cask> dir
  # (the glob skips .metadata).
  local d latest=""
  for d in "$1"/*/; do
    [[ -d "$d" ]] || continue
    d="${d%/}"
    if [[ -z "$latest" || "$d" -nt "$latest" ]]; then
      latest="$d"
    fi
  done
  [[ -n "$latest" ]] && printf "%s" "${latest##*/}"
  return 0
}

regex_escape() {
  # Escape ERE metacharacters so a literal string can be used as a regex.
  printf "%s" "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'
}

app_is_running() {
  # Usage: app_is_running "Name.app" -- true if a process runs from that bundle.
  # pgrep -f takes a regex, so names like "Foo (Beta)+.app" must be escaped.
  pgrep -qf "$(regex_escape "$1/Contents/MacOS")" 2>/dev/null
}

get_bundle_id() {
  /usr/libexec/PlistBuddy -c "Print:CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null || true
}

appstore_country() {
  # Two-letter storefront country from the system locale; fallback 'us'.
  local locale region
  locale="$(defaults read -g AppleLocale 2>/dev/null || true)"
  region="${locale#*_}"
  region="${region%%@*}"
  if printf "%s" "$region" | grep -Eq '^[A-Za-z]{2}$'; then
    printf "%s" "$region" | tr '[:upper:]' '[:lower:]'
  else
    printf "us"
  fi
}

########################################
# Helpers: Brewfile discovery, brew outdated lists
########################################
detect_brewfile() {
  local f=""
  if [[ -n "${BREWFILE_PATH//[[:space:]]/}" ]]; then
    if [[ -f "$BREWFILE_PATH" ]]; then
      printf "%s" "$BREWFILE_PATH"
      return 0
    fi
    return 1
  fi

  # Common locations
  if [[ -f "${HOME}/.Brewfile" ]]; then f="${HOME}/.Brewfile"
  elif [[ -f "${HOME}/Brewfile" ]]; then f="${HOME}/Brewfile"
  elif [[ -f "${HOME}/.config/homebrew/Brewfile" ]]; then f="${HOME}/.config/homebrew/Brewfile"
  fi

  [[ -n "$f" ]] && printf "%s" "$f"
}

brew_greedy_args() {
  # Echo the greedy flag for the configured mode (empty for 'off').
  case "$GREEDY_MODE" in
    all) printf -- "--greedy" ;;
    latest) printf -- "--greedy-latest" ;;
    *) printf "" ;;
  esac
}

cask_receipt_path() {
  local cask="$1"
  local prefix
  prefix="$(brew_prefix)"
  [[ -z "${prefix//[[:space:]]/}" ]] && return 0
  printf "%s/Caskroom/%s/.metadata/INSTALL_RECEIPT.json" "$prefix" "$cask"
}

plist_raw() {
  # Usage: plist_raw key.path file
  plutil -extract "$1" raw -o - "$2" 2>/dev/null || true
}

cask_receipt_version() {
  local receipt="$1"
  [[ -f "$receipt" ]] || return 0
  plist_raw "source.version" "$receipt"
}

cask_receipt_app_names() {
  local receipt="$1"
  local count i app_count j app_name

  [[ -f "$receipt" ]] || return 0
  count="$(plist_raw "uninstall_artifacts" "$receipt")"
  case "$count" in
    ""|*[!0-9]*) return 0 ;;
  esac

  i=0
  while [[ "$i" -lt "$count" ]]; do
    if [[ "$(plutil -type "uninstall_artifacts.$i.app" "$receipt" 2>/dev/null || true)" == "array" ]]; then
      app_count="$(plist_raw "uninstall_artifacts.$i.app" "$receipt")"
      case "$app_count" in
        ""|*[!0-9]*) app_count=0 ;;
      esac
      j=0
      while [[ "$j" -lt "$app_count" ]]; do
        app_name="$(plist_raw "uninstall_artifacts.$i.app.$j" "$receipt")"
        [[ "$app_name" == *.app ]] && printf "%s\n" "$app_name"
        j=$((j + 1))
      done
    fi
    i=$((i + 1))
  done
}

cask_app_target() {
  local cask="$1" cask_ver="$2" app_name="$3"
  local prefix caskroom candidate target

  prefix="$(brew_prefix)"
  caskroom="$prefix/Caskroom"
  candidate="$caskroom/$cask/$cask_ver/$app_name"

  if [[ -L "$candidate" ]]; then
    target="$(readlink "$candidate" 2>/dev/null || true)"
    if [[ "$target" == /* && -d "$target" ]]; then
      printf "%s" "$target"
      return 0
    fi
  fi

  if [[ -d "/Applications/$app_name" ]]; then
    printf "%s" "/Applications/$app_name"
  elif [[ -d "${HOME}/Applications/$app_name" ]]; then
    printf "%s" "${HOME}/Applications/$app_name"
  elif [[ -d "$candidate" ]]; then
    printf "%s" "$candidate"
  fi
}

ver_drift_comparable() {
  local a="$1" b="$2" a_parts=1 b_parts=1 rest
  printf "%s" "$1" | grep -qE '^[0-9][0-9A-Za-z._+-]*$' \
    && printf "%s" "$2" | grep -qE '^[0-9][0-9A-Za-z._+-]*$' \
    || return 1

  rest="$a"
  while [[ "$rest" == *.* ]]; do
    a_parts=$((a_parts + 1))
    rest="${rest#*.}"
  done

  rest="$b"
  while [[ "$rest" == *.* ]]; do
    b_parts=$((b_parts + 1))
    rest="${rest#*.}"
  done

  [[ "$a_parts" -eq "$b_parts" ]]
}

cask_has_version_drift() {
  # During post-repair verification an unreadable or absent app is unresolved.
  local cask="$1" verify="${2:-0}"
  local receipt cask_ver app_names app_name app_path local_ver found

  receipt="$(cask_receipt_path "$cask")"
  cask_ver="$(cask_receipt_version "$receipt")"
  app_names="$(cask_receipt_app_names "$receipt")"
  if [[ -z "$cask_ver" || -z "$app_names" ]]; then
    [[ "$verify" = 1 ]]
    return
  fi

  found=0
  while IFS= read -r app_name; do
    [[ -z "$app_name" ]] && continue
    app_path="$(cask_app_target "$cask" "$cask_ver" "$app_name")"
    local_ver=""
    if [[ -d "$app_path" ]]; then local_ver="$(get_app_version "$app_path")"; fi
    if ! ver_drift_comparable "$cask_ver" "$local_ver"; then
      if [[ "$verify" = 1 ]]; then
        log "Homebrew: cannot verify $app_name after reinstall."
        return 0
      fi
      continue
    fi

    if ver_gt "$cask_ver" "$local_ver"; then
      log "Homebrew: CASK-DRIFT $cask app=$app_name cask=$cask_ver bundle=$local_ver path=$app_path"
      found=1
    fi
  done <<< "$app_names"

  [[ "$found" -eq 1 ]]
}

cask_has_running_app() {
  local cask="$1"
  local receipt cask_ver app_names app_name app_path app_base running

  receipt="$(cask_receipt_path "$cask")"
  cask_ver="$(cask_receipt_version "$receipt")"
  app_names="$(cask_receipt_app_names "$receipt")"
  if [[ -z "$app_names" ]]; then
    local dir ver
    dir="$(brew_prefix)/Caskroom/$cask"
    ver="$(cask_latest_version_dir "$dir")"
    if [[ -n "$ver" ]]; then
      app_names="$(find "$dir/$ver" -maxdepth 3 -name '*.app' -exec basename {} \; 2>/dev/null)"
    fi
  fi
  running=1

  while IFS= read -r app_name; do
    [[ -z "$app_name" ]] && continue
    app_path="$(cask_app_target "$cask" "$cask_ver" "$app_name")"
    app_base="$(basename "${app_path:-$app_name}")"
    if app_is_running "$app_base"; then
      COMPACT=0 log "Homebrew: WARNING: '$cask' app '$app_base' appears to be running."
      running=0
    fi
  done <<< "$app_names"

  return "$running"
}

restore_staged_cask_apps() {
  local staged="$1"
  local backup original

  while IFS='|' read -r backup original; do
    [[ -z "$backup" || -z "$original" ]] && continue
    if [[ -d "$backup" && ! -e "$original" ]]; then
      if mv "$backup" "$original" 2>/dev/null; then
        log "Homebrew: restored staged app '$original' after failed repair."
      else
        COMPACT=0 log "Homebrew: WARNING: could not restore staged app '$backup' to '$original'."
      fi
    elif [[ -d "$backup" ]]; then
      log "Homebrew: staged app remains at '$backup'."
    fi
  done <<< "$staged"
}

stage_unwritable_cask_apps() {
  local cask="$1"
  local receipt cask_ver app_names app_name app_path app_parent trash backup n staged

  receipt="$(cask_receipt_path "$cask")"
  cask_ver="$(cask_receipt_version "$receipt")"
  app_names="$(cask_receipt_app_names "$receipt")"
  staged=""

  while IFS= read -r app_name; do
    [[ -z "$app_name" ]] && continue
    app_path="$(cask_app_target "$cask" "$cask_ver" "$app_name")"
    [[ -z "$app_path" || ! -d "$app_path" ]] && continue
    if [[ ! -w "$app_path" ]]; then
      app_parent="$(dirname "$app_path")"
      if [[ ! -w "$app_parent" ]]; then
        COMPACT=0 log "Homebrew: WARNING: '$cask' app '$app_path' is not movable without sudo."
        restore_staged_cask_apps "$staged"
        return 1
      fi

      trash="${HOME}/.Trash"
      if ! mkdir -p "$trash" 2>/dev/null; then
        COMPACT=0 log "Homebrew: WARNING: '$cask' app '$trash' could not be created."
        restore_staged_cask_apps "$staged"
        return 1
      fi

      backup="$trash/${app_name}.update-all-backup-${START_TS}"
      n=1
      while [[ -e "$backup" ]]; do
        backup="$trash/${app_name}.update-all-backup-${START_TS}.$n"
        n=$((n + 1))
      done

      if mv "$app_path" "$backup" 2>/dev/null; then
        log "Homebrew: staged unwritable app '$app_path' at '$backup' before repair."
        staged="${staged}${backup}|${app_path}"$'\n'
      else
        COMPACT=0 log "Homebrew: WARNING: '$cask' app '$app_path' could not be moved without sudo."
        restore_staged_cask_apps "$staged"
        return 1
      fi
    fi
  done <<< "$app_names"

  STAGED_CASK_APP_BACKUPS="$staged"
  return 0
}

check_cask_drift() {
  if ! have_cmd plutil; then
    log "Homebrew: plutil not found; skipping cask drift check."
    return 0
  fi

  local casks cask any_unrepaired=0
  if ! casks="$(query brew list --cask)"; then
    record brew "brew list --cask" failed
    return 1
  fi
  if [[ -z "${casks//[[:space:]]/}" ]]; then
    log "Homebrew: no installed casks found for drift check."
    return 0
  fi

  hr
  log "Homebrew: checking installed cask app versions for drift"

  while IFS= read -r cask; do
    cask="$(trim "$cask")"
    [[ -z "$cask" ]] && continue

    if csv_has "$EXCLUDE_CASKS" "${cask##*/}"; then continue; fi
    if cask_has_version_drift "$cask"; then
      CASK_DRIFT_DETECTED=$((CASK_DRIFT_DETECTED + 1))

      if [[ "$REPAIR_CASK_DRIFT" -ne 1 || "$CHECK_ONLY" = 1 ]]; then
        record drift "$cask" pending "" "" "repair available"
        log "Homebrew: CASK-DRIFT repair available for '$cask'; rerun with --repair-cask-drift to reinstall this cask."
        any_unrepaired=1
        continue
      fi

      if cask_has_running_app "$cask"; then
        record drift "$cask" skipped "" "" running
        any_unrepaired=1
        continue
      fi

      if [[ "$DRY_RUN" -eq 1 ]]; then
        record drift "$cask" pending "" "" repair
        log "Homebrew: DRY-RUN: would repair cask drift with: brew reinstall --cask --force --no-ask $cask"
        any_unrepaired=1
        continue
      fi

      STAGED_CASK_APP_BACKUPS=""
      if stage_unwritable_cask_apps "$cask" &&
          run_cmd "Homebrew: repair cask drift for '$cask'" brew reinstall --cask --force --no-ask "$cask" &&
          ! cask_has_version_drift "$cask" 1; then
        record drift "$cask" updated "" "" repaired
        CASK_DRIFT_REPAIRED=$((CASK_DRIFT_REPAIRED + 1))
      else
        record drift "$cask" failed "" "" "repair failed"
        CASK_DRIFT_FAILED=$((CASK_DRIFT_FAILED + 1))
        any_unrepaired=1
      fi
      restore_staged_cask_apps "$STAGED_CASK_APP_BACKUPS"
    fi
  done <<< "$casks"

  log "Homebrew: cask drift detected=$CASK_DRIFT_DETECTED repaired=$CASK_DRIFT_REPAIRED failed=$CASK_DRIFT_FAILED"
  return "$any_unrepaired"
}

########################################
# 1) Homebrew
########################################
brew_bundle_step() {
  if [[ "$RUN_BREW_BUNDLE" -ne 1 ]]; then
    STATUS_BREW_BUNDLE="SKIPPED"
    return 0
  fi

  local brewfile
  brewfile="$(detect_brewfile || true)"
  if [[ -z "${brewfile//[[:space:]]/}" ]]; then
    log "Homebrew: --bundle enabled but no Brewfile found. (Use --brewfile PATH)"
    STATUS_BREW_BUNDLE="SKIPPED"
    return 0
  fi

  # Prefer --no-upgrade if supported; we'll run upgrades explicitly afterward.
  local no_upg=0
  if brew bundle --help 2>/dev/null | grep -q -- "--no-upgrade"; then
    no_upg=1
  fi

  if [[ "$no_upg" -eq 1 ]]; then
    if run_cmd "Homebrew: brew bundle --file '$brewfile' --no-upgrade (install missing items)" brew bundle --file "$brewfile" --no-upgrade; then
      STATUS_BREW_BUNDLE="OK"
    else
      STATUS_BREW_BUNDLE="WARN"
    fi
  else
    if run_cmd "Homebrew: brew bundle --file '$brewfile' (install missing items)" brew bundle --file "$brewfile"; then
      STATUS_BREW_BUNDLE="OK"
    else
      STATUS_BREW_BUNDLE="WARN"
    fi
  fi
}

brew_ensure_casks_step() {
  local csv="${ENSURE_CASKS_CSV:-}"
  csv="$(trim "$csv")"
  if [[ -z "${csv//[[:space:]]/}" ]]; then
    return 0
  fi

  local -a casks
  IFS=, read -r -a casks <<< "$csv"

  local cask
  for cask in "${casks[@]}"; do
    cask="$(trim "$cask")"
    [[ -z "$cask" ]] && continue

    if csv_has "$EXCLUDE_CASKS" "${cask##*/}"; then
      log "Homebrew: not ensuring excluded cask '$cask'."
      continue
    fi
    # If already installed, nothing to do.
    if brew list --cask "$cask" >/dev/null 2>&1; then
      log "Homebrew: ensure cask '$cask' -> already installed"
      continue
    fi

    if [[ "$CHECK_ONLY" = 1 ]]; then
      record cask "$cask" pending "" "" missing
      continue
    fi
    if [[ "$SKIP_RUNNING" = 1 ]] && cask_has_running_app "${cask##*/}"; then
      record cask "$cask" skipped "" "" running
      continue
    fi
    local -a adopt=()
    if [[ "$ADOPT_CASKS" = 1 ]]; then adopt=(--adopt); fi
    if run_cmd "Homebrew: ensure cask '$cask'" brew install --cask ${adopt[@]+"${adopt[@]}"} "$cask"; then
      record cask "$cask" updated "" "" install
    else
      record cask "$cask" failed "" "" install
      if [[ "$ADOPT_CASKS" = 1 ]]; then
        COMPACT=0 log "Homebrew: To overwrite the existing app instead, run: brew install --cask --force $cask"
      else
        log "Homebrew: If the app already exists in /Applications, rerun with --adopt-casks to adopt it."
      fi
    fi
  done
}

brew_upgrade_group() {
  local kind="$1" flag list line name before after reason i bulk=0 rc=0
  local args=("--$kind") names=() old=() new=()
  if [[ "$kind" = cask ]]; then
    flag="$(brew_greedy_args)"
    if [[ -n "$flag" ]]; then args+=("$flag"); fi
  fi
  if ! list="$(query brew outdated "${args[@]}" --verbose)"; then
    record "$kind" "brew outdated" failed
    return 1
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    name="${line%% *}"
    before="" after="" reason=""
    # brew outdated --verbose uses '<' for formulae and '!=' for casks.
    if [[ "$line" == *" ("*") "* ]]; then
      before="${line#* (}"
      before="${before%%)*}"
      after="${line#*) }"
      after="${after#* }"
      after="${after%% \[pinned*}"
    fi
    if [[ "$line" == *" [pinned"* ]]; then
      reason=pinned
    elif [[ "$kind" = cask ]]; then
      if csv_has "$EXCLUDE_CASKS" "${name##*/}"; then
        reason=excluded
      elif cask_has_running_app "${name##*/}" && [[ "$SKIP_RUNNING" = 1 ]]; then
        reason=running
      fi
    fi
    if [[ -n "$reason" ]]; then
      record "$kind" "$name" skipped "$before" "$after" "$reason"
    elif [[ "$CHECK_ONLY" = 1 ]]; then
      record "$kind" "$name" pending "$before" "$after"
    else
      names+=("$name")
      old+=("$before")
      new+=("$after")
    fi
  done <<< "$list"

  if [[ "$CHECK_ONLY" = 1 ]]; then return 0; fi
  # Never run an unrestricted cask upgrade with filters, even for an empty list.
  if [[ "$kind" = formula || ( -z "$EXCLUDE_CASKS" && "$SKIP_RUNNING" = 0 ) ]]; then
    if run_cmd "Homebrew: upgrade $kind (bulk)" brew upgrade "${args[@]}"; then
      bulk=1
    elif [[ "${#names[@]}" = 0 ]]; then
      record "$kind" "brew upgrade" failed
      return 1
    else
      log "Homebrew: bulk upgrade failed; retrying individually."
    fi
  fi
  for ((i=0; i<${#names[@]}; i++)); do
    name="${names[i]}"
    if [[ "$bulk" = 1 ]] || run_cmd "Homebrew: upgrade $name" brew upgrade "${args[@]}" "$name"; then
      record "$kind" "$name" updated "${old[i]}" "${new[i]}"
    else
      record "$kind" "$name" failed "${old[i]}" "${new[i]}"
      rc=1
    fi
  done
  return "$rc"
}

update_brew() {
  if ! have_cmd brew; then
    log "Homebrew not found (brew). Skipping."
    STATUS_BREW="MISSING"
    return 0
  fi
  local failed_before="$FAILED"
  STATUS_BREW=OK
  if [[ "$CHECK_ONLY" = 0 ]]; then
    run_cmd "Homebrew: brew update" brew update || record brew "brew update" failed
    brew_bundle_step
    if [[ "$STATUS_BREW_BUNDLE" = WARN ]]; then record brew "brew bundle" failed; fi
  fi
  brew_ensure_casks_step
  brew_upgrade_group formula || STATUS_BREW=FAILED
  brew_upgrade_group cask || STATUS_BREW=FAILED
  if ! check_cask_drift && [[ "$STATUS_BREW" = OK ]]; then STATUS_BREW=WARN; fi
  if [[ "$CHECK_ONLY" = 0 && "$NO_CLEANUP" = 0 ]]; then
    run_cmd "Homebrew: brew cleanup" brew cleanup || record brew "brew cleanup" failed
  fi
  if [[ "$RUN_BREW_DOCTOR" = 1 && "$CHECK_ONLY" = 0 ]]; then
    if run_cmd "Homebrew: brew doctor" brew doctor; then
      STATUS_BREW_DOCTOR=OK
    else
      STATUS_BREW_DOCTOR=WARN
    fi
  fi
  if [[ "$FAILED" -gt "$failed_before" ]]; then STATUS_BREW=FAILED; fi
}

########################################
# 2) npm globals (update outdated top-level globals to @latest)
########################################
npm_outdated_globals() {
  # Print "name<TAB>current<TAB>latest" for each outdated top-level global.
  # Exit 1 with valid package data means updates are available.
  local json rc=0
  json="$(npm outdated -g --json 2>>"$LOG_FILE")" || rc=$?
  [[ "$rc" -le 1 && -n "$json" ]] || return 1
  printf "%s" "$json" | node -e '
    const data=JSON.parse(require("fs").readFileSync(0,"utf8"));
    if (!data || Array.isArray(data) || typeof data!=="object" || data.error) process.exit(2);
    Object.keys(data).sort().forEach(n => {
      const i=data[n] || {};
      if (i.current && i.latest && i.current !== i.latest) console.log(n+"\t"+i.current+"\t"+i.latest);
    });
  ' 2>>"$LOG_FILE"
}

update_npm_globals() {
  if ! have_cmd npm || ! have_cmd node; then
    log "npm or node not found. Skipping."
    STATUS_NPM="MISSING"
    return 0
  fi

  local outdated
  if ! outdated="$(query npm_outdated_globals)"; then
    record npm "npm outdated" failed
    STATUS_NPM="FAILED"
    return 0
  fi

  local root
  if [[ -n "$outdated" ]] && { ! root="$(query npm root -g)" || [[ -z "$root" ]]; }; then
    record npm "npm root" failed "" "" "cannot check linked packages"
    STATUS_NPM=FAILED
    return 0
  fi

  local pkgs=() names=() old=() new=()
  local pkg current latest spec i bulk=0
  STATUS_NPM=OK
  while IFS=$'\t' read -r pkg current latest; do
    [[ -n "$pkg" ]] || continue
    case "$pkg" in npx|corepack) continue ;; esac
    if [[ -L "$root/$pkg" ]]; then
      log "npm: skipping linked package '$pkg'"
      record npm "$pkg" skipped "$current" "$latest" linked
      continue
    fi
    spec="$pkg@latest"
    if [[ "$NO_MAJOR" = 1 ]]; then
      if [[ "${current%%.*}" != "${latest%%.*}" || ! "$latest" =~ ^[0-9]+\. ]]; then
        record npm "$pkg" skipped "$current" "$latest" major
        continue
      fi
      spec="$pkg@$latest"
    fi
    if [[ "$CHECK_ONLY" = 1 ]]; then
      record npm "$pkg" pending "$current" "$latest"
    elif [[ "$pkg" = npm ]]; then
      if run_cmd "npm: update npm itself" npm install -g "$spec"; then
        record npm npm updated "$current" "$latest"
      else
        record npm npm failed "$current" "$latest"
        STATUS_NPM=FAILED
      fi
    else
      names+=("$pkg")
      pkgs+=("$spec")
      old+=("$current")
      new+=("$latest")
    fi
  done <<< "$outdated"

  if [[ "${#pkgs[@]}" -gt 1 ]] && run_cmd "npm: install outdated globals" npm install -g "${pkgs[@]}"; then
    bulk=1
  fi
  for ((i=0; i<${#pkgs[@]}; i++)); do
    if [[ "$bulk" = 1 ]] || run_cmd "npm: install ${pkgs[i]}" npm install -g "${pkgs[i]}"; then
      record npm "${names[i]}" updated "${old[i]}" "${new[i]}"
    else
      record npm "${names[i]}" failed "${old[i]}" "${new[i]}"
      STATUS_NPM=FAILED
    fi
  done

  if [[ "$RUN_NPM_FUND" -eq 1 && "$CHECK_ONLY" = 0 ]]; then
    run_cmd "npm: npm fund (diagnostic)" npm fund || true
  fi
}

########################################
# 3) App Store (check-only; mas-independent)
########################################
list_mas_apps() {
  # Newline-separated paths of apps with an App Store receipt.
  local app
  while IFS= read -r app; do
    [[ -d "$app/Contents/_MASReceipt" ]] && printf "%s\n" "$app"
  done < <(list_apps)
}

itunes_lookup() {
  # $1 = comma-separated bundle ids, $2 = storefront country.
  # Prints "bundleId<TAB>version" for each app found.
  local json tmp count i bid ver
  json="$(query curl -fsS --max-time 30 "https://itunes.apple.com/lookup?bundleId=${1}&country=${2}")" || return 1
  [[ -n "$json" ]] || return 1
  tmp="$(mktemp "${TMPDIR:-/tmp}/update-all-itunes.XXXXXX")" || return 1
  printf "%s" "$json" > "$tmp"
  # plutil reads JSON, which is sturdier than matching keys with sed.
  count="$(plist_raw resultCount "$tmp")"
  case "$count" in
    ""|*[!0-9]*) rm -f "$tmp"; return 1 ;;
  esac
  if [[ "$(plist_raw results "$tmp")" != "$count" ]]; then rm -f "$tmp"; return 1; fi
  i=0
  while [[ "$i" -lt "$count" ]]; do
    bid="$(plist_raw "results.$i.bundleId" "$tmp")"
    ver="$(plist_raw "results.$i.version" "$tmp")"
    if [[ -z "$bid" || -z "$ver" ]]; then rm -f "$tmp"; return 1; fi
    printf "%s\t%s\n" "$bid" "$ver"
    i=$((i + 1))
  done
  rm -f "$tmp"
}

itunes_lookup_chunked() {
  # $1 = newline-separated bundle ids, $2 = storefront country.
  # The lookup API accepts many comma-separated ids per request; use chunks of 50.
  local id csv="" n=0
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    csv="${csv:+$csv,}$id"
    n=$((n + 1))
    if [[ "$n" -eq 50 ]]; then
      itunes_lookup "$csv" "$2" || return 1
      sleep 0.3  # be polite to the lookup API
      csv=""
      n=0
    fi
  done <<< "$1"
  if [[ -n "$csv" ]]; then itunes_lookup "$csv" "$2" || return 1; fi
  return 0
}

tsv_lookup() {
  # $1 = "key<TAB>value" lines, $2 = key (case-insensitive). Prints the value.
  printf "%s\n" "$1" | awk -F'\t' -v k="$2" 'tolower($1) == tolower(k) { print $2; exit }'
}

itunes_latest_versions() {
  # $1 = newline-separated bundle ids, $2 = storefront country.
  # Prints "bundleId<TAB>version"; ids missing from the storefront are retried in 'us'.
  local found missing="" id
  found="$(itunes_lookup_chunked "$1" "$2")" || return 1
  if [[ "$2" != "us" ]]; then
    while IFS= read -r id; do
      [[ -z "$id" ]] && continue
      [[ -z "$(tsv_lookup "$found" "$id")" ]] && missing="${missing}${id}"$'\n'
    done <<< "$1"
    if [[ -n "$missing" ]]; then
      found="${found}"$'\n'"$(itunes_lookup_chunked "$missing" us)" || return 1
    fi
  fi
  printf "%s\n" "$found"
}

update_mas() {
  # 'mas upgrade'/'mas outdated' are unreliable on recent macOS (Apple removed the
  # private hooks mas relied on), so the primary check compares local receipts
  # against the iTunes Lookup API. Check-only: installs still go through App Store.
  hr
  log "App Store: checking installed apps against the iTunes Lookup API"

  local mas_apps
  mas_apps="$(list_mas_apps)"
  if [[ -z "${mas_apps//[[:space:]]/}" ]]; then
    log "App Store: no apps with an App Store receipt found."
    STATUS_MAS="OK"
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    local n
    n="$(printf "%s\n" "$mas_apps" | grep -c . || true)"
    log "App Store: DRY-RUN: would check $n apps via the iTunes Lookup API."
    STATUS_MAS="OK"
    return 0
  fi

  local country
  country="$(appstore_country)"
  log "App Store: storefront country: $country"

  local app name bid local_ver remote_ver ids="" latest
  while IFS= read -r app; do
    [[ -z "$app" ]] && continue
    bid="$(get_bundle_id "$app")"
    [[ -n "$bid" ]] && ids="${ids}${bid}"$'\n'
  done <<< "$mas_apps"
  if ! latest="$(itunes_latest_versions "$ids" "$country")"; then
    log "App Store: lookup failed (network error or invalid response)."
    STATUS_MAS="FAILED"
    record app_store "iTunes Lookup" failed "" "" "lookup failed"
    return 0
  fi

  local checked=0 outdated=0 notfound=0 stale_lookup=0 not_comparable=0
  while IFS= read -r app; do
    [[ -z "$app" ]] && continue
    name="$(basename "$app")"
    name="${name%.app}"
    bid="$(get_bundle_id "$app")"
    local_ver="$(get_app_version "$app")"
    [[ -z "$bid" ]] && continue

    remote_ver="$(tsv_lookup "$latest" "$bid")"
    checked=$((checked + 1))
    if [[ -z "$remote_ver" ]]; then
      log "App Store: ?          $name ($bid) local=$local_ver — not found in storefront (delisted or region-locked)"
      record app_store "$name" unknown "$local_ver" "" "not found"
      notfound=$((notfound + 1))
    elif ! ver_comparable "$remote_ver" "$local_ver"; then
      log "App Store: ?          $name local=${local_ver:-?} lookup=$remote_ver — version formats not comparable; check the App Store."
      record app_store "$name" unknown "$local_ver" "$remote_ver" "incomparable"
      not_comparable=$((not_comparable + 1))
    elif ver_gt "$remote_ver" "$local_ver"; then
      log "App Store: OUTDATED   $name local=$local_ver latest=$remote_ver"
      record app_store "$name" pending "$local_ver" "$remote_ver"
      outdated=$((outdated + 1))
    elif ver_gt "$local_ver" "$remote_ver"; then
      log "App Store: STALE-LOOKUP $name local=$local_ver lookup=$remote_ver — iTunes Lookup is behind the installed version"
      record app_store "$name" unknown "$local_ver" "$remote_ver" "stale lookup"
      stale_lookup=$((stale_lookup + 1))
    else
      log "App Store: up-to-date $name ($local_ver)"
    fi
  done <<< "$mas_apps"

  MAS_OUTDATED_COUNT="$outdated"
  APPSTORE_STALE_LOOKUP_COUNT="$stale_lookup"
  log "App Store: $checked checked, $outdated outdated, $notfound not found, $stale_lookup stale lookup, $not_comparable not comparable."

  local auto_upd
  auto_upd="$(defaults read com.apple.commerce AutoUpdate 2>/dev/null || true)"
  if [[ "$auto_upd" != "1" ]]; then
    log "App Store: automatic updates appear to be OFF (App Store > Settings > Automatic Updates)."
  fi

  if [[ "$outdated" -gt 0 ]]; then
    if [[ "$OPEN_APPSTORE" -eq 1 && "$CHECK_ONLY" = 0 ]]; then
      run_cmd "App Store: opening the Updates page" open "macappstore://showUpdatesPage" || true
    else
      log "App Store: to install updates, rerun with --open-appstore or run: open 'macappstore://showUpdatesPage'"
    fi
  fi

  # Cross-check with mas when present (informational only; do not install with it).
  if [[ "$CHECK_ONLY" = 0 ]] && have_cmd mas; then
    run_cmd "mas: outdated (cross-check; may be unreliable on recent macOS)" mas outdated || true
  fi

  if [[ "$checked" -gt 0 && "$checked" -eq "$notfound" ]]; then
    STATUS_MAS="WARN"
  elif [[ "$stale_lookup" -gt 0 ]]; then
    STATUS_MAS="WARN"
  else
    STATUS_MAS="OK"
  fi
}

########################################
# 4) Self-updating apps (Sparkle/Squirrel; optional)
########################################
sparkle_feed_url() {
  # $1 = app path, $2 = bundle id. Feed may be in Info.plist or set at runtime in defaults.
  local feed
  feed="$(/usr/libexec/PlistBuddy -c "Print:SUFeedURL" "$1/Contents/Info.plist" 2>/dev/null || true)"
  if [[ -z "${feed//[[:space:]]/}" && -n "$2" ]]; then
    feed="$(defaults read "$2" SUFeedURL 2>/dev/null || true)"
  fi
  printf "%s" "$(trim "$feed")"
}

appcast_items() {
  # Read a Sparkle appcast on stdin and print "shortVersionString|version" for
  # each <item> that is on the default channel (no sparkle:channel, i.e. not a
  # beta) and whose sparkle:minimumSystemVersion is not newer than $1 (the
  # running macOS; empty = don't filter). Fields come from <sparkle:NAME>
  # elements or sparkle:NAME="" attributes.
  awk -v macos="$1" '
    function grab(s, name,   n, v) {
      n = length(name)
      v = ""
      if (match(s, "<sparkle:" name ">[^<]*<"))
        v = substr(s, RSTART + n + 10, RLENGTH - n - 11)
      else if (match(s, "sparkle:" name "=\"[^\"]*\""))
        v = substr(s, RSTART + n + 10, RLENGTH - n - 11)
      gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", v)
      return v
    }
    function newer(a, b,   x, y, i, n, m) {
      # 1 if dotted numeric version a > b; non-numeric versions never compare newer.
      if (a !~ /^[0-9]+(\.[0-9]+)*$/ || b !~ /^[0-9]+(\.[0-9]+)*$/) return 0
      n = split(a, x, "."); m = split(b, y, ".")
      for (i = 1; i <= (n > m ? n : m); i++) {
        if (x[i] + 0 > y[i] + 0) return 1
        if (x[i] + 0 < y[i] + 0) return 0
      }
      return 0
    }
    function emit(it) {
      sub(/<\/item>.*/, "", it)
      if (grab(it, "channel") != "") return
      if (macos != "" && newer(grab(it, "minimumSystemVersion"), macos)) return
      printf "%s|%s\n", grab(it, "shortVersionString"), grab(it, "version")
    }
    # Buffer one item at a time (feeds can be large); a line may hold several items.
    {
      n = split($0, parts, "<item[ >]")
      if (started) cur = cur " " parts[1]
      for (i = 2; i <= n; i++) {
        if (started) emit(cur)
        cur = parts[i]
        started = 1
      }
    }
    END { if (started) emit(cur) }'
}

appcast_latest_version() {
  # Fetch a Sparkle appcast and print the highest sparkle:shortVersionString
  # (fallback: sparkle:version) among the items appcast_items keeps.
  # Entries are not guaranteed newest-first.
  local xml short build shorts="" builds="" versions
  xml="$(query curl -fsSL --max-time 15 "$1" || true)"
  [[ -z "$xml" ]] && return 0

  while IFS='|' read -r short build; do
    [[ -n "$short" ]] && shorts="${shorts}${short}"$'\n'
    [[ -n "$build" ]] && builds="${builds}${build}"$'\n'
  done < <(printf "%s\n" "$xml" | appcast_items "$MACOS_VERSION")

  versions="$shorts"
  [[ -z "${versions//[[:space:]]/}" ]] && versions="$builds"
  [[ -z "${versions//[[:space:]]/}" ]] && return 0

  # Prefer stable-looking versions: drop prerelease markers and entries with
  # whitespace, unless that would leave nothing.
  local stable
  stable="$(printf "%s" "$versions" \
    | grep -ivE 'beta|alpha|daily|nightly|preview|-rc' \
    | grep -vE '[[:space:]]' \
    || true)"
  [[ -n "${stable//[[:space:]]/}" ]] && versions="$stable"

  printf "%s" "$versions" | sort -V | tail -n 1
}

check_self_updaters() {
  if [[ "$RUN_SELF_UPDATERS" -ne 1 ]]; then
    STATUS_SELFUPDATE="SKIPPED"
    return 0
  fi

  hr
  log "Self-updaters: scanning /Applications and ~/Applications for Sparkle/Squirrel apps"

  local app name bid local_ver feed remote_ver kind
  local checked=0 outdated=0 unknown=0
  local outdated_apps=""

  while IFS= read -r app; do
    kind=""
    [[ -d "$app/Contents/Frameworks/Sparkle.framework" ]] && kind="sparkle"
    [[ -z "$kind" && -d "$app/Contents/Frameworks/Squirrel.framework" ]] && kind="squirrel"
    [[ -z "$kind" ]] && continue
    # MAS builds update through the App Store, not their bundled updater.
    [[ -d "$app/Contents/_MASReceipt" ]] && continue

    name="$(basename "$app")"
    name="${name%.app}"
    bid="$(get_bundle_id "$app")"
    local_ver="$(get_app_version "$app")"
    [[ -z "$local_ver" ]] && local_ver="?"

    if [[ "$kind" == "squirrel" ]]; then
      log "Self-updaters: UNKNOWN    $name ($local_ver) — Squirrel/Electron updater; open the app to update."
      record selfupdate "$name" unknown "$local_ver" "" "open to check"
      unknown=$((unknown + 1))
      continue
    fi

    feed="$(sparkle_feed_url "$app" "$bid")"
    if [[ -z "$feed" ]]; then
      log "Self-updaters: UNKNOWN    $name ($local_ver) — no discoverable Sparkle feed; open the app to update."
      record selfupdate "$name" unknown "$local_ver" "" "open to check"
      unknown=$((unknown + 1))
      continue
    fi

    if [[ "$DRY_RUN" -eq 1 ]]; then
      log "Self-updaters: DRY-RUN: would check '$name' against feed: $feed"
      continue
    fi

    remote_ver="$(appcast_latest_version "$feed")"
    checked=$((checked + 1))
    if [[ -z "$remote_ver" ]]; then
      log "Self-updaters: ?          $name ($local_ver) — could not read appcast: $feed"
      record selfupdate "$name" unknown "$local_ver" "" "unreadable feed"
      unknown=$((unknown + 1))
    elif ! ver_comparable "$remote_ver" "$local_ver"; then
      log "Self-updaters: ?          $name local=$local_ver feed=$remote_ver — version formats not comparable; open the app to check."
      record selfupdate "$name" unknown "$local_ver" "" "open to check"
      unknown=$((unknown + 1))
    elif ver_gt "$remote_ver" "$local_ver"; then
      log "Self-updaters: OUTDATED   $name local=$local_ver latest=$remote_ver — open the app to update."
      outdated=$((outdated + 1))
      record selfupdate "$name" pending "$local_ver" "$remote_ver"
      outdated_apps="${outdated_apps}${app}"$'\n'
    else
      log "Self-updaters: up-to-date $name ($local_ver)"
    fi
  done < <(list_apps)

  SELF_OUTDATED_COUNT="$outdated"
  SELF_UNKNOWN_COUNT="$unknown"
  log "Self-updaters: $checked checked, $outdated outdated, $unknown need the app opened to check/update."

  if [[ "$OPEN_SELF_UPDATERS" -eq 1 && "$CHECK_ONLY" = 0 && "$DRY_RUN" -eq 0 && -n "${outdated_apps//[[:space:]]/}" ]]; then
    while IFS= read -r app; do
      [[ -z "$app" ]] && continue
      if [[ "$SKIP_RUNNING" = 1 ]] && app_is_running "${app##*/}"; then continue; fi
      run_cmd "Self-updaters: opening $(basename "$app") so its updater can run" open "$app" || true
    done <<< "$outdated_apps"
  fi

  STATUS_SELFUPDATE="OK"
}

########################################
# 5) Inventory /Applications (optional)
########################################
get_app_version() {
  # Best effort: CFBundleShortVersionString or CFBundleVersion
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  local v=""

  if [[ -f "$plist" ]]; then
    v=$(/usr/libexec/PlistBuddy -c "Print:CFBundleShortVersionString" "$plist" 2>/dev/null || true)
    v="$(trim "$v")"
    if [[ -z "$v" ]]; then
      v=$(/usr/libexec/PlistBuddy -c "Print:CFBundleVersion" "$plist" 2>/dev/null || true)
      v="$(trim "$v")"
    fi
  fi
  printf "%s" "$v"
}

brew_prefix() {
  # Callers use $(brew_prefix), i.e. a subshell, so the value is cached in
  # BREW_PREFIX by main() rather than here.
  if [[ -n "$BREW_PREFIX" ]]; then
    printf "%s" "$BREW_PREFIX"
  else
    brew --prefix 2>/dev/null || true
  fi
}

build_brew_cask_appnames() {
  # Build a newline-separated set of app base names installed via brew casks by scanning Caskroom.
  # This is heuristic but works well for most .app-based casks.
  local prefix
  prefix="$(brew_prefix)"
  if [[ -z "${prefix//[[:space:]]/}" ]]; then
    return 0
  fi

  local caskroom="$prefix/Caskroom"
  [[ -d "$caskroom" ]] || return 0

  local casks
  casks="$(brew list --cask 2>/dev/null || true)"
  [[ -z "${casks//[[:space:]]/}" ]] && return 0

  local c
  while IFS= read -r c; do
    c="$(trim "$c")"
    [[ -z "$c" ]] && continue
    local cdir="$caskroom/$c"
    [[ -d "$cdir" ]] || continue

    local ver
    ver="$(cask_latest_version_dir "$cdir")"
    [[ -z "$ver" ]] && continue

    # Caskroom commonly links to bundles in /Applications.
    find "$cdir/$ver" -maxdepth 3 \( -type d -o -type l \) -name "*.app" 2>/dev/null \
      | while IFS= read -r ap; do
          local bn
          bn="$(basename "$ap")"
          bn="${bn%.app}"
          [[ -n "$bn" ]] && printf "%s\n" "$bn"
        done
  done <<< "$casks"
}

inventory_apps() {
  if [[ "$RUN_INVENTORY" -ne 1 ]]; then
    STATUS_INVENTORY="SKIPPED"
    return 0
  fi

  if ! have_cmd brew; then
    log "Inventory: brew not found; classification of brew-cask apps will be limited."
  fi

  hr
  log "Inventory: scanning /Applications and ~/Applications"

  local brew_appnames=""
  if have_cmd brew; then
    brew_appnames="$(build_brew_cask_appnames | sort -u || true)"
  fi

  local unmanaged_count=0
  local suggested_count=0

  # Process substitution keeps the counters in this shell.
  local app
  while IFS= read -r app; do
    [[ -z "$app" ]] && continue
    local name
    name="$(basename "$app")"
    name="${name%.app}"

    local src="UNMANAGED"
    if [[ -d "$app/Contents/_MASReceipt" ]]; then
      src="MAS"
    elif [[ -n "$brew_appnames" ]] && printf "%s\n" "$brew_appnames" | grep -Fxq "$name"; then
      src="BREW-CASK"
    elif [[ -d "$app/Contents/Frameworks/Sparkle.framework" || -d "$app/Contents/Frameworks/Squirrel.framework" ]]; then
      src="SELF-UPDATER"
    fi

    local ver
    ver="$(get_app_version "$app")"
    [[ -z "$ver" ]] && ver="?"

    log "Inventory: $src | $name | $ver | $app"

    if [[ "$src" == "UNMANAGED" ]]; then
      unmanaged_count=$((unmanaged_count + 1))

      if [[ "$RUN_SUGGEST_CASKS" -eq 1 && "$suggested_count" -lt "$SUGGEST_LIMIT" && -n "$(trim "${name}")" && -n "$(trim "${name// /}")" ]]; then
        if have_cmd brew; then
          # Best-effort: query brew search
          local q="$name"
          local res
          res="$(brew search --cask "$q" 2>/dev/null | head -n 20 || true)"
          if [[ -n "${res//[[:space:]]/}" ]]; then
            log "Inventory: suggest cask(s) for '$name':"
            printf "%s\n" "$res" | while IFS= read -r line; do
              line="$(trim "$line")"
              [[ -n "$line" ]] && log "  - $line"
            done
          else
            log "Inventory: no obvious cask match for '$name' via brew search."
          fi
          suggested_count=$((suggested_count + 1))
        fi
      fi
    fi
  done < <(list_apps)

  log "Inventory: $unmanaged_count unmanaged app(s) found."
  STATUS_INVENTORY="OK"
}

########################################
# 6) macOS system updates (opt-in; check-only)
########################################
check_macos_updates() {
  hr
  log "macOS: checking for system updates (softwareupdate --list; check-only)"
  if ! have_cmd softwareupdate; then
    log "softwareupdate not found. Skipping."
    STATUS_MACOS="MISSING"
    return 0
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "macOS: DRY-RUN: would run 'softwareupdate --list'."
    STATUS_MACOS="OK"
    return 0
  fi

  # Never 'softwareupdate --install': it needs sudo and may restart the Mac.
  local out rc=0 line count=0
  out="$(query softwareupdate --list)" || rc=$?
  printf "%s\n" "$out" >> "$LOG_FILE"
  if [[ "$rc" -ne 0 ]]; then
    log "macOS: 'softwareupdate --list' failed (exit $rc)."
    record macos softwareupdate failed
    STATUS_MACOS="FAILED"
    return 0
  fi

  while IFS= read -r line; do
    line="$(trim "$line")"
    case "$line" in
      "* "*)
        line="${line#\* }"
        record macos "${line#Label: }" pending
        log "macOS: UPDATE     ${line#Label: }"
        count=$((count + 1))
        ;;
    esac
  done <<< "$out"

  MACOS_UPDATES_COUNT="$count"
  log "macOS: $count update(s) available."
  if [[ "$count" -gt 0 ]]; then
    if [[ "$OPEN_SOFTWARE_UPDATE" -eq 1 && "$CHECK_ONLY" = 0 ]]; then
      run_cmd "macOS: opening System Settings > Software Update" open "x-apple.systempreferences:com.apple.Software-Update-Settings.extension" || true
    else
      log "macOS: to install, open System Settings > Software Update (or rerun with --open-software-update)."
    fi
  fi
  STATUS_MACOS="OK"
}

########################################
# 7) Optional tool managers
########################################
tool_query() {
  local out rc=0
  out="$("$@")" || rc=$?
  case "$1:$rc" in
    *:0|rustup:100) ;;
    pnpm:1) [[ -n "$out" ]] || return 1 ;;
    *) return "$rc" ;;
  esac
  printf '%s' "$out"
}

run_tool_upgrade() {
  local var="$1" tool="$2" desc="$3" st=OK out name old op new rest
  shift 3
  local section
  section="$(printf '%s' "${var#STATUS_}" | tr '[:upper:]' '[:lower:]')"
  if ! have_cmd "$tool" ||
      { [[ "$section" = omz ]] && [[ ! -f "${ZSH:-$HOME/.oh-my-zsh}/tools/upgrade.sh" ]]; } ||
      { [[ "$section" = fish ]] && ! fish -c 'type -q fisher'; }; then
    st=MISSING
  elif [[ "$CHECK_ONLY" = 1 || "$section" = macports ]]; then
    case "$section" in
      macports) set -- port outdated ;;
      uv) set -- uv tool list --outdated ;;
      rustup) set -- rustup check ;;
      pnpm) set -- pnpm outdated -g ;;
      mise) set -- mise outdated ;;
      *)
        record "$section" "$desc" skipped "" "" "no check-only command"
        printf -v "$var" '%s' SKIPPED
        return 0 ;;
    esac
    if [[ "$DRY_RUN" = 1 ]]; then
      log "DRY-RUN: $*"
    elif out="$(query tool_query "$@")"; then
      if [[ -n "$out" ]]; then log "$out"; fi
      if [[ "$section" = macports ]]; then
        while read -r name old op new rest; do
          if [[ "$op" = '<' ]]; then record macports "$name" pending "$old" "$new" "$rest"; fi
        done <<< "$out"
      elif [[ -n "$out" ]]; then
        record "$section" "$tool" checked "" "" "$out"
      fi
    else
      st=FAILED
      record "$section" "$*" failed
    fi
  elif ! run_cmd "$desc" "$@"; then
    record "$section" "$desc" failed
    st=FAILED
  fi
  printf -v "$var" "%s" "$st"
}

########################################
# Summary + exit code
########################################
json_escape() {
  case "$1" in
    *[[:cntrl:]]*|*\"*|*\\*)
      printf "%s" "$1" | LC_ALL=C tr '[:cntrl:]' ' ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' ;;
    *) printf '%s' "$1" ;;
  esac
}

record() {
  local section="$1" name="$2" status="$3" before="${4:-}" after="${5:-}" reason="${6:-}" entry line
  if [[ "$DRY_RUN" = 1 && "$status" = updated ]]; then status=pending; fi
  case "$status" in
    updated) UPDATED=$((UPDATED + 1)) ;;
    pending) PENDING=$((PENDING + 1)) ;;
    failed) FAILED=$((FAILED + 1)) ;;
    skipped) SKIPPED=$((SKIPPED + 1)) ;;
  esac
  printf -v entry '{"section":"%s","name":"%s","status":"%s","current":"%s","latest":"%s","reason":"%s"}' \
    "$section" "$(json_escape "$name")" "$status" "$(json_escape "$before")" "$(json_escape "$after")" "$(json_escape "$reason")"
  ITEMS="${ITEMS}${ITEMS:+,}$entry"
  printf -v line '  %-12s %-10s %s' "$section" "$status" "$name"
  if [[ -n "$after" ]]; then line="$line  ${before:-?} → $after"; fi
  if [[ -n "$reason" ]]; then line="$line ($reason)"; fi
  ITEM_LINES="${ITEM_LINES}$line"$'\n'
}

# Keep history in the same files as the logs so retention applies to both.
show_history() {
  local file summary sep=""
  if [[ "$JSON_OUTPUT" = 1 ]]; then printf '['; fi
  for file in "$LOG_DIR"/update-all_*.log; do
    [[ -f "$file" ]] || continue
    if [[ "$JSON_OUTPUT" = 1 ]]; then
      summary="$(tail -n 1 "$file")"
      [[ "$summary" = 'RESULT {'* ]] || continue
      printf '%s%s' "$sep" "${summary#RESULT }"
      sep=,
    else
      tail -n 2 "$file" | sed -n 's/^HISTORY //p'
    fi
  done
  if [[ "$JSON_OUTPUT" = 1 ]]; then printf ']\n'; fi
}

# Summary keys are part of the public JSON interface.
section_statuses() {
  printf '%s\n' "brew:$STATUS_BREW" "brew_bundle:$STATUS_BREW_BUNDLE" "brew_doctor:$STATUS_BREW_DOCTOR" \
    "npm:$STATUS_NPM" "app_store:$STATUS_MAS" "self_updaters:$STATUS_SELFUPDATE" "inventory:$STATUS_INVENTORY" \
    "macos:$STATUS_MACOS" "pipx:$STATUS_PIPX" "uv:$STATUS_UV" "rustup:$STATUS_RUSTUP" \
    "bun:$STATUS_BUN" "pnpm:$STATUS_PNPM" "mise:$STATUS_MISE" "fish:$STATUS_FISH" \
    "vscode:$STATUS_VSCODE" "omz:$STATUS_OMZ" "macports:$STATUS_MACPORTS"
}

exit_code() {
  if [[ "$(section_statuses)" == *:FAILED* ]]; then printf 1; else printf 0; fi
}

print_summary() {
  local key status fields="" mode=update result totals color marker sections=""
  local duration=$((SECONDS - START_SECONDS))
  if [[ "$CHECK_ONLY" = 1 ]]; then mode=check; fi
  if [[ "$DRY_RUN" = 1 ]]; then mode=dry-run; fi
  COMPACT=0
  hr
  log "Summary: macOS App Updater v$VERSION ($mode)"
  while IFS=: read -r key status; do
    fields="$fields\"$key\":\"$status\","
    [[ "$status" != SKIPPED ]] || continue
    sections="$sections $key=$status"
    case "$status" in
      OK) marker=✓; color=32 ;;
      FAILED) marker=✗; color=31 ;;
      *) marker=⚠; color=33 ;;
    esac
    printf '  %s %s %s\n' "$marker" "$key" "$status" >>"$LOG_FILE"
    if [[ "$QUIET" = 0 ]]; then
      if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != dumb ]]; then
        printf '\033[%sm  %s %-16s %s\033[0m\n' "$color" "$marker" "$key" "$status"
      else
        printf '  %s %-16s %s\n' "$marker" "$key" "$status"
      fi
    fi
  done < <(section_statuses)
  if [[ -n "$ITEM_LINES" ]]; then log "${ITEM_LINES%$'\n'}"; fi
  totals="$UPDATED updated · $PENDING pending · $SKIPPED skipped · $FAILED failed · ${duration}s"
  log "Tracked items: $totals"
  log "Full log: $LOG_FILE"
  printf -v result '{%s"version":"%s","started_at":"%s","mode":"%s","duration_seconds":%d,"exit_code":%d,"updated":%d,"pending":%d,"skipped":%d,"failed":%d,"app_store_outdated":%d,"app_store_stale_lookup":%d,"self_updaters_outdated":%d,"self_updaters_open_to_update":%d,"cask_drift_detected":%d,"cask_drift_repaired":%d,"cask_drift_failed":%d,"macos_updates_available":%d,"log_file":"%s","items":[%s]}' \
    "$fields" "$VERSION" "$START_TS" "$mode" "$duration" "$(exit_code)" "$UPDATED" "$PENDING" "$SKIPPED" "$FAILED" \
    "$MAS_OUTDATED_COUNT" "$APPSTORE_STALE_LOOKUP_COUNT" "$SELF_OUTDATED_COUNT" "$SELF_UNKNOWN_COUNT" \
    "$CASK_DRIFT_DETECTED" "$CASK_DRIFT_REPAIRED" "$CASK_DRIFT_FAILED" "$MACOS_UPDATES_COUNT" "$(json_escape "$LOG_FILE")" "$ITEMS"
  printf 'HISTORY %s %s%s | %s (exit %s)\nRESULT %s\n' "$START_TS" "$mode" "$sections" "$totals" "$(exit_code)" "$result" >>"$LOG_FILE"
  if [[ "$JSON_OUTPUT" = 1 ]]; then printf '%s\n' "$result" >&3; fi
  if [[ "$NOTIFY" = 1 && "$DRY_RUN" = 0 ]] && have_cmd osascript; then
    osascript -e "display notification \"$totals\" with title \"update-all $mode\"" >/dev/null 2>&1 || true
  fi
}

########################################
# Main
########################################
main() {
  set -u
  set -o pipefail
  # Intentionally not using `set -e`.

  load_config "$@"
  parse_args ${CONFIG_ARGS[@]+"${CONFIG_ARGS[@]}"} "$@"

  if [[ "$SHOW_HISTORY" = 1 ]]; then show_history; return; fi
  if [[ "$CHECK_ONLY" = 1 || "$DRY_RUN" = 1 ]]; then export HOMEBREW_NO_AUTO_UPDATE=1; fi
  if [[ "$NO_CLEANUP" = 1 || "$CHECK_ONLY" = 1 || "$DRY_RUN" = 1 ]]; then export HOMEBREW_NO_INSTALL_CLEANUP=1; fi
  if [[ "$CHECK_ONLY" = 1 && "$DRY_RUN" = 1 ]]; then die_usage "Choose --check-only or --dry-run"; fi

  # With --json, stdout carries only the JSON summary: route all other output
  # (logs, command passthrough) to stderr and keep the real stdout on fd 3.
  if [[ "$JSON_OUTPUT" -eq 1 ]]; then
    exec 3>&1 1>&2
  fi

  mkdir -p "$LOG_DIR" 2>/dev/null || true
  if [[ -e "$LOG_FILE" ]]; then LOG_FILE="${LOG_FILE%.log}_$$.log"; fi
  touch "$LOG_FILE" 2>/dev/null || { printf 'Cannot create log: %s\n' "$LOG_FILE" >&2; exit 1; }

  if [[ "$DRY_RUN" = 0 ]]; then COMPACT=1; fi
  hr
  log "$SCRIPT_NAME started at $START_TS"
  log "Log file: $LOG_FILE"
  if [[ -n "$CONFIG_FILE" ]]; then COMPACT=0 log "Config file: $CONFIG_FILE"; fi
  log "Options: check-only=$CHECK_ONLY exclude-casks=$EXCLUDE_CASKS skip-running=$SKIP_RUNNING no-major=$NO_MAJOR no-cleanup=$NO_CLEANUP retry=$RETRIES keep-logs-days=$KEEP_LOGS_DAYS dry-run=$DRY_RUN quiet=$QUIET doctor=$RUN_BREW_DOCTOR fund=$RUN_NPM_FUND bundle=$RUN_BREW_BUNDLE ensure-casks='${ENSURE_CASKS_CSV}' adopt-casks=$ADOPT_CASKS repair-cask-drift=$REPAIR_CASK_DRIFT inventory=$RUN_INVENTORY suggest-casks=$RUN_SUGGEST_CASKS greedy-mode=$GREEDY_MODE self-updaters=$RUN_SELF_UPDATERS only='${ONLY_SECTIONS}' skip='${SKIP_SECTIONS}' with='${WITH_SECTIONS}'"
  hr

  acquire_lock
  if [[ "$CHECK_ONLY" = 0 ]]; then prune_old_logs; fi

  # Prevent idle sleep while updates run; caffeinate exits when this script does.
  if have_cmd caffeinate && [[ "$DRY_RUN" = 0 && "$CHECK_ONLY" = 0 ]]; then
    caffeinate -i -w $$ &
    log "caffeinate: preventing idle sleep for the duration of this run."
  fi

  if { section_enabled brew || [[ "$RUN_INVENTORY" = 1 ]]; } && have_cmd brew; then
    BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  fi
  MACOS_VERSION="$(sw_vers -productVersion 2>/dev/null || true)"

  if section_enabled brew; then update_brew; fi
  if section_enabled npm; then update_npm_globals; fi
  if section_enabled mas; then update_mas; fi
  if section_enabled selfupdate; then check_self_updaters; fi
  if section_enabled inventory; then COMPACT=0 inventory_apps; fi
  if section_enabled macos; then check_macos_updates; fi
  if section_enabled pipx; then run_tool_upgrade STATUS_PIPX pipx "pipx: upgrade all packages" pipx upgrade-all; fi
  if section_enabled uv; then run_tool_upgrade STATUS_UV uv "uv: upgrade all tools" uv tool upgrade --all; fi
  if section_enabled rustup; then run_tool_upgrade STATUS_RUSTUP rustup "rustup: update toolchains" rustup update; fi

  if section_enabled bun; then run_tool_upgrade STATUS_BUN bun "Bun: upgrade runtime" bun upgrade; fi
  if section_enabled pnpm; then run_tool_upgrade STATUS_PNPM pnpm "pnpm: update globals" pnpm update -g; fi
  if section_enabled mise; then run_tool_upgrade STATUS_MISE mise "mise: upgrade tools" mise upgrade; fi
  if section_enabled fish; then run_tool_upgrade STATUS_FISH fish "Fish: update Fisher plugins" fish -c 'fisher update'; fi
  if section_enabled vscode; then run_tool_upgrade STATUS_VSCODE code "VS Code: update extensions" code --update-extensions; fi
  if section_enabled omz; then run_tool_upgrade STATUS_OMZ zsh "Oh My Zsh: upgrade" zsh -f "${ZSH:-$HOME/.oh-my-zsh}/tools/upgrade.sh"; fi
  if section_enabled macports; then run_tool_upgrade STATUS_MACPORTS port "MacPorts: list outdated ports" port outdated; fi

  print_summary
  exit "$(exit_code)"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
