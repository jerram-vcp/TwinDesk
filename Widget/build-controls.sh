#!/bin/bash
# Optional Apple Silicon helper. No installation, registration or account use.
# stdout contains only the verified app's absolute path.
set -euo pipefail
umask 022
export LC_ALL=C
identity="${TWIN_DESK_CONTROLS_IDENTITY:--}"
if [[ "$identity" == development ]]; then
    identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2 }')"
    [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo "Choose one local Apple Development signing identity." >&2; exit 1; }
fi
root="$(cd "$(dirname "$0")" && pwd -P)"
[[ $# == 0 ]] || { echo 'Usage: Widget/build-controls.sh' >&2; exit 2; }
[[ "$(uname -m)" == arm64 ]] || { echo 'Build TwinDesk Controls on an Apple Silicon Mac.' >&2; exit 1; }
sdk="$(xcrun --sdk macosx --show-sdk-path)"
toolchain="$(dirname "$(dirname "$(xcrun --find swiftc)")")"
xcode_build="$(xcodebuild -version | awk '/Build version/ {print $3}')"
mkdir -p "$root/Build"
stage="$(mktemp -d "$root/Build/.controls.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
app="$stage/TwinDesk Controls.app"
ext="$app/Contents/PlugIns/TwinDesk Widgets.appex"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$ext/Contents/MacOS" "$ext/Contents/Resources"
cp "$root/App-Info.plist" "$app/Contents/Info.plist"
cp "$root/../Host/App.icns" "$app/Contents/Resources/App.icns"
cp "$root/Extension-Info.plist" "$ext/Contents/Info.plist"
common=(-parse-as-library -whole-module-optimization -target arm64-apple-macos14.0 -sdk "$sdk" -O -Xfrontend -const-gather-protocols-file -Xfrontend "$root/const-protocols.json")
echo 'Building TwinDesk desktop widget and Control Center control…' >&2
# Xcode's app-extension product links NSExtensionMain. The OS must set up the
# extension context before invoking the Swift WidgetBundle entry point.
xcrun swiftc "${common[@]}" -application-extension -Xlinker -e -Xlinker _NSExtensionMain -module-name TwinDeskWidgets \
    "$root/ConnectIntent.swift" "$root/TwinDeskWidgets.swift" \
    -framework SwiftUI -framework WidgetKit -framework AppIntents \
    -Xfrontend -emit-const-values-path -Xfrontend "$stage/extension.swiftconstvalues" \
    -o "$ext/Contents/MacOS/TwinDeskWidgets" >&2
xcrun swiftc "${common[@]}" -module-name TwinDeskControls -DTWINDESK_CONTAINER \
    "$root/ConnectIntent.swift" "$root/ControlsApp.swift" -framework AppKit -framework AppIntents \
    -Xfrontend -emit-const-values-path -Xfrontend "$stage/app.swiftconstvalues" \
    -o "$app/Contents/MacOS/TwinDeskControls" >&2
metadata() {
    local module="$1" bundle="$2" values="$3" sources="$4"
    printf '%s\n' "$values" > "$stage/$module.values"
    printf '%s\n' "$root/ConnectIntent.swift" "$sources" > "$stage/$module.sources"
    xcrun appintentsmetadataprocessor --output "$bundle/Contents/Resources" --toolchain-dir "$toolchain" \
        --module-name "$module" --sdk-root "$sdk" --xcode-version "$xcode_build" \
        --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
        --source-file-list "$stage/$module.sources" --swift-const-vals-list "$stage/$module.values" \
        --deployment-aware-processing >&2
    [[ -d "$bundle/Contents/Resources/Metadata.appintents" ]] || { echo 'App Intents metadata is missing.' >&2; exit 1; }
}
metadata TwinDeskWidgets "$ext" "$stage/extension.swiftconstvalues" "$root/TwinDeskWidgets.swift"
metadata TwinDeskControls "$app" "$stage/app.swiftconstvalues" "$root/ControlsApp.swift"
codesign --force --sign "$identity" --timestamp=none --entitlements "$root/Extension.entitlements" "$ext" >&2
codesign --verify --strict "$ext" >&2
codesign --force --sign "$identity" --timestamp=none --entitlements "$root/App.entitlements" "$app" >&2
codesign --verify --deep --strict "$app" >&2
mkdir "$stage/HostFixtures"
/usr/bin/python3 - "$stage/HostFixtures" <<'PYTEST'
import pathlib,plistlib,sys
root=pathlib.Path(sys.argv[1])
for name,version,scheme in [('TwinDesk Host older.app','99.0.0',False),('TwinDesk Host.app','0.6.0',True),('TwinDesk Host 0.9.0.app','0.9.0',True),('TwinDesk Host 0.10.0.app','0.10.0',True)]:
 p=root/name/'Contents';p.mkdir(parents=True)
 d={'CFBundleIdentifier':'local.twindesk.host','CFBundleShortVersionString':version,'CFBundlePackageType':'APPL'}
 if scheme:d['CFBundleURLTypes']=[{'CFBundleURLSchemes':['twindesk-host']}]
 (p/'Info.plist').write_bytes(plistlib.dumps(d))
PYTEST
"$app/Contents/MacOS/TwinDeskControls" --self-test "$stage/HostFixtures" >&2
/usr/bin/python3 - "$app" <<'PY' >&2
import json,pathlib,plistlib,sys
app=pathlib.Path(sys.argv[1]);ext=app/'Contents/PlugIns/TwinDesk Widgets.appex'
a=plistlib.loads((app/'Contents/Info.plist').read_bytes());e=plistlib.loads((ext/'Contents/Info.plist').read_bytes())
assert a['CFBundleIdentifier']=='local.twindesk.controls'
assert e['CFBundleIdentifier'].startswith(a['CFBundleIdentifier']+'.')
assert e['NSExtension']['NSExtensionPointIdentifier']=='com.apple.widgetkit-extension'
for b in [app,ext]:
 assert not (b/'Contents/embedded.provisionprofile').exists()
 metadata=json.loads((b/'Contents/Resources/Metadata.appintents/extract.actionsdata').read_bytes())
 intent=metadata['actions']['TwinDeskConnectIntent']
 assert intent['openAppWhenRun'] is True and intent['parameters']==[]
print('Verified separate helper, WidgetKit extension, App Intents metadata and signatures.')
PY
final="$root/Build/TwinDesk Controls.app"
if [[ -e "$final" ]]; then
    [[ ! -L "$final" && "$(plutil -extract CFBundleIdentifier raw -o - "$final/Contents/Info.plist")" == local.twindesk.controls ]] || { echo 'Unexpected existing output.' >&2; exit 1; }
    mv "$final" "$stage/previous.app"
fi
mv "$app" "$final"
printf '%s\n' "$final"
