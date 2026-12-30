#!/usr/bin/env bash
# Builds the signed APK and publishes it as a GitHub release.
# First raise version AND build number in pubspec.yaml, describe the changes in CHANGELOG.md, commit and push.
# With --no-build the existing APK is used.
set -euo pipefail
cd "$(dirname "$0")/.."
env=~/.local/opt/android-env.sh; [ ! -f "$env" ] || . "$env"
version=$(sed -n 's/^version: \([0-9.]*\)+.*/\1/p' pubspec.yaml)
[ -z "$(git status --porcelain)" ] || { echo "Please commit first."; exit 1; }
[ -z "$(git ls-remote origin "refs/tags/v$version")" ] || { echo "$version is already released."; exit 1; }
[ "${1:-}" = --no-build ] || tool/build.sh
apk=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
bt=$(ls -d "$ANDROID_HOME"/build-tools/* | tail -1)
grep -q "versionName='$version'" <<<"$("$bt/aapt2" dump badging "$apk")" || { echo "The APK is not version $version."; exit 1; }
grep -q 6fdcb015add794b4faba86d678357a06eece04b9 <<<"$("$bt/apksigner" verify --print-certs "$apk")" || { echo "Wrong signature."; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp "$apk" "$tmp/digitize-$version.apk"
(cd "$tmp" && sha256sum ./*.apk > SHA256SUMS)
awk -v v="## $version" '$0==v{on=1;next} /^## /{on=0} on' CHANGELOG.md > "$tmp/NOTES.md"
[ -s "$tmp/NOTES.md" ] || { echo "CHANGELOG.md has no entry for $version."; exit 1; }
remote=$(git remote get-url origin)
git -C "$tmp" init -qb release-apk
git -C "$tmp" add .
git -C "$tmp" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -qm "APK $version"
git -C "$tmp" push -qf "$remote" release-apk
git tag "v$version"
git push -q origin "v$version"
echo "Pushed v$version. GitHub creates the release in about a minute."
