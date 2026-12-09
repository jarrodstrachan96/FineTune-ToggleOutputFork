#!/bin/zsh
# Publishes a GitHub release that FinerTune's in-app updater can install.
#
#   scripts/release.sh 1.9.0.2              # release notes generated from commits
#   scripts/release.sh 1.9.0.2 notes.md     # release notes from a file
#
# Sets the version in scripts/version.env, builds the app (scripts/build-app.sh),
# zips it as FinerTune-<version>.zip, commits, tags v<version>, pushes, and creates
# the GitHub release with the zip attached. The updater reads the latest release of
# the repository in FineTune/Info.plist (FinerTuneReleasesRepository), which must be
# public for it to find them.
set -euo pipefail
cd "${0:A:h}/.."

VERSION="${1:?usage: scripts/release.sh <version> [notes file]}"
NOTES="${2:-}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "Version must look like 1.9.0.2" >&2; exit 2; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first." >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  echo "Tag v$VERSION already exists." >&2; exit 1
fi

source scripts/version.env
BUILD=$((BUILD + 1))
sed -i '' -e "s/^VERSION=.*/VERSION=$VERSION/" -e "s/^BUILD=.*/BUILD=$BUILD/" scripts/version.env

scripts/build-app.sh
ZIP="build/FinerTune-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/FinerTune.app "$ZIP"

git commit -q -m "Release $VERSION" scripts/version.env
git tag "v$VERSION"
git push -q
git push -q origin "v$VERSION"

if [[ -n "$NOTES" ]]; then
  gh release create "v$VERSION" "$ZIP" --title "FinerTune $VERSION" --notes-file "$NOTES"
else
  gh release create "v$VERSION" "$ZIP" --title "FinerTune $VERSION" --generate-notes
fi
echo "Released FinerTune $VERSION"
