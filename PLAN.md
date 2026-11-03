# Smart Teleprompter — PLAN

Status: DRAFT. Not locked. No further product code until Freeman signs off this file.

## 1. Goals (v1)

- Teleprompter while recording.
- Pause and resume locked to record.
- Fuzzy match. Minor wording differences still advance the script.
- Repeat and retake on demand.
- Sidecar timeline synced to the footage for later storyboard, edit, B-roll, and sound effects.

## 2. Non-goals (v1)

- Auto-edit.
- B-roll generation.
- NLE plugin.
- Mac and iPad are not recording platforms. The iPad is the teleprompter only.
- Accounts, cloud sync, and monetization are out of this plan.

## 3. Platform

- iPad runs the teleprompter UI.
- iPhone does video and audio capture only.
- Link is MultipeerConnectivity, service type `smartprompt`. The iPhone advertises. The iPad invites.
- The iPad owns `LiveTake` and the media clock. The iPhone owns the camera and the file writes.

## 4. Architecture (current intent)

- `TeleprompterCore` is the shared package. It holds `LiveTake`, the wire codec, and the sidecar types.
- `SmartTeleprompterPad` is the iPad app. `SmartTeleprompterPhone` is the iPhone app.
- Wire commands from the iPad are `record`, `pause`, `resume`, `stop`, and `writeSidecar`.
- Wire replies from the iPhone are `ready`, `media`, `failed`, and `sidecarWritten`.
- Output on the iPhone is `Takes/<take-id>.mov` and `Takes/<take-id>.json` in the app Documents directory.
- `tMediaSec` is time on the movie file. Wall-clock time spent paused does not advance it.
- Manual advance while recording is in the scaffold. Speech advance is a later slice.

## 5. Sidecar (draft contract)

This schema is not signed off.

Fields:

- `takeId`
- `mediaPath`
- `script`, or a hash of the script. Which one is an open question.
- `events`

Each event has `tMediaSec`, a `type`, and room for later fields. Types for v1:

- `session_start`
- `pause`
- `resume`
- `advance`
- `retake`
- `session_end`

`tMediaSec` is file media time in whole milliseconds. The scaffold writes the sidecar on Stop. Writing the same document at each pause is optional and not in the current scaffold.

The scaffold's encoder uses the key `kind` and the strings `session_start`, `pause`, `resume`, and `session_end`. It does not yet emit `advance` or `retake`. Slice 5 decides whether the signed-off key is `kind` or `type`, and whether times are integers in milliseconds or decimal seconds. Until that sign-off, treat the on-disk JSON as a draft.

## 6. Slices / milestones

1. Link and clock. Scaffold is present on `main`. Verify it. Do not expand it until this plan is locked.
2. Device verify. Xcode build, Multipeer, and pause/resume checked against `recordedDuration`.
3. Fuzzy speech advance.
4. Retake and repeat UX, plus sidecar markers for those actions.
5. Sidecar schema sign-off with the video editor and analyst.
6. Ship path. TestFlight only after Freeman says so.

## 7. Acceptance per slice

Each slice ends with tests or a device proof, a QA pass, and a draft pull request. No merge without Freeman.

1. Link and clock. `swift test` in `TeleprompterCore` passes for the pause lock, the sidecar bytes that exist today, and the wire messages. No new product behavior is added while this plan is DRAFT.
2. Device verify. On a Mac with a physical iPad and a physical iPhone, both targets build. The devices connect. Pause on the iPad pauses the iPhone file and freezes the prompt. Resume continues both. Stop leaves `Takes/<take-id>.mov` beside `Takes/<take-id>.json`, and each `tMediaSec` matches the movie timeline within the tolerance Freeman accepts in the open questions. The iOS Simulator is not this proof. It usually has no camera.
3. Fuzzy speech advance. A reading that differs by small wording still moves the prompt while recording. The prompt does not move while paused. An `advance` event records the file time. No network is required beyond the existing iPad-to-iPhone link.
4. Retake and repeat. The reader can repeat a span or replace a take on demand. The sidecar gains a `retake` marker at the file time, and the saved movie matches the rule Freeman picks in the open questions.
5. Sidecar schema sign-off. The video editor and analyst accept one schema. The encoder and the tests match that schema. Earlier draft files are not silently treated as final.
6. Ship path. Freeman has said to ship. A TestFlight build is produced from the signed-off schema and the verified device flow. No App Store submission is implied by a TestFlight build.

## 8. Open questions for Freeman

- First-phone auto-connect, or a phone picker?
- Sidecar version field? Script hash, or full script text?
- Write the sidecar on every pause, or only on Stop?
- What should a dropped link do? The scaffold pauses the iPhone and locks the iPad prompt. It does not resume by itself.
- Lock the iPad to portrait, or keep portrait and both landscapes?
- May a take start when the script is empty?
- How close must `tMediaSec` match `recordedDuration` before device verify passes?
- On retake, does the movie file drop the bad span, or does it keep the span and only mark it in the sidecar?

## 9. Definition of PLAN locked

Freeman says this file is locked. Only then does the PM hand a single implementation slice to the developer.

Ready to implement is a later state. The plan is locked, and the PM has named exactly one slice from section 6. Work outside that slice waits.

## 10. What already exists (do not treat as shipped)

Commits on `main` from the early scaffold cover the clock, the wire codec, and the iPad and iPhone apps. Linux `TeleprompterCore` tests were claimed. Xcode, a device pair, and Multipeer were not verified. This is not a merged finished product. It is not on TestFlight.
