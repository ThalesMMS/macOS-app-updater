#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  CALLS="$BATS_TEST_TMPDIR/brew.calls"
  : > "$CALLS"
  DRY_RUN=0
}

# Records every brew invocation; prints nothing (no outdated items, no casks).
brew() {
  printf '%s\n' "$*" >> "$CALLS"
}

@test "update_brew upgrades formulae with --formula only (#6)" {
  update_brew
  grep -qx 'upgrade --formula' "$CALLS"
  run grep -qx 'upgrade' "$CALLS"
  [ "$status" -ne 0 ]
  [ "$STATUS_BREW" = "OK" ]
}

@test "brew_prefix uses the cached BREW_PREFIX without calling brew (#14)" {
  BREW_PREFIX="/opt/homebrew"
  [ "$(brew_prefix)" = "/opt/homebrew" ]
  [ "$(brew_prefix)" = "/opt/homebrew" ]
  run grep -q -- '--prefix' "$CALLS"
  [ "$status" -ne 0 ]
}

@test "a full run calls 'brew --prefix' once (#14)" {
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/prefix/Caskroom"
  cat > "$BATS_TEST_TMPDIR/bin/brew" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$CALLS"
case "\$1" in
  --prefix) printf '%s\n' "$BATS_TEST_TMPDIR/prefix" ;;
  list) printf 'alpha\nbeta\n' ;;
esac
exit 0
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/brew"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$SCRIPT" --dry-run --quiet --only brew,inventory --inventory
  [ "$status" -eq 0 ]
  [ "$(grep -c -- '^--prefix' "$CALLS")" -eq 1 ]
}

@test "--adopt-casks installs missing casks with --adopt, not --force (#18)" {
  brew() {
    printf '%s\n' "$*" >> "$CALLS"
    [ "$1" = "list" ] && return 1   # not installed yet
    [ "$3" = "--adopt" ] && return 1 # existing app differs
    return 0
  }
  ENSURE_CASKS_CSV="dropbox"
  ADOPT_CASKS=1
  brew_ensure_casks_step
  grep -qx 'install --cask --adopt dropbox' "$CALLS"
  run grep -q -- '--force' "$CALLS"
  [ "$status" -ne 0 ]
  log_has "brew install --cask --force dropbox"
}
