#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "ver_gt: trailing .0 segments are insignificant" {
  run ver_gt 26 26.0
  [ "$status" -ne 0 ]
  run ver_gt 26.0 26
  [ "$status" -ne 0 ]
}

@test "ver_gt: compares numeric segments, not strings" {
  run ver_gt 1.10 1.9
  [ "$status" -eq 0 ]
  run ver_gt 1.9 1.10
  [ "$status" -ne 0 ]
}

@test "ver_gt: equal versions are not greater" {
  run ver_gt 2.3.4 2.3.4
  [ "$status" -ne 0 ]
}

@test "ver_comparable: both versions must start with a digit" {
  run ver_comparable 2025.9.2 1.0
  [ "$status" -eq 0 ]
  run ver_comparable "Build 5898" 2025.9.2
  [ "$status" -ne 0 ]
  run ver_comparable 1.0 ""
  [ "$status" -ne 0 ]
}

@test "ver_drift_comparable: requires the same number of segments" {
  run ver_drift_comparable 1.2.3 1.2.4
  [ "$status" -eq 0 ]
  run ver_drift_comparable 1.2.3 1.2
  [ "$status" -ne 0 ]
  run ver_drift_comparable "1.2 (34)" 1.2
  [ "$status" -ne 0 ]
}
