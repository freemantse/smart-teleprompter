# Smart Teleprompter — PLAN

Status: DRAFT — discussed with Freeman 2026-11-03; NOT locked. No implementation until Freeman locks this file.

## Product

Two apps stay linked over MultipeerConnectivity. The service type is `smartprompt`. The iPad runs the teleprompter UI. A thin iPhone app is the companion camera. The product is not an iPad-only app. It does not hand recording to Apple's Camera app. The iPhone app uses the built-in camera hardware through AVFoundation. Audio follows the iOS route, so a DJI mic is used when it is plugged in or connected.

## Take controls (mirrored)

Start, Pause, Resume, and Stop exist on both the iPad and the iPhone. Either device can send any of those four. The recording and the teleprompter stay in sync. Pause on either device freezes the prompt and the video together. Resume on either device continues both.

## While rolling (smart follow)

The video keeps rolling until someone hits Pause. On-device speech recognition runs on the iPhone and drives the prompt on the iPad. The prompt holds when speech pauses. It follows when speech resumes. If the reader speaks an earlier line again, the prompt jumps back to that line. Minor wording differences still match. A manual tap can also jump back. Pause from either device freezes the prompt with the video. Resume continues both.

## Output

On Stop, the iPhone saves `Takes/<id>.mov` and `Takes/<id>.json`. The sidecar is option C. It stores the full script and the timeline events. Those events cover start and stop, pause and resume, advance, hold, and jump-back. Each event has `tMediaSec` on the movie timeline, the recognized spoken text, and the script position.

## Non-goals v1

Auto-edit, B-roll generation, an NLE plugin, accounts, cloud sync, and monetization are out of v1.

## Architecture

`TeleprompterCore` is the shared package. `SmartTeleprompterPad` is the iPad app. `SmartTeleprompterPhone` is the iPhone app. The iPhone owns capture, on-device speech recognition, and the file and sidecar write, and it syncs those events to the iPad. The iPad owns the script UI, the follow display, and the mirrored controls.

## Build slices

1. Pair the devices, and mirror Start, Pause, Resume, and Stop.
2. Save the video and a basic JSON sidecar for those controls.
3. Add iPhone speech recognition, and fuzzy follow, hold, and jump-back on the iPad.
4. Extend the sidecar with spoken text and script positions.
5. Device polish, and a proof that a connected DJI mic is the recorded audio route.
6. TestFlight only after Freeman says to ship.

Each slice goes implement, then QA, then a draft pull request, then Freeman merges. Shipping is separate from merge.

## Open

- How a dropped link mid-take recovers.
- Whether an empty script allows Start, or Start stays blocked.

## Existing scaffold

Early code on `main` is an unverified demo. Do not treat it as shipped. Do not expand product code until this plan is locked.

## Lock rule

Freeman says this file is locked. Only then does the PM hand one slice to the developer.
