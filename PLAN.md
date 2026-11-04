# Smart Teleprompter — PLAN

Status: LOCKED. Freeman locked this plan in chat on 2026-11-04. Supersedes the 2026-11-03 two-device Multipeer plan.

## Product

One native app on iPhone and iPad (universal). The teleprompter is text overlaid on the live camera preview while recording. There is no second device and no Multipeer pairing. Recording uses the device camera through AVFoundation (not Apple's Camera app). Audio follows the iOS route, so a DJI mic is used when it is plugged in or connected.

Display name: Smart Teleprompter (with a space). Bundle/display name and all user-facing strings use that; avoid SmartTeleprompter in UI.

App icon: generated in-repo and shipped in Slice 1 as a complete iOS AppIcon asset catalog for the universal app (1024 master plus every iPhone and iPad size). The mark is a camera viewfinder with prompt lines and a record dot, with no text. `scripts/make_app_icon.py` redraws it. PM can swap the art later without code changes.

## Take controls

Start, Pause, Resume, and Stop live on this device. Pause freezes the prompt and the video together. Resume continues both.

## While rolling (smart follow)

The video keeps rolling until Pause. On-device speech recognition on this same device drives the overlay. The prompt holds when speech pauses. It follows when speech resumes. If the reader speaks an earlier line again, the prompt jumps back. Minor wording differences still match. A manual tap can also jump back.

## Output

On Stop, save `Takes/<id>.mov` and `Takes/<id>.json`. The sidecar stores the full script and timeline events: start/stop, pause/resume, advance, hold, jump-back. Each event has `tMediaSec` on the movie timeline, recognized spoken text, and script position.

## Non-goals v1

Auto-edit, B-roll generation, an NLE plugin, accounts, cloud sync, monetization, and any second-device / Multipeer / mirrored-control design are out of v1.

## Architecture

One app target (universal iPhone + iPad) plus shared core as needed. This device owns capture, on-device speech recognition, overlay UI, controls, and the file/sidecar write. Delete or stop expanding Multipeer and the Pad/Phone split from the old plan.

## Build slices

1. Single-app shell: camera preview, overlay script, Start/Pause/Resume/Stop, and the AppIcon asset catalog (generated icon).
2. Save video and a basic JSON sidecar for those controls.
3. On-device speech recognition with fuzzy follow, hold, and jump-back.
4. Extend the sidecar with spoken text and script positions.
5. Device polish, and proof that a connected DJI mic is the recorded audio route.
6. TestFlight only after Freeman says to ship.

Each slice goes implement, then QA, then a draft pull request, then Freeman merges — unless Freeman orders a different gate. Shipping is separate from merge.

## Open

- Whether an empty script allows Start, or Start stays blocked.
- Overlay readability (size, contrast, safe areas) defaults.

## Existing code

`main` at Slice 2 (two-device Multipeer + take sidecar) is obsolete for product shape. Reuse Core take/sidecar/record pieces where they fit; do not treat Pad/Phone Multipeer as the product path. Prefer a clean single-app rebuild over bolting overlay onto the pair flow.

## Lock rule

Freeman says this file is locked. Only then does the PM hand one slice to the developer.
