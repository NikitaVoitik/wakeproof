# Rise — Design Specification: **Reedglass**

---

## 1. Name & One-Sentence Thesis

**Direction:** **Reedglass**

**Thesis:** *Sleep is refraction and waking is clarity — Rise renders every armed alarm and its repeating backup cadence as an optical sheet of vertical fluted glass over warm light, and physically melts those flutes flat into crystal-clear glass as you solve your missions.*

---

## 2. The "Ah" Moments

### Opening the app cold
You open Rise at 11 p.m. on a quiet, matte mineral canvas (warm alabaster in light mode, pure obsidian in dark mode). No paper, no clutter, no ticking animations. Anchoring the top of the screen is your next alarm — a monolithic typographic **`07:00`** sitting above a jewel-like horizontal **Reedglass Optical Band**: real cylindrical fluted glass rendered by a custom Metal shader over a warm, calm amber-dawn glow. Each vertical glass flute represents a backup alarm waiting to fire. The screen is dead still (0% idle CPU). The instant your thumb starts to scroll, the scroll offset shifts the incident light angle across the flutes, sending a silent, liquid whisper of real optical refraction gliding across the glass ribs. You pause, scroll back up a millimeter just to feel the light bend again, and go *"ah."*

### Setting an alarm
You tap the floating Liquid Glass **`+`** button; it zooms smoothly into the Alarm Editor. At the top sits a live Reedglass lens paired with the time wheel. As you spin the wheel, each haptic tick shifts the static light temperature behind the flutes — deep pre-dawn slate-amber at `05:30`, warm hearth amber at `07:00`, bright honey-gold at `09:30`. When you switch backups from `Every 1 min` to `Every 5 min` or toggle `Until I finish` to `6 backups`, the vertical ribs in the glass physically re-space with a tight spring — tight, relentless ribs for 1-minute backups; six distinct carved flutes ending in flat clear glass for a fixed count. You don't read a paragraph to understand your alarm; you *see its physics*.

### Finishing the last mission (the payoff)
It is 6:03 a.m. in a pitch-black bedroom. You have been working in pure `#000000` OLED darkroom mode — soft warm bone numerals, zero glare, a low-luminance ember fluted countdown bar slowly receding along the top edge. You enter the last digit of Math (or finish your 50th step). On impact: a crisp haptic detent followed `140ms` later by a warm `.success` bloom. Across the screen, the `fluteAmplitude` shader uniform unwinds from **`1.0 → 0.0`** over `0.85s`. The vertical fluted ribs visibly melt completely flat into crystal-clear optical glass, bringing a quiet, low-glare dawn-sage/amber field (capped at ~25% luminance so it never blinds dark-adapted eyes) into razor-sharp focus. **`You're up.`** Morning has arrived.

### Opening history
You open History on Sunday evening and see the **14-Morning Optical Ribbon** — a horizontal gallery of up to 14 vertical glass columns, one per morning. You don't need to parse tables to feel your week: clean mornings (0–1 backup, check passed) stand tall as clear, unfluted dawn-sage glass; rough mornings show dense amber flutes proportional to the backups that rang; stopped or unfinished mornings sit low with a quiet notched ember mark. One honest sentence below tells you what to adjust.

---

## 3. Design System & Screen-by-Screen Spec

### A. Colour Palette (Hex)

All text sits on solid mineral surfaces — **never** on top of the fluted refraction strip — guaranteeing WCAG AAA (`≥ 7:1`) for primary copy and AA (`≥ 4.5:1`) for secondary copy.

| Token | Light Mode (Planning) | Dark Mode (Planning) | 6 a.m. Darkroom (Forced on Missions / Check / Finale) | Role |
|---|---|---|---|---|
| `canvas` | `#F3F1EC` | `#09090A` | `#000000` | Screen background (warm alabaster / obsidian / true OLED black) |
| `surface` | `#FFFFFF` | `#141416` | `#121214` | Primary card / keypad key / sheet surface |
| `surfaceRaised` | `#EAE7E0` | `#1E1E22` | `#1B1B1F` | Secondary pill, field fill, inactive control |
| `hairline` | `#DFDCD5` | `#26262B` | `#242428` | 0.5pt–1pt architectural borders |
| `ink` | `#151517` | `#F2EFE9` | `#EAE4DA` | Primary text & hero numerals (warm bone in darkroom, never harsh `#FFF`) |
| `inkSecondary` | `#5B5954` | `#9E9A92` | `#9B958B` | Labels, schedules, helper copy |
| `inkTertiary` | `#8A867E` | `#66635D` | `#635E57` | Disabled / muted captions |
| `ember` | `#D9531E` | `#F07840` | `#E86F38` | Primary active accent, armed light core, backup countdown |
| `emberGlow` | `#F5A66B` | `#C96832` | `#8A3D18` | Secondary warm gradient stop behind Reedglass (low-luminance in darkroom) |
| `emberDeep` | `#8C2D0F` | `#4A1C0A` | `#2B1006` | Deep shadow stop behind fluted ribs |
| `clarity` | `#2A7B56` | `#5CB88A` | `#57B083` | Mission cleared, check passed, "All clear" dawn tint |
| `clarityDeep` | `#184732` | `#1E3D2E` | `#14291F` | Low-glare cleared glass backdrop in finale |
| `caution` | `#B56A00` | `#E5A038` | `#D99330` | Expiring install signature, camera/code setup needed |
| `override` | `#B82E2E` | `#E05A52` | `#CC4B44` | Delete alarm, emergency stop, unfinished morning |

### B. Typography Scale (SF System Fonts)

All styles scale with Dynamic Type via semantic text styles or `@ScaledMetric` (clamped only on non-body monumental numerals where explicitly noted).

| Role | Font Spec | Alignment / Tracking | Notes |
|---|---|---|---|
| **Hero Alarm Time** | `.system(size: 68, weight: .semibold, design: .default)` `.monospacedDigit()` | `tracking: -2.0`, `leading: tight` | Scaled via `@ScaledMetric(relativeTo: .largeTitle)`, capped at `88pt` at AX5 so `07:00` never wraps |
| **Compact Alarm Time** | `.system(size: 36, weight: .semibold, design: .default)` `.monospacedDigit()` | `tracking: -1.0` | Scales cleanly up to `48pt` |
| **Eyebrow / Telemetry** | `.system(.caption, design: .monospaced).weight(.semibold)` | `tracking: 1.4`, UPPERCASE | e.g., `NEXT · TOMORROW`, `WAKE CHECK`, `2 OF 3` |
| **Brand Wordmark** | `.system(.subheadline, design: .monospaced).weight(.heavy)` | `tracking: 3.2`, UPPERCASE | `RISE` in top bar |
| **Screen Title / Headline** | `.title2.weight(.semibold)` (SF Pro Display) | Default | Finale (`You're up.`), Onboarding, Emergency Stop |
| **Card / Row Title** | `.headline` (SF Pro Text, Semibold) | Default | Alarm label, mission name |
| **Body / Schedule** | `.subheadline` (SF Pro Text, Regular) | Default | Always `.fixedSize(horizontal: false, vertical: true)` |
| **Countdown / Metric** | `.headline.monospacedDigit().weight(.semibold)` | Default | `Next ring in 1:46` — zero jitter on digit change |
| **Mission Prompt (Math/Shake)** | `.system(size: 52, weight: .bold, design: .rounded).monospacedDigit()` | Centered | Scales down via `minimumScaleFactor(0.6)` if equation is wide at AX5 |

### C. Motion Language (Zero Idle Loops)

Every animation is triggered strictly by user gesture, data transition, or an active mission countdown.

| Transition | Curve / Parameters | Sensory Feedback |
|---|---|---|
| **Scroll refraction shift** | Direct 1:1 mapping from `contentOffset.y` (`0ms` lag, clamped `±18pt`) | None |
| **Alarm toggle on/off** | `.spring(response: 0.38, dampingFraction: 0.86)` — `fluteAmplitude` `0.0 ↔ 1.0`, light fades in/out | `.impact(weight: .medium, intensity: 0.8)` on arm; `.impact(weight: .light)` on disarm |
| **Backup rib re-spacing (Editor)** | `.spring(response: 0.30, dampingFraction: 0.84)` on `ribCount` / `ribWidth` | `.selection` |
| **Editor open / close** | Native iOS 26 `.navigationTransition(.zoom(sourceID:in:))` | None |
| **Mission step cleared** | `.snappy(duration: 0.28)` — step pill un-flutes `1.0 → 0.0`, next step fades/slides `16pt` | `.impact(weight: .heavy)` |
| **Finale un-flute payoff** | `.spring(response: 0.85, dampingFraction: 0.88)` — `fluteAmplitude` `1.0 → 0.0` across hero glass | `.impact(weight: .rigid)` at `t=0`, `.success` at `t=0.14s` |
| **Wake Check hold (1.5s)** | Continuous `holdProgress` `0 → 1` driving radial clear shader; release springs back `.spring(response: 0.28, dampingFraction: 0.8)` | `.impact(weight: .soft)` at start, `.success` on lock |
| **Emergency Stop hold (30s)** | Continuous `holdProgress` `0 → 1`; detent every `5s` | `.impact(weight: .heavy)` every `5.0s` (6 detents total), `.warning` on complete |

---

### D. Screen-by-Screen Specification

#### 1. Home (`ContentView` + `HomeCards`)

**Top Bar (floating, no heavy chrome):**
- Leading: `RISE` wordmark (`Brand Wordmark` style).
- Trailing: Native iOS 26 `GlassEffectContainer(spacing: 10)` holding:
  - **`+`** (44×44 circle, `.buttonStyle(.glassProminent)`, tinted `ember`, zoom source for new alarm). Long-press context menu opens **Quick alarm** presets (`In 15 min`, `In 20 min`, `In 30 min`, `In 1 hour`).
  - **`•••`** (44×44 circle, `.buttonStyle(.glass)`). Opens native `Menu`: `Quick alarm ▸`, `Wake-up history`, `Test alarm in 10s`, and (when applicable) `Reinstall in X days`. Shows a 6pt `caution` dot badge if install expires within 48h.

**State 1A — Normal (Alarms exist, none ringing):**
1. **Hero Card (Next Alarm)** — Full-width rounded mineral slab (`cornerRadius: 24`, `surface` fill, `0.5pt hairline` stroke, `padding: 20` top/sides, flush Reedglass band at bottom):
   - **Row 1 (adaptive HStack → VStack at AX1+):** Eyebrow `NEXT · TOMORROW · IN 12H 26M` (in `ember`) + native `Toggle` (tinted `ember`).
   - **Row 2:** Monumental **`07:00`** (`Hero Alarm Time`, `ink`).
   - **Row 3 (Metadata block, clean vertical rhythm):**
     - `Weekday wake` (`headline`, `ink`) · `Weekdays` (`subheadline`, `inkSecondary`).
     - **Mission Aperture Row:** Clean inline pill badges (never overlapping), e.g., `[ +/- Math ] → [ 🚶 Walk ]` + optional `[ ↻ Check +10m ]` using `FlowLayout` so they wrap gracefully at AX5.
   - **Bottom Optical Stage (`56pt` tall, full-bleed inside card bottom corners):**
     - The **Reedglass Band**. Behind the fluted Metal shader sits a warm static 3-stop `MeshGradient` (`emberDeep` → `ember` → `emberGlow`).
     - **Rib geometry encodes backup cadence:** `1 min` = tight flutes (`9pt` width), `2 min` = `13pt`, `3 min` = `17pt`, `5 min` = `22pt`. If `Until I finish`, flutes fade smoothly in opacity across the right 25% into infinite horizon; if fixed count (e.g. `6`), exactly 6 crisp flutes appear on the left followed by calm clear glass on the right.
     - Directly beneath the band (inside a quiet `28pt` footer strip on `surface`): `Backups every 1 min until done` (`caption`, `inkSecondary`, left-aligned).
   - **Companion alarms** (if another alarm rings at the exact same minute): stacked cleanly underneath as a compact attached sub-row (`Also at 07:00 · Medication`).

2. **Compact Alarm Cards (Other alarms):**
   - Rounded mineral cards (`cornerRadius: 20`, `surface`, `padding: 16`).
   - Top row: `06:15` (`Compact Alarm Time`, `ink` when on, `inkTertiary` when off) + native `Toggle`.
   - Metadata line (wraps cleanly via `FlowLayout`): `Gym · Tue · Shake`.
   - **Mini Reedglass Bar (`16pt` tall, `cornerRadius: 8`):**
     - When **enabled**: Warm amber flutes matching that alarm's interval/count.
     - When **disabled**: `fluteAmplitude = 0.25`, desaturated cool mineral tint (`surfaceRaised`), zero glow — visually "resting / unpowered".
   - Quiet caption below bar: `6 backups · every 2 min` or `Every 3 min until done`.

**State 1B — Active / Paused Mission (Backups ringing):**
- Replaces the Hero position at the very top with a **Darkroom-Surface Live Card** (always dark `#121214` with `1.5pt ember` border, so it commands instant visual authority even in light mode):
  - Eyebrow: `● WEEKDAY WAKE · 07:00 · BACKUPS ACTIVE` (`ember`).
  - Mission progress lenses: `[ ✓ Math ]` (cleared sage) → `[ 🚶 Walk ]` (amber fluted active).
  - Primary readout: `Next ring at 07:04` (`title2.monospacedDigit()`, `ink`).
  - Full-width primary button (`minHeight: 54`, `ember` fill, dark `#121214` bold label): **`Resume Walk · 2 of 2`**.
  - Bottom `24pt` Reedglass countdown bar (live static/explicit timeline) showing fired ribs dimmed on the left and armed ember ribs ahead on the right.
  - Below this card, a quiet `SCHEDULED ALARMS` header precedes the remaining compact cards.

**State 1C — Pending Wake-up Check (Missions done, check due in N min):**
- Sits above the Hero Next Alarm as a **Clear-Glass Echo Card** (`cornerRadius: 20`, `surface`, `1pt clarity/ember` hairline):
  - Left-edge `6pt` vertical **Clear-to-Ember Prism Bar** (no paperclip, no fake stamp box!).
  - Eyebrow: `WAKE-UP CHECK · WEEKDAY WAKE` (`ember`).
  - Time: **`07:14`** (`Compact Alarm Time`).
  - Copy: `Confirm within 2 min when it rings, or missions reset.` (`subheadline`, `inkSecondary`).

**State 1D — Expiring Install Signature Notice:**
- Clean inline banner (`cornerRadius: 16`, `surface`, `1pt caution` border, placed above Hero if expiry precedes next alarm, otherwise below Hero):
  - Icon `clock.badge.exclamationmark` (`caution`), Title **`Reinstall by Thu 14:34`**, Copy `After that, Rise can't open to stop backups.`, chevron trailing to `ExpirySheet`.

**State 1E — Empty State (No alarms):**
- Centered mineral card with a `72pt` calm, un-fluted clear-to-amber Reedglass stage at top, followed by:
  - Headline: **`Set your first alarm`**
  - Copy: `iOS rings even when Rise is closed. Finish your mission to clear the backups.`
  - Prominent `ember` button (`minHeight: 52`): **`+ New alarm`**.

---

#### 2. Alarm Editor (`AlarmEditView`)

Presented via native iOS 26 zoom transition. Navigation bar: `Cancel` (`xmark`, `.glass`), inline title `New alarm` / `Edit alarm`, confirmation **`Save`** (`checkmark`, `.glassProminent`, `ember` — disabled with clear inline hint if Photo/Barcode needs setup).

**Vertical Scroll Layout (`spacing: 20`, `canvas` background):**

1. **Live Optical Preview & Time Block** (`surface`, `cornerRadius: 24`):
   - **Top `52pt` Live Reedglass Lens** — reflects the *exact* time warmth, backup spacing, fixed vs. infinite fade, and optional Wake Check detached echo-rib on the right. Updates live on every wheel spin or toggle!
   - **1-Line Live Summary** directly under glass (`caption.monospacedDigit()`, `inkSecondary`):
     `Rings tomorrow in 12h 23m · every 1 min until done` (replaces the old 4-line prose block!).
   - Native `.wheel` `DatePicker` (at AX3+, shows a crisp `48pt` tabular time readout above the compact wheel so the selected time is unmistakable).
   - Label `TextField` (`surfaceRaised`, `cornerRadius: 12`, `minHeight: 46`): placeholder `Alarm label`.

2. **Repeat Card** (`surface`, `cornerRadius: 20`):
   - Adaptive header (`ViewThatFits` HStack → VStack): `REPEAT` eyebrow + preset `Menu` (`Every day`, `Weekdays`, `Weekends`, `Once`, `Custom`).
   - 7 circular day toggles (`M T W T F S S`, `minHeight: 40`, `ink` fill when selected, `surfaceRaised` when off). At AX3+, splits into a clean 4+3 grid so letters never clip.

3. **Missions Card ("Clear in order")** (`surface`, `cornerRadius: 20`):
   - Header: `MISSIONS` eyebrow + `2 of 4` counter (`inkSecondary`). No redundant instructional subtitle!
   - **Vertical Ordered Stack of Mission Rows** (replaces cramped horizontal punch circles that broke at AX5!):
     - Each row (`surfaceRaised`, `cornerRadius: 14`, `minHeight: 56`):
       - Leading: `28pt` numbered optical badge (`1`, `2`, `3`, `4`) + mission SF Symbol.
       - Center: Mission name (`headline`, `ink`) + subtitle (`Normal · 3 sums`, `subheadline`, `inkSecondary`).
       - Trailing: Compact difficulty `Menu` pill (`Easy` / `Normal` / `Hard`) or setup button (`Scan code` / `Take photo` in `caution` if unregistered) + remove `×` or swipe-to-delete / drag-to-reorder handles when >1 mission.
     - Bottom row (when `< 4` missions): dashed/hairline button **`+ Add mission`** (`minHeight: 48`, opens `AddMissionSheet`).

4. **Backups & Wake-Up Check Card** (`surface`, `cornerRadius: 20`):
   - Eyebrow: `BACKUPS` + right-aligned `07:00 → until done` (stacks vertically at AX1+).
   - Toggle row: **`Until I finish`** (`No last backup` subtitle). When off, reveals a clean native Stepper/Picker row: `Backup count` (`0` to `20`).
   - Interval picker: `Every` — native segmented control (`1m`, `2m`, `3m`, `5m`).
   - Hairline divider.
   - Wake-up Check row: **`Wake-up check`** (`Confirm within 2 min or missions reset` subtitle) + native `Menu` (`Off`, `3 min`, `5 min`, `10 min`, `15 min`, `20 min`, `30 min`).

5. **Delete Action** (edit mode only): Full-width `.buttonStyle(.glass)` tinted `override`, label `Delete alarm`.

---

#### 3. Add Mission Sheet (`AddMissionSheet`)

Native large sheet (`surface` background, `Close` `xmark` button, inline title `Add mission`).

**Key Upgrade:** Missions are grouped into **3 scannable categories** with clean eyebrow headers so choosing takes 2 seconds:
1. **`MIND`** — **Math** (`Sums on a big keypad · 3 sums`), **Memory** (`Repeat a lit tile pattern · 4×4, 2 rounds`), **Tap in order** (`Find numbers on a grid · 1 to 9`), **Typing** (`Copy a line of words · 6 words`).
2. **`BODY & ROOM`** — **Shake** (`Shake the phone hard · 40 shakes`), **Walk** (`Get out of bed and walk · 50 steps`), **Photo** (`Retake a photo in another room · Close match`), **Scan code** (`Scan a barcode away from bed`).
3. **`GENTLE`** — **Hold** (`Hold steady for 5 seconds`).

**Row Anatomy (100% AX5-safe):**
- Rounded container (`surfaceRaised`, `cornerRadius: 16`, `padding: 14`).
- Leading `40×40` optical icon well (subtle miniature fluted border when available, cleared sage checkmark when `Already in alarm`).
- Text column (**never** puts the spec pill horizontally beside the title at AX sizes — uses `ViewThatFits` or places spec cleanly on the metadata line!):
  - Line 1: **`Memory`** (`headline`, `ink`) — never hyphenates!
  - Line 2: `Repeat a lit tile pattern.` (`subheadline`, `inkSecondary`)
  - Line 3: `Default: 4×4, 2 rounds` (`caption.monospacedDigit()`, `inkTertiary`) — or status badge: `In this alarm` (`clarity`), `You'll scan your code next` (`ember`), `Needs a camera` (`caution`).

---

#### 4. Generic Mission Shell (`MissionView`) & Emergency Stop

**Always forced `.preferredColorScheme(.dark)` on pure `#000000` OLED black.**

**Structural Layout (Immune to Status Bar Collisions at AX5):**
Uses a root `VStack(spacing: 0)` inside the safe area (never ignores top safe area for content!):
1. **Top Optical Header** (fixed height, never scrolls off):
   - **Row 1:** Alarm label eyebrow (`WEEKDAY WAKE` or `WEEKDAY WAKE · 2 OF 3`, `inkSecondary`) + trailing `Hide` button (`chevron.down`, `minHeight: 44`, `inkSecondary`).
   - **Row 2 (only when chain > 1):** **Optical Chain Strip** — `HStack(spacing: 6)` of `N` rounded rectangular lenses (`height: 28`, equal width):
     - **Solved steps:** Clear flat glass tinted `clarityDeep` with `clarity` checkmark + 1pt `clarity` border (`fluteAmplitude = 0.0`).
     - **Current step:** Subtle ember-rimmed frosted capsule with mission icon + name (`Math`, `Walk`).
     - **Upcoming steps:** Dark fluted Reedglass (`fluteAmplitude = 1.0`, `emberDeep` low-glow) — visually locked/blurred ahead.
   - **Row 3 (when a live backup session exists):** **The Fluted Grace Bar** (`height: 12pt`, `cornerRadius: 6`):
     - Displays the 2-minute window (`TimelineView` or native `ProgressView(timerInterval:countsDown:)` masked by the Reedglass Metal strip). Warm `emberGlow` light sits behind the flutes and smoothly recedes from right to left as time drains.
     - Directly below (`ViewThatFits` HStack → VStack):
       - **`Next ring in 1:46`** (`headline.monospacedDigit()`, time in `ember`)
       - **`Backups until done`** or **`4 backups left`** (`footnote`, `inkSecondary`)

2. **Mission Body Stage (Center):**
   - Wrapped in a vertical `ScrollView` with `.scrollBounceBehavior(.basedOnSize)` and `containerRelativeFrame(.vertical)` minimum height so standard text sizes stay **dead-center and stationary**, while AX3–AX5 scrolls cleanly with **zero status-bar overlap and zero clipping**!
   - All mission controls follow strict Darkroom Ergonomics: minimum `56pt` touch targets (`72pt` for Math keypad / Hold lens), `surface` (`#121214`) fills with `1pt hairline` (`#242428`), `ink` (`#EAE4DA`) foreground, `ember` active highlights.

3. **Bottom Footer (Safe Area Anchored):**
   - Quiet, honest button (`minHeight: 44`, centered): **`Emergency stop`** (`footnote.weight(.medium)`, `inkSecondary`).

**Emergency Stop View (Overlay inside Mission Shell):**
- Header stays visible so the user still sees when the next ring arrives.
- Scroll-safe centered stage:
  - Headline: **`Emergency stop`** (`title2.weight(.semibold)`, `ink`).
  - Copy: `Silences every backup for this morning and skips the wake-up check. Logged in history.` (`subheadline`, `inkSecondary`, centered, max width `300pt`).
  - **180pt Circular Override Lens:** Heavy fluted obsidian-crimson glass (`override` tint). Center label: **`Hold 30 s`** (counts down `29 s`, `28 s`... as held).
  - As thumb holds down, the **Radial Clear Shader** slowly melts the dark flutes clear from the center outward over 30 seconds, delivering a deep heavy haptic detent every 5 seconds. Releasing early smoothly springs the flutes back shut (`0.3s`).
  - Bottom button (`minHeight: 44`): **`Back to mission`** (`subheadline.weight(.semibold)`, `ember`).

---

#### 5. Wake-Up Check (Ringing Full-Screen)

**Always forced `.preferredColorScheme(.dark)` on `#000000`.**

- **Header:** Eyebrow `WAKE-UP CHECK` + `Hide` button + **Fluted Grace Bar** (`Backups in 1:24` / `Or missions reset`).
- **Scroll-safe Center Stage:**
  - Headline: **`Still up?`** (`title.weight(.semibold)`, `ink`).
  - Subcopy: `Confirm before the timer runs out, or your backups and missions start over.` (`subheadline`, `inkSecondary`).
  - **200pt Circular Optical Confirm Lens (Hero Interaction):**
    - Rendered with `Reedglass` flutes (`ember` glow behind glass) and crisp `1.5pt ember` perimeter ring.
    - Center glyph: `sun.max` (`28pt`, `ember`) + **`Hold to confirm`** (`headline`, `ink`).
    - **Interaction:** Hold thumb for **`1.5 seconds`**. The **Radial Clear Shader** smoothly melts the vertical flutes flat outward from the center under your thumb, turning the warm amber refraction into serene `clarity` dawn-sage glass. At `1.5s`, a crisp `.success` haptic locks it clear and transitions straight to Finale (`All clear`).
  - Helper caption below lens: `Hold for 1.5 seconds.` (`footnote`, `inkSecondary`).
- **Footer:** **`Emergency stop`** (`minHeight: 44`).

---

#### 6. The Finale (`MissionFinale`)

**Always forced `.preferredColorScheme(.dark)` on `#000000` (never flashbangs the user!).**

- **Hero Optical Canvas (`220pt` rounded monolithic pane, `cornerRadius: 28`):**
  - Enters with `fluteAmplitude = 1.0` for `0.05s`, then immediately unwinds `1.0 → 0.0` over `0.85s` spring (`response: 0.85, dampingFraction: 0.88`).
  - Underlying low-luminance `MeshGradient` resolves into razor-sharp, velvety stillness:
    - **Variant A (All clear / no check):** Deep dawn sage (`#101B15` → `#1E4230` → `#3B6E52` — max luminance ~26%).
    - **Variant B (Wake-up check armed):** Warm clear dawn amber (`#1B130E` → `#4A2B16` → `#7D4B24`) with a single crisp vertical **echo-prism line** etched at the right edge representing the pending check.
  - Floating cleanly inside the cleared lower-left of the pane (on a dark scrim pill for guaranteed contrast):
    - Variant A: `NEXT ALARM · TOMORROW 07:00`
    - Variant B: `CHECK ARMED · 07:14`
- **Typography below pane:**
  - Variant A Headline: **`You're up.`** (`title.weight(.semibold)`, `ink`)
  - Variant A Subtitle: `Backups silenced · Up in 2m 14s` (`subheadline`, `clarity`)
  - Variant B Headline: **`Missions clear.`** (`title.weight(.semibold)`, `ink`)
  - Variant B Subtitle: `Wake-up check at 07:14. Confirm within 2 min when it rings.` (`subheadline`, `emberGlow`)
- **Bottom Action:** Full-width pill (`minHeight: 54`, `ink` `#EAE4DA` fill, `#09090A` semibold text — warm bone, not harsh pure white): **`Done`**.

---

#### 7. History (`HistoryView`)

Presented as a native sheet (`canvas` background, inline `History` title, `Done` toolbar button).

1. **The 14-Morning Optical Ribbon Card** (`surface`, `cornerRadius: 24`, `padding: 20`):
   - Eyebrow: `LAST 14 MORNINGS` (`caption.monospaced`, `inkSecondary`).
   - **Visual Ribbon (`84pt` tall `HStack(spacing: 6)`):** Up to 14 vertical glass capsules (oldest left → newest right).
     - **Clean wake (done, ≤1 backup):** Full height (`84pt`), clear flat `clarity` glass (`fluteAmplitude = 0`).
     - **Rough wake (done, 2+ backups):** Height `56–74pt`, `ember` fluted glass where flute density reflects backup count (`min(backups, 8)` ribs).
     - **Stopped early / Unfinished:** Low height (`32pt`), muted `override` notched bar.
     - Tapping any bar highlights it and smoothly scrolls/reveals its date & stat in a 1-line readout above (`Tue Dec 1 · Unfinished · 14 backups`).
   - **3 Compact Metric Cells** (adaptive 3-column HStack → VStack at AX2+):
     - `Up after` (`4 min`)
     - `Backups` (`2.1 avg`)
     - `Checks` (`4 of 5`)
   - Hairline divider + **One-sentence honest verdict** (`subheadline`, `ink`):
     e.g., *"Up within minutes. Your setup is working."* or *"You need a lot of backups. Try a harder first mission or a shorter interval."*

2. **Mornings List (`MORNINGS` eyebrow header):**
   - Clean mineral rows (`surface`, `cornerRadius: 18`, `padding: 16`) with a **`6pt` wide vertical left-edge Optical Status Strip** (clear `clarity` for Checked/Done, fluted `ember` for Done with ≥3 backups, `override` for Stopped/Unfinished):
     - Row 1 (adaptive HStack → VStack at AX1+): **`Wednesday, Dec 2`** (`headline`, `ink`) + status pill (`Checked`, `Done`, `Stopped`, `Unfinished`).
     - Row 2: `07:00 · Weekday wake` (`caption.monospacedDigit()`, `inkSecondary`).
     - Row 3: Mission icons (`+/-` · `🚶`) + plain summary (`Up after 4 min · 1 backup · missions 1m 44s`, `subheadline`, `inkSecondary`).

---

#### 8. Onboarding (`OnboardingView`)

Full-screen modal on `canvas` background, wrapped in a scroll-safe container so AX5 never pushes the CTA off-screen unpredictably.

- Top wordmark: `RISE`.
- Headline: **`Stop silences one ring.`** (`largeTitle.weight(.semibold)`, `ink`).
- Subcopy: `Finish your mission to clear the backups. iOS rings even when Rise is closed.` (`body`, `inkSecondary`).
- **Interactive Reedglass Demo Card (`surface`, `cornerRadius: 24`):**
  - Displays `07:00` above a **`56pt` live Reedglass Band** (8 crisp ember flutes).
  - Live status caption below band (initially: `1 main ring, then a backup every minute.`).
  - Two interactive `.glass` / `surfaceRaised` chips (`ViewThatFits` HStack → VStack):
    - **`Try Stop`** — dims only the leftmost flute with a crisp `.impact(weight: .medium)` haptic; caption updates to `One ring silenced. 7 backups still armed.`
    - **`Try mission`** — smoothly melts ALL flutes flat (`fluteAmplitude: 1.0 → 0.0`) into calm dawn-sage clarity with `.success` haptic; caption updates to `Backups cleared. You're up.` (Tapping again resets).
- Zero-background reassurance (`footnote`, `inkSecondary`): `Every alarm is handed to iOS up front. Zero background work, battery untouched, AirPods left alone.`
- Primary CTA (`minHeight: 54`, `ember` prominent glass pill): **`Allow alarms`**, followed by subtle **`Not now`** button (`minHeight: 44`).

---

## 4. Signature Techniques (Concrete SwiftUI + Metal Notes)

### Technique 1: Real Cylindrical Fluted Glass Shader (`ReedGlass.metal`)
- **SwiftUI APIs:** `.layerEffect(ShaderLibrary.reedGlass(...), maxSampleOffset: CGSize(width: 24, height: 0))` wrapping a static `MeshGradient` (3×2 control points).
- **Inputs driving the effect:**
  - `ribWidth: Float` — derived directly from backup interval (`9.0` for 1m, `13.0` for 2m, `17.0` for 3m, `22.0` for 5m).
  - `amplitude: Float` (`0.0 ... 1.0`) — `1.0` when armed, `0.25` when disabled, animated `1.0 → 0.0` on Finale or Onboarding demo via `AnimatableModifier` / `Animatable` protocol!
  - `lightShift: Float` (`-18.0 ... 18.0`) — driven exclusively by `.onScrollGeometryChange(for: CGFloat.self)` on Home or wheel delta in Editor. **Never driven by a timer.**
  - `fixedWidthFrac: Float` (`0.0 ... 1.0`) — for fixed backup counts (`N`), flutes stop cleanly after `N * ribWidth`, leaving calm flat glass to the right; for `Until I finish`, `1.0` with a smooth right-edge alpha feather.
- **Shader Math (MSL pseudo-code):**
  ```metal
  [[ stitchable ]] half4 reedGlass(
      float2 pos, SwiftUI::Layer layer,
      float2 size, float ribWidth, float amplitude, float lightShift, float activeWidth
  ) {
      float mask = 1.0 - smoothstep(activeWidth - 8.0, activeWidth + 8.0, pos.x);
      float amp = amplitude * mask;
      if (amp < 0.001) { return layer.sample(pos); }

      // Local coordinate inside cylindrical rib [-1, 1]
      float u = fract(pos.x / max(ribWidth, 4.0)) * 2.0 - 1.0;
      // Snell-like horizontal refraction + subtle warm RGB chromatic split
      float dx = u * ribWidth * 0.42 * amp;
      half r = layer.sample(pos + float2(dx * 1.07 + lightShift, 0.0)).r;
      half g = layer.sample(pos + float2(dx        + lightShift, 0.0)).g;
      half b = layer.sample(pos + float2(dx * 0.93 + lightShift, 0.0)).b;
      half a = layer.sample(pos).a;

      // Grazing specular edge highlight + subtle rib trough shadow
      float spec = pow(max(0.0, 1.0 - abs(u - 0.52 - lightShift * 0.008)), 9.0) * 0.18 * amp;
      float trough = 1.0 - smoothstep(0.80, 1.0, abs(u)) * 0.16 * amp;
      half3 col = half3(r, g, b) * half(trough) + half3(1.0, 0.92, 0.84) * half(spec);
      return half4(col, a);
  }
  ```
- **Performance Budget:** `< 0.35 ms/frame` on iPhone 13 (A15) for a `360×56 pt` hero band; **0.0% CPU / 0.0% GPU while idle** because SwiftUI rasterizes the layer once and never re-invokes Metal unless `scrollY`, `amplitude`, or `ribWidth` mutates.

### Technique 2: Radial Clear Hold Lens (`radialReedGlass` in `ReedGlass.metal`)
- **SwiftUI APIs:** Same `.layerEffect` on the circular Wake-up Check (`1.5s`) and Emergency Stop (`30s`) buttons, driven by a `DragGesture(minimumDistance: 0)` + `TimelineView(.animation(paused: !isHolding))` that is **strictly paused (`paused: true`) unless a finger is actively pressed down**.
- **Shader Math:** Compute `float d = length(pos - size * 0.5) / (min(size.x, size.y) * 0.5);` and modulate `amp *= smoothstep(clearRadius - 0.12, clearRadius + 0.12, d);` where `clearRadius = holdProgress * 1.15`. Inside `clearRadius`, mix the sampled amber backing smoothly toward `clarity` dawn-sage (Wake Check) or deep obsidian (Emergency Stop).
- **Performance Budget:** Only renders during the `1.5s` (or `30s`) finger-down gesture (`< 0.4 ms/frame` for `200×200 pt`); drops immediately to `0.0%` the millisecond the finger lifts.

### Technique 3: Scroll-Coupled Incident Refraction + iOS 26 Native Liquid Glass Chrome
- **SwiftUI APIs:** `.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrollShift = clamp(y * 0.18, -18, 18) }` on Home's `ScrollView`, paired with native iOS 26 `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, and `.navigationTransition(.zoom(sourceID:in:))` for the `+` and `•••` controls.
- **Why it works:** The system's native Liquid Glass buttons and Rise's bespoke fluted Reedglass strips share the *same optical world* (glass bending light) without duplicating system chrome or fighting iOS 26 conventions.

---

## 5. Accessibility Plan

### Largest Text Size (up to AX5 / `accessibilityExtraExtraExtraLarge`)
1. **Zero text inside distorted glass:** Every Reedglass strip is a bounded visual band (`48–56pt` hero, `16pt` compact, `12pt` mission bar) completely separate from typography.
2. **Adaptive HStack → VStack everywhere (`AdaptiveRow` helper):** Whenever `dynamicTypeSize >= .accessibility1` (or via `ViewThatFits(in: .horizontal)`), all paired layouts stack vertically:
   - Hero eyebrow + Toggle
   - Compact alarm time + Toggle
   - Editor `REPEAT` / `MISSIONS` / `BACKUPS` headers + trailing values
   - Mission countdown (`Next ring in 1:46`) + (`Backups until done`)
   - History date + status badge; History 3-metric summary row
3. **Scroll-safe darkroom shell:** Mission body, Wake-up Check, Emergency Stop, and Finale all sit inside a `ScrollView` with `.scrollBounceBehavior(.basedOnSize)` bounded *inside* the top and bottom safe areas. Fixes r5's status-bar collisions (`22-wake-check`, `23-emergency`) and bottom-line truncations completely.
4. **No cramped horizontal mission badges:** Replacing r5's horizontal punch circles in the Editor with a vertical ordered mission list and putting `AddMissionSheet` specs on Line 3 eliminates `Memo-ry` hyphenation (`10-editor-add`) and crushed badges (`08-editor-edit`).
5. **Monumental numeral ceiling:** Hero `07:00` scales cleanly via `@ScaledMetric` up to a `88pt` cap (`minimumScaleFactor(0.75)`, `lineLimit(1)`) so the time never wraps across two lines.

### Reduce Motion (`@Environment(\.accessibilityReduceMotion)`)
- **Scroll parallax:** `lightShift` locks to `0.0` (fluted glass stays crisp and static while scrolling).
- **Finale payoff:** Replaces the `0.85s` geometric un-flute spring with a gentle `0.35s .easeInOut` crossfade from fluted card to clear dawn card.
- **Hold lenses (Wake Check & Emergency Stop):** Disables radial wave expansion; renders a crisp high-contrast circular progress stroke (`trim(from: 0, to: holdProgress)`) plus an explicit countdown readout (`1.1 s`, `24 s`).
- **Mission chain transitions:** Swaps horizontal slide for a simple `0.2s` `.opacity` crossfade.

### VoiceOver
- **Hide pure optics:** Every `ReedSurface`, `MeshGradient`, and optical ribbon bar is `.accessibilityHidden(true)`.
- **Combined semantic containers:**
  - Each alarm card combines its children into one concise announcement: `"Next alarm, 7:00 AM tomorrow, in 12 hours 26 minutes. Weekday wake. Weekdays. Missions: Math, then Walk. Backups every minute until done. Wake-up check 10 minutes after. On."` with custom `.accessibilityAction`s (`"Edit alarm"`, `"Turn off"`, `"Practice mission"`).
  - The 14-Morning Optical Ribbon announces a single summary (`"Last 14 mornings: median 4 minutes to wake, average 2.1 backups, 4 of 5 checks passed. Up within minutes."`) while individual morning rows below remain cleanly focusable.
- **Non-spammy mission announcements:** Post `AccessibilityNotification.Announcement` only on mission start (`"Mission 1 of 2: Math"`), mission solved (`"Math cleared. Next: Walk"`), and countdown warnings (`"One minute until next backup"`, `"Thirty seconds"`), never every second.
- **Hold controls:** Wake-up Check and Emergency Stop lenses expose `.accessibilityTraits(.isButton)` with clear `.accessibilityHint("Double tap and hold for 1.5 seconds to confirm you are up")` (plus an accessible confirmation alternative via VoiceOver custom action if needed on Wake Check so VoiceOver users are never trapped by gesture timing).

---

## 6. What to Cut from the Current App

1. **Cut the entire "Tear Here" paper-ticket visual system** (`Ticket.swift`, `Punches.swift`, `ReceiptShape`, perforated tear dividers, semicircular side notches, tilted rubber stamps, paperclip graphic). Every piece of it adds border noise, wastes horizontal width at AX5, and feels nostalgically skeuomorphic rather than timelessly iOS 26.
2. **Cut the 4-line explanatory prose block at the bottom of `AlarmEditView`** (`"Stop silences one ring. Backups keep coming every minute until all 2 missions are done..."`). It bloats the editor and duplicates Onboarding; replace it with the single dynamic summary line directly under the live Reedglass preview.
3. **Cut the `"Tap a punch to change it"` subtitle** in `AlarmEditView` — vertical mission rows with visible difficulty menus make editing self-evident and remove an AX5 header collision.
4. **Cut the empty dashed `"STAMP HERE"` box and paperclip** on the pending Wake-up Check card — it looks falsely interactive and wastes a third of the card width.
5. **Cut the `"Can't do this?"` prefix** on the mission footer button — plain **`Emergency stop`** is calmer, clearer, and stays single-line longer at AX5.
6. **Cut the dotted-leader till-receipt stat dump** in `HistoryView` (`Stopped early: 1`, `Unfinished: 1` as separate stretched lines) — the 14-Morning Optical Ribbon + 3 clean metric tiles + verdict sentence communicates the exact same data in half the height and 3× faster glanceability.

---

## 7. Build Order (Delivering the "Ah" in Day 1)

### Day 1 — The Core "Ah" End-to-End (Shippable & Visceral)
1. **Optical Core (~2.5 hours):**
   - Replace `Theme.swift` with `OpticalPalette.swift` (Light / Dark / Darkroom tokens + `AdaptiveRow` AX5 helper).
   - Write `ReedGlass.metal` (`reedGlass` + `radialReedGlass` stitchable functions, ~50 lines total) and `ReedSurface.swift` (`Animatable` wrapper over static `MeshGradient` with `fluteAmplitude`, `ribWidth`, `lightShift`, `fixedWidthFrac`, `reduceMotion` fallback).
2. **Home Screen (~2.5 hours):**
   - Rebuild `ContentView` + `HomeCards` with the Hero Reedglass alarm card, scroll-coupled `onScrollGeometryChange` refraction shift, compact cards, Live darkroom card, and Echo Wake-up Check card. *Checkpoint: opening the app and scrolling already produces the signature "ah".*
3. **Mission Shell + Finale + Wake Check (~3 hours):**
   - Rebuild `MissionView` header with the Fluted Grace Bar, Optical Chain Strip, scroll-safe body container, `radialReedGlass` Wake-up Check & Emergency Stop hold lenses, and the `1.0 → 0.0` un-fluting `MissionFinale`. *Checkpoint: running a Test Alarm delivers the full 6 a.m. darkroom-to-clarity payoff.*

### Day 2 — Creation, Reflection & Hardening
4. **Alarm Editor & Add Mission Sheet (~3 hours):**
   - Rebuild `AlarmEditView` with the top live Reedglass preview synced to wheel/backup changes, vertical ordered mission rows, and clean 1-line summary.
   - Rebuild `AddMissionSheet` with the 3 categories (`MIND`, `BODY & ROOM`, `GENTLE`) and non-hyphenating AX5-safe row layout.
5. **History & Onboarding (~2.5 hours):**
   - Rebuild `HistoryView` with the 14-Morning Optical Ribbon, 3 metric tiles, verdict line, and left-prism morning rows.
   - Rebuild `OnboardingView` with the interactive `Try Stop` / `Try mission` fluted-to-clear glass demo.
6. **AX5, Reduce Motion & Darkroom Audit (~1.5 hours):**
   - Run the existing screenshot contact-sheet harness across Light, Dark, and AX5 on every screen; verify zero status-bar overlaps, zero truncations, zero idle GPU work in Instruments (Metal System Trace / CPU gauge = `0%` while Home rests).