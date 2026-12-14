#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  CONFIG="$XDG_CONFIG_HOME/update-all/config"
  mkdir -p "$(dirname "$CONFIG")"
}

@test "config: one option per line, comments and blank lines ignored (#24)" {
  cat > "$CONFIG" <<'CFG'
# defaults for my Mac
--check-self-updaters

  --greedy-mode off
--brewfile ~/My Brewfile
CFG
  load_config
  [ "$CONFIG_FILE" = "$CONFIG" ]
  parse_args ${CONFIG_ARGS[@]+"${CONFIG_ARGS[@]}"}
  [ "$RUN_SELF_UPDATERS" -eq 1 ]
  [ "$GREEDY_MODE" = "off" ]
  [ "$BREWFILE_PATH" = "$HOME/My Brewfile" ]
}

@test "config: command-line options override the config file (#24)" {
  printf -- '--greedy-mode off\n--only brew\n' > "$CONFIG"
  load_config --greedy-mode all
  parse_args ${CONFIG_ARGS[@]+"${CONFIG_ARGS[@]}"} --greedy-mode all --only npm
  [ "$GREEDY_MODE" = "all" ]
  [ "$ONLY_SECTIONS" = "npm" ]
}

@test "config: a last line without a trailing newline is read (#24)" {
  printf -- '--notify' > "$CONFIG"
  load_config
  [ "${CONFIG_ARGS[*]}" = "--notify" ]
}

@test "config: --no-config ignores the file (#24)" {
  printf -- '--bogus-option\n' > "$CONFIG"
  load_config --no-config
  [ -z "$CONFIG_FILE" ]
  [ "${#CONFIG_ARGS[@]}" -eq 0 ]
  run "$SCRIPT" --no-config --only npm --skip npm
  [ "$status" -eq 0 ]
}

@test "config: an invalid option in the file exits 2 (#24)" {
  printf -- '--bogus-option\n' > "$CONFIG"
  run "$SCRIPT" --only npm --skip npm
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --bogus-option"* ]]
}

@test "config: the file used is logged (#24)" {
  printf -- '--notify\n' > "$CONFIG"
  run "$SCRIPT" --only npm --skip npm
  [ "$status" -eq 0 ]
  [[ "$output" == *"Config file: $CONFIG"* ]]
}
