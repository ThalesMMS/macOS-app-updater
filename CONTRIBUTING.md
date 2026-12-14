# Contributing

Thanks for helping improve macOS App Updater.

## Good first contributions

- fix incorrect or stale documentation
- improve error messages or help text
- tighten safety checks around package-manager calls
- add small, well-scoped flags that fit the script's current design

## Before you open a pull request

1. Keep changes focused. This repo is a single-script utility, so small PRs are easier to review.
2. Update `README.md` when behavior or flags change.
3. Update `CHANGELOG.md` for user-visible changes.
4. Validate the script locally:

```bash
bash -n update-all.sh
./update-all.sh --help >/dev/null
shellcheck update-all.sh
bats tests/
```

The test suite uses [bats-core](https://github.com/bats-core/bats-core) (`brew install bats-core`). Tests source `update-all.sh`, which only defines functions (everything runs from `main`), and stub external commands such as `brew`, `npm` and `curl` with shell functions; fixtures live in `tests/fixtures/`. Tests that need macOS-only tools (`plutil`, `pgrep -q`) are skipped elsewhere; CI runs the whole suite on macOS with the system `/bin/bash` 3.2.

If you change execution behavior, include the exact command you used for testing and whether it was run with `--dry-run`.

## Pull request notes

Please include:

- what changed
- why it helps
- link the related issue, if applicable
- any macOS, Homebrew, npm, or `mas` assumptions
- log excerpts only after removing personal paths, usernames, tokens, and other sensitive details

Follow `.github/pull_request_template.md` for the summary, linked issue, and interface checklist.

## Interface changes

These are what users and scripts rely on, so changes to them must be called out in the PR, documented in `README.md` and noted in `CHANGELOG.md`:

- command-line flags and the config file format
- exit codes
- the `--json` summary keys and their values
- the log file location and naming

## Scope guardrails

This project aims to stay simple:

- no background daemons
- no hidden telemetry
- no automatic remote uploads
- no destructive cleanup beyond the script's documented package-manager actions

When in doubt, prefer the smallest clear improvement.
