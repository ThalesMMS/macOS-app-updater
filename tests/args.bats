#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "value-taking options without a value exit 2 instead of looping (#2)" {
  for opt in --brewfile --ensure-casks --suggest-limit --only --skip --greedy-mode; do
    run "$SCRIPT" "$opt"
    [ "$status" -eq 2 ]
    [[ "$output" == *"Missing value for $opt"* ]]
  done
}

@test "non-numeric --suggest-limit is rejected at parse time (#3)" {
  run "$SCRIPT" --suggest-limit abc
  [ "$status" -eq 2 ]
  [[ "$output" == *"Invalid --suggest-limit: 'abc'"* ]]
}

@test "--suggest-limit accepts integers, including leading zeros (#3)" {
  parse_args --suggest-limit 08
  [ "$SUGGEST_LIMIT" -eq 8 ]
}

@test "unknown section names in --only / --skip are rejected (#4)" {
  run "$SCRIPT" --only brw
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown section 'brw' in --only"* ]]
  run "$SCRIPT" --skip "npm,foo"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown section 'foo' in --skip"* ]]
}

@test "--only accepts valid names with spaces (#4)" {
  parse_args --only "brew, npm"
  section_enabled npm
}

@test "invalid --greedy-mode exits 2" {
  run "$SCRIPT" --greedy-mode sometimes
  [ "$status" -eq 2 ]
  [[ "$output" == *"Invalid --greedy-mode: 'sometimes'"* ]]
}

@test "--json prints only the JSON object on stdout (#5)" {
  require_cmd jq
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/brew"
  chmod +x "$BATS_TEST_TMPDIR/bin/brew"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr "$SCRIPT" --dry-run --only brew --json
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.brew == "OK"'
  [[ "$stderr" == *"Summary:"* ]]
}

@test "json_escape escapes quotes and backslashes (#5)" {
  [ "$(json_escape 'a"b\c')" = 'a\"b\\c' ]
}
