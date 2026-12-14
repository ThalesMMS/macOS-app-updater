#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  require_cmd plutil
  URLS="$BATS_TEST_TMPDIR/curl.urls"
  : > "$URLS"
  DRY_RUN=0
  APPS="$BATS_TEST_TMPDIR/apps"
  mkdir -p "$APPS"
  STOREFRONT_JSON="$FIXTURES/itunes-storefront.json"
  define_stubs
}

# Stubs are defined after the script is sourced, which would otherwise replace them.
define_stubs() {
  # Fake App Store apps: "<name>|<bundle id>|<local version>" lines in $APPS/list.
  add_app() {
    printf '%s|%s|%s\n' "$1" "$2" "$3" >> "$APPS/list"
  }
  list_mas_apps() { cut -d'|' -f1 "$APPS/list" | sed "s|^|$APPS/|; s|$|.app|"; }
  get_bundle_id() { grep "^$(basename "$1" .app)|" "$APPS/list" | cut -d'|' -f2; }
  get_app_version() { grep "^$(basename "$1" .app)|" "$APPS/list" | cut -d'|' -f3; }
  appstore_country() { printf 'br'; }
  have_cmd() { [ "$1" != "mas" ] && command -v "$1" >/dev/null 2>&1; }
  sleep() { :; }

  # Serves the storefront fixture for country=br and the US fixture for country=us.
  curl() {
    local url="${*: -1}"
    printf '%s\n' "$url" >> "$URLS"
    case "$url" in
      *country=br*) cat "$STOREFRONT_JSON" ;;
      *country=us*) cat "$FIXTURES/itunes-us.json" ;;
    esac
  }
}

@test "App Store: one batched lookup per storefront, US fallback only for missing ids (#15)" {
  add_app "Microsoft Word" com.microsoft.Word 16.100
  add_app "Xcode" com.apple.dt.Xcode 27.1
  add_app "Slack" com.tinyspeck.slackmacgap 4.40.0
  update_mas
  [ "$(grep -c . "$URLS")" -eq 2 ]
  grep -q 'bundleId=com.microsoft.Word,com.apple.dt.Xcode,com.tinyspeck.slackmacgap&country=br' "$URLS"
  grep -q 'bundleId=com.tinyspeck.slackmacgap&country=us' "$URLS"
  log_has "App Store: OUTDATED   Microsoft Word local=16.100 latest=16.114.1"
  log_has "App Store: up-to-date Xcode (27.1)"
  log_has "App Store: OUTDATED   Slack local=4.40.0 latest=4.52.182"
  [ "$MAS_OUTDATED_COUNT" -eq 2 ]
  [ "$STATUS_MAS" = "OK" ]
}

@test "App Store: bundle ids are matched case-insensitively (#15)" {
  add_app "Microsoft Word" com.Microsoft.word 16.114.1
  update_mas
  log_has "App Store: up-to-date Microsoft Word (16.114.1)"
}

@test "App Store: lookups are chunked (#15)" {
  local i
  for i in $(seq 1 55); do add_app "App$i" "com.example.app$i" 1.0; done
  STOREFRONT_JSON="$FIXTURES/itunes-empty.json"
  update_mas
  # 2 storefront chunks (50 + 5) and 2 US fallback chunks.
  [ "$(grep -c 'country=br' "$URLS")" -eq 2 ]
  [ "$(grep -c 'country=us' "$URLS")" -eq 2 ]
  [ "$STATUS_MAS" = "WARN" ]
}

@test "App Store: a non-comparable local version is not reported as outdated (#17)" {
  add_app "Microsoft Word" com.microsoft.Word ""
  add_app "Xcode" com.apple.dt.Xcode "Build 5898"
  update_mas
  [ "$MAS_OUTDATED_COUNT" -eq 0 ]
  log_has "App Store: ?          Microsoft Word local=? lookup=16.114.1"
  log_has "App Store: ?          Xcode local=Build 5898 lookup=27.1"
}

@test "App Store: a lookup older than the installed app is a stale lookup" {
  add_app "Xcode" com.apple.dt.Xcode 27.2
  update_mas
  log_has "App Store: STALE-LOOKUP Xcode local=27.2 lookup=27.1"
  [ "$STATUS_MAS" = "WARN" ]
}

@test "App Store: a network failure is not a missing listing" {
  add_app "Xcode" com.apple.dt.Xcode 27.1
  curl() { return 28; }
  update_mas
  [ "$STATUS_MAS" = FAILED ]
  [ "$(exit_code)" = 1 ]
  ! log_has "not found in storefront"
}

@test "App Store: malformed responses fail the lookup" {
  add_app "Xcode" com.apple.dt.Xcode 27.1
  curl() { echo '<html>'; }
  update_mas
  [ "$STATUS_MAS" = FAILED ]
}

@test "App Store: check-only retrieves versions without opening the store" {
  add_app "Xcode" com.apple.dt.Xcode 26.0
  open() { touch "$APPS/opened"; }
  CHECK_ONLY=1
  OPEN_APPSTORE=1
  update_mas
  [ "$MAS_OUTDATED_COUNT" = 1 ]
  [ ! -e "$APPS/opened" ]
  [[ "$ITEMS" == *'"latest":"27.1"'* ]]
}
