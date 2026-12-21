#!/usr/bin/env bash
set -euo pipefail
base=$PWD
work=$1
cd "$work"
mkdir -p report
test "$(git -C distro rev-parse HEAD)" = "$DIST_COMMIT"
printf '%s\n' "$DIST_COMMIT" >report/commit.txt
if [[ "${2:-}" == prepare ]]; then
  rpm=raidxpert2-9.3.3_00302-1.x86_64.rpm
  echo "b6fe356b8ab56dda8d7334fd090831247505022e59e963c889d4b5db9b54de08  $rpm" | sha256sum -c -
  mkdir rpm
  rpm2cpio "$rpm" | (cd rpm && cpio -id --no-absolute-filenames './usr/src/rcraid-9.3.3/src/*')
  PREPARE_ONLY=1 sh "$base/build-9.3.3.sh" rpm/usr/src/rcraid-9.3.3/src distro external
  cp "$base/ci/module.sh" module.sh
  cd distro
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
else
  cd distro
fi
export PROJECT=Generic DEVICE=Generic ARCH=x86_64
export LC_ALL=en_US.UTF-8
if [[ "${2:-}" == prepare ]]; then
  ( ./scripts/build ccache:host && ./scripts/build toolchain ) >../toolchain.log 2>&1 || { tail -100 ../toolchain.log; exit 1; }
  exit 0
fi
./scripts/build linux >../build.log 2>&1 || { tail -100 ../build.log; exit 1; }
test -s ../report/module.sha256
