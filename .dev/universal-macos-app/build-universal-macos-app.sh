#!/bin/zsh
# Compiles Universal Hackintosh Installer.app + .dmg (native macOS Cocoa app)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/build-universal-macos}"
MAKE_DMG="${2:-1}"
APP_NAME="Universal Hackintosh Installer.app"
APP_DIR="$OUT_DIR/$APP_NAME"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/post-install"

# Native launcher binary
cat << 'EOF' > /tmp/uni_launcher.m
#import <Foundation/Foundation.h>
#include <unistd.h>
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *resDir = [[NSBundle mainBundle] resourcePath];
        NSString *jsPath = [resDir stringByAppendingPathComponent:@"universal-gui-installer.js"];
        char *args[] = {
            "/usr/bin/osascript", "-l", "JavaScript",
            (char *)[jsPath UTF8String], (char *)[resDir UTF8String], NULL
        };
        execv("/usr/bin/osascript", args);
        return 1;
    }
}
EOF
clang -arch x86_64 -arch arm64 -framework Foundation /tmp/uni_launcher.m -o "$APP_DIR/Contents/MacOS/UniversalHackintoshInstaller" 2>/dev/null \
  || clang -framework Foundation /tmp/uni_launcher.m -o "$APP_DIR/Contents/MacOS/UniversalHackintoshInstaller"
rm -f /tmp/uni_launcher.m

cat << 'EOF' > "$APP_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>UniversalHackintoshInstaller</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.alvanmarsel.universal-hackintosh-installer</string>
  <key>CFBundleName</key>
  <string>Universal Hackintosh Installer</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>2.0.0</string>
  <key>CFBundleVersion</key>
  <string>2.0.0</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

cp "$SCRIPT_DIR/universal-gui-installer.js" "$APP_DIR/Contents/Resources/"
cp "$SCRIPT_DIR/universal-gui-helper.sh" "$APP_DIR/Contents/Resources/"
cp "$SCRIPT_DIR/universal-audit.py" "$APP_DIR/Contents/Resources/"
chmod +x "$APP_DIR/Contents/Resources/universal-gui-helper.sh" "$APP_DIR/Contents/Resources/universal-audit.py"

if [[ -f "$REPO_ROOT/.dev/hevc-encoder/XeHEVCEncoder-0.2.0.tar.gz" ]]; then
  cp "$REPO_ROOT/.dev/hevc-encoder/XeHEVCEncoder-0.2.0.tar.gz" "$APP_DIR/Contents/Resources/post-install/"
fi
if [[ -f "$REPO_ROOT/.dev/macos-app/make-icon.py" ]]; then
  /usr/bin/python3 "$REPO_ROOT/.dev/macos-app/make-icon.py" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
if [[ -f "$REPO_ROOT/.dev/tools/ocvalidate" ]]; then
  cp "$REPO_ROOT/.dev/tools/ocvalidate" "$APP_DIR/Contents/Resources/ocvalidate"
  chmod +x "$APP_DIR/Contents/Resources/ocvalidate"
fi

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

if [[ "$MAKE_DMG" == "1" ]]; then
  local_dmg="$OUT_DIR/Universal-Hackintosh-Installer-macOS.dmg"
  rm -f "$local_dmg"
  dmg_stage="$OUT_DIR/dmg-stage"
  rm -rf "$dmg_stage" && mkdir -p "$dmg_stage"
  cp -R "$APP_DIR" "$dmg_stage/"
  ln -s /Applications "$dmg_stage/Applications"
  hdiutil create -volname "Universal Hackintosh Installer v2.0" -srcfolder "$dmg_stage" -ov -format UDZO "$local_dmg" >/dev/null
  rm -rf "$dmg_stage"
  echo "[ OK ] DMG generado: $local_dmg"
fi
echo "[ OK ] App nativa compilada: $APP_DIR"
