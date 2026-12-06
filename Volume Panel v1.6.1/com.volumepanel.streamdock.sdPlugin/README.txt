VOLUME PANEL v1.1 - Stream Dock / VSD Craft plugin (PC Panel replacement)
=========================================================================

INSTALL / UPDATE
  Folder:  %APPDATA%\HotSpot\StreamDock\plugins\com.volumepanel.streamdock.sdPlugin
  Fully quit VSD Craft (and Watcher) after copying, then start it again.

THE ACTION: "Volume Knob" (category "Volume Panel")
  TURNING THE KNOB - a list of up to 8 targets. Each target has its own:
    Controls : focused app (follows the active window) / a specific app /
               master volume / microphone / nothing
    Label, step per tick, volume range (trim), linear or audio-taper curve
    Picture  : the app's own icon (automatic), your own image, or the default
    Show name + volume on the knob screen (or hide it)
  PRESSING / HOLDING - each can do one of:
    Switch to next target, mute this target, mute master, mute microphone,
    play/pause, next, previous, stop, switch between two output devices,
    open an app / file / folder / website, send a keyboard shortcut (ctrl+shift+m)
  If a Hold action is set, the Press action fires when you let go.

TROUBLESHOOTING
  Log:  %LOCALAPPDATA%\VolumePanel\volumepanel.log
  If the focused app shows "--", the log gets a "focus miss, diagnostics" line
  listing what the plugin saw. Send that line along if it needs fixing.

LIMITS
  - Keyboard shortcuts cannot reach windows running as administrator.
  - Store (UWP) apps may show a generic icon; pick your own image if so.
  - Plugins cannot trigger other Stream Dock plugins' actions.
