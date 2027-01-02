#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo_root"
out="${OVIA_OUTPUT_DIR:-$repo_root/.build-output}"
if [[ $# == 0 ]]; then
    # build_and_run.sh release applies STRIP_INSTALLED_PRODUCT=YES and explicit -file-prefix-map / -ffile-prefix-map
    OVIA_OUTPUT_DIR="$out" ./Scripts/build_and_run.sh release
    src="$out/Xcode/Release/Build/Products/Release/OVIA.app"
else
    src="$1"
fi
test ! -e "$src/Contents/PlugIns"
test "$(plutil -extract CFBundleShortVersionString raw "$src/Contents/Info.plist")" = 1.0.0
test "$(plutil -extract CFBundleVersion raw "$src/Contents/Info.plist")" = 9
test "$(plutil -extract CFBundleIdentifier raw "$src/Contents/Info.plist")" = local.ovia.OVIA
test "$(plutil -extract CFBundleIconFile raw "$src/Contents/Info.plist")" = OVIA.icns
test "$(lipo -archs "$src/Contents/MacOS/OVIA")" = arm64
for lang in en zh-Hans zh-Hant ja ko de fr es; do
    test -s "$src/Contents/Resources/$lang.lproj/Localizable.strings"
done
cmp OVIA/Resources/OVIA.icns "$src/Contents/Resources/OVIA.icns"
cmp OVIA/Resources/OVIA-Rounded-Ink.png "$src/Contents/Resources/OVIA-Rounded-Ink.png"
codesign --verify --deep --verbose=2 "$src"

before_pathbar="$(defaults read com.apple.finder ShowPathbar 2>/dev/null || echo unset)"
before_statusbar="$(defaults read com.apple.finder ShowStatusBar 2>/dev/null || echo unset)"

clean_and_sign() {
    local target="$1"
    xattr -cr "$target"
    dot_clean -m "$target" 2>/dev/null || true
    codesign --force --deep --options runtime --timestamp=none --sign - "$target"
    xattr -cr "$target"
    codesign --verify --deep --strict --verbose=2 "$target"
}

verify_mounted_app() {
    local target="$1"
    if xattr -p com.apple.FinderInfo "$target" >/dev/null 2>&1; then
        xattr -cr "$target"
        dot_clean -m "$target" 2>/dev/null || true
    fi
    codesign --verify --deep --strict --verbose=2 "$target"
}

attach_volume() {
    local image="$1"
    shift
    hdiutil attach "$@" -nobrowse -noautoopen "$image" | awk -F'\t' '/\/Volumes\//{print $NF; exit}'
}

work="$out/Installer"
mkdir -p "$work"
stage=$(mktemp -d "$work/Package.XXXXXX")
app="$stage/OVIA.app"
dmg="$stage/OVIA-1.0.0-arm64.dmg"
ditto --norsrc --noextattr --noacl "$src" "$app"
clean_and_sign "$app"
! grep -ra "/Users/" "$app"
! grep -ra "$HOME" "$app"
swift -module-cache-path "$work/module-cache" -Xfrontend -file-prefix-map -Xfrontend "$repo_root=." -Xfrontend -file-prefix-map -Xfrontend "$HOME=." Scripts/InstallerBackground.swift "$stage"
hdiutil create -size 32m -fs HFS+ -volname 'OVIA 1.0.0' "$stage/disk.dmg"
volume="$(attach_volume "$stage/disk.dmg")"
test -n "$volume"
trap 'hdiutil detach "$volume" >/dev/null 2>&1 || true' EXIT
mkdir "$volume/.background"
tiffutil -cathidpicheck "$stage/paper-1.tiff" "$stage/paper-2.tiff" -out "$volume/.background/OVIA.tiff"
ditto --norsrc --noextattr --noacl "$app" "$volume/OVIA.app"
ln -s /Applications "$volume/Applications"
osascript Scripts/InstallerLayout.applescript "$volume"
for i in {1..20}; do
    [[ -s "$volume/.DS_Store" ]] && break
    sleep 1
done
test -s "$volume/.DS_Store"
verify_mounted_app "$volume/OVIA.app"
hdiutil detach "$volume"
trap - EXIT
hdiutil convert "$stage/disk.dmg" -format UDZO -o "$dmg"
hdiutil verify "$dmg"

# First read-only mount check
volume="$(attach_volume "$dmg" -readonly)"
test -n "$volume"
trap 'hdiutil detach "$volume" >/dev/null 2>&1 || true' EXIT
mounted="$volume/OVIA.app"
codesign --verify --deep --strict --verbose=2 "$mounted"
codesign --display --verbose=2 "$mounted"
! grep -ra "/Users/" "$mounted"
diff -qr "$app" "$mounted"
test "$(readlink "$volume/Applications")" = /Applications
test -s "$volume/.DS_Store"
test -s "$volume/.background/OVIA.tiff"
test "$(ls -1 "$volume")" = $'Applications\nOVIA.app'
if [[ "${OVIA_CAPTURE_INSTALLER:-0}" == 1 ]]; then
    osascript Scripts/CheckInstaller.applescript "$volume" "$stage/Finder.png"
else
    osascript Scripts/CheckInstaller.applescript "$volume"
fi
hdiutil detach "$volume"
trap - EXIT
sleep 2

# Second read-only remount check to confirm layout persists after eject/remount
volume="$(attach_volume "$dmg" -readonly)"
test -n "$volume"
trap 'hdiutil detach "$volume" >/dev/null 2>&1 || true' EXIT
sleep 1
codesign --verify --deep --strict --verbose=2 "$volume/OVIA.app"
osascript Scripts/CheckInstaller.applescript "$volume"
hdiutil detach "$volume"
trap - EXIT

after_pathbar="$(defaults read com.apple.finder ShowPathbar 2>/dev/null || echo unset)"
after_statusbar="$(defaults read com.apple.finder ShowStatusBar 2>/dev/null || echo unset)"
test "$before_pathbar" = "$after_pathbar"
test "$before_statusbar" = "$after_statusbar"

du -sh "$app" "$dmg"
cd "$stage"
shasum -a 256 OVIA-1.0.0-arm64.dmg OVIA.app/Contents/{MacOS/OVIA,Resources/OVIA.icns}
echo "$stage"
