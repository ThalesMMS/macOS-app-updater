#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  export XDG_CONFIG_HOME="$HOME/.config"
  export ZSH="$HOME/.oh-my-zsh"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$ZSH/tools"
  touch "$CALLS" "$ZSH/tools/upgrade.sh"
  cat > "$BATS_TEST_TMPDIR/bin/stub" <<'STUB'
#!/bin/bash
tool="$(basename "$0")"
echo "$tool $*" >>"$CALLS"
case "$tool $*" in
  "brew outdated --formula"*) echo 'foo (1.0) < 1.5' ;;
  "brew outdated --cask"*) printf 'docker (1) != 2\nsafe (1) != 2\n' ;;
  "brew list --cask missing") exit 1 ;;
  "brew cleanup") echo "cleanup ran" ;;
  "npm outdated"*) echo '{"npm":{"current":"10.0.0","latest":"11.0.0"},"tool":{"current":"2.0.0","latest":"2.1.0"}}'; exit 1 ;;
  "npm root -g") echo "$HOME" ;;
  "port outdated") printf 'The following installed ports are outdated:\n  jq  1.6_0 < 1.7_0\n' ;;
  "softwareupdate --list") echo '* Label: Test Update' ;;
  "rustup check") echo 'update available'; exit 100 ;;
  "pnpm outdated -g") echo 'updates'; exit 1 ;;
  "mise outdated"|"uv tool list --outdated") echo "outdated" ;;
  "bun upgrade") exit "${BUN_RC:-0}" ;;
esac
exit 0
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/stub"
  for tool in brew npm bun pnpm mise fish code zsh port caffeinate pipx uv rustup softwareupdate open osascript; do
    ln -s stub "$BATS_TEST_TMPDIR/bin/$tool"
  done
}

@test "version and history work without touching logs or calling managers" {
  run "$SCRIPT" --version
  [ "$status" = 0 ] && [ "$output" = "$VERSION" ]
  run "$SCRIPT" --history --json
  [ "$output" = '[]' ]
  [ ! -d "$LOG_DIR" ]
  [ ! -s "$CALLS" ]
}

@test "check-only reports packages and never invokes an installer or open" {
  require_cmd jq
  run --separate-stderr "$SCRIPT" --check-only --json --only brew,npm,macos,pipx,uv,rustup,bun,pnpm,mise,fish,vscode,omz,macports \
    --bundle --ensure-casks missing --repair-cask-drift --open-software-update
  [ "$status" = 0 ]
  jq -e '.mode=="check" and .pending==8 and .updated==0 and .macports=="OK" and .rustup=="OK" and .bun=="SKIPPED" and .duration_seconds>=0' <<< "$output"
  jq -e '.items[] | select(.name=="foo" and .current=="1.0" and .latest=="1.5")' <<< "$output"
  grep -qx 'port outdated' "$CALLS"
  grep -qx 'uv tool list --outdated' "$CALLS"
  grep -qx 'mise outdated' "$CALLS"
  grep -qx 'pnpm outdated -g' "$CALLS"
  ! grep -E '(^open |install|upgrade| update|cleanup|bundle|fisher update|--update-extensions|^zsh )' "$CALLS"
}

@test "filtered casks use named upgrades, and --no-major pins the checked version" {
  run --separate-stderr "$SCRIPT" --only brew,npm --json --exclude-casks docker --ensure-casks docker --no-major --no-cleanup
  [ "$status" = 0 ]
  grep -qx 'brew upgrade --cask --greedy-latest safe' "$CALLS"
  grep -qx 'npm install -g tool@2.1.0' "$CALLS"
  ! grep -E 'docker|brew upgrade --cask --greedy-latest$|cleanup|npm@' "$CALLS"
  jq -e '.items[] | select(.name=="npm" and .reason=="major")' <<< "$output"
}

@test "skip-running does not fall back to an unfiltered upgrade" {
  cask_has_running_app() { [ "$1" = safe ]; }
  parse_args --skip-running --exclude-casks docker
  update_brew
  ! grep 'upgrade --cask' "$CALLS"
  [ "$SKIPPED" = 2 ]
  [[ "$ITEMS" = *running* ]]
}

@test "no-cleanup disables automatic cleanup as well as explicit cleanup" {
  cat > "$BATS_TEST_TMPDIR/bin/stub" <<'STUB'
#!/bin/bash
echo "${HOMEBREW_NO_INSTALL_CLEANUP:-0} $*" >> "$CALLS"
STUB
  run "$SCRIPT" --only brew --no-cleanup
  [ "$status" = 0 ]
  grep -qx '1 upgrade --formula' "$CALLS"
  ! grep -q cleanup "$CALLS"
}

@test "incompatible and invalid flags are rejected before any updates" {
  for args in '--bundle --skip-running' '--bundle --exclude-casks docker' '--dry-run --check-only' '--retry -1' '--retry bad'; do
    run "$SCRIPT" $args
    [ "$status" = 2 ]
  done
  [ ! -s "$CALLS" ]
}

@test "retries stop on success and failed output never pollutes successful JSON" {
  parse_args --retry 3
  flaky() {
    echo hit >>"$CALLS"
    if [ "$(wc -l < "$CALLS")" -lt 2 ]; then echo partial; return 1; fi
    echo success
  }
  [ "$(query flaky)" = success ]
  [ "$(wc -l < "$CALLS")" -eq 2 ]
}

@test "failed operations exhaust retries, set exit 1, and are retained in history" {
  export BUN_RC=7
  run --separate-stderr "$SCRIPT" --only bun --retry 2 --json
  [ "$status" = 1 ]
  [ "$(grep -cx 'bun upgrade' "$CALLS")" = 3 ]
  jq -e '.failed==1 and .bun=="FAILED" and .items[0].status=="failed"' <<< "$output"
  run "$SCRIPT" --history --json
  jq -e 'length==1 and .[0].exit_code==1 and .[0].bun=="FAILED"' <<< "$output"
  run "$SCRIPT" --history
  [[ "$output" == *"1 failed"* ]]
}

@test "all new sections are opt-in and MacPorts is check-only" {
  for tool in bun pnpm mise fish vscode omz macports; do
    ! section_enabled "$tool"
  done
  run --separate-stderr "$SCRIPT" --only bun,pnpm,mise,fish,vscode,omz,macports --json
  [ "$status" = 0 ]
  for call in 'bun upgrade' 'pnpm update -g' 'mise upgrade' 'fish -c fisher update' 'code --update-extensions' "zsh -f $ZSH/tools/upgrade.sh" 'port outdated'; do
    grep -Fxq "$call" "$CALLS"
  done
  [ "$(grep -c '^port ' "$CALLS")" = 1 ]
  jq -e '.omz=="OK" and .fish=="OK" and .vscode=="OK" and .pending==1 and .items[0].name=="jq"' <<< "$output"
}

@test "missing Oh My Zsh and Fisher are reported without updates" {
  rm "$ZSH/tools/upgrade.sh" "$BATS_TEST_TMPDIR/bin/fish"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/fish"
  chmod +x "$BATS_TEST_TMPDIR/bin/fish"
  run --separate-stderr "$SCRIPT" --only fish,omz --json
  [ "$status" = 0 ]
  jq -e '.omz=="MISSING" and .fish=="MISSING"' <<< "$output"
}

@test "dry runs never count simulated installs as successful updates" {
  run --separate-stderr "$SCRIPT" --only brew,npm,bun --dry-run --json
  [ "$status" = 0 ]
  jq -e '.mode=="dry-run" and .updated==0 and .pending==5' <<< "$output"
  ! grep -E 'install|upgrade|cleanup' "$CALLS"
}

@test "history retains multiple runs and JSON never contains terminal escape sequences" {
  run "$SCRIPT" --only brew --check-only --quiet
  [ "$status" = 0 ]
  [ -z "$output" ]
  run "$SCRIPT" --only npm --check-only --quiet
  [ "$status" = 0 ]
  run "$SCRIPT" --history --json
  jq -e 'length==2 and (map(.pending) | add)==5' <<< "$output"
  [[ "$output" != *$'\033'* ]]
}

@test "a failed bulk upgrade identifies only the failed package" {
  brew() {
    case "$*" in
      'outdated --formula --verbose') printf 'good (1) < 2\nbad (4) < 5\n' ;;
      'upgrade --formula'|'upgrade --formula bad') return 1 ;;
    esac
  }
  update_brew
  [ "$STATUS_BREW" = FAILED ]
  [ "$UPDATED" = 1 ]
  [ "$FAILED" = 1 ]
  jq -e '.[] | select(.status=="failed" and .name=="bad" and .current=="4" and .latest=="5")' <<< "[$ITEMS]"
}

@test "a running self-updater is not opened again" {
  mkdir -p "$HOME/Test.app/Contents/Frameworks/Sparkle.framework"
  list_apps() { echo "$HOME/Test.app"; }
  get_app_version() { echo 1.0; }
  sparkle_feed_url() { echo fake; }
  appcast_latest_version() { echo 2.0; }
  app_is_running() { [ "$1" = Test.app ]; }
  parse_args --open-self-updaters --skip-running
  check_self_updaters
  [ "$SELF_OUTDATED_COUNT" = 1 ]
  [ ! -s "$CALLS" ]
}

@test "JSON handles control characters, backslashes and quotes" {
  record selfupdate $'Foo "App"\t\\Test\n' pending 1 2
  jq -e 'length==1 and .[0].status=="pending"' <<< "[$ITEMS]"
}
