#!/bin/zsh
# Installs the 120 Hz helper: one program and one launchd file, both owned by root. Undo with: sudo helper/uninstall.sh
set -e; new="${0:A:h}/lpm120d"; for f in "${0:A:h}/../../Helpers/lpm120d" "${0:A:h}/../build/lpm120d"; do [[ -x "$new" ]] || new="$f"; done; [[ $EUID == 0 ]] || { echo "Run with: sudo helper/install.sh"; exit 77; }
id=local.wehbe.motionsaver.lpm120d; bin=/Library/PrivilegedHelperTools/$id; plist=/Library/LaunchDaemons/$id.plist
[[ $(uname -m) == arm64 ]] || { echo "This helper is only for Apple silicon Macs."; exit 1; }
"$new" find; "$new" probe || { echo "This macOS version behaves differently, so nothing was installed."; exit 1; }
launchctl bootout system/$id 2>/dev/null || true
install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$new" $bin
cat > $plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$id</string>
<key>ProgramArguments</key><array><string>$bin</string><string>run</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>10</integer>
<key>StandardOutPath</key><string>/Library/Logs/Motion Saver Helper.log</string>
</dict></plist>
P
chown root:wheel $plist; chmod 644 $plist; plutil -lint -s $plist
for i in 1 2 3; do launchctl bootstrap system $plist && break; sleep 1; done
sleep 1; launchctl print system/$id | grep -m1 'state ='; echo "helper installed"
