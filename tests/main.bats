#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "sourcing the script has no side effects" {
  [ ! -e "$HOME/Library/Logs/update-all" ]
  [ ! -e "$TMPDIR/update-all.lock" ]
}

@test "--help exits 0 and does not create a log file" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [ ! -e "$HOME/Library/Logs/update-all" ]
}

@test "unknown option exits 2 without creating a log file" {
  run "$SCRIPT" --nope
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --nope"* ]]
  [ ! -e "$HOME/Library/Logs/update-all" ]
}
