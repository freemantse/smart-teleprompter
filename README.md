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
2. Tap **Script** to write what you will say. The script is kept between launches. An empty script keeps the record button disabled.
3. Tap the red **record** circle and read. It turns into a red square (Stop), and a red timer at the top shows the recorded time. The prompt follows your voice, and the next word is amber. When you stop talking, the prompt holds. When you go back and read an earlier line again, the prompt jumps back to it.
4. Tap the **pause** button at the bottom left. The prompt, the movie and the timer freeze together, the timer turns grey with a red **PAUSED** badge, and the pause button becomes a big red circle; tap it to resume. Stop stays in the centre, smaller.
5. Tap the red **square**. The prompt returns to the top, the movie is saved, and a toast shows "Saved as take(N) in dd_MM_yyyy". Tap the toast to open that folder in Files.

To throw a take away, tap the **bin** at the bottom right while recording or paused, then **Delete Take**. The recording stops, its `.mov` and `.json` are deleted (and the date folder too, if that leaves it empty), and the prompt goes back to where it was at Start. The next take reuses the number.

Tap any line to move the prompt there, except while paused. The current line sits a little above the middle of the script box, so the lines before it stay readable.

Both panels fold away with the chevron in their corner, so you can check your framing. A folded panel becomes a small **Script** or **Status** chip on the right edge; tap it to open the panel again. The prompt keeps following while folded.

## Microphone and DJI proof

The app sets the audio session itself (`playAndRecord`, `videoRecording` mode, Bluetooth allowed) instead of letting the capture session do it, so a DJI receiver stays the route. When inputs are listed, the app prefers USB, then wired, then line in, then Bluetooth, then the built-in mic, and a port named DJI first among equals. Plugging in a mic mid-session re-applies that choice.

Proof that the connected DJI mic is the recorded route, in three places:

1. The overlay shows `Mic: <port name> · <kind>`, for example `Mic: DJI Mic 2 · USB`, in green when the input is external. It updates on every route change.
2. Each route read is logged with `os.Logger`, subsystem `app.smartteleprompter`, category `audio`: at launch, at Start, and on each change. Start also logs `Take <dd_MM_yyyy>/take(N) records from DJI Mic 2 · USB [USBAudio]`. Watch it in Console.app with the device selected, filtered by that subsystem.
3. The sidecar has `audioInputs`: the input at `tMediaSec` 0 and each change during the take, with `name`, `port` (the raw `AVAudioSession.Port`), and `kind`. The status line after Stop ends with `Mic: <label>.`

The speech recognizer hears the same capture-session audio, so voice follow also listens through the DJI mic.

## Polish

- Text size buttons in the status panel, in 2-point steps from 20 to 64. The size is kept between launches.
- The folder button opens today's date folder in Files, or the Smart Teleprompter folder of all dates when nothing was recorded today.
- The screen does not dim while a take is open.
- The status bar hides during a take.
- Takes show in the Files app under On My iPhone (or iPad) > Smart Teleprompter > `<dd_MM_yyyy>`.

## Voice follow

Speech recognition runs on this device only (`requiresOnDeviceRecognition`). It hears the capture session's own audio, so it listens to the same microphone the movie records. The video keeps rolling while you are silent; only Pause stops it.

The matching lives in `ScriptFollower` in `TeleprompterCore`:

- It compares the last six heard words with the script (ten characters for Chinese). Case, accents, punctuation, and small numbers ("7" and "seven") do not matter. A partial word of four or more letters matches, and so does one slip in a word of six or more letters.
- It moves forward to the nearest match. One word is enough to move one or two words ahead. Further ahead needs two words, then three, up to 20 words ahead.
- After 1.5 seconds with no new words, it holds.
- Three matching words from an earlier line jump the prompt back there (five characters for Chinese).
- A tap on a line wins over words already heard.

The prompt moves at a fixed 140 words a minute (260 characters for Chinese) instead when speech recognition is off, when the chosen language is not available on-device, or when the session cannot share its microphone with the recognizer. The status line says which.

### Languages

The globe menu in the status panel picks what the prompt listens for: English, 廣東話 Cantonese (`zh-HK`), 普通話 Mandarin in traditional (`zh-TW`) or 普通话 simplified (`zh-CN`) characters. It defaults to the device language and is kept between launches.

- Chinese scripts split into one word per character, and `。！？；` end a line. The overlay shows them without spaces. Mixed text such as `今日講下 iPhone 嘅 camera` keeps English words whole.
- Traditional and simplified characters match each other, so a traditional script follows simplified speech output and the other way round.
- One language per take. Cantonese recognition handles common English words, but long English stretches inside a Cantonese take may come out wrong.
- Write the script the way you speak. Colloquial Cantonese (口語) against a standard written (書面語) script matches fewer characters, so the prompt follows more slowly.
- If a language says it is not on the device, add it under Settings > General > Keyboard > Keyboards with Dictation on, so iOS downloads its on-device model, then reopen the app.

## Where the take lands

On Stop, the app writes `<dd_MM_yyyy>/take(N).mov` and `<dd_MM_yyyy>/take(N).json` in its Documents folder:

```
Smart Teleprompter/        (Documents, as Files shows it)
  07_11_2026/
    take(1).mov  take(1).json
    take(2).mov  take(2).json
```

- The folder is the date Start was tapped, so a take that runs past midnight stays with its start date.
- `N` is one past the highest take number in that folder, so a deleted take's number is not reused.
- Takes from before this layout stay in `Takes/` with UUID names.
- Movies are QuickTime `.mov` with H.264 video and AAC audio, which every common editor and `ffmpeg` read. `ffmpeg -i "take(1).mov" -c copy take1.mp4` remuxes to MP4 without re-encoding. Quote the names in a shell because of the parentheses.

### The take JSON (version 4)

Every time is seconds in the saved movie file, the same clock `ffmpeg -ss/-to` and whisper use. Paused stretches are not in the movie. Read `summary` first: it is small and says what to keep and cut. `words` and `events` are the facts it was built from. The keys are always in the order below, with `summary` right after `take`, and each word and event on one line, so the first screen of the file (or `head -60`) shows the take and its summary.

```json
{
  "version": 4,
  "take": {
    "id": "take(1)", "movie": "take(1).mov", "folder": "07_11_2026",
    "recordedAt": "2026-11-07T09:30:00+08:00", "language": "en-US", "durationSec": 9.817,
    "video": { "width": 1080, "height": 1920, "fps": 30, "codec": "h264", "mirrored": true },
    "mic": "DJI Mic 2 · USB"
  },
  "summary": {
    "lines": [
      { "line": 0, "text": "Good morning everyone.",
        "attempts": [
          { "start": 0.5, "end": 1.1, "complete": false, "suggest": "cut", "source": "speech" },
          { "start": 4.0, "end": 4.85, "complete": true, "suggest": "keep", "source": "speech" } ] }
    ],
    "gaps": [ { "start": 1.1, "end": 1.5 } ],
    "offScript": [ { "start": 1.5, "end": 2.95, "text": "sorry let me redo that" } ],
    "joins": [ 3.5 ]
  },
  "words": [
    { "text": "Good", "start": 0.5, "end": 0.75, "conf": 0.94, "utterance": 1, "scriptIndex": 0 },
    { "text": "sorry", "start": 1.5, "end": 1.75, "conf": 0.88, "utterance": 2, "scriptIndex": null }
  ],
  "script": { "text": "Good morning everyone. Welcome to the show.", "words": [ "Good", "morning", "..." ] },
  "events": [
    { "kind": "start", "tMediaSec": 0, "position": 0, "line": 0 },
    { "kind": "advance", "tMediaSec": 0.912, "from": 0, "position": 1, "line": 0, "source": "speech", "spoken": "Good" },
    { "kind": "pause", "tMediaSec": 3.5, "position": 2, "line": 0 },
    { "kind": "resume", "tMediaSec": 3.5, "position": 2, "line": 0 },
    { "kind": "stop", "tMediaSec": 9.817, "position": 7, "line": 1 }
  ],
  "audioInputs": [ { "tMediaSec": 0, "input": { "name": "DJI Mic 2", "port": "USBAudio", "kind": "usb" } } ]
}
```

**`take`**: file facts. `language` is the recognizer language. `durationSec` is the movie length. `video` is the size, frame rate, and codec. `mic` is the microphone it started on.

**`summary`** (a suggestion, built from the facts):
- `lines`: every script line with each attempt at reading it. A re-read is a second attempt. `complete` means the attempt reached the line's last word. `suggest` is `keep` for the last complete attempt and `cut` for the others. `source` is `speech` when timed from recognized words, or `prompt` when only prompt moves were available (fixed-pace takes).
- `gaps`: silences of 0.8 s or more between spoken words, and before the first and after the last word.
- `offScript`: speech that matched no script word, such as ad-libs, asides, and stumbles.
- `joins`: where a Pause and Resume joined two stretches. The picture jumps there.

**`words`**: what the on-device recognizer heard, word by word, from each finished utterance. `start` and `end` are accurate to about 0.1–0.3 s. `scriptIndex` is the script word it matched (an index into `script.words`), or `null` when off script. For Chinese, a recognized word can cover several characters. Fixed-pace takes have no words.

**`script`**: the script as typed, and its words (one per character for Chinese).

**`events`**: the control and prompt log. `kind` is `start`, `pause`, `resume`, `stop`, `advance`, `hold`, or `jumpBack`. `position` is the prompt cursor after the event (words read), `from` the cursor before a move, and `line` the overlay line. `source` is `speech`, `tap`, or `pace`. `spoken` is the last few words heard. Prompt moves trail speech by the recognizer's latency, so cut by `words`, not `events`.

**`audioInputs`**: the microphone at the start and each change during the take.

### Editing on a Mac with Claude Code

1. `jq .summary "take(1).json"` to plan the cuts: keep each line's `keep` attempt and drop `offScript` runs and long `gaps`.
2. For frame-accurate cuts, get word timings from the audio: whisper or WhisperX for English and Mandarin, and whisper large-v3 with `yue` or SenseVoice for Cantonese. They are accurate to about 50 ms.
3. `ffmpeg -i "take(1).mov" -af silencedetect=n=-35dB:d=0.3 -f null -` to find exact silences, and snap each cut into one, with a little padding.
4. Render with an `ffmpeg` trim and concat filter.
5. Time captions and motion graphics from `words`, or from whisper's words.

If the movie ends without Stop, for example on a full disk or when the app goes to the background, the app adds Stop at the movie's final duration and returns to idle. If the recording fails, no sidecar is written.

## Code layout

- `SmartTeleprompter/` is the app: camera, overlay, controls.
- `TeleprompterCore/` is a Swift package with no UI or camera code, so its tests run on Linux: the phase rules, the script model, the fixed-pace scroller, the voice follower, the take log and sidecar, the take summary, the CJK tokenizer, and the microphone preference.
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
- Pause freezes the prompt and the movie; `take(N).mov` has no paused stretch; each `tMediaSec` matches the movie when scrubbed.
- Paused UI: the timer turns grey with a red PAUSED badge, resume becomes the big red circle on the left, and stop shrinks.
- `words` start times match the movie within about 0.3 s, and the last sentence before Stop is in `words`.
- Cantonese and Mandarin scripts follow with voice, show without spaces, and jump back on a re-read.
- iPad landscape movies come out level.
- With a DJI receiver plugged in (USB-C or Lightning) and with a DJI mic over Bluetooth: the overlay shows it, Console shows the log line, the sidecar `audioInputs` names it, and the movie audio is from it. Unplugging mid-take records a change to the built-in mic.
- Takes show in the Files app in the date folder, numbered take(1), take(2), …; the folder button and the saved toast open it.
