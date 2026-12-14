#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  MACOS_VERSION="15.0"
  # curl stub: the "URL" is a fixture file name.
  curl() { cat "$FIXTURES/${*: -1}"; }
}

@test "appcast: skips sparkle:channel items and items needing a newer macOS (#16)" {
  [ "$(appcast_latest_version appcast-channels.xml)" = "5.1" ]
}

@test "appcast: without a known macOS version only channels are filtered (#16)" {
  MACOS_VERSION=""
  [ "$(appcast_latest_version appcast-channels.xml)" = "5.3" ]
}

@test "appcast: element form, unordered items, prerelease keywords" {
  [ "$(appcast_latest_version appcast-elements.xml)" = "1.10" ]
}

@test "appcast: falls back to sparkle:version when there is no shortVersionString" {
  [ "$(appcast_latest_version appcast-buildonly.xml)" = "1203" ]
}

@test "appcast: unreadable feed prints nothing" {
  curl() { return 22; }
  [ -z "$(appcast_latest_version https://example.invalid/feed.xml)" ]
}

@test "appcast: a minified feed with every item on one line (#16)" {
  curl() { tr -d '\n' < "$FIXTURES/${*: -1}"; }
  [ "$(appcast_latest_version appcast-channels.xml)" = "5.1" ]
}
