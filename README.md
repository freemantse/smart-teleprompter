# Smart Teleprompter

Slice 1 pairs an iPad teleprompter with an iPhone camera. Start, Pause, Resume, and Stop are on both devices. Either device can send any of the four. The placeholder script scrolls only while the take is recording, and the iPhone pauses or resumes the movie with it.

Slice 2 adds a JSON sidecar. On Stop, the iPhone saves the movie and a file that lists the take's Start, Pause, Resume, and Stop on the movie timeline.

The locked plan is in [PLAN.md](PLAN.md).

## Open the apps in Xcode

1. Install Xcode that includes the iOS 18 SDK.
2. Open `SmartTeleprompter.xcodeproj`.
3. Wait until Xcode resolves the local package `TeleprompterCore`.
4. Choose the `SmartTeleprompterPad` scheme for the teleprompter. Choose the `SmartTeleprompterPhone` scheme for the camera.
5. Select your signing team on the target you run. The bundle ids are `app.smartteleprompter.ipad` and `app.smartteleprompter.iphone`.

The iPad target allows portrait and both landscapes. The iPhone target stays portrait.

## Run a take

1. Run `SmartTeleprompterPhone` on an iPhone. Allow the camera, the microphone, and the local network.
2. Run `SmartTeleprompterPad` on an iPad. Allow the local network.
3. Keep both devices on the same Wi-Fi network. Bluetooth can also reach the other device. The apps discover each other as the Bonjour service `smartprompt`.
4. Wait until each screen shows the other device's name. Start, Pause, Resume, and Stop stay disabled until that name appears. A device with no peer does not start a take.
5. Tap Start on either device. The placeholder script scrolls on the iPad, and the iPhone starts a movie.
6. Tap Pause on either device. The script stops moving, and the iPhone pauses the movie.
7. Tap Resume on either device. Both continue.
8. Tap Stop on either device. The script returns to the top, and the iPhone finishes the movie.

If the iPhone has no camera, or camera access is off, Start does not leave the take running. The iPhone shows why.

Both devices invite each other. The link keeps a single peer.

## Where the movie lands

On Stop, the iPhone writes `Takes/<id>.mov` and `Takes/<id>.json` in its Documents directory. `<id>` is a new UUID for that take. The status line names both files.

The sidecar looks like this:

```json
{
  "events" : [
    { "kind" : "start", "tMediaSec" : 0 },
    { "kind" : "pause", "tMediaSec" : 4.2 },
    { "kind" : "resume", "tMediaSec" : 4.2 },
    { "kind" : "stop", "tMediaSec" : 9.817 }
  ],
  "id" : "<id>",
  "movie" : "<id>.mov",
  "version" : 1
}
```

`tMediaSec` is the time in the saved movie, rounded to the millisecond. The paused stretch is not in the movie, so Resume has the same time as the Pause before it. Each event is placed at the movie's recorded duration when the iPhone acts on that control. If the movie ends without a Stop, for example when the disk fills, the iPhone adds Stop at the movie's final duration. If the recording fails, the iPhone writes no sidecar.

To copy the files off the phone, open Window > Devices and Simulators, select the iPhone, and download the app container.

## Simulator

The iOS Simulator usually has no camera. The iPhone then shows "This iPhone has no front camera. The simulator often has none." Multipeer between two simulators is unreliable. Use a physical iPad and a physical iPhone for a real take.

## What Linux ran

On 2026-11-04, Swift 6.2.4 ran this command from the repo root and it exited 0:

```
swift test --package-path TeleprompterCore
```

15 tests passed and 0 failed. The tests cover the phase changes for Start, Pause, Resume, and Stop, when the prompt is allowed to move, the button titles, the command JSON, and that a send with no connected peer does not advance the phase. They also cover the take log: event times, a Resume at the Pause time, ignored and late controls, times that never go backward, the sidecar JSON keys, and the write to `Takes/<id>.json`. They do not open a camera and they do not join a network.

## What still needs a Mac and two devices

- Both schemes build in Xcode.
- A command from either device changes the prompt and the movie together.
- After Stop, `Takes/<id>.mov` plays, and the paused stretch is not in the file.
- `Takes/<id>.json` sits next to the movie, and each `tMediaSec` matches the movie when you scrub to that time.
- Pairing still works when both devices have the same name.

This slice does not include speech recognition, fuzzy follow, jump-back, spoken text or script positions in the sidecar, or TestFlight.

A dropped link leaves each device on its last phase. The plan still leaves recovery open. The iPad shows a placeholder script, so this slice does not decide whether an empty script can start.
