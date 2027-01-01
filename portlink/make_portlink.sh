#!/bin/sh
# Builds portlink for Linux, Windows 64-bit and Windows 32-bit into out/.
set -e
cd "$(dirname "$0")"
mkdir -p out/linux out/win64 out/win32
FLAGS="-std=gnu99 -O2 -s -Wall -Wextra -Wshadow -Wconversion -Wno-sign-conversion"
gcc $FLAGS -o out/linux/portlink portlink.c
x86_64-w64-mingw32-gcc $FLAGS -static -o out/win64/portlink.exe portlink.c -lws2_32
i686-w64-mingw32-gcc $FLAGS -static -march=i686 -Wl,--major-subsystem-version,5,--minor-subsystem-version,1 \
  -o out/win32/portlink.exe portlink.c -lws2_32
sha256sum out/*/portlink*
echo "newest glibc symbol: $(objdump -T out/linux/portlink | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -1)"
for f in out/win*/portlink.exe; do echo "$f"; x86_64-w64-mingw32-objdump -p "$f" | grep -E 'DLL Name|MajorSubsystem|MinorSubsystem'; done
