#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  DRY_RUN=0
  SU_FIXTURE="$FIXTURES/softwareupdate-available.txt"
  SU_RC=0
  softwareupdate() { cat "$SU_FIXTURE"; return "$SU_RC"; }
  OPENED="$BATS_TEST_TMPDIR/opened"
  open() { printf '%s\n' "$*" >> "$OPENED"; }
}

@test "macos section is opt-in: off by default, on with --with or --only (#23)" {
  run section_enabled macos
  [ "$status" -ne 0 ]
  parse_args --with macos
  section_enabled macos
  section_enabled brew
}

@test "--only macos runs only the macOS section (#23)" {
  parse_args --only macos
  section_enabled macos
  run section_enabled brew
  [ "$status" -ne 0 ]
}

@test "--with only accepts opt-in sections (#23)" {
  run "$SCRIPT" --with brew
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown section 'brew' in --with"* ]]
}

@test "softwareupdate updates are counted and listed (#23)" {
  check_macos_updates
  [ "$STATUS_MACOS" = "OK" ]
  [ "$MACOS_UPDATES_COUNT" -eq 2 ]
  log_has "macOS: UPDATE     macOS Tahoe 26.1-25B78"
  log_has "macOS: UPDATE     Command Line Tools for Xcode-26.1"
  [ ! -e "$OPENED" ]
}

@test "--open-software-update opens System Settings when updates exist (#23)" {
  OPEN_SOFTWARE_UPDATE=1
  check_macos_updates
  grep -q 'x-apple.systempreferences:com.apple.Software-Update-Settings.extension' "$OPENED"
}

@test "no updates available (#23)" {
  SU_FIXTURE="$FIXTURES/softwareupdate-none.txt"
  OPEN_SOFTWARE_UPDATE=1
  check_macos_updates
  [ "$STATUS_MACOS" = "OK" ]
  [ "$MACOS_UPDATES_COUNT" -eq 0 ]
  [ ! -e "$OPENED" ]
}

@test "softwareupdate failure marks the section FAILED (#23)" {
  SU_RC=1
  check_macos_updates
  [ "$STATUS_MACOS" = "FAILED" ]
}

@test "--json includes the macOS keys (#23)" {
  require_cmd jq
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\ncat "%s"\n' "$FIXTURES/softwareupdate-available.txt" > "$BATS_TEST_TMPDIR/bin/softwareupdate"
  chmod +x "$BATS_TEST_TMPDIR/bin/softwareupdate"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr "$SCRIPT" --only macos --json
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.macos == "OK" and .macos_updates_available == 2'
}
