# LoomClone

A free, local macOS Loom alternative built in Swift using `ScreenCaptureKit` and `AVFoundation`. Records your screen with a draggable floating circular camera bubble and saves hardware-encoded H.264 + AAC `.mp4` videos directly to `~/Desktop`.

## Features
- **Floating Circular Camera Bubble**: Drag anywhere on screen, toggle on/off mid-recording, switch sizes (`S` / `M` / `L`), and mirror horizontally.
- **Native Screen + Audio Recording**: Captures Retina screen content with cursor, microphone audio (with live input level meter and mute toggle), and Mac system audio mixed into a single AAC track.
- **Floating Control Dock**: Excluded from recordings automatically — pause/resume, timer, camera toggle, bubble size cycle, mic mute, and discard.
- **Direct MP4 Export to Desktop**: Saves `~/Desktop/Loom-YYYY-MM-DD-HHmmss.mp4` with an instant toast to Open, Show in Finder, or Copy Path.
- **Menu Bar & Shortcut**: Accessible from the menu bar icon and `⌘⇧R` inside the app.

## Build & Run

```bash
./build.sh
open build/LoomClone.app
```

You can also copy `build/LoomClone.app` into `/Applications` if you want to launch it from Spotlight or Launchpad:

```bash
cp -R build/LoomClone.app /Applications/
```

## Permissions
On first launch, grant macOS permissions when prompted:
1. **Screen & System Audio Recording** (System Settings → Privacy & Security → Screen & System Audio Recording)
2. **Camera**
3. **Microphone**
4. **Desktop Folder** (when saving your first MP4)

## Prompt
This app was created from the following prompt:

> Build me a free version of Loom that records my screen with my camera in a circle on it, and saves the recording to my Desktop as an MP4 file.
