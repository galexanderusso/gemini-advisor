#!/bin/sh
# Builds the connector's helper from helper/*.swift, with Apple's own parts only, for both kinds of Mac.
#   sh helper/build.sh     into connector/AdvisorHelper.app, sealed in the way that names nobody (unsigned): its
#                          self-check works, the real Keychain does not. release/release.mjs signs it later.
# Nothing is signed with the owner's key here, nothing is sent anywhere.
set -e
here="$(cd "$(dirname "$0")" && pwd -P)"; root="$here/.."
out="$root/work/helper"; mkdir -p "$out"
get() { sed -n "s/^export const $1 = '\(.*\)';\$/\1/p" "$root/connector/server/lib/config.js"; }
version="$(get VERSION)"; name="$(get DISPLAY_NAME)"
source="$(cat "$here"/*.swift "$here/Info.plist" "$here/build.sh" | shasum -a 256 | cut -d' ' -f1)"
[ -n "$version" ] && [ -n "$name" ] || { echo "the version or the name was not found"; exit 1; }
app="$root/connector/AdvisorHelper.app"; rm -rf "$app" # first, so that a build that fails leaves no older helper behind
for arch in arm64 x86_64; do
  swiftc -swift-version 5 -O -warnings-as-errors -module-name AdvisorHelper -target "$arch-apple-macos14.0" "$here"/*.swift -o "$out/$arch"
done
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create -output "$app/Contents/MacOS/AdvisorHelper" "$out/arm64" "$out/x86_64"
strip -S -x "$app/Contents/MacOS/AdvisorHelper" 2>/dev/null
sed -e "s/FULL_VERSION/$version/" -e "s/SHORT_VERSION/${version%%-*}/" -e "s/DISPLAY_NAME/$name/g" -e "s/SOURCE_SHA256/$source/" "$here/Info.plist" > "$app/Contents/Info.plist"
rm -rf "$out/icon.iconset"; mkdir "$out/icon.iconset"
for s in 16 32 128 256; do
  for k in 1 2; do
    n=$((s * k)); at=""; if [ $k = 2 ]; then at="@2x"; fi; f="$out/icon.iconset/icon_${s}x$s$at.png"
    if [ $n -le 32 ]; then cp "$root/release/icon-$n.png" "$f" 2>/dev/null || sips -z $n $n "$root/connector/icon.png" --out "$f" >/dev/null; else sips -z $n $n "$root/connector/icon.png" --out "$f" >/dev/null; fi
  done
done
iconutil -c icns "$out/icon.iconset" -o "$app/Contents/Resources/icon.icns"
codesign --force --sign - --options runtime "$app" 2>/dev/null
codesign --verify --strict --all-architectures "$app"
echo "built: $app ($version, unsigned)"
