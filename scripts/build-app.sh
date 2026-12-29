#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/environment.sh"

BUILD_DIR="${FERRY_BUILD_DIR:-$FERRY_ROOT/.build}"
DIST_DIR="${FERRY_DIST_DIR:-$FERRY_ROOT/dist}"
SIGN_IDENTITY="${FERRY_MAC_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${FERRY_MAC_NOTARY_PROFILE:-}"

if [[ -n "$NOTARY_PROFILE" && ( -z "$SIGN_IDENTITY" || "$SIGN_IDENTITY" == "-" ) ]]; then
    echo "错误：启用 Apple 公证（FERRY_MAC_NOTARY_PROFILE）必须先配置正式签名身份 FERRY_MAC_SIGN_IDENTITY。" >&2
    exit 1
fi

mkdir -p "$BUILD_DIR" "$DIST_DIR"
APP="$DIST_DIR/Ferry.app"

# Never overwrite an .app bundle while its executable or helper is still running;
# in-place or atomic swaps on an active locally signed bundle can break macOS TCC attribution.
if [[ -d "$APP" ]]; then
    APP_REAL="$(cd "$APP" && pwd -P)"
    if pgrep -f "$APP_REAL/Contents/MacOS/Ferry" >/dev/null 2>&1 \
        || pgrep -f "$APP_REAL/Contents/Helpers/ferry-engine" >/dev/null 2>&1; then
        echo "错误：检测到 $APP 或其 helper 仍在运行，禁止替换正在使用的应用包。" >&2
        echo "请先完全退出 Ferry，或设置 FERRY_DIST_DIR=/tmp/ferry-staging 构建到独立目录。" >&2
        exit 1
    fi
fi

python3 "$FERRY_ROOT/scripts/check_localization.py"
python3 "$FERRY_ROOT/scripts/check_release.py" versions

swift_options=(
    -c release
    --disable-sandbox
    -Xswiftc -file-prefix-map -Xswiftc "$FERRY_ROOT=/ferry"
    -Xswiftc -debug-prefix-map -Xswiftc "$FERRY_ROOT=/ferry"
)
# Keep SwiftPM's release scratch directory outside $FERRY_ROOT and $HOME so:
# 1) SwiftPM's synthesized Bundle.module fallback path never leaks local checkout or user paths;
# 2) -debug-prefix-map remaps only source files without breaking ModuleCache/*.pcm lookups.
SWIFT_SCRATCH_TEMP=""
if [[ -n "${FERRY_BUILD_DIR:-}" ]]; then
    SWIFT_SCRATCH_DIR="$BUILD_DIR/swift"
else
    SWIFT_SCRATCH_DIR="/tmp/ferry-swift-release"
    if [[ -e "$SWIFT_SCRATCH_DIR" && ( ! -d "$SWIFT_SCRATCH_DIR" || ! -w "$SWIFT_SCRATCH_DIR" ) ]]; then
        SWIFT_SCRATCH_TEMP="$(mktemp -d /tmp/ferry-swift-release.XXXXXX)"
        SWIFT_SCRATCH_DIR="$SWIFT_SCRATCH_TEMP"
        trap 'rm -rf "$SWIFT_SCRATCH_TEMP"' EXIT
    fi
fi
swift_options+=(--scratch-path "$SWIFT_SCRATCH_DIR")

"$FERRY_ROOT/scripts/prepare-deps.sh"
cd "$FERRY_ROOT/engine"
go build -mod=vendor -trimpath -ldflags="-s -w" -o "$BUILD_DIR/ferry-engine" ./cmd/ferry-engine
cd "$FERRY_ROOT"
swift build "${swift_options[@]}"
BIN_DIR="$(swift build "${swift_options[@]}" --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Frameworks" "$APP/Contents/Resources/Licenses"
# Replace executable inodes instead of modifying previously signed files in
# place, which can leave macOS validating against cached code-signing pages.
replace_binary() {
    local source="$1" target="$2"
    cp "$source" "$target.new"
    chmod 755 "$target.new"
    mv -f "$target.new" "$target"
}
replace_binary "$BIN_DIR/Ferry" "$APP/Contents/MacOS/Ferry"
replace_binary "$BUILD_DIR/ferry-engine" "$APP/Contents/Helpers/ferry-engine"
replace_binary "$FERRY_ROOT/.build/deps/lib/libusb-1.0.0.dylib" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
cp "$FERRY_ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
ditto "$BIN_DIR/Ferry_FerryCore.bundle" "$APP/Contents/Resources/Ferry_FerryCore.bundle"
for locale in "$FERRY_ROOT/Resources/Localizations/"*.lproj; do
    ditto "$locale" "$APP/Contents/Resources/$(basename "$locale")"
done
install -m 644 "$FERRY_ROOT/LICENSE" "$FERRY_ROOT/ThirdPartyNotices/"* "$APP/Contents/Resources/Licenses/"
if [[ -f "$FERRY_ROOT/Resources/AppIcon.icns" ]]; then
    cp "$FERRY_ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

install_name_tool -id '@rpath/libusb-1.0.0.dylib' "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
install_name_tool -change "$FERRY_ROOT/.build/deps/lib/libusb-1.0.0.dylib" '@executable_path/../Frameworks/libusb-1.0.0.dylib' "$APP/Contents/Helpers/ferry-engine"

# Strip local debug symbols where safe and scan final binaries for build-machine host paths.
strip -x "$APP/Contents/MacOS/Ferry" || true
python3 "$FERRY_ROOT/scripts/check_release.py" leak-check \
    "$APP/Contents/MacOS/Ferry" \
    "$APP/Contents/Helpers/ferry-engine"

# com.apple.vm.device-access is restricted: an ad-hoc signature can pass
# codesign --verify yet be killed by AMFI before main. Keep local builds free
# of restricted entitlements; an approved signing/provisioning flow is needed
# before device capture can be enabled in a distributable build.
if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
        "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
        --identifier local.ferry.app.engine "$APP/Contents/Helpers/ferry-engine"
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$APP"
    codesign --verify --deep --strict "$APP"
    SIGN_DESC="Developer ID 已签名"
    ZIP_SUFFIX=""
    if [[ -n "$NOTARY_PROFILE" ]]; then
        NOTARY_ZIP="$BUILD_DIR/ferry-notary-submission.zip"
        rm -f "$NOTARY_ZIP"
        ditto -c -k --sequesterRsrc --keepParent "$APP" "$NOTARY_ZIP"
        xcrun notarytool submit "$NOTARY_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
        rm -f "$NOTARY_ZIP"
        xcrun stapler staple "$APP"
        xcrun stapler validate "$APP"
        codesign --verify --deep --strict "$APP"
        SIGN_DESC="Developer ID 已签名并完成 Apple 公证"
    fi
else
    codesign --force --sign - --timestamp=none "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
    codesign --force --sign - --timestamp=none --identifier local.ferry.app.engine "$APP/Contents/Helpers/ferry-engine"
    codesign --force --sign - --timestamp=none "$APP"
    codesign --verify --deep --strict "$APP"
    SIGN_DESC="本地 ad-hoc 签名，未公证"
    ZIP_SUFFIX="-local"
fi

ARCH="$(uname -m)"
ARCH_LABEL=apple-silicon
[[ "$ARCH" == arm64 ]] || ARCH_LABEL=intel
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="$DIST_DIR/Ferry-$VERSION-macos-$ARCH_LABEL$ZIP_SUFFIX.zip"
# Source and notices accompany the dynamically linked LGPL library.
cp "$FERRY_ROOT/.cache/libusb-1.0.29.tar.bz2" "$DIST_DIR/libusb-1.0.29-source.tar.bz2"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$ZIP")" libusb-1.0.29-source.tar.bz2 > SHA256SUMS)

python3 "$FERRY_ROOT/scripts/check_release.py" smoke --app "$APP" --dist "$DIST_DIR"
echo "已生成 $APP"
echo "已生成 ${ZIP}（${SIGN_DESC}）"
