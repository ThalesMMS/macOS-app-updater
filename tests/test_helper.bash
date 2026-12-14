# Shared setup for the bats suite: isolates HOME/TMPDIR and sources the script
# (sourcing defines the functions without running main).

SCRIPT="${BATS_TEST_DIRNAME}/../update-all.sh"
# shellcheck disable=SC2034 # Read by bats tests.
FIXTURES="${BATS_TEST_DIRNAME}/fixtures"

bats_require_minimum_version 1.5.0

common_setup() {
  export HOME="${BATS_TEST_TMPDIR}/home"
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  mkdir -p "$HOME" "$TMPDIR"
  # shellcheck source=/dev/null
  source "$SCRIPT"
  LOG_FILE="${BATS_TEST_TMPDIR}/test.log"
  : > "$LOG_FILE"
  # shellcheck disable=SC2034 # Read by the sourced script.
  QUIET=1
}

# Skip a test that needs a macOS-only tool (plutil, pgrep -q, ...). CI runs
# the suite on macOS, where these tests always run.
require_cmd() {
  command -v "$1" >/dev/null 2>&1 || skip "$1 not available"
}

# Usage: log_has <fixed string>
log_has() {
  grep -qF -- "$1" "$LOG_FILE"
}
