#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/environment.sh"

# Ensure standard POSIX tools (/usr/bin/diff, sed, awk, make) take precedence over
# third-party IDE SDK shims that may appear earlier in the user's PATH.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:$PATH"

PREFIX="$FERRY_ROOT/.build/deps"

prepare_libusb() {
    local VERSION=1.0.29
    local SHA256=5977fc950f8d1395ccea9bd48c06b3f808fd3c2c961b44b0c2e6e29fc3a70a85
    local ARCHIVE="$FERRY_ROOT/.cache/libusb-$VERSION.tar.bz2"
    if [[ -f "$PREFIX/lib/pkgconfig/libusb-1.0.pc" ]] && pkg-config --exists libusb-1.0; then
        local actual_prefix
        actual_prefix="$(pkg-config --variable=prefix libusb-1.0)"
        if [[ "$actual_prefix" == "$PREFIX" && -f "$PREFIX/lib/libusb-1.0.0.dylib" ]]; then
            return 0
        fi
    fi
    if [[ ! -f "$ARCHIVE" ]]; then
        curl --fail --location --retry 3 "https://github.com/libusb/libusb/releases/download/v$VERSION/libusb-$VERSION.tar.bz2" -o "$ARCHIVE"
    fi
    local actual_sha
    actual_sha="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
    [[ "$actual_sha" == "$SHA256" ]] || { echo 'libusb 源码校验失败' >&2; exit 1; }
    rm -rf "$FERRY_ROOT/.cache/libusb-$VERSION"
    tar -xjf "$ARCHIVE" -C "$FERRY_ROOT/.cache"
    (
        cd "$FERRY_ROOT/.cache/libusb-$VERSION"
        ./configure --prefix="$PREFIX" --disable-static --disable-tests-build --disable-examples-build CFLAGS="-O2 -mmacosx-version-min=14.0"
        make -j4
        make install
    )
}

prepare_libwebp() {
    local VERSION=1.6.0
    local SHA256=e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564
    local ARCHIVE="$FERRY_ROOT/.cache/libwebp-$VERSION.tar.gz"
    if [[ -f "$PREFIX/lib/pkgconfig/libwebpmux.pc" ]] && pkg-config --exists libwebpmux; then
        local actual_prefix
        actual_prefix="$(pkg-config --variable=prefix libwebpmux)"
        if [[ "$actual_prefix" == "$PREFIX" \
            && -f "$PREFIX/lib/libwebpmux.a" \
            && -f "$PREFIX/lib/libwebp.a" \
            && -f "$PREFIX/lib/libsharpyuv.a" \
            && -f "$PREFIX/include/webp/encode.h" \
            && -f "$PREFIX/include/webp/mux.h" ]]; then
            return 0
        fi
    fi
    if [[ ! -f "$ARCHIVE" ]]; then
        curl --fail --location --retry 3 "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$VERSION.tar.gz" -o "$ARCHIVE"
    fi
    local actual_sha
    actual_sha="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
    [[ "$actual_sha" == "$SHA256" ]] || { echo 'libwebp 源码校验失败' >&2; exit 1; }
    local work_root="${TMPDIR:-/tmp}"
    if [[ ! -d "$work_root" || ! -w "$work_root" ]]; then
        work_root="/tmp"
    fi
    local work_dir
    work_dir="$(mktemp -d "$work_root/ferry-libwebp.XXXXXX")"
    trap 'rm -rf "$work_dir"' RETURN
    tar -xzf "$ARCHIVE" -C "$work_dir"
    (
        export TMPDIR="$work_root"
        cd "$work_dir/libwebp-$VERSION"
        ./configure \
            --prefix="$PREFIX" \
            --enable-static \
            --disable-shared \
            --disable-libwebpdemux \
            --disable-gl \
            --disable-sdl \
            --disable-png \
            --disable-jpeg \
            --disable-tiff \
            --disable-gif \
            CFLAGS="-O2 -mmacosx-version-min=14.0 -fdebug-prefix-map=$work_dir=/ferry-deps -ffile-prefix-map=$work_dir=/ferry-deps"
        make -j4
        make install
    )
    rm -rf "$work_dir"
    trap - RETURN
}

prepare_libusb
prepare_libwebp
