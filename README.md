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
- `TeleprompterCore/` is a Swift package with no UI or camera code, so its tests run on Linux: the phase rules, the script model, the fixed-pace scroller, the voice follower, and the take log and sidecar.
- `scripts/make_app_icon.py` redraws `SmartTeleprompter/Assets.xcassets/AppIcon.appiconset`.

## Test

```
swift test --package-path TeleprompterCore
```
