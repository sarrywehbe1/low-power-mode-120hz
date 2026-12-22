# How Motion Saver works

## Splitting Low Power Mode
Low Power Mode is a number (0 or 1) stored in `notifyd` under the name `com.apple.system.lowpowermode`. `powerd` sets it and announces the change. Programs read it only when a change is announced.

- **WindowServer** reads it and caps the screen at 60 Hz.
- **`/usr/libexec/powerexperienced`** reads it and passes it to the chip's performance controller, which limits the chip.

The helper (`helper/lpm120d.c`, root only) splits them in under a second:

1. Hold WindowServer's notifications (`notify_suspend_pid`).
2. Set 1 and announce it. Everyone else reads 1.
3. Set 0 and release WindowServer. It reads 0 and returns to 120 Hz.
4. Set 1 again without announcing it.

It repeats this when Low Power Mode turns on, after sleep, when a display wakes or connects, and when WindowServer restarts.

## Full power for chosen apps
While a chosen app needs it, `powerexperienced` is told 0 as well, so the chip limit lifts and the rest of the Mac stays in Low Power Mode. It gets the news through launchd, which step 1 cannot hold, so the helper pauses it for that moment. The chip has one limit, so it lifts for every app during that time. Other background apps stay on the efficiency cores.

## Measurements
M1 Max, macOS 27.3.1, 10 threads at full load. "Processor power" is the CPU energy macOS attributes to the test, not whole-Mac battery drain.

| | Processor power | System animations |
|---|---:|---:|
| Normal | 9.3–9.6 W | 120 Hz |
| Low Power Mode | 5.6 W | 61 Hz |
| With the helper | 5.6 W | 120 Hz |
| With the helper, full power app | 7.7–8.9 W | 120 Hz |

- Frames that an app draws itself reach 117–120 Hz with the helper, and 59 Hz in plain Low Power Mode.
- `CADisplayLink` timestamps still say 120 Hz while the panel runs at 60. Use `tools/panel.swift` (display controller counters) or `tools/appdraw.swift` (Metal on-screen times).
- Moving one busy background thread to the efficiency cores used 0.24 J instead of 3.07 J for the same work, and took 6.9 s instead of 2.1 s.
- Whole-Mac battery drain was too noisy to compare in short runs.

## For developers
- `./build.sh` builds and self-tests, `./build.sh install` also installs, `./build.sh zip` makes a zip. `tools/release.sh <team id>` signs with Developer ID and has Apple check it.
- `sudo helper/test.sh only` compares normal, Low Power Mode and the helper in about a minute. Remove the helper first.
- `MotionSaver --menu-test [folder]` opens the menu invisibly, clicks it and checks that it stays open.
- `MotionSaver --press "<menu row>"` presses a row in the running app. `--press` alone logs the menu.
- `tools/log.sh` prints the current state and today's logs (`~/Library/Logs/Motion Saver.log` and `/Library/Logs/Motion Saver Helper.log`).
- `defaults write local.wehbe.MotionSaver ignore -array name` keeps Motion Saver away from apps whose name or path contains `name`.
- Slowed on purpose: photo analysis and suggestions. Not slowed: iCloud Drive, the Photos library and Spotlight, because apps in front wait for them.
