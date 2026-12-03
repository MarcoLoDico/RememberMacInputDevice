# Remember Mac Input Device

A tiny menu bar app that stops macOS from switching your microphone to AirPods
(or any other headset) every time they connect.

When AirPods become the input, macOS also drops them into call mode, so music and
video sound muffled. This app keeps the input on the device you chose, usually the
Mac's own microphone, so the AirPods stay in high-quality playback mode.

## How it decides

- **A device that just connected and took over** is switched back to your saved device.
- **A switch you make yourself** in Sound settings or Control Center, to a device
  that was already connected, becomes your new saved device. Turn off
  *Remember Changes Made in Sound Settings* in the menu to undo those too.
- **When your saved device is unplugged**, macOS picks a fallback and the app leaves
  it alone. Your choice is kept and restored when the device comes back.
- You can also pick the device directly from the menu bar icon.

The saved device is stored by its CoreAudio UID, which stays the same across
reconnects and reboots.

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
