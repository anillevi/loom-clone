# LoomClone Studio

A free, local macOS Loom & Screen Studio alternative built in Swift using `ScreenCaptureKit`, `AVFoundation`, `CoreImage`, `Vision`, and `Speech`. Records your screen, window, custom area, or camera with a draggable floating camera bubble and saves hardware-encoded H.264 + AAC `.mp4` videos directly to your Desktop (or any folder you choose).

## Features

### 1. Capture Modes & Privacy
- **Screen, Window, Custom Area & Camera-Only Modes**: Capture a full display, a single app window (with camera composited onto it), a dragged region with aspect presets (`Free`, `16:9`, `9:16`, `1:1`), or full-screen webcam.
- **Hide Desktop Icons**: Optionally hides cluttered desktop icons while recording and restores them automatically when done.
- **Exclude Specific Apps**: Hide chosen running apps (e.g., Slack, Messages, password managers) from screen recordings.

### 2. Camera Bubble & Visual Polish
- **Portrait Background Blur**: On-device Vision person segmentation blurs your webcam background in real time.
- **Custom Shapes & Snap-to-Corners**: Choose `Circle`, `Rounded`, or `Portrait` shapes in `S` / `M` / `L` sizes, with magnetic snapping to screen corners and persistent position/preferences.
- **Screen Studio–Style Framing**: Optional gradient backdrop themes (`Indigo`, `Sunset`, `Ocean`, `Carbon`, `Lavender`), rounded corners, drop shadow, and adjustable padding.

### 3. On-Screen Presentation Tools
- **Mouse Click Highlight Ripples & Cursor Halo**: Animated click rings (indigo left-click, coral right-click) and optional cursor spotlight.
- **Auto-Zoom on Clicks**: Smoothly zooms (`1.55×`) and pans toward your clicks during product demos.
- **Live Screen Drawing / Annotation**: Draw freehand or arrows in multiple colors right over your screen (`⌘⇧D`), with optional 3-second auto-fade.
- **Keystroke Overlay**: Displays pressed keyboard shortcuts in a floating pill.

### 4. Audio Mixing & Clarity
- **Voice Isolation**: Real-time 85 Hz high-pass rumble filter + smooth noise gate to suppress fan and room noise.
- **Independent Volume Sliders**: Separate gain controls for Microphone and Mac System Audio.
- **“You’re Muted” Indicator**: Alerts you on the floating dock if you start speaking while muted.

### 5. Quick Editor, Export & Multi-Clip
- **Instant Trim & Compression**: Preview in-app, trim start/end, and export Original, 1080p, or compact 720p MP4s.
- **Animated GIF Export**: Export any clip or trimmed range directly as a lightweight GIF (no ffmpeg required).
- **Custom Save Folder, Naming & Auto-Copy**: Pick any output folder, customize filename templates (`Loom-{date}-{time}`), and optionally auto-copy the saved video file to the clipboard.
- **Multi-Clip Stitching**: Record multiple short takes and stitch them into a single seamless MP4.

### 6. Workflow & Global Hotkeys
- **True Global Hotkeys** (work from any app):
  - `⌘⇧R` — Start / Stop Recording
  - `⌘⇧P` — Pause / Resume
  - `⌘⇧M` — Mute / Unmute Mic
  - `⌘⇧C` — Toggle Camera Bubble
  - `⌘⇧D` — Toggle Screen Drawing
- **One-Click Restart / Retake**: Discard the current take and immediately restart the countdown.

### 7. Local AI & Optional Cloud Sharing
- **On-Device Transcription & Captions**: Generate local transcripts, `.srt` subtitle files, or MP4s with burned-in captions using Apple's Speech framework.
- **Bring-Your-Own-Cloud (S3 / Cloudflare R2)**: Optional one-click upload with AWS SigV4 signing, macOS Keychain credential storage, and auto-copied share links.

## Build & Run

```bash
./build.sh
open build/LoomClone.app
```

Optional — install to `/Applications`:

```bash
cp -R build/LoomClone.app /Applications/
```

## Permissions
On first launch, grant macOS permissions as needed:
1. **Screen & System Audio Recording** (System Settings → Privacy & Security → Screen & System Audio Recording)
2. **Camera** & **Microphone**
3. **Accessibility** (optional, for the global Keystroke Overlay)
4. **Speech Recognition** (optional, for local transcription & captions)
5. **Desktop / Save Folder** (when saving your first MP4)

## Prompt
This app was originally created from the following prompt:

> Build me a free version of Loom that records my screen with my camera in a circle on it, and saves the recording to my Desktop as an MP4 file.

Follow-up prompt:

> Can you examine other screen recording software and build a list of common most needed features that can be built into this app? Build them all.
