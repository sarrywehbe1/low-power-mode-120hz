#!/bin/zsh
# Checks the 120 Hz helper and full power for chosen apps, then installs the helper only if everything passed. About a minute, run with sudo.
# "sudo helper/test.sh only" tests without installing. Low Power Mode is always switched back off at the end of the test.
cd "${0:A:h}/.."; [[ $EUID == 0 && -n "$SUDO_USER" ]] || { echo "Run with: sudo helper/test.sh"; exit 77; }
u=(sudo -u "$SUDO_USER"); out=build/helper-test.txt; log=build/lpm120d.log; key=com.apple.system.lowpowermode; id=local.wehbe.motionsaver.lpm120d
[[ -e /Library/LaunchDaemons/$id.plist ]] && { echo "Already installed. Run sudo helper/uninstall.sh first, or sudo helper/install.sh to update it."; exit 1; }
[[ $(notifyutil -g $key) == *" 0" ]] || { echo "Turn Low Power Mode off first"; exit 1; }
full() { notifyutil -s local.wehbe.motionsaver.full $1 -p local.wehbe.motionsaver.full; }
restore() { [[ -n "$ap" ]] && kill $ap 2>/dev/null; [[ -n "$hp" ]] && kill $hp 2>/dev/null; hp=; ap=; pmset -a lowpowermode 0; sleep 0.5; build/lpm120d restore; }
trap restore EXIT; trap 'exit 130' INT TERM HUP
[[ -x build/lpm120d ]] || { echo "Run ./build.sh first"; exit 1; }
for t in bench panel appdraw check-live; do [[ -x build/$t ]] || $u swiftc -O tools/$t.swift -o build/$t || exit 1; done
$u rm -f $out $log build/open-app.txt; $u touch $out $log build/open-app.txt
for c in find probe; do build/lpm120d $c | tee -a $out; [[ $pipestatus[1] == 0 ]] || { echo "finished: $c failed, nothing was changed" | tee -a $out; exit 1; }; done
$u build/appdraw 1 120 >> build/open-app.txt & ap=$!     # an app that was already open before Low Power Mode
phase() { sleep 2.2; local b=$($u build/bench quick) p=$($u build/panel 1) n=$($u build/appdraw 1.5 1 | grep -oE '[0-9]+ Hz on the glass'); 
  W=$(echo $b | grep -oE '[0-9.]+ W' | tr -d ' W'); H=$(echo $p | grep -oE 'system-animation [0-9]+' | grep -oE '[0-9]+'); N=${n%% *}
  printf '%-34s %s | system motion %s Hz | new app %s Hz | open app %s | %s\n' "$1" "$b" "$H" "$N" "$(tail -1 build/open-app.txt | grep -oE '[0-9]+ Hz.*' )" "$($u build/check-live | head -1 | grep -oE 'brightness.*')" | tee -a $out; }
phase "normal"; W0=$W
pmset -a lowpowermode 1; phase "Apple Low Power Mode alone"
build/lpm120d run >> $log 2>&1 & hp=$!
phase "helper"; W1=$W H1=$H
full 1; phase "helper + full power app"; W2=$W H2=$H
full 0; phase "helper, full power ended"; W3=$W H3=$H
sed 's/^/helper log: /' $log | tee -a $out; restore; trap - EXIT
if (( W1 < 0.75*W0 && W3 < 0.75*W0 && W2 > 0.85*W0 && H1 > 105 && H2 > 105 && H3 > 105 )); then
  echo "PASSED" | tee -a $out
  if [[ "$1" == only ]]; then echo "finished: not installed (test only)" | tee -a $out
  elif helper/install.sh; then echo "finished: helper installed" | tee -a $out; else echo "finished: install FAILED" | tee -a $out; fi
else echo "finished: did not pass, nothing installed" | tee -a $out; fi
