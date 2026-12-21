#!/usr/bin/env bash
# Called in the distribution checkout. Repackage an exact Git object locally.
set -euo pipefail
case "$EXPECTED_RELEASE" in
  7.4.0-rc4) rev=b6a9fa34ce4187cb69d3c588a4bbffc31ce5db8f; version=7.4-rc4; original=9f13091e6dd2d3576ad86e0c42ffa76b9993805a3f3a00f06981b242ea48aef9 ;;
  7.4.0-rc7) rev=0c2bc7e77f8a46125d6da37a048612fe7dd4be24; version=7.4-rc7; original=cd2dcf0b09e287d82d400897db820882f87e7a3b4824d8ea58513e0d41a0f0e4 ;;
  *) exit 1 ;;
esac
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
git init -q "$repo"
for upstream in https://github.com/torvalds/linux.git https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git; do
  if git -C "$repo" fetch --no-tags --depth=1 "$upstream" "refs/tags/v$version"; then break; fi
done
test "$(git -C "$repo" rev-parse 'FETCH_HEAD^{commit}')" = "$rev"
archive="$PWD/../linux-$version.tar.gz"
git -C "$repo" archive --format=tar --prefix="linux-$version/" "$rev" | gzip -n -1 > "$archive"
digest=$(sha256sum "$archive" | cut -d' ' -f1)
printf 'Commit %s\nArchive SHA256 %s\n' "$rev" "$digest" >../report/kernel-source.txt
# Our gzip envelope differs from codeload. Pin its checksum in the CI workspace only.
grep -q "$original" packages/linux/package.mk
sed -i "s/$original/$digest/" packages/linux/package.mk
mkdir -p sources/linux
target="sources/linux/linux-$version.tar.gz"
mv "$archive" "$target"
echo "$rev" > "$target.url"
echo "$digest" > "$target.sha256"
echo "$digest  $target" | sha256sum --check
