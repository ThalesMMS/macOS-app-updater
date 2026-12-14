#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "a missing value cannot swallow --dry-run" {
  for opt in --brewfile --ensure-casks --exclude-casks --only --with --skip; do
    run parse_args "$opt" --dry-run
    [ "$status" -eq 2 ]
  done
}

@test "an empty section filter cannot enable default updates" {
  for value in "" "  " "," "brew,,npm" "npm,"; do
    run parse_args --only "$value"
    [ "$status" -eq 2 ]
  done
}

@test "explicit --only enables inventory and selfupdate" {
  parse_args --only inventory,selfupdate
  [ "$RUN_INVENTORY" = 1 ]
  [ "$RUN_SELF_UPDATERS" = 1 ]
}

@test "npm: failed query with empty stdout fails the run" {
  npm() { return 2; }
  update_npm_globals
  [ "$STATUS_NPM" = FAILED ]
  [ "$(exit_code)" = 1 ]
}

@test "npm: failed npm self upgrade cannot be masked by other successes" {
  npm() {
    case "$1" in
      outdated) cat "$FIXTURES/npm-outdated.json"; return 1 ;;
      root) echo "$HOME" ;;
      install) [ "$3" != npm@latest ] ;;
    esac
  }
  update_npm_globals
  [ "$STATUS_NPM" = FAILED ]
  [ "$(exit_code)" = 1 ]
}

@test "Homebrew: an unavailable outdated list cannot rescue failed upgrades" {
  brew() { return 1; }
  update_brew
  [ "$STATUS_BREW" = FAILED ]
  [ "$(exit_code)" = 1 ]
}

@test "Homebrew: a vanished app after reinstall is a failed repair" {
  brew() { if [ "$1" = list ]; then echo fake; fi; }
  cask_receipt_version() { echo 2.0; }
  cask_receipt_app_names() { echo Fake.app; }
  cask_app_target() { if [ "$CASK_DRIFT_DETECTED" = 0 ]; then echo "$HOME"; fi; }
  get_app_version() { echo 1.0; }
  cask_has_running_app() { return 1; }
  stage_unwritable_cask_apps() { :; }
  REPAIR_CASK_DRIFT=1
  check_cask_drift || :
  [ "$CASK_DRIFT_FAILED" = 1 ]
  [ "$CASK_DRIFT_REPAIRED" = 0 ]
}
