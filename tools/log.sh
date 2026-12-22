#!/bin/zsh
# Current state plus one day's log. usage: tools/log.sh [yyyy-mm-dd]
L="$HOME/Library/Logs/Motion Saver.log"; day=${1:-$(date +%F)}
pgrep -x MotionSaver >/dev/null && echo "running" || echo "NOT running"
grep ' state ' "$L" | tail -1; echo "--- $day"; grep "^$day" "$L" | tail -60

H="/Library/Logs/Motion Saver Helper.log"; echo "--- helper $(pgrep -f '^/Library/PrivilegedHelperTools/local.wehbe.motionsaver' >/dev/null && echo running || echo 'not running')"; [[ -f "$H" ]] && grep "^$day" "$H" | tail -20
exit 0
