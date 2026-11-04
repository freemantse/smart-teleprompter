# Smart Teleprompter

One app for iPhone and iPad. The script scrolls over the live front-camera preview while this same device records you. There is no second device.

The locked plan is in [PLAN.md](PLAN.md).

## Open the app in Xcode

1. Install Xcode 16 or later with the iOS 18 SDK. The project uses folder-synced groups, so older Xcode cannot open it.
2. Open `SmartTeleprompter.xcodeproj` and wait until Xcode resolves the local package `TeleprompterCore`.
3. Choose the `SmartTeleprompter` scheme.
4. Select your signing team on the `SmartTeleprompter` target. The bundle id is `app.smartteleprompter`. The home screen name is **Smart Teleprompter**.

iPhone stays portrait. iPad runs full screen in any orientation.

## Run a take

1. Run on an iPhone or iPad. Allow the camera, the microphone, and speech recognition.
2. Tap **Script** to write what you will say. The script is kept between launches. An empty script keeps Start disabled.
3. Tap **Start** and read. The prompt follows your voice, and the next word is amber. When you stop talking, the prompt holds. When you go back and read an earlier line again, the prompt jumps back to it.
4. Tap **Pause**. The prompt and the movie freeze together. Tap **Resume** to continue both.
5. Tap **Stop**. The prompt returns to the top, and the movie is saved.

Tap any line to move the prompt there, except while paused.

## Microphone and DJI proof

The app sets the audio session itself (`playAndRecord`, `videoRecording` mode, Bluetooth allowed) instead of letting the capture session do it, so a DJI receiver stays the route. When inputs are listed, the app prefers USB, then wired, then line in, then Bluetooth, then the built-in mic, and a port named DJI first among equals. Plugging in a mic mid-session re-applies that choice.

Proof that the connected DJI mic is the recorded route, in three places:

1. The overlay shows `Mic: <port name> · <kind>`, for example `Mic: DJI Mic 2 · USB`, in green when the input is external. It updates on every route change.
2. Each route read is logged with `os.Logger`, subsystem `app.smartteleprompter`, category `audio`: at launch, at Start, and on each change. Start also logs `Take <id> records from DJI Mic 2 · USB [USBAudio]`. Watch it in Console.app with the device selected, filtered by that subsystem.
3. The sidecar has `audioInputs`: the input at `tMediaSec` 0 and each change during the take, with `name`, `port` (the raw `AVAudioSession.Port`), and `kind`. The status line after Stop ends with `Mic: <label>.`

The speech recognizer hears the same capture-session audio, so voice follow also listens through the DJI mic.

## Polish

- Text size buttons next to Script. The size is kept between launches.
- The screen does not dim while a take is open.
- The status bar hides during a take.
- Takes show in the Files app under On My iPhone (or iPad) > Smart Teleprompter > Takes.

## Voice follow

Speech recognition runs on this device only (`requiresOnDeviceRecognition`). It hears the capture session's own audio, so it listens to the same microphone the movie records. The video keeps rolling while you are silent; only Pause stops it.

The matching lives in `ScriptFollower` in `TeleprompterCore`:

- It compares the last six heard words with the script. Case, accents, punctuation, and small numbers ("7" and "seven") do not matter. A partial word of four or more letters matches, and so does one slip in a word of six or more letters.
- It moves forward to the nearest match. One word is enough to move one or two words ahead. Further ahead needs two words, then three, up to 20 words ahead.
- After 1.5 seconds with no new words, it holds.
- Three matching words from an earlier line jump the prompt back there.
- A tap on a line wins over words already heard.

The prompt moves at a fixed 140 words a minute instead when speech recognition is off, when on-device recognition does not support the device language, or when the session cannot share its microphone with the recognizer. The status line says which.

## Where the take lands

On Stop, the app writes `Takes/<id>.mov` and `Takes/<id>.json` in its Documents folder. `<id>` is a new UUID for that take. The status line names both files.

The sidecar holds the full script and the take's timeline:

```json
{
  "version" : 2,
  "id" : "<id>",
  "movie" : "<id>.mov",
  "script" : "Good morning. Welcome to the show.",
  "scriptWords" : [ "Good", "morning.", "Welcome", "to", "the", "show." ],
  "events" : [
    { "kind" : "start", "tMediaSec" : 0, "position" : 0, "line" : 0 },
    { "kind" : "advance", "tMediaSec" : 0.912, "from" : 0, "position" : 1, "line" : 0, "source" : "speech", "spoken" : "Good" },
    { "kind" : "advance", "tMediaSec" : 1.304, "from" : 1, "position" : 2, "line" : 1, "source" : "speech", "spoken" : "Good morning" },
    { "kind" : "hold", "tMediaSec" : 2.81, "position" : 2, "line" : 1, "source" : "speech", "spoken" : "Good morning" },
    { "kind" : "pause", "tMediaSec" : 3.5, "position" : 2, "line" : 1 },
    { "kind" : "resume", "tMediaSec" : 3.5, "position" : 2, "line" : 1 },
    { "kind" : "jumpBack", "tMediaSec" : 4.1, "from" : 2, "position" : 0, "line" : 0, "source" : "tap" },
    { "kind" : "stop", "tMediaSec" : 9.817, "position" : 6, "line" : 1 }
  ]
}
```

(Keys are sorted alphabetically in the real file.)

- `kind` is one of `start`, `pause`, `resume`, `stop`, `advance`, `hold`, `jumpBack`.
- `tMediaSec` is time in the saved movie, rounded to the millisecond, and never goes backward. The paused stretch is not in the movie, so Resume has the same time as the Pause before it.
- `position` is the prompt cursor after the event: how many of `scriptWords` were read. `scriptWords[position]` is the next word. `from` is the cursor before a move. `line` is the overlay line (sentence) at `position`.
- `source` says what moved the prompt: `speech`, `tap`, or `pace` (fixed pace, when voice follow is off).
- `spoken` is the last few words the recognizer heard, as recognized.

Moves are stamped when the app acts on them, so speech events trail the actual words by the recognizer's latency (usually a fraction of a second).

If the movie ends without Stop, for example on a full disk or when the app goes to the background, the app adds Stop at the movie's final duration and returns to idle. If the recording fails, no sidecar is written.

## Code layout

- `SmartTeleprompter/` is the app: camera, overlay, controls.
- `TeleprompterCore/` is a Swift package with no UI or camera code, so its tests run on Linux: the phase rules, the script model, the fixed-pace scroller, the voice follower, the take log and sidecar, and the microphone preference.
- `scripts/make_app_icon.py` redraws `SmartTeleprompter/Assets.xcassets/AppIcon.appiconset`.

## TestFlight-ready packaging (not uploaded)

What ships in the repo:

- One universal target, bundle id `app.smartteleprompter`, display name **Smart Teleprompter**, version 1.0.
- A complete `AppIcon` set: every iPhone and iPad size plus the 1024 marketing icon, all without alpha.
- `PrivacyInfo.xcprivacy`: no tracking, no collected data, and the required-reason APIs the app calls (`UserDefaults` CA92.1 for the saved script and text size, system uptime 35F9.1 for hold timing).
- `ITSAppUsesNonExemptEncryption` = NO, category Photo & Video, usage strings for the camera, the microphone, and speech recognition.
- `ExportOptions.plist` with `method` = `app-store-connect` and `destination` = `export`.
- `scripts/archive.sh` archives Release and exports an `.ipa` to `build/export`. It refuses to run if the export destination is changed to upload. It never uploads.
- `scripts/check_release.py` checks the above without a Mac.

Steps for a human on a Mac, in order:

1. Create the app record for `app.smartteleprompter` in App Store Connect, named Smart Teleprompter.
2. Run `DEVELOPMENT_TEAM=<team id> scripts/archive.sh`. The build number defaults to the current time.
3. Upload `build/export/*.ipa` with Xcode Organizer or Transporter **only after Freeman says to ship**.

## Test

From the repo root:

```
swift test --package-path TeleprompterCore
python3 scripts/check_release.py
```

The Core tests cover the phase rules, the script model and fixed pace, the voice follower (word keys, slips, follow, hold, jump-back, skips, repeated phrases, taps), the take timeline and the sidecar JSON, and the microphone preference. They do not open a camera, a microphone, or the speech recognizer.

## What still needs a Mac and a device

Linux cannot compile SwiftUI, AVFoundation, or Speech. The app sources were only syntax-checked there (`swiftc -parse`). On a Mac and a real device, check:

- The `SmartTeleprompter` scheme builds in Xcode 16+ (the project uses folder-synced groups and Swift 5 language mode for the app target) and archives with `scripts/archive.sh`.
- The home screen shows Smart Teleprompter with the icon, on iPhone and iPad.
- The capture session accepts the movie output and the audio data output together. If it does not, the status line says "Fixed pace" with the reason, and the app still records.
- Voice follow on a real voice: follow, hold after silence, jump back after an earlier line, and recognizer latency.
- Pause freezes the prompt and the movie; `Takes/<id>.mov` has no paused stretch; each `tMediaSec` matches the movie when scrubbed.
- iPad landscape movies come out level.
- With a DJI receiver plugged in (USB-C or Lightning) and with a DJI mic over Bluetooth: the overlay shows it, Console shows the log line, the sidecar `audioInputs` names it, and the movie audio is from it. Unplugging mid-take records a change to the built-in mic.
- Takes show in the Files app.
