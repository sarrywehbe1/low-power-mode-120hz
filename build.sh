#!/bin/zsh
# ./build.sh           builds build/Motion Saver.app and runs its self-test
# ./build.sh install   also puts it in ~/Applications and opens it
# ./build.sh zip       also makes the zip for a release
set -e; cd "${0:A:h}"
xcrun --find swiftc >/dev/null 2>&1 || { echo "Install Apple's command line tools first: xcode-select --install"; exit 1; }
app="build/Motion Saver.app"; dest="$HOME/Applications/Motion Saver.app"; target=arm64-apple-macos15.0; res="$app/Contents/Resources/Helper"; sign=${SIGN:--}
# SIGN="Developer ID Application" ./build.sh zip   signs for release; the default works on this Mac only
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$res"
cp assets/Info.plist "$app/Contents/"; cp assets/Icon.icns LICENSE "$app/Contents/Resources/"
clang -target $target -O2 -Wall -framework IOKit -framework CoreFoundation -o build/lpm120d helper/lpm120d.c
cp helper/install.sh helper/uninstall.sh "$res/"; cp build/lpm120d "$app/Contents/Helpers/"
swiftc -target $target -O main.swift -o "$app/Contents/MacOS/MotionSaver"
stamp=(); [[ "$sign" == - ]] || stamp=(--timestamp)
for f in "$app/Contents/Helpers/lpm120d" "$app"; do codesign --force --options runtime $stamp --sign "$sign" "$f"; done
cp "$app/Contents/Helpers/lpm120d" build/lpm120d; codesign --verify --strict "$app"
"$app/Contents/MacOS/MotionSaver" --test
if [[ "$1" == zip ]]; then
  v=$(plutil -extract CFBundleShortVersionString raw assets/Info.plist); z="build/Motion-Saver-$v.zip"; rm -f "$z"
  ditto -c -k --norsrc --noextattr --keepParent "$app" "$z"; shasum -a 256 "$z"
fi
[[ "$1" == install ]] || exit 0
# Quit politely so the running copy restores brightness and speeds first.
"$app/Contents/MacOS/MotionSaver" --quit-running
for i in {1..20}; do pgrep -x MotionSaver >/dev/null || break; sleep 0.2; done
pgrep -x MotionSaver >/dev/null && { echo "Still running, not replaced"; exit 1; }
mkdir -p "$HOME/Applications"; ditto "$app" "$dest.new"
if [[ -d "$dest" ]]; then ditto -c -k --keepParent "$dest" "build/previous-$(date +%s).zip"; rm -rf "$dest"; fi
mv "$dest.new" "$dest"; open "$dest"; echo "Installed in ~/Applications. Look for the leaf in the menu bar."
