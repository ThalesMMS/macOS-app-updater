#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  LOGS="$HOME/Library/Logs/update-all"
  mkdir -p "$LOGS"
  touch -t 202001010000 "$LOGS/update-all_2020-01-01_00-00-00.log"
  touch "$LOGS/update-all_recent.log"
  touch -t 202001010000 "$LOGS/unrelated.txt"
}

@test "old logs are pruned after the default 30 days (#20)" {
  run "$SCRIPT" --only npm --skip npm
  [ "$status" -eq 0 ]
  [ ! -e "$LOGS/update-all_2020-01-01_00-00-00.log" ]
  [ -e "$LOGS/update-all_recent.log" ]
  [ -e "$LOGS/unrelated.txt" ]
}

@test "--keep-logs-days 0 keeps every log (#20)" {
  run "$SCRIPT" --only npm --skip npm --keep-logs-days 0
  [ "$status" -eq 0 ]
  [ -e "$LOGS/update-all_2020-01-01_00-00-00.log" ]
}

@test "--dry-run does not delete logs (#20)" {
  run "$SCRIPT" --dry-run --only npm --skip npm
  [ "$status" -eq 0 ]
  [ -e "$LOGS/update-all_2020-01-01_00-00-00.log" ]
}

@test "--keep-logs-days requires a non-negative integer (#20)" {
  run "$SCRIPT" --keep-logs-days soon
  [ "$status" -eq 2 ]
  [[ "$output" == *"Invalid --keep-logs-days: 'soon'"* ]]
}
