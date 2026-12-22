# Motion Saver: Low Power Mode at 120 Hz for MacBook Pro

Low Power Mode saves a lot of battery, but it also drops a ProMotion screen from 120 Hz to 60 Hz. **Motion Saver keeps Apple's real Low Power Mode on and your screen at 120 Hz.** It is a small, free menu bar app for Apple silicon MacBook Pros.

<img src="docs/menu.png" width="360" alt="The Motion Saver menu, showing Low Power Mode on and up to 120 Hz">

| | Processor power, all cores busy | Screen |
|---|---:|---:|
| Normal | 9.3–9.6 W | 120 Hz |
| Low Power Mode | 5.6 W | 60 Hz |
| **Low Power Mode + Motion Saver** | **5.6 W** | **120 Hz** |

Measured on a 14-inch MacBook Pro (M1 Max), macOS 27.3.1. The refresh rate comes from the display controller's own frame counters. Under full load the chip is about 17% slower in Low Power Mode, with or without Motion Saver. This is processor power, not battery life: I haven't measured how many extra hours it gives.

## What it does

- **Low Power Mode at 120 Hz**, on battery only or always.
- **Full Power Apps:** pick apps that should not be slowed. The chip limit lifts while one of them is in front or working hard, and comes back afterwards.
- **Slows background apps** by moving them to the efficiency cores. Apps that play sound or keep the Mac awake are left alone.
- **Dims the screen a little** (12%, adjustable or off).
- **Shows** live battery watts, time left and which app is keeping your screen on.

## Install

1. Download the zip from [Releases](../../releases/latest), unzip it and move **Motion Saver** to your Applications folder.
2. Open it and choose **Install Helper…**. macOS asks for your password.
3. Look for the leaf in the menu bar.

The app is signed and checked by Apple (notarized). It is built for Apple silicon Macs with macOS 15 or later, but only tested on macOS 27.3.1 so far.

To build it yourself instead:

```bash
git clone https://github.com/sarrywehbe1/low-power-mode-120hz.git && cd low-power-mode-120hz && ./build.sh install
```

## Before you install

- **It has been tested on one Mac so far** (M1 Max, macOS 27.3.1). Please [tell me if it works on yours](../../issues/new/choose).
- **The helper runs in the background with administrator rights**, because macOS allows this to nothing else. It is one short file: [`helper/lpm120d.c`](helper/lpm120d.c). System Integrity Protection stays on and no system files change.
- **It relies on private macOS behaviour**, so a macOS update can break it. The helper checks itself every time it starts. If the check fails, you get Apple's normal Low Power Mode at 60 Hz.
- **Low Power Mode turns on as soon as the helper is installed** and you are on battery.
- **Any app on your Mac could ask the helper to switch Low Power Mode on or off, or to lift the chip limit.** It accepts nothing else.
- **Not tested yet:** restarting the Mac, waking from sleep, unplugging the charger, external displays, and a full power app that is busy in the background. If the screen feels like 60 Hz, choose **Off** and then your mode again.
- The app makes no network connections and collects nothing.

## Remove it

In the menu, untick **Open at Login**, choose **Remove 120 Hz Helper…**, then **Quit and Restore**, and delete the app. Low Power Mode turns off. If you already deleted the app, run [`helper/uninstall.sh`](helper/uninstall.sh) with `sudo`.

## How it works

Low Power Mode is one number that macOS announces to every program. Motion Saver lets every program read "on", except the one that draws the screen, which reads "off". The details, measurements and tools are in [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Licence

[MIT](LICENSE). Not affiliated with Apple. MacBook Pro, ProMotion and macOS are trademarks of Apple Inc.
