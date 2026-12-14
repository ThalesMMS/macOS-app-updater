# Release checklist

Use this checklist before creating a Git tag or GitHub release for `macOS-app-updater`.

## Current recommendation

This project looks useful, but it does **not** yet present enough release hygiene to claim a stable `v1.0.0`.

For now, prefer:
- `v0.x.y` for early normal releases
- `v0.x.y-beta.N` or `v0.x.y-rc.N` for prereleases

## Pre-tag checks

- [ ] Read `README.md` and confirm prerequisites / examples still match the script.
- [ ] Update `CHANGELOG.md` with the user-visible changes in the release.
- [ ] Confirm CI is green on the commit being tagged (ShellCheck, bats on macOS `/bin/bash` 3.2, dry-run smoke test).
- [ ] Run `bash -n update-all.sh`, `shellcheck update-all.sh` and `bats tests/` locally.
- [ ] Run `./update-all.sh --help`.
- [ ] Run at least one manual smoke test on macOS:
  - [ ] `./update-all.sh --dry-run`
  - [ ] a basic run path that exercises the sections you changed
- [ ] Confirm the logging path and option descriptions are still accurate.
- [ ] Confirm the release notes do not overstate support, safety, or compatibility.

## Tagging guidance

Examples:
- prerelease: `v0.1.0-beta.1`
- release candidate: `v0.1.0-rc.1`
- early normal release: `v0.1.0`

## Packaging (manual)

There is no release workflow; build the assets from the tag and attach them to the GitHub release by hand:

```bash
TAG=v0.1.0
NAME=macOS-app-updater
mkdir -p dist
git show "$TAG:update-all.sh" > dist/update-all.sh
git archive --format=tar.gz --prefix="$NAME-$TAG/" -o "dist/$NAME-$TAG.tar.gz" "$TAG"
git archive --format=zip --prefix="$NAME-$TAG/" -o "dist/$NAME-$TAG.zip" "$TAG"
(cd dist && shasum -a 256 update-all.sh "$NAME-$TAG.tar.gz" "$NAME-$TAG.zip" > "$NAME-$TAG-SHA256SUMS.txt")
```

Verify the script version and the SHA256 of `update-all.sh` in the public tap formula before publishing. Then create the GitHub release for the tag and upload the four files in `dist/`. Mark any tag containing `-` as a **prerelease**.

## Gates for the first stable release (`v1.0.0`)

Do **not** call the project stable until these are true:
- [ ] Core paths have been exercised on a real macOS machine, not only `--help`.
- [ ] The behavior for missing tools (`brew`, `npm`, `mas`) is documented and manually verified.
- [ ] Risky or surprising behaviors are documented clearly in the README and release notes.
- [ ] At least one release cycle has been done with the packaging steps above, and the published checksums verified.
- [ ] The maintainer is comfortable supporting the CLI surface as a stable contract.
