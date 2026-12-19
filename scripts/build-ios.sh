#!/bin/sh
# Builds target/ios/Ml2drender.xcframework (static library + C header + module map) for iOS devices
# and Apple-silicon simulators. Pure Rust, so it also builds on Linux: the Info.plist is written by
# hand instead of `xcodebuild -create-xcframework`.
set -eu
cd "$(dirname "$0")/.."
targets="aarch64-apple-ios aarch64-apple-ios-sim"
rustup target add $targets
out=target/ios/Ml2drender.xcframework
rm -rf "$out"
for target in $targets; do
  cargo build -p ml2drender-ios --target "$target" --profile native
  case $target in
    *-sim) id=ios-arm64-simulator ;;
    *) id=ios-arm64 ;;
  esac
  mkdir -p "$out/$id/Headers/Ml2drenderFFI"
  cp "target/$target/native/libml2drender_ios.a" "$out/$id/"
  # In a subfolder: Xcode copies every XCFramework's Headers into one folder, where two module.modulemap collide.
  cp crates/ios/include/* "$out/$id/Headers/Ml2drenderFFI/"
done
library() {
  printf '\t\t<dict>\n\t\t\t<key>HeadersPath</key><string>Headers</string>\n'
  printf '\t\t\t<key>LibraryIdentifier</key><string>%s</string>\n' "$1"
  printf '\t\t\t<key>LibraryPath</key><string>libml2drender_ios.a</string>\n'
  printf '\t\t\t<key>SupportedArchitectures</key><array><string>arm64</string></array>\n'
  printf '\t\t\t<key>SupportedPlatform</key><string>ios</string>\n'
  [ -n "${2:-}" ] && printf '\t\t\t<key>SupportedPlatformVariant</key><string>%s</string>\n' "$2"
  printf '\t\t</dict>\n'
}
{
  printf '<?xml version="1.0" encoding="UTF-8"?>\n'
  printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
  printf '<plist version="1.0">\n<dict>\n\t<key>AvailableLibraries</key>\n\t<array>\n'
  library ios-arm64
  library ios-arm64-simulator simulator
  printf '\t</array>\n\t<key>CFBundlePackageType</key><string>XFWK</string>\n'
  printf '\t<key>XCFrameworkFormatVersion</key><string>1.0</string>\n</dict>\n</plist>\n'
} > "$out/Info.plist"
echo "$out"
