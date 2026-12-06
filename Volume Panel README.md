# Volume Panel for VSD Craft

PC Panel-style audio control for your Stream Dock knobs. Turn a knob to change the volume of the app you are using, a specific app, your master output or your microphone. Press and hold each knob for extra actions. Each knob screen shows a card with the name, icon, percentage and a level bar.

Built for the Stream Dock N4 Pro and VSD Craft on Windows. Version 1.6.1.

## What a knob can control

Each knob can hold several **targets** and switch between them with a press. Pick one per target:

| Target | What turning the knob does |
|---|---|
| Focused app | Changes the volume of whichever app is in front, with that app's icon and name |
| Specific app | Changes one app you choose (pick its .exe with Browse) |
| Master volume | Changes your default output. The picture follows the device: speakers, headphones or headset |
| Microphone | Changes your default microphone |
| Screen brightness | Changes monitor brightness |
| Virtual desktops | Switches desktop and shows "2 / 3" |
| Open apps | Cycles open windows like Alt+Tab |
| Browser tabs | Next and previous tab in the browser you choose (default chrome.exe), bringing it forward briefly and then returning you to where you were |

When you switch targets, the knob shows the new mode's name for a moment.

Each target also has its own step size, volume range, curve (linear or audio taper) and optional label or custom picture.

## Press and hold actions

Choose one for a short press and one for a long press: switch target, mute target, mute master, mute mic, play/pause, next, previous, stop, switch output device, launch a program, send a hotkey, lock the PC, sleep, or shut down.

Shutdown uses a 10-second countdown that you can cancel.

## Install

1. Close VSD Craft and its Watcher completely.
2. Copy the `com.volumepanel.streamdock.sdPlugin` folder to `%APPDATA%\HotSpot\StreamDock\plugins\`.
3. Start VSD Craft. Drag **Volume Knob** onto a knob and open its settings.

To update, replace the folder and fully restart VSD Craft and its Watcher.

## Requirements and limits

- Windows 10 or later. Tested on Windows 10. Windows 11 should work but has not been tested.
- Brightness works on laptop screens. External monitors need DDC/CI turned on in the monitor's own menu, and some do not support it.
- Focus, specific-app and open-app controls act on the Windows audio system and window list. An app with no active audio session shows "--" until it plays sound.
- The browser tab knob needs a window of that browser open on the current virtual desktop. Windows can occasionally refuse to hand focus to another program.
- It uses PowerShell with a small piece of C# built when the plugin starts. Locked-down PCs that block this will not run it, and some antivirus tools may ask about it.
- Knob screen cards are sized for the N4 Pro. Other models: set **Picture** to "Icon only".
- It cannot change Stream Dock pages, scenes or the device's own brightness. The plugin system does not allow that. Use VSD Craft's built-in actions for those.

## Troubleshooting

- A log is kept at `%LOCALAPPDATA%\VolumePanel\volumepanel.log`. It records what the plugin sees, including the name of your output device.
- Wrong picture for headphones or headset? Set **Output picture** on the Master target to the one you want.
- Specific app not responding? Pick the program's real .exe (for Discord, `Discord.exe` in the newest `app-` folder).
- Nothing happens after an update? Close VSD Craft and the Watcher fully, then reopen.

## Changelog

- **1.6.1** Headset detection also uses the device name. New Output picture setting on Master. Logs the detected device.
- **1.6.0** Master icon follows the output device (speakers, headphones, headset).
- **1.5.0** Shows the new target's name when you switch targets.
- **1.4.x** New targets: screen brightness, virtual desktops, Alt+Tab apps, browser tabs.
- **1.3.0** Card layout, mute-aware icons, Browse for .exe, lock/sleep/shutdown actions.

## Companion plugin

**Power Panel** adds Stream Dock keys for lock, sleep, hibernate, shutdown, restart and sign out. Risky ones need a second press to confirm.
