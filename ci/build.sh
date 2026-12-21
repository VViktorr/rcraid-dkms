#!/usr/bin/env bash
set -euo pipefail
base=$PWD
work=$1
cd "$work"
mkdir -p report
test "$(git -C distro rev-parse HEAD)" = "$DIST_COMMIT"
printf '%s\n' "$DIST_COMMIT" >report/commit.txt
rpm=raidxpert2-9.3.3_00302-1.x86_64.rpm
curl -fLSs --retry 4 "https://raw.githubusercontent.com/DesktopECHO/rcraid-nvme/7ef6506b1dc6427ea9a1eabff5c83dd84e10c3fc/$rpm" -o "$rpm"
echo "b6fe356b8ab56dda8d7334fd090831247505022e59e963c889d4b5db9b54de08  $rpm" | sha256sum -c -
mkdir rpm
rpm2cpio "$rpm" | (cd rpm && cpio -id --no-absolute-filenames './usr/src/rcraid-9.3.3/src/*')
PREPARE_ONLY=1 sh "$base/build-9.3.3.sh" rpm/usr/src/rcraid-9.3.3/src distro external
cp "$base/ci/module.sh" module.sh
cd distro
# Avoid the random GNU redirector. Keep all source digests unchanged.
find packages -name package.mk -print0 | xargs -0 sed -i -E 's#https://ftpmirror[.]gnu[.]org/(gnu/)?#https://ftp.gnu.org/gnu/#g'
if [[ "$EXPECTED_RELEASE" == 7.4.0-rc4 ]]; then bash "$base/ci/kernel-source.sh"; fi
# Meson rejects the runner's fallback OpenSSL dependency in kmod's .pc file.
# Only host depmod is needed here. Keep target kmod and kernel signing intact.
if [[ "$EXPECTED_RELEASE" == 7.4.0-rc7 ]]; then
  kmod=packages/sysutils/kmod/package.mk
  sed -i '/^PKG_MESON_OPTS_HOST=/s/PKG_MESON_OPTS_COMMON}/PKG_MESON_OPTS_COMMON\/\/-Dopenssl=enabled\/-Dopenssl=disabled}/' "$kmod"
  grep -q '^PKG_MESON_OPTS_HOST=.*-Dopenssl=disabled' "$kmod"
fi
recipe=packages/linux/package.mk
test "$(grep -c '^  DTC_FLAGS=-@ kernel_make .* modules$' "$recipe")" = 1
sed -i '/^  DTC_FLAGS=-@ kernel_make .* modules$/a\  . "$ROOT/../module.sh"' "$recipe"
bash -n "$recipe"
export PROJECT=Generic DEVICE=Generic ARCH=x86_64
export LC_ALL=en_US.UTF-8
./scripts/build linux >../build.log 2>&1 || { tail -100 ../build.log; exit 1; }
test -s ../report/module.sha256
