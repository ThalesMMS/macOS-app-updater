#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  require_cmd node
  CALLS="$BATS_TEST_TMPDIR/npm.calls"
  : > "$CALLS"
  DRY_RUN=0
  NPM_ROOT="$BATS_TEST_TMPDIR/node_modules"
  mkdir -p "$NPM_ROOT/eslint" "$NPM_ROOT/@scope/cli" "$BATS_TEST_TMPDIR/src/my-linked-tool"
  ln -s "$BATS_TEST_TMPDIR/src/my-linked-tool" "$NPM_ROOT/my-linked-tool"
  OUTDATED_JSON="$FIXTURES/npm-outdated.json"
}

# Records calls; 'npm outdated' exits 1 when something is outdated, like the real one.
npm() {
  printf '%s\n' "$*" >> "$CALLS"
  case "$1" in
    outdated) cat "$OUTDATED_JSON"; return 1 ;;
    root) printf '%s\n' "$NPM_ROOT" ;;
  esac
}

@test "npm: only outdated globals are installed, linked packages are skipped (#7)" {
  update_npm_globals
  [ "$STATUS_NPM" = "OK" ]
  grep -qx 'install -g npm@latest' "$CALLS"
  grep -qx 'install -g @scope/cli@latest eslint@latest' "$CALLS"
  run grep -q 'my-linked-tool@latest' "$CALLS"
  [ "$status" -ne 0 ]
  log_has "skipping linked package 'my-linked-tool'"
}

@test "npm: nothing is installed when every global is up to date (#7)" {
  OUTDATED_JSON="$BATS_TEST_TMPDIR/empty.json"
  printf '{}\n' > "$OUTDATED_JSON"
  update_npm_globals
  [ "$STATUS_NPM" = "OK" ]
  run grep -q '^install' "$CALLS"
  [ "$status" -ne 0 ]
}

@test "npm: an 'npm outdated' error marks the section FAILED (#7)" {
  OUTDATED_JSON="$BATS_TEST_TMPDIR/error.json"
  printf '{"error": {"code": "ENOTFOUND", "summary": "network"}}\n' > "$OUTDATED_JSON"
  update_npm_globals
  [ "$STATUS_NPM" = "FAILED" ]
  run grep -q '^install' "$CALLS"
  [ "$status" -ne 0 ]
}
