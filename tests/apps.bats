#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
}

@test "list_apps lists top-level .app bundles of ~/Applications, sorted (#21)" {
  mkdir -p "$HOME/Applications/Zed.app" "$HOME/Applications/Alpha.app" \
    "$HOME/Applications/Folder/Nested.app" "$HOME/Applications/notes.txt.d"
  run list_apps
  mine="$(printf '%s\n' "$output" | grep -F "$HOME/Applications/")"
  [ "$mine" = "$(printf '%s\n%s' "$HOME/Applications/Alpha.app" "$HOME/Applications/Zed.app")" ]
}

@test "cask_latest_version_dir picks the newest version dir and skips .metadata (#21)" {
  cdir="$BATS_TEST_TMPDIR/Caskroom/foo"
  mkdir -p "$cdir/1.0" "$cdir/2.0" "$cdir/.metadata"
  touch -t 202001010000 "$cdir/1.0"
  touch -t 202101010000 "$cdir/2.0"
  touch -t 202201010000 "$cdir/.metadata"
  [ "$(cask_latest_version_dir "$cdir")" = "2.0" ]
}

@test "cask_latest_version_dir prints nothing for an empty or missing dir (#21)" {
  mkdir -p "$BATS_TEST_TMPDIR/Caskroom/empty"
  [ -z "$(cask_latest_version_dir "$BATS_TEST_TMPDIR/Caskroom/empty")" ]
  [ -z "$(cask_latest_version_dir "$BATS_TEST_TMPDIR/Caskroom/missing")" ]
}

@test "inventory classifies apps from list_apps (#21)" {
  mkdir -p "$BATS_TEST_TMPDIR/apps/Store.app/Contents/_MASReceipt" "$BATS_TEST_TMPDIR/apps/Plain.app"
  list_apps() { printf '%s\n' "$BATS_TEST_TMPDIR/apps/Plain.app" "$BATS_TEST_TMPDIR/apps/Store.app"; }
  have_cmd() { [ "$1" != "brew" ] && command -v "$1" >/dev/null 2>&1; }
  RUN_INVENTORY=1
  inventory_apps
  log_has "Inventory: MAS | Store |"
  log_has "Inventory: UNMANAGED | Plain |"
  log_has "Inventory: 1 unmanaged app(s) found."
}

@test "regex_escape makes app names match literally (#19)" {
  pattern="$(regex_escape "Foo (Beta)+ [x].app/Contents/MacOS")"
  [[ "/Applications/Foo (Beta)+ [x].app/Contents/MacOS/foo" =~ $pattern ]]
  run bash -c '[[ "/Applications/Foo Beta  x.app/Contents/MacOS" =~ $1 ]]' _ "$pattern"
  [ "$status" -ne 0 ]
  [ "$(regex_escape 'a.b*c')" = 'a\.b\*c' ]
}

@test "app_is_running detects an app whose name has regex characters (#19)" {
  [ "$(uname -s)" = "Darwin" ] || skip "pgrep -q is macOS-specific"
  bundle="$BATS_TEST_TMPDIR/Foo (Beta)+.app"
  mkdir -p "$bundle/Contents/MacOS"
  cp /bin/sleep "$bundle/Contents/MacOS/foo"
  "$bundle/Contents/MacOS/foo" 30 &
  pid=$!
  app_is_running "Foo (Beta)+.app"
  run app_is_running "Foo Beta.app"
  kill "$pid"
  [ "$status" -ne 0 ]
}
