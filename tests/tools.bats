#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  DRY_RUN=0
  CALLS="$BATS_TEST_TMPDIR/tool.calls"
  : > "$CALLS"
}

pipx() { printf 'pipx %s\n' "$*" >> "$CALLS"; }
uv() { printf 'uv %s\n' "$*" >> "$CALLS"; return 1; }
rustup() { printf 'rustup %s\n' "$*" >> "$CALLS"; }

@test "pipx/uv/rustup are opt-in sections (#25)" {
  for s in pipx uv rustup; do
    run section_enabled "$s"
    [ "$status" -ne 0 ]
  done
  parse_args --with pipx,uv
  section_enabled pipx
  section_enabled uv
  run section_enabled rustup
  [ "$status" -ne 0 ]
}

@test "successful upgrade marks the tool OK (#25)" {
  run_tool_upgrade STATUS_PIPX pipx "pipx: upgrade all" pipx upgrade-all
  [ "$STATUS_PIPX" = "OK" ]
  grep -qx 'pipx upgrade-all' "$CALLS"
  run_tool_upgrade STATUS_RUSTUP rustup "rustup: update" rustup update
  [ "$STATUS_RUSTUP" = "OK" ]
}

@test "failed upgrade marks the tool FAILED and sets exit code 1 (#25)" {
  run_tool_upgrade STATUS_UV uv "uv: upgrade all tools" uv tool upgrade --all
  [ "$STATUS_UV" = "FAILED" ]
  grep -qx 'uv tool upgrade --all' "$CALLS"
  [ "$(exit_code)" = "1" ]
}

@test "a missing tool is reported as MISSING without failing the run (#25)" {
  have_cmd() { [ "$1" != "pipx" ] && command -v "$1" >/dev/null 2>&1; }
  run_tool_upgrade STATUS_PIPX pipx "pipx: upgrade all" pipx upgrade-all
  [ "$STATUS_PIPX" = "MISSING" ]
  [ ! -s "$CALLS" ]
  [ "$(exit_code)" = "0" ]
}
