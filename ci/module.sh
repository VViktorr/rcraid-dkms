# Sourced in the package's make_target after its bzImage and modules build.
(
  set -e -o pipefail
  cd "$PKG_BUILD"
  out="$ROOT/../report"
  mod="$ROOT/../external"
  test -s Module.symvers
  test -s arch/x86/boot/bzImage
  test -s vmlinux
  release=$(cat include/config/kernel.release)
  case "$release" in
    "$EXPECTED_RELEASE"*) ;;
    *) echo "Unexpected kernel release $release"; exit 1 ;;
  esac
  printf '%s\n' "$release" > "$out/release.txt"
  cp .config "$out/kernel.config"
  sha256sum Module.symvers arch/x86/boot/bzImage > "$out/kernel.sha256"
  unset KBUILD_EXTRA_SYMBOLS KBUILD_MODPOST_WARN
  kernel_make M="$(realpath "$mod")" modules 2>&1 | tee "$out/module.log"
  ko="$mod/rcraid.ko"
  test -s "$ko"
  if grep -q '^CONFIG_MODULE_SIG=y' .config; then
    hash=$(sed -n 's/^CONFIG_MODULE_SIG_HASH="\(.*\)"/\1/p' .config)
    scripts/sign-file "$hash" certs/signing_key.pem certs/signing_key.x509 "$ko"
    test -n "$(/usr/sbin/modinfo -F signer "$ko")"
  elif [ "$EXPECTED_RELEASE" = 7.4.0-rc7 ]; then
    echo "Expected Hades module signing"; exit 1
  fi
  /usr/sbin/modinfo "$ko" > "$out/modinfo.txt"
  grep -Ei '^(alias:.*v00001022d000043BD|vermagic:|signer:)' "$out/modinfo.txt"
  grep -Eiq '^alias:.*v00001022d000043BD' "$out/modinfo.txt"
  test "$(/usr/sbin/modinfo -F vermagic "$ko" | cut -d' ' -f1)" = "$release"
  sha256sum "$ko" > "$out/module.sha256"
)
