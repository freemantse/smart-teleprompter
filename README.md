# Smart Teleprompter

One app for iPhone and iPad. The script scrolls over the live front-camera preview while this same device records you. There is no second device.

## Open the app in Xcode

1. Install Xcode 16 or later with the iOS 18 SDK. The project uses folder-synced groups, so older Xcode cannot open it.
2. Open `SmartTeleprompter.xcodeproj` and wait until Xcode resolves the local package `TeleprompterCore`.
3. Choose the `SmartTeleprompter` scheme.
4. Select your signing team on the `SmartTeleprompter` target. The bundle id is `app.smartteleprompter`. The home screen name is **Teleprompter**.

iPhone stays portrait. iPad runs full screen in any orientation.

## Run a take

1. Run on an iPhone or iPad. Allow the camera, the microphone, and speech recognition.
2. Tap **Script** to write what you will say. The script is kept between launches. An empty script keeps the record button disabled.
3. Tap the red **record** circle and read. It turns into a red square (Stop), and a red timer at the top shows the recorded time. The prompt follows your voice, and the next word is amber. When you stop talking, the prompt holds. When you go back and read an earlier line again, the prompt jumps back to it.
4. Tap the **pause** button at the bottom left. The prompt, the movie and the timer freeze together, the timer turns grey with a red **PAUSED** badge, and the pause button becomes a big red circle; tap it to resume. Stop stays in the centre, smaller.
5. Tap the red **square**. The prompt returns to the top, the movie is saved, and a toast shows "Saved as take(N) in dd_MM_yyyy". Tap the toast to open that folder in Files.

To throw a take away, tap the **bin** at the bottom right while recording or paused, then **Delete Take**. The recording stops, its `.mov` is deleted (and the date folder too, if that leaves it empty), and the prompt goes back to where it was at Start. The next take reuses the binned take's number.

Tap any line to move the prompt there, except while paused. The current line sits a little above the middle of the script box, so the lines before it stay readable.

Both panels fold away with the chevron in their corner, so you can check your framing. A folded panel becomes a small **Script** or **Status** chip on the right edge; tap it to open the panel again. The prompt keeps following while folded.

## Microphone and DJI proof

The app sets the audio session itself (`playAndRecord`, `videoRecording` mode, Bluetooth allowed) instead of letting the capture session do it, so a DJI receiver stays the route. When inputs are listed, the app prefers USB, then wired, then line in, then Bluetooth, then the built-in mic, and a port named DJI first among equals. Plugging in a mic mid-session re-applies that choice.

Proof that the connected DJI mic is the recorded route, in two places:

1. The overlay shows `Mic: <port name> · <kind>`, for example `Mic: DJI Mic 2 · USB`, in green when the input is external. It updates on every route change.
2. Each route read is logged with `os.Logger`, subsystem `app.smartteleprompter`, category `audio`: at launch, at Start, and on each change. Start also logs `Take <dd_MM_yyyy>/take(N) records from DJI Mic 2 · USB [USBAudio]`. Watch it in Console.app with the device selected, filtered by that subsystem.

The speech recognizer hears the same capture-session audio, so voice follow also listens through the DJI mic.

## Polish

- Text size buttons in the status panel, in 2-point steps from 20 to 64. The size is kept between launches.
- The folder button opens today's date folder in Files, or the Teleprompter folder of all dates when nothing was recorded today.
- The screen does not dim while a take is open.
- The status bar hides during a take.
- Takes show in the Files app under On My iPhone (or iPad) > Teleprompter > `<dd_MM_yyyy>`.

## Voice follow

Speech recognition runs on this device only (`requiresOnDeviceRecognition`). It hears the capture session's own audio, so it listens to the same microphone the movie records. The video keeps rolling while you are silent; only Pause stops it.

The matching lives in `ScriptFollower` in `TeleprompterCore`:

- It compares the last six heard words with the script (ten characters for Chinese). Case, accents, punctuation, and small numbers ("7" and "seven") do not matter. A partial word of four or more letters matches, and so does one slip in a word of six or more letters.
- It moves forward to the nearest match. One word is enough to move one or two words ahead. Further ahead needs two words, then three, up to 20 words ahead.
- After 1.5 seconds with no new words, it holds.
- Three matching words from an earlier line jump the prompt back there (five characters for Chinese), up to two lines before the current one. To go back further, tap the line.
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

On Stop, the app saves `<dd_MM_yyyy>/take(N).mov` in its Documents folder. The movie is the only file a take makes.

```
Teleprompter/        (Documents, as Files shows it)
  07_11_2026/
    take(1).mov
    take(2).mov
```

- The folder is the date Start was tapped, so a take that runs past midnight stays with its start date.
- `N` is one past the highest take number in that folder. A binned take was the highest, so its number comes back. A lower number freed by deleting a take in Files is not reused.
- Takes from before this layout stay in `Takes/` with UUID names. Older versions also wrote a `take(N).json` next to each movie; those files stay where they are, and the app no longer writes them.
- Movies are QuickTime `.mov` with H.264 video and AAC audio, which every common editor and `ffmpeg` read. Paused stretches are not in the movie. `ffmpeg -i "take(1).mov" -c copy take1.mp4` remuxes to MP4 without re-encoding. Quote the names in a shell because of the parentheses.

If the movie ends without Stop, for example on a full disk or when the app goes to the background, the app keeps the movie and returns to idle. If the recording fails, the app deletes the partial movie, so its take number is free again, and the status line says so.

## Code layout

- `SmartTeleprompter/` is the app: camera, overlay, controls.
- `TeleprompterCore/` is a Swift package with no UI or camera code, so its tests run on Linux: the phase rules, the script model, the fixed-pace scroller, the voice follower, the take file names, the CJK tokenizer, and the microphone preference.
- `scripts/make_app_icon.py` redraws `SmartTeleprompter/Assets.xcassets/AppIcon.appiconset`.

## TestFlight-ready packaging (not uploaded)

What ships in the repo:

- One universal target, bundle id `app.smartteleprompter`, display name **Teleprompter**, version 1.0.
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

The Core tests cover the phase rules, the script model and fixed pace, the voice follower (word keys, slips, follow, hold, jump-back, skips, repeated phrases, taps), the date folders and take numbers, and the microphone preference. They do not open a camera, a microphone, or the speech recognizer.

## What still needs a Mac and a device

Linux cannot compile SwiftUI, AVFoundation, or Speech. The app sources were only syntax-checked there (`swiftc -parse`). On a Mac and a real device, check:

- The `SmartTeleprompter` scheme builds in Xcode 16+ (the project uses folder-synced groups and Swift 5 language mode for the app target) and archives with `scripts/archive.sh`.
- The home screen shows Teleprompter with the icon, on iPhone and iPad.
- The capture session accepts the movie output and the audio data output together. If it does not, the status line says "Fixed pace" with the reason, and the app still records.
- Voice follow on a real voice: follow, hold after silence, jump back after an earlier line, and recognizer latency.
- Pause freezes the prompt and the movie; `take(N).mov` has no paused stretch.
- Paused UI: the timer turns grey with a red PAUSED badge, resume becomes the big red circle on the left, and stop shrinks.
- Cantonese and Mandarin scripts follow with voice, show without spaces, and jump back on a re-read.
- iPad landscape movies come out level.
- With a DJI receiver plugged in (USB-C or Lightning) and with a DJI mic over Bluetooth: the overlay shows it, Console shows the log line, and the movie audio is from it. Unplugging mid-take switches the overlay to the built-in mic.
- Takes show in the Files app in the date folder, numbered take(1), take(2), …; the folder button and the saved toast open it.
