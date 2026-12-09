flutter_root=$(flutter --version --machine | python3 -c "import json,sys; print(json.load(sys.stdin)['flutterRoot'])")
frameworks="$flutter_root/bin/cache/artifacts/engine/ios/Flutter.xcframework/ios-arm64_x86_64-simulator"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Harness.app"
mkdir -p "$app/Frameworks"
cp -R "$frameworks/Flutter.framework" "$app/Frameworks/"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$bundle</string>
  <key>CFBundleExecutable</key><string>Harness</string>
  <key>CFBundleName</key><string>Harness</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
  <key>DTPlatformName</key><string>iphonesimulator</string>
  <key>MinimumOSVersion</key><string>16.2</string>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
  <key>NSSupportsLiveActivities</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>UIApplicationSceneManifest</key><dict>
    <key>UIApplicationSupportsMultipleScenes</key><false/>
    <key>UISceneConfigurations</key><dict><key>UIWindowSceneSessionRoleApplication</key><array><dict>
      <key>UISceneClassName</key><string>UIWindowScene</string>
      <key>UISceneConfigurationName</key><string>Default</string>
      <key>UISceneDelegateClassName</key><string>SceneDelegate</string>
    </dict></array></dict>
  </dict>
</dict></plist>
PLIST
xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios16.2-simulator -F "$frameworks" -framework Flutter \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  ios/Runner/BackgroundDownloadsGlitch.swift ios/Runner/BackgroundDownloadArchiveGlitch.swift \
  ios/Runner/BackgroundDownloadFileGlitch.swift ios/Runner/BackgroundDownloadPathGlitch.swift \
  ios/Runner/BackgroundDownloadRetryGlitch.swift ios/Runner/BackgroundDownloadStoreGlitch.swift \
  ios/Runner/DownloadActivityStateGlitch.swift ios/Runner/DownloadActivityAttributesGlitch.swift \
  ios/Runner/DownloadLiveActivityGlitch.swift ios/Runner/DownloadRuntimeGlitch.swift \
  ios/DownloadWidgetGlitch/DownloadActivityContentGlitch.swift \
  "$harness" -o "$app/Harness"
codesign --force --sign - "$app/Frameworks/Flutter.framework" >/dev/null 2>&1 || true
codesign --force --sign - "$app" >/dev/null 2>&1 || true
xcrun simctl uninstall "$device" "$bundle" >/dev/null 2>&1 || true
xcrun simctl install "$device" "$app"
