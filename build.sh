#!/bin/zsh
# Builds Kuvalajittelija.app.
#   ./build.sh                    Builds build/Kuvalajittelija.app from the files in the folder, also changes that are not committed.
#   ./build.sh --install          Builds the last commit in a clean copy and replaces ~/Applications/Kuvalajittelija.app.
#                                 An open Kuvalajittelija keeps running. The new version starts at the next launch.
#   ./build.sh --install-test     Builds the last commit to ~/Applications/Kuvalajittelija testi.app, beside the installed app.
#                                 The test app has its own settings and a copy of the project. A later build keeps the copy.
#   ./build.sh --install --restart  Also closes an open Kuvalajittelija and starts the new version.
set -euo pipefail
cd "${0:A:h}"
ROOT=$PWD

install=0 restart=0 beside=0
for arg in "$@"; do
  case $arg in
    --install) install=1 ;;
    --restart) restart=1 ;;
    --install-test) beside=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done
if (( restart && !install )); then echo "--restart needs --install" >&2; exit 2; fi
if (( install && beside )); then echo "Use --install or --install-test" >&2; exit 2; fi

mkdir -p build
CLEAN=""
cleanup() { [[ -n $CLEAN ]] && rm -rf "$CLEAN"; return 0 }
trap cleanup EXIT INT TERM

# Moves the debug symbols of the program out of the app, to build/dSYM/<UUID of the build>.dSYM.
# crashes.sh reads the crash reports with them. An install also keeps its symbols in this folder.
# Keeps the newest 20 and those of the installed app.
keep_symbols() {
  local program=$1 store=$ROOT/build/dSYM uuid installed="" old
  uuid=$(dwarfdump --uuid "$program" | awk '{print $2}')
  mkdir -p "$store"
  rm -rf "$store/${uuid:?}.dSYM"
  mv "$program.dSYM" "$store/$uuid.dSYM"
  touch "$store/$uuid.dSYM"
  if [[ -e ~/Applications/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija ]]; then
    installed=$(dwarfdump --uuid ~/Applications/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija | awk '{print $2}')
  fi
  for old in "$store"/*.dSYM(Nom[21,-1]); do
    [[ ${old:t:r} == "$installed" ]] || rm -r "${old:?}"
  done
}

# An install uses only committed files.
SRC=$ROOT
if (( install || beside )); then
  CLEAN=$(mktemp -d)
  git archive HEAD | tar -x -C "$CLEAN"
  SRC=$CLEAN
  echo "Building commit $(git rev-parse --short HEAD)"
fi

APP=$SRC/build/Kuvalajittelija.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[[ -f $SRC/Resources/AppIcon.icns ]] && cp "$SRC/Resources/AppIcon.icns" "$APP/Contents/Resources/"

swiftc -O -g -swift-version 6 -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances -parse-as-library -target arm64-apple-macos27.0 "$SRC"/Sources/**/*.swift \
  -o "$APP/Contents/MacOS/Kuvalajittelija"
keep_symbols "$APP/Contents/MacOS/Kuvalajittelija"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Kuvalajittelija</string>
  <key>CFBundleDevelopmentRegion</key><string>fi</string>
  <key>CFBundleDisplayName</key><string>Kuvalajittelija</string>
  <key>CFBundleIdentifier</key><string>local.kuvalajittelija</string>
  <key>CFBundleExecutable</key><string>Kuvalajittelija</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSPhotoLibraryUsageDescription</key><string>Kuvalajittelija lukee albumien kuvat, luo niistä uusia albumeja ja kirjoittaa kuvien päivämäärät, kun pyydät.</string>
  <key>NSAppleEventsUsageDescription</key><string>Kuvalajittelija avaa valitsemasi kuvan Kuvat-sovelluksessa.</string>
</dict>
</plist>
PLIST

# The test app has its own identifier, name and project folder.
DATA=~/Library/Application\ Support/Kuvalajittelija
if (( beside )); then
  plist=$APP/Contents/Info.plist
  plutil -replace CFBundleIdentifier -string local.kuvalajittelija.testi "$plist"
  plutil -replace CFBundleName -string "Kuvalajittelija testi" "$plist"
  plutil -replace CFBundleDisplayName -string "Kuvalajittelija testi" "$plist"
  plutil -insert KLProject -string "$DATA-testi/projekti" "$plist"
fi

# Sign with the local certificate "Kuvalajittelija Local" when the keychain has it.
# A fixed signature keeps the Photos permission across builds. Without the certificate, use an ad hoc signature.
if security find-identity -p codesigning | grep -q '"Kuvalajittelija Local"'; then
  codesign --force --sign "Kuvalajittelija Local" "$APP"
else
  codesign --force --sign - "$APP"
fi
echo "Built $APP"

if (( install )); then
  (( restart )) && { pkill -x Kuvalajittelija 2>/dev/null || true }
  rm -rf ~/Applications/Kuvalajittelija.app
  cp -R "$APP" ~/Applications/
  if (( restart )); then
    open ~/Applications/Kuvalajittelija.app
    echo "Installed to ~/Applications/Kuvalajittelija.app and started"
  else
    echo "Installed to ~/Applications/Kuvalajittelija.app. The new version starts at the next launch."
  fi
fi

if (( beside )); then
  TEST=~/Applications/"Kuvalajittelija testi.app"
  if [[ ! -e "$DATA-testi/projekti" ]]; then
    mkdir -p "$DATA-testi"
    cp -R "$DATA/projekti" "$DATA-testi/projekti"
  fi
  rm -rf "$TEST"
  cp -R "$APP" "$TEST"
  echo "Installed to $TEST"
fi
