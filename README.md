<img src="assets/icon.svg" width="64" height="64" alt="">

# Rise

An anti-snooze alarm for iOS that, unlike Alarmy, **doesn't keep your phone awake**.

Alarmy keeps itself alive by playing silent audio 24/7. On this iPhone that made `audiomxd` the
#1 CPU user, stopped the phone from ever sleeping, and made the iPhone try to grab the AirPods
from the Mac every ~10 seconds. Rise uses **AlarmKit** (iOS 26+) instead: every alarm is handed
to iOS up front, and the app has **no background modes, no audio session and no network**.

## How the anti-snooze works

- At the alarm time the main system alarm rings (it overrides Silent mode and Focus, and rings even if the app was killed).
- **Backup alarms** (default: 10, one per minute) are already scheduled behind it.
- Tapping **Stop** doesn't help. The next backup rings a minute later.
- Tapping **Mission** opens the app. You get 2 minutes per attempt (the backups are pushed out), then must
  solve the math, shake the phone, or scan the QR/barcode you registered (e.g. on the bathroom mirror).
- Finishing the mission cancels the rest of the morning's backups and arms the next day.
- Stopping any alarm briefly launches the app in the background (an App Intent, not a background
  mode) so the next morning gets re-armed even if you never open the app.

## Build & install (free Apple ID)

Requirements: Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and your Apple ID
signed in under Xcode → Settings → Accounts. The project uses the Personal Team `GKBPTA7C7X`.

```sh
./scripts/install.sh        # generates the project, builds Release, installs on the paired iPhone
```

With a free account **the install expires after 7 days**. Rise shows the expiry date and sends a
notification 48 h and 24 h before. Rerun the script to renew it (it works over Wi-Fi).

## Develop

```sh
xcodegen generate && open Rise.xcodeproj
xcodebuild test -project Rise.xcodeproj -scheme Rise -destination 'platform=iOS Simulator,name=iPhone 17'
```

Scheduling logic lives in `Rise/Model/WakePlanner.swift`, which is pure and unit tested.
`Rise/Alarm/AlarmScheduler.swift` is the only code that talks to AlarmKit; it diffs the desired state against what's
already scheduled, so a sync only touches alarms that changed.

Note: the iOS Simulator denies AlarmKit permission for ad-hoc-signed builds, so test alarms on a real device.
