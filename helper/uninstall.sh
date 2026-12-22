#!/bin/zsh
# Removes the 120 Hz helper completely and turns Low Power Mode off.
[[ $EUID == 0 ]] || { echo "Run with: sudo helper/uninstall.sh"; exit 77; }
id=local.wehbe.motionsaver.lpm120d; bin=/Library/PrivilegedHelperTools/$id
launchctl bootout system/$id 2>/dev/null; pmset -a lowpowermode 0; sleep 0.5; [[ -x $bin ]] && $bin restore
rm -f $bin /Library/LaunchDaemons/$id.plist "/Library/Logs/Motion Saver Helper.log"; echo "helper removed"
