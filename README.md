# SynthBoard

A native Swift iOS keyboard that turns typing into music. Every key plays a note or drum, spaces and returns play chords, and the board can record your typed tune as a timestamp-named WAV file.

SynthBoard has two targets:

- **SynthBoard** — the SwiftUI host app with a playable board, setup steps, and the recordings list.
- **SynthBoardKeyboard** — a real system-wide keyboard extension (`com.apple.keyboard-service`) built with UIKit.

All sound is synthesized on the device with `AVAudioEngine`; there are no audio files in the bundle.

## Requirements

- Xcode 27.2 or newer, iOS 27 SDK
- XcodeGen (`brew install xcodegen`)
- A development team and a connected iPhone (no simulator is needed)
- App Group `group.com.shashwath.synthboard`

## Build and install on a device

```sh
xcodegen generate
xcodebuild -project SynthBoard.xcodeproj -scheme SynthBoard \
  -configuration Release \
  -destination 'platform=iOS,id=<DEVICE_UDID>' \
  -derivedDataPath build-release -allowProvisioningUpdates build
xcrun devicectl device install app --device <DEVICE_UDID> \
  build-release/Build/Products/Release-iphoneos/SynthBoard.app
xcrun devicectl device process launch --device <DEVICE_UDID> com.shashwath.synthboard
```

If your team ID differs from `8PQR26VG3C`, update `DEVELOPMENT_TEAM` and the bundle IDs in `project.yml` and the App Group in both entitlements files.

## Enable the keyboard

1. Open **Settings → General → Keyboard → Keyboards → Add New Keyboard…** and pick **SynthBoard**.
2. Tap **SynthBoard** and turn on **Allow Full Access**.
3. In any app, tap a text field and tap the globe key until SynthBoard appears. The globe key on the board also switches to your next keyboard.

**Allow Full Access is required for sound outside the app and for keyboard takes to reach the Files folder.** iOS blocks speaker output from a keyboard extension without Full Access. Typing and the in-app board work without it.

## Recordings and the Files folder

The app exposes its Documents folder in Files as **On My iPhone → SynthBoard**.

- Takes are saved to `On My iPhone → SynthBoard → Recordings` with names like `2026-12-28_21-40-03.wav` (16-bit stereo WAV, 44.1 kHz).
- Takes recorded in the app are written straight there.
- Takes recorded in the keyboard (with Full Access) are written to the shared App Group staging folder. The app moves them into `On My iPhone → SynthBoard → Recordings` the next time it becomes active.
- Without Full Access, keyboard takes fall back to the keyboard extension's private Documents folder and do not appear in Files.

## Project layout

- `project.yml` — XcodeGen spec for the app and keyboard targets.
- `Shared/SynthAudioEngine.swift` — `AVAudioEngine` graph, buffer cache, voice/drum/chord synthesis, echoes, EQ, and reverb.
- `Shared/SynthSequence.swift` — typed-character model, playback timeline, offline stereo renderer, and WAV DSP helpers.
- `Shared/RecordingStore.swift` — WAV writer, Files-visible folder, App Group staging sync, listing, and delete.
- `Shared/KeyboardLayout.swift`, `BoardTheme.swift`, `KeycapView.swift`, `BoardChrome.swift`, `ScreenView.swift`, `SynthBoardView.swift` — native UIKit board: 45-key layout, key mapping to notes/drums/typing, and drawing.
- `Shared/SynthBoardController.swift` — typing sinks, transport, recording, playback, and beat clock.
- `SynthBoardKeyboard/KeyboardViewController.swift` — keyboard extension entry point and Full Access hint.
- `SynthBoard/App/` — SwiftUI host app.
- `WebReference/keyboard-synth/` — saved reference page, assets, and `AUDIO-NOTES.md`.
