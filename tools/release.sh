#!/bin/zsh
# Signs with Developer ID through the Apple account in Xcode, has Apple check it, and makes the release zip. usage: tools/release.sh <team id>
set -e; cd "${0:A:h}/.."; team=${1:?usage: tools/release.sh <team id>}; r=build/release; A=$r/MotionSaver.xcarchive
./build.sh; v=$(plutil -extract CFBundleShortVersionString raw assets/Info.plist); b=$(plutil -extract CFBundleVersion raw assets/Info.plist)
rm -rf $r; mkdir -p $A/Products/Applications; ditto "build/Motion Saver.app" "$A/Products/Applications/Motion Saver.app"
P='<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>'
print -r -- "$P<key>ApplicationProperties</key><dict><key>ApplicationPath</key><string>Applications/Motion Saver.app</string><key>Architectures</key><array><string>arm64</string></array><key>CFBundleIdentifier</key><string>local.wehbe.MotionSaver</string><key>CFBundleShortVersionString</key><string>$v</string><key>CFBundleVersion</key><string>$b</string><key>Team</key><string>$team</string></dict><key>ArchiveVersion</key><integer>2</integer><key>CreationDate</key><date>$(date -u +%FT%TZ)</date><key>Name</key><string>MotionSaver</string><key>SchemeName</key><string>MotionSaver</string></dict></plist>" > $A/Info.plist
print -r -- "$P<key>method</key><string>developer-id</string><key>destination</key><string>upload</string><key>signingStyle</key><string>automatic</string><key>teamID</key><string>$team</string></dict></plist>" > $r/upload.plist
xcodebuild -exportArchive -archivePath $A -exportOptionsPlist $r/upload.plist -exportPath $r/upload -allowProvisioningUpdates > $r/upload.log 2>&1 || { tail -5 $r/upload.log; exit 1; }
echo "sent to Apple, waiting for the check"
for i in {1..60}; do xcodebuild -exportNotarizedApp -archivePath $A -exportPath $r/out > $r/notary.log 2>&1 && break; sleep 10; done
app="$r/out/Motion Saver.app"; [[ -d "$app" ]] || { tail -5 $r/notary.log; exit 1; }
xcrun stapler validate "$app"; spctl -a -vv -t exec "$app"; codesign --verify --strict --deep "$app"
z=$r/Motion-Saver-$v.zip; ditto -c -k --norsrc --noextattr --keepParent "$app" $z; shasum -a 256 $z
