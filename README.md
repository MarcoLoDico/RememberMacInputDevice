# Remember Mac Input Device

A tiny menu bar app that stops macOS from switching your microphone to AirPods
(or any other headset) every time they connect.

When AirPods become the input, macOS also drops them into call mode, so music and
video sound muffled. This app keeps the input on the device you chose, usually the
Mac's own microphone, so the AirPods stay in high-quality playback mode.

## How it decides

- **Choosing AirPods as your output** (in Control Center or Sound settings) still
  sends sound to them. If macOS also moves the input to them, only that part is
  undone, so they stay in high-quality mode.
- **A switch to a mic that isn't wired** is always undone: Bluetooth headsets,
  an iPhone mic over Continuity, AirPlay, and virtual mics such as Krisp or Teams.
  macOS and other apps switch to these on their own, and AirPods even stay in the
  Mac's device list while they are with your iPhone, so these switches can't be
  told apart from a manual pick.
- **A device that just connected and took over** (a USB headset, say) is switched back too.
- **A switch you make yourself** in Sound settings to a wired or built-in mic that
  was already connected becomes your new saved device. The menu then offers
  *Go Back to …* in case it wasn't you. Turn off
  *Remember Wired Mics Picked in Sound Settings* to undo those switches too.
- **When your saved device is unplugged**, macOS picks a fallback and the app leaves
  it alone. Your choice is kept and restored when the device comes back.
- **To use a Bluetooth mic on purpose** (AirPods for a call), choose it from this
  app's menu, or pause the app. With a Bluetooth mic chosen the app stays hands-off
  and lets macOS decide when to use it, so it never pulls the AirPods back from
  another device.
- **If an app records from a Bluetooth mic directly** because its own mic setting
  points at it (Discord, Zoom, Meet), the Mac's input setting doesn't apply and
  this app can't change it. The menu bar icon changes and the menu names the app,
  so you know to set its mic to your Mac's mic or "Default". Naming the app needs
  macOS 14.2 or later.
- **If another app keeps changing the input**, the app stops after 5 switches in
  10 seconds, shows a warning icon, and tries again a minute later.

On first launch it saves the Mac's own microphone, or another wired one if there
is none; never a Bluetooth mic. The saved device is stored by its CoreAudio UID,
which stays the same across reconnects and reboots.

## Install

Requires macOS 13 or later and Xcode (or the Swift toolchain).

```bash
git clone https://github.com/MarcoLoDico/RememberMacInputDevice.git
cd RememberMacInputDevice
scripts/build-app.sh --install
```

This builds `Remember Mac Input Device.app`, copies it to `/Applications` and opens
it. Turn on *Open at Login* from its menu to start it automatically.

Without `--install` the app is built into `build/` only.

## Develop

```bash
swift build
swift test
```

`Sources/PinPolicy` holds the decision logic and is unit-tested; `Sources/RememberMacInputDevice`
is the CoreAudio and menu bar code. Logs go to the unified log:

```bash
log stream --predicate 'subsystem == "io.github.marcolodico.RememberMacInputDevice"'
```
