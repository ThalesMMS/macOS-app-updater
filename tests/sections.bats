#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "section_enabled: every section runs by default" {
  for s in brew npm mas selfupdate inventory; do
    section_enabled "$s"
  done
}

@test "section_enabled: --only restricts to the listed sections" {
  ONLY_SECTIONS="brew, npm"
  section_enabled brew
  section_enabled npm
  run section_enabled mas
  [ "$status" -ne 0 ]
}

@test "section_enabled: --skip removes the listed sections" {
  SKIP_SECTIONS="npm"
  section_enabled brew
  run section_enabled npm
  [ "$status" -ne 0 ]
}
