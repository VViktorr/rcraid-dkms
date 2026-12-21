#!/bin/sh
# Compile only. Input is the extracted 9.3.3.302 src directory.
set -eu
[ "$#" -eq 3 ] || { echo "Usage: sh build-9.3.3.sh SRC KERNEL_BUILD NEW_OUTPUT_DIR" >&2; exit 2; }
src=$(realpath "$1")
kernel=$(realpath "$2")
if [ "${PREPARE_ONLY:-0}" != 1 ]; then test -s "$kernel/Module.symvers"; fi
mkdir -- "$3"
out=$(realpath "$3")
cp -R "$src/." "$out/"
cd "$out"
sha256sum -c - <<'HASH'
e7fbfbff6d9239b763050c93344425df006f2102a8c37a7bb524b0c9b8cc1f8d  Makefile
8953c686b2f10aea1b88c92a4bd90ba53afdd366eee99b8a6795f3754d5b431c  rc_init.c
01a989c5b1d96d2843ba697df47338cac365603afc8da132cd6861fd1129daa8  rc_msg.c
70bedd6652f5b2beccf64152de17fdb6a4008adbd55691a83b9d279cfc2b297d  rcblob_v2.x86_64
HASH
sed -i 's/^EXTRA_CFLAGS/ccflags-y/' Makefile
sed -i 's/struct block_device \*bdev/struct gendisk *bdev/g;s/from_timer(/timer_container_of(/g;s/del_timer_sync(/timer_delete_sync(/g' rc_init.c rc_msg.c
ln -s rcblob_v2.x86_64 rcblob.x86_64.o
[ "${PREPARE_ONLY:-0}" != 1 ] || exit 0
make -C "$kernel" M="$out" modules
readelf -p .modinfo rcraid.ko | grep -i 'pci:v00001022d000043BD'
