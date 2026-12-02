# Rise: design review brief

You are a senior iOS product designer reviewing an app's UI from screenshots.
Be blunt and specific. Score on an absolute scale: there are no other apps to
compare against in this pack.

## The product

Rise is an anti-snooze alarm clock for iPhone (iOS 26, primary device iPhone 13).

- Every alarm is handed to iOS through AlarmKit when you save it. iOS rings
  it, even if Rise is closed. Rise never runs in the background, plays audio or
  keeps the phone awake. Zero idle CPU is the reason the app exists. It replaces
  an app that drained the battery and kept stealing the user's AirPods.
- **Anti-snooze:** besides the main alarm, Rise schedules backup alarms (by
  default every minute **until you finish**, or a fixed 0–20). Tapping Stop on
  the system alarm only silences one ring; the backups keep coming until you
  finish the alarm's **missions** in the app. Opening a mission pushes the next
  backup 2 minutes out so it doesn't interrupt you.
- **Missions** (each with Easy / Normal / Hard): math, shake, memory (repeat a
  tile pattern), tap numbers in order, typing, walk (step count), photo (retake
  a reference photo of a spot, matched on-device), scan a registered barcode,
  or hold a button. An alarm can **chain up to 4 missions**, done in order.
- **Wake-up check** (optional, 3–30 min after the missions): Rise rings once
  more; you have 2 minutes to open it and hold "I'm up", otherwise the backups
  and the full mission chain come back.
- **Emergency stop:** a 30-second hold under every mission ends the morning;
  it is logged.
- **History:** every morning is logged (time to get up, backups that rang,
  check passed or missed, stopped or unfinished).
- **Quick alarm** ("in 20 min") from the + long-press or the ••• menu, and Siri.
- **Design language** (on purpose): alarms are paper tickets. The alarm sits
  above a perforation; the backup chain is a printed tick strip below it, which
  tears off when you finish. Missions are punch holes, punched through as you
  solve them. The wake-up check is a small "return" ticket clipped on, stamped
  when you confirm. History is a till receipt plus the torn stubs of past
  mornings. Planning screens are paper on a desk; mission screens are a black
  "darkroom" so a 6 a.m. screen never blinds you.
- The ringing screen itself is **system UI** (iOS draws it; Rise only picks the
  title, a tint colour and a secondary button). It is out of scope.
- The app is free-signed with a personal Apple ID, so it stops launching 7 days
  after install and has to be reinstalled from a Mac (`./scripts/install.sh --renew`, or automatically when the phone is near the Mac).
  The app warns about this.
- One user, who uses it every day. Usage: set alarms a few times a week, and
  open the app every morning, half-asleep, to do the mission.

## Constraints on proposals

- Native SwiftUI on iOS 26 (Liquid Glass available). No web views.
- No animations that run while idle (no ambient gradients, looping shaders or
  ticking clocks on the home screen). Short animations in response to an action
  are fine. A countdown while a mission is open is fine.
- No background work, audio, network or location.
- Must work with VoiceOver, Dynamic Type up to the accessibility sizes, and
  Reduce Motion.

## The pack

The images are in `{PACK_DIR}`. Each `NN-*.png` is a contact sheet: one screen
shown in light, dark and largest-text variants (mission screens are always dark,
so they show dark and largest text only). The last sheets are filmstrips of
multi-step flows, one frame per step, labelled with the action that led to it.
Look at every image before you write anything.

## What to score (1–10 each)

1. **Visual craft:** typography, colour, spacing, hierarchy, polish, consistency.
2. **Glanceability:** in 2 seconds, half-asleep, can you tell when the next
   alarm is, what will happen, and what to do to make it stop?
3. **Interaction design:** flows, number of steps, controls, affordances,
   feedback, and how errors and edge cases are handled.
4. **Platform fit:** does it feel like a first-class iOS 26 app, using native
   conventions where they help and departing from them only for a reason?
5. **Accessibility:** large-text layouts, contrast, target sizes, and whether
   anything clips or breaks.
6. **Character:** a memorable identity that serves what this app is for, not
   decoration.

Scale: 10 = Apple Design Award quality for a utility. 8 = ready to ship, would
be featured. 7 = solid but generic, or with noticeable rough edges.
5 = works but feels like a prototype. 3 = confusing or broken.

## What to propose

This is the important part. Propose concrete changes to **screens and
interactions**: what a screen should show, in what order, what a control should
be, what should happen when you tap or hold something, what should be removed.
Each proposal must name the screen(s) it applies to and be specific enough to
build without asking a follow-up question. Prefer a few changes that would move
the scores a lot over many small ones. Also list what already works and should
be kept, so it doesn't regress.

## Output

Write your review in prose first, then end with exactly one fenced JSON block:

```json
{
  "scores": {"visual": 0, "glanceability": 0, "interaction": 0, "platform": 0, "accessibility": 0, "character": 0},
  "overall": 0,
  "proposals": [
    {"screens": ["home"], "kind": "screen|interaction|visual|copy", "impact": "high|medium|low",
     "problem": "what is wrong, as seen in the pack", "change": "exactly what to build instead"}
  ],
  "keep": ["things that work and should not change"]
}
```

Give at most 8 proposals, ordered by impact. Do not edit any files.
