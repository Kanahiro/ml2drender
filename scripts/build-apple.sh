#!/bin/sh
# Builds crates/apple/Ml2drenderFFI.xcframework (static library + C header + module map), the binary target of
# the Swift package in crates/apple, for iOS devices, iOS simulators and macOS, all arm64. Pure Rust, so it also
# builds on Linux: the Info.plist is written by hand instead of `xcodebuild -create-xcframework`.
set -eu
cd "$(dirname "$0")/.."
out=crates/apple/Ml2drenderFFI.xcframework
rm -rf "$out"
libraries=""
for slice in aarch64-apple-ios:ios-arm64:ios: aarch64-apple-ios-sim:ios-arm64-simulator:ios:simulator \
  aarch64-apple-darwin:macos-arm64:macos:; do
  IFS=: read -r target id platform variant <<END
$slice
END
  rustup target add "$target"
  cargo build --locked -p ml2drender-apple --target "$target" --profile native
  # Headers in a folder of the module's name: Xcode copies every XCFramework's Headers into one folder.
  mkdir -p "$out/$id/Headers/Ml2drenderFFI"
  cp "target/$target/native/libml2drender_apple.a" "$out/$id/"
  cp crates/apple/include/* "$out/$id/Headers/Ml2drenderFFI/"
  libraries="$libraries
		<dict>
			<key>HeadersPath</key><string>Headers</string>
			<key>LibraryIdentifier</key><string>$id</string>
			<key>LibraryPath</key><string>libml2drender_apple.a</string>
			<key>SupportedArchitectures</key><array><string>arm64</string></array>
			<key>SupportedPlatform</key><string>$platform</string>${variant:+
			<key>SupportedPlatformVariant</key><string>$variant</string>}
		</dict>"
done
cat > "$out/Info.plist" <<END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>$libraries
	</array>
	<key>CFBundlePackageType</key><string>XFWK</string>
	<key>XCFrameworkFormatVersion</key><string>1.0</string>
</dict>
</plist>
END
echo "$out"
