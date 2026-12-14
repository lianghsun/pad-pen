<h1 align="center">SlidePen</h1>
<p align="center"><b>Use your Android tablet as a pen for whatever is on your Mac's screen: Google Slides, PowerPoint, Keynote, PDFs, a shared screen in Meet or Zoom.</b></p>
<p align="center"><a href="README.zh-TW.md">繁體中文</a></p>

---

The tablet shows a live picture of your Mac's screen. You write on it with the stylus, and the ink
appears on a transparent layer above everything on the Mac. Because the layer is not part of any app,
SlidePen works with all of them, including Google Slides' presenter mode, which has no pen of its own.

- **Low latency.** The tablet draws ink itself with front-buffered rendering, so your writing appears under
  the pen tip right away. Only small stroke coordinates go to the Mac.
- **USB or Wi‑Fi.** With USB you just plug in. Wi‑Fi pairs once, automatically over USB or by scanning
  a QR code, and is end-to-end encrypted.
- **Presenter tools.**
  - Pen with pressure, five colours, highlighter.
  - Stroke eraser: the eraser tool, or hold the S Pen button.
  - Undo and clear.
  - Hover the pen to show a red laser dot on the Mac.
  - Swipe with a finger to change slides.
- **Drawing-tablet mode.** Switch the pen to act like a Wacom tablet: the app under the pen receives real
  pen input with pressure and keeps the ink, for example PowerPoint's slide-show pen.
- **Any Android tablet.** Built and tested on a Galaxy Tab S7+ and S8 Ultra. Any stylus tablet should work, and a
  finger mode covers tablets without one.

## Install

| | |
|---|---|
| **Mac** (macOS 14+) | Download `SlidePen.dmg` from [Releases](../../releases) and drag SlidePen to Applications. |
| **Tablet** (Android 11+) | Download `SlidePen.apk` from [Releases](../../releases) on the tablet and open it to install. Allow "install unknown apps" for your browser when asked. |

**The first time you open the Mac app**, macOS will say it cannot verify the developer, because the app
is not notarized. Right-click SlidePen in Applications → **Open** → **Open**. You only need to do this once.

Then grant two permissions in **System Settings → Privacy & Security**:

| Permission | Used for |
|---|---|
| **Screen & System Audio Recording** | Sending the screen picture to the tablet. Quit and reopen SlidePen after granting it. |
| **Accessibility** | Sending ← / → to change slides. |

## Connect

**Wi‑Fi** (no setup beyond pairing)
1. Put the Mac and the tablet on the same network.
2. On the Mac, click **✎** in the menu bar → **Wi‑Fi pairing (QR code)**.
3. On the tablet, tap **⚙** → **Scan the Mac's QR code to pair**.
4. From then on the tablet finds the Mac by itself.

**USB** (most stable)
1. Install adb on the Mac: `brew install android-platform-tools`.
2. On the tablet, enable *Developer options → USB debugging*.
3. Plug in and tap **Allow** on the tablet.

SlidePen sets up the connection itself and also pairs Wi‑Fi automatically, so you can unplug later.

## Use

| On the tablet | Does |
|---|---|
| Write with the pen | Ink on the Mac screen |
| Hover the pen | Red laser dot on the Mac |
| Hold the S Pen button while writing | Erase whole strokes |
| Swipe left / right with a finger, or ◀ ▶ | Previous / next slide |
| ⚙ → Write with finger | For tablets without a stylus |

The **✎** menu on the Mac has *Clear ink*, *Auto-clear on slide change*, the display to annotate,
pairing and *Quit*.

### Drawing-tablet mode: ink that is saved in the file

The overlay ink is not part of your slides. To keep what you write, turn on **✎ → Drawing tablet mode**
(⌘T). The pen then works like a drawing tablet: it moves the Mac pointer and draws with pressure in the app
under it, and that app keeps the ink.

- **PowerPoint:** start the slide show, press **⌘P** for the pen and write. When you press Esc, choose
  **Keep** to save the ink in the slides.
- **Drawing apps** (Freeform, Photoshop, Krita…): pick a brush and draw. The S Pen's eraser end works as an eraser.
- The tablet's undo button sends ⌘Z. Clear does nothing in this mode, because the ink belongs to the app.
- Turn the mode off again for presenting over Google Slides or anything else without its own pen.

### Presenting in a video call (Google Meet, Zoom, Teams…)

The ink is drawn in its own transparent layer on top of the whole screen, so remote viewers only see it if
you share **your entire screen** (the display you annotate). Sharing a single browser tab or window, such as
the Google Slides tab, leaves the ink out.

## Language

SlidePen follows the system language: English or Traditional Chinese. To pick a language for SlidePen
only, use *Settings → Apps → SlidePen → Language* on Android 13+, or *System Settings → General →
Language & Region → Applications* on macOS.

## Build from source

You need Xcode 16+ and the Android SDK (Android Studio is enough).

```sh
mac/build-app.sh                      # builds mac/build/SlidePen.app and installs it to /Applications
cd android && ./gradlew assembleDebug  # app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

macOS ties the Screen Recording permission to the app's signature, and an ad-hoc signature changes on
every build. If you rebuild often, run `scripts/make-signing-cert.sh` once to create a local signing
identity, so the permission survives rebuilds.

How it works on the wire, including the Wi‑Fi encryption, is described in [PROTOCOL.md](PROTOCOL.md).

## Project layout

```
mac/       Swift menu-bar app: overlay window, ScreenCaptureKit, USB + Wi‑Fi server, pairing
android/   Kotlin app: front-buffered ink (androidx.graphics), NSD discovery, QR pairing
scripts/   developer helpers
```

## License

[MIT](LICENSE)
