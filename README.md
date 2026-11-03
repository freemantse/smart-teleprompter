# Smart Teleprompter

Build plan for review, not a finished product: [PLAN.md](PLAN.md).

The iPad shows the script. The iPhone records the video. Pause on the iPad freezes the prompt and pauses the movie. Stop writes the movie and a JSON sidecar on the iPhone.

## Open the project in Xcode

1. Install Xcode that includes the iOS 18 SDK. Xcode 16 or any current Xcode from 2026 can open this project.
2. Open `SmartTeleprompter.xcodeproj`.
3. Wait until Xcode resolves the local package `TeleprompterCore`.
4. Choose the `SmartTeleprompterPad` scheme for the teleprompter. Choose `SmartTeleprompterPhone` for the camera.
5. To run on a device, select your signing team on that target. The bundle ids are `app.smartteleprompter.ipad` and `app.smartteleprompter.iphone`.

The iPad target allows portrait and both landscapes. The iPhone target stays portrait.

## Run a take

1. Run `SmartTeleprompterPhone` on an iPhone. Allow the camera, the microphone, and the local network.
2. Run `SmartTeleprompterPad` on an iPad. Allow the local network.
3. Keep both devices on the same network, or within Bluetooth range. The iPad shows the iPhone name when they find each other. This slice connects to the first iPhone it finds.
4. Paste a script, or tap Load text and choose a UTF-8 file.
5. Tap Record. The iPhone status changes to Recording. Drag the script on the iPad to move it.
6. Tap Pause. The script stops moving, and the iPhone pauses the movie. Dragging does nothing while the recording is paused.
7. Tap Resume, then Stop.

## Where the files land

The iPhone saves the take in its Documents directory.

- `Takes/<take-id>.mov`
- `Takes/<take-id>.json`

`<take-id>` is the UUID for that take. The JSON fields are `takeId`, `mediaPath`, `script`, and `events`. Each event has `kind` and `tMediaSec`. The kinds are `session_start`, `pause`, `resume`, and `session_end`. `tMediaSec` is seconds on the movie file. A pause and the following resume share one time, because the paused stretch is not in the file. `mediaPath` is `Takes/<take-id>.mov`.

To copy the files off the phone, open Window > Devices and Simulators, select the iPhone, and download the app container.

## Simulator

The iOS Simulator usually has no camera. The iPhone app then stays on "This iPhone has no front camera. The simulator often has none." Record on the iPad stays disabled. Multipeer between two simulators is unreliable. Use a physical iPad and a physical iPhone for a real take.

You can still launch both apps in simulators to check the script editor and the waiting states.

## What was verified without a Mac

On Linux, with Swift 6.4.2, `swift test` in `TeleprompterCore` passed. Those tests cover the pause lock, the sidecar JSON, and the messages the iPad sends to the iPhone. They do not open a camera and they do not join a network.

## What still needs a Mac and two devices

- Both targets build in Xcode.
- Pause on the iPad pauses the file on the iPhone, and the prompt does not move during that pause.
- After Stop, the movie and the sidecar sit next to each other, and each `tMediaSec` matches the movie timeline.

This slice does not include speech advance, retakes, accounts, or an App Store build.
