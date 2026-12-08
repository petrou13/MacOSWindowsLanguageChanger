#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ -x /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc ]]; then
  toolchain=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin
  sdk=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk
else
  toolchain=$(dirname "$(xcrun --find swiftc)")
  sdk=$(xcrun --sdk macosx --show-sdk-path)
fi
mkdir -p .build dist
scratch="${PWD}/.build"
"$toolchain/clang" -isysroot "$sdk" -Wall -Wextra -Werror Tests/chord_test.c -o "$scratch/chord-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -Wall -Wextra -Werror Tests/remote_language_test.c -o "$scratch/remote-language-tests"
"$scratch/remote-language-tests"
"$scratch/chord-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -Wall -Wextra -Werror Tests/energy_policy_test.c -o "$scratch/energy-policy-tests"
"$scratch/energy-policy-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror Tests/diagnostic_energy_test.m Sources/Engine.m Sources/Localization.m -framework Cocoa -framework Carbon -framework ApplicationServices -o "$scratch/diagnostic-energy-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror Tests/rdp_engine_test.m Sources/Engine.m Sources/Localization.m -framework Cocoa -framework Carbon -framework ApplicationServices -o "$scratch/rdp-engine-tests"
"$scratch/rdp-engine-tests"
"$scratch/diagnostic-energy-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -DCGEventSourceKeyState=WSMeasuredKeyState -DCGEventSourceFlagsState=WSMeasuredFlagsState -DCGEventTapIsEnabled=WSMeasuredTapEnabled -DCGEventTapEnable=WSMeasuredTapEnable Tests/focus_energy_test.m Sources/Engine.m Sources/Localization.m -framework Cocoa -framework Carbon -framework ApplicationServices -o "$scratch/focus-energy-tests"
"$scratch/focus-energy-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -c Sources/Engine.m -o "$scratch/Engine-test.o"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -c Sources/Localization.m -o "$scratch/Localization-test.o"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -c Tests/ModelEnergyEngine.m -o "$scratch/ModelEnergyEngine.o"
modelTestApp="$scratch/ModelEnergyTests.app"
mkdir -p "$modelTestApp/Contents/MacOS"
cat > "$modelTestApp/Contents/Info.plist" <<'MODELPLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.mwlc.model-energy.tests</string><key>CFBundleExecutable</key><string>ModelEnergyTests</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
MODELPLIST
"$toolchain/swiftc" -O -DWS_ENERGY_TESTS -module-cache-path "$scratch/ModuleCache" -sdk "$sdk" -import-objc-header Tests/ModelEnergyBridge.h Sources/App.swift Sources/MenuAppearance.swift Sources/Localization.swift Sources/ShortcutRecorder.swift Sources/ShortcutConfiguration.swift Sources/SettingsUI.swift Tests/model_energy_test.swift "$scratch/Engine-test.o" "$scratch/Localization-test.o" "$scratch/ModelEnergyEngine.o" -framework Cocoa -framework Carbon -framework ApplicationServices -framework ServiceManagement -o "$modelTestApp/Contents/MacOS/ModelEnergyTests"
"$modelTestApp/Contents/MacOS/ModelEnergyTests"
"$toolchain/clang" -isysroot "$sdk" -fobjc-arc -Wall -Wextra -Werror Tests/native_shortcut_test.m -framework Foundation -framework ApplicationServices -o "$scratch/native-shortcut-tests"
"$scratch/native-shortcut-tests"
"$toolchain/clang" -isysroot "$sdk" -Wall -Wextra -Werror Tests/rdp_keys_test.m -framework Foundation -framework ApplicationServices -o "$scratch/rdp-keys-tests"
"$scratch/rdp-keys-tests"
"$toolchain/clang" -isysroot "$sdk" -O2 -fobjc-arc -Wall -Wextra -Werror Tests/rdp_commands_test.m -framework Foundation -framework ApplicationServices -o "$scratch/rdp-commands-tests"
"$scratch/rdp-commands-tests"
"$toolchain/swiftc" -module-cache-path "$scratch/ModuleCache" -sdk "$sdk" Sources/ShortcutConfiguration.swift Tests/shortcut_configuration_test.swift -o "$scratch/shortcut-configuration-tests"
"$scratch/shortcut-configuration-tests"
testApp="$scratch/LocalizationTests.app"
mkdir -p "$testApp/Contents/MacOS" "$testApp/Contents/Resources"
cp -R Resources/en.lproj Resources/ru.lproj "$testApp/Contents/Resources/"
"$toolchain/clang" -isysroot "$sdk" -fobjc-arc -Wall -Wextra -Werror Tests/localization_test.m Sources/Localization.m -framework Foundation -o "$testApp/Contents/MacOS/LocalizationTests"
"$testApp/Contents/MacOS/LocalizationTests"
"$toolchain/swiftc" -module-cache-path "$scratch/ModuleCache" -sdk "$sdk" Tools/Icon.swift -o "$scratch/icon-maker"
"$scratch/icon-maker" "$scratch/AppIcon.iconset"
app='dist/MacOSWindowsLanguageChanger.app'
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
  "$toolchain/clang" -isysroot "$sdk" -arch "$arch" -mmacosx-version-min=13.0 -O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -c Sources/Engine.m -o "$scratch/Engine-$arch.o"
  "$toolchain/clang" -isysroot "$sdk" -arch "$arch" -mmacosx-version-min=13.0 -O2 -fobjc-arc -Wall -Wextra -Werror -c Sources/Localization.m -o "$scratch/Localization-$arch.o"
  "$toolchain/swiftc" -O -whole-module-optimization -module-cache-path "$scratch/ModuleCache" -sdk "$sdk" -target "$arch-apple-macosx13.0" -import-objc-header Sources/Engine.h Sources/App.swift Sources/MenuAppearance.swift Sources/Localization.swift Sources/ShortcutRecorder.swift Sources/ShortcutConfiguration.swift Sources/SettingsUI.swift "$scratch/Engine-$arch.o" "$scratch/Localization-$arch.o" -framework Cocoa -framework Carbon -framework ApplicationServices -framework ServiceManagement -o "$scratch/KeyboardLanguage-$arch"
done
"$toolchain/lipo" -create "$scratch/KeyboardLanguage-arm64" "$scratch/KeyboardLanguage-x86_64" -output "$app/Contents/MacOS/KeyboardLanguage"
cp "$scratch/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$scratch/AppIcon.iconset/icon_512x512@2x.png" dist/Icon-Dark.png
cp "$scratch/Icon-Light.png" dist/Icon-Light.png
cp "$scratch/AppIcon-Light.icns" "$app/Contents/Resources/AppIcon-Light.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>KeyboardLanguage</string>
<key>CFBundleIdentifier</key><string>local.maloypictures.WinSwitch</string>
<key>CFBundleName</key><string>MacOSWindowsLanguageChanger</string>
<key>CFBundleDisplayName</key><string>MacOSWindowsLanguageChanger</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.21</string>
<key>CFBundleVersion</key><string>28</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSInputMonitoringUsageDescription</key><string>Распознавание модификаторов для переключения языка. Текст не сохраняется.</string>
</dict></plist>
PLIST
cp -R Resources/en.lproj Resources/ru.lproj "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/plutil -lint Resources/en.lproj/*.strings Resources/ru.lproj/*.strings
signingIdentity="${APP_SIGNING_IDENTITY:--}"
timestampOption=--timestamp
[[ "$signingIdentity" == - ]] && timestampOption=--timestamp=none
/usr/bin/codesign --force --sign "$signingIdentity" --options runtime "$timestampOption" --identifier local.maloypictures.WinSwitch "$app"
/usr/bin/codesign --verify --strict "$app"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/ditto --norsrc -c -k --keepParent "$app" dist/MacOSWindowsLanguageChanger-2.21-macOS-universal.zip
print "Built: ${PWD}/$app"
