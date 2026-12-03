#!/usr/bin/env python3
"""Capture Rise's design-eval scenes and flows on an iOS simulator.

    evals/ui-council/capture.py <round> --ad <agent-device> --udid <simulator udid>

Each scene relaunches the app with its state and a debug scene key passed as
launch arguments (Rise/Support/DebugScene.swift), and screenshots it in light, dark
and large-text variants. Scenes become one contact sheet each, flows become
filmstrips. Output: evals/ui-council/rounds/<round>/{raw,sheets}/.
"""
import argparse
import json
import pathlib
import re
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE = ROOT / "evals/ui-council"
BUNDLE = "dev.nikitavoitik.rise.caustic"
EPOCH_2001 = 978307200

A = "11111111-1111-4111-8111-111111111111"
B = "22222222-2222-4222-8222-222222222222"
C = "33333333-3333-4333-8333-333333333333"


def now():
    return time.time() - EPOCH_2001


def config(id, h, m, days, label, enabled, mission, count, interval, payload=None):
    c = dict(id=id, hour=h, minute=m, weekdays=days, label=label, enabled=enabled,
             mission=mission, backupCount=count, backupIntervalMinutes=interval)
    if payload:
        c["scanPayload"] = payload
    return c


CHAIN = [dict(kind="math", difficulty="normal"), dict(kind="walk", difficulty="easy")]


def typical(first_mission="math", payload=None, chain=None, check=0, photo=None):
    """Three alarms. "Weekday wake" backs up until done; Gym keeps a fixed count of 6."""
    a = config(A, 7, 0, [2, 3, 4, 5, 6], "Weekday wake", True, first_mission, 10, 1, payload)
    a.pop("mission")
    a["missions"] = chain or [dict(kind=first_mission, difficulty="normal")]
    a["wakeCheckMinutes"] = check
    if photo:
        a["photoID"] = photo
    c = config(C, 6, 15, [3], "Gym", True, "shake", 6, 2)
    c["backupsUntilDone"] = False
    return [a, config(B, 9, 30, [1, 7], "Weekend", False, "scan", 4, 3, "4006381333931"), c]


def history():
    """A week of mornings: mostly fine, one emergency stop, one never finished."""
    n, day = now(), 86400
    out = []
    for ago, up, rung, outcome, check in [(6, 540, 4, "done", "passed"), (5, 300, 1, "done", "passed"), (4, 1260, 9, "done", "missed"),
                                         (3, 200, 0, "done", "passed"), (2, 420, 3, "escaped", None), (1, 0, 14, "unfinished", None),
                                         (0, 260, 1, "done", "passed")]:
        ring = n - ago * day - 10 * 3600
        r = dict(id=f"00000000-0000-4000-8000-00000000000{ago}", configID=A, label="Weekday wake", missions=CHAIN,
                 ringAt=ring, startedAt=ring + up * 0.6, backupsRung=rung, outcome=outcome, checkMinutes=10 if check else 0)
        if outcome != "unfinished":
            r["doneAt"] = ring + up
        if check:
            r["check"] = check
        out.append(r)
    return out


def state(configs, session=None, hist=None):
    s = dict(configs=configs, sessions=[A, session] if session else [], scheduledMain=[], scheduledBackups=[])
    if hist:
        s["history"] = hist
    return s


def ringing_state(mission="math", chain=None):
    """Main alarm rang 4 min ago and was stopped; 4 backups have rung, the next is in ~40 s. Backups until done."""
    n = now()
    return state(typical(mission, chain=chain, check=10), dict(occurrence=n - 260, backupsStart=n - 200, interval=60, completed=False))


def mission_state(mission, chain=None, photo=None):
    """Mission just opened: backups pushed out by the 2-minute grace."""
    n = now()
    return state(typical(mission, chain=chain, photo=photo), dict(occurrence=n - 300, backupsStart=n + 112, interval=60, completed=False, rungBefore=3))


def check_state(pending):
    """Missions done; the wake-up check is either still to come (pending) or ringing now."""
    n = now()
    occ = n + 420 if pending else n - 30
    return state(typical(chain=CHAIN, check=10), dict(occurrence=occ, backupsStart=occ + 120, interval=60, completed=False, phase="check"), history())


HEALTHY = {"RiseFakeExpiryHours": 130.0}

# name, label, state factory, extra defaults, actions, settle seconds, variants
SCENES = [
    ("onboarding", "First launch", lambda: state([]), {"rise.onboarded": False, "RiseFakeAuthorized": False, "RiseFakeUndetermined": True}, [], 1.2, "all"),
    ("home-empty", "Home, no alarms", lambda: state([]), {}, [], 1.0, "all"),
    ("home", "Home, three alarms (first one: Math then Walk, wake-up check)", lambda: state(typical(chain=CHAIN, check=10)), {}, [], 1.0, "all"),
    ("home-ringing", "Home after hiding an unfinished 2-mission chain (1 done)", lambda: ringing_state(chain=CHAIN), {"RiseScene": "home"}, [], 1.0, "all"),
    ("home-check", "Home, missions done, wake-up check due in 7 min", lambda: check_state(True), {}, [], 1.0, "all"),
    ("home-expiring", "Home, signature expires in 20 h", lambda: state(typical()), {"RiseFakeExpiryHours": 20.0}, [], 1.0, "all"),
    ("editor-new", "New alarm", lambda: state(typical()), {"RiseScene": "editor-new"}, [], 1.6, "all"),
    ("editor-edit", "Edit alarm, missions (scrolled to them)", lambda: state(typical(chain=CHAIN, check=10)), {"RiseScene": "editor-edit"}, [["scroll", "down", "0.45"]], 1.6, "all"),
    ("editor-edit-bottom", "Edit alarm, backups and wake-up check (scrolled down)", lambda: state(typical(chain=CHAIN, check=10)), {"RiseScene": "editor-edit"}, [["scroll", "down"], ["scroll", "down"]], 1.6, "all"),
    ("editor-add", "Add a mission sheet", lambda: state(typical(chain=CHAIN, check=10)), {"RiseScene": "editor-add"}, [], 1.8, "all"),
    ("editor-scan", "Edit alarm, Scan mission without a code", lambda: state(typical("scan")), {"RiseScene": "editor-edit"}, [["scroll", "down", "0.4"]], 1.6, "all"),
    ("mission-math", "Math mission", lambda: mission_state("math"), {"RiseScene": "mission"}, [], 1.4, "dark"),
    ("mission-shake", "Shake mission, 17 of 40 done", lambda: mission_state("shake"), {"RiseScene": "mission", "RiseShakeCount": 17}, [], 1.4, "dark"),
    ("mission-hold", "Hold mission (\"I'm up\")", lambda: mission_state("none"), {"RiseScene": "mission"}, [], 1.4, "dark"),
    ("mission-chain", "Chain of 3, on mission 2 (Memory, pattern hidden)", lambda: mission_state("math", chain=[dict(kind="math"), dict(kind="memory"), dict(kind="order")]), {"RiseScene": "mission", "RiseChainStep": 1}, [], 3.2, "dark"),
    ("mission-order", "Tap-in-order mission (hard)", lambda: mission_state("order", chain=[dict(kind="order", difficulty="hard")]), {"RiseScene": "mission"}, [], 1.4, "dark"),
    ("mission-typing", "Typing mission", lambda: mission_state("typing"), {"RiseScene": "mission"}, [], 1.8, "dark"),
    ("mission-photo", "Photo mission (match a reference photo)", lambda: mission_state("photo", photo="debug"), {"RiseScene": "mission", "RiseFakeCamera": True}, [], 1.4, "dark"),
    ("camera", "Photo mission camera (simulated viewfinder, reference overlaid)", lambda: mission_state("photo", photo="debug"), {"RiseScene": "mission", "RiseFakeCamera": True}, [["tap", r'"Take photo"']], 2.0, "dark"),
    ("wake-check", "Wake-up check ringing: confirm you're up", lambda: check_state(False), {"RiseScene": "check"}, [], 1.4, "dark"),
    ("emergency", "Emergency stop (from a mission)", lambda: mission_state("math"), {"RiseScene": "emergency"}, [], 1.4, "dark"),
    ("finale", "Mission complete", lambda: mission_state("math"), {"RiseScene": "finale"}, [], 1.5, "dark"),
    ("history", "Wake-up history", lambda: state(typical(chain=CHAIN, check=10), None, history()), {"RiseScene": "history"}, [], 1.6, "all"),
    ("expiry-sheet", "Signing expiry sheet", lambda: state(typical()), {"RiseScene": "expiry-sheet", "RiseFakeExpiryHours": 31.0}, [], 1.6, "all"),
]

VARIANTS = {
    "light": ("light", "large"),
    "dark": ("dark", "large"),
    "largest-text": ("light", "accessibility-extra-large"),
}


class Device:
    def __init__(self, ad, udid):
        self.ad, self.udid = ad, udid

    def run(self, *args, check=True, attempts=6):
        # agent-device occasionally fails a command transiently; retry before giving up.
        for attempt in range(attempts):
            result = subprocess.run([self.ad, *args], capture_output=True, text=True)
            if result.returncode == 0 or not check:
                return result.stdout
            time.sleep(4 * (attempt + 1))
        raise subprocess.CalledProcessError(result.returncode, [self.ad, *args], result.stdout, result.stderr)

    def launch(self, values):
        """Relaunch with every debug key passed as a launch argument (NSArgumentDomain),
        so each scene starts from exactly this state whatever the app stored before."""
        args = []
        for key, value in values.items():
            if isinstance(value, bool):
                text = "YES" if value else "NO"
            elif isinstance(value, bytes):
                text = "<" + value.hex() + ">"
            else:
                text = str(value)
            args += ["--launch-args", f"-{key}", "--launch-args", text]
        self.run("open", BUNDLE, "--relaunch", "--foreground", *args)

    def shot(self, path):
        self.run("screenshot", str(path), "--pixel-density", "2")

    def press(self, pattern):
        """Tap the first accessibility node whose line matches `pattern` (fresh snapshot every time)."""
        snap = self.run("snapshot", "-i")
        for line in snap.splitlines():
            if re.search(pattern, line):
                self.run("press", line.split()[0])
                return snap
        raise RuntimeError(f"no node matching {pattern!r}\n{snap}")


def base_values(scene_state, extra):
    values = {"rise.onboarded": True, "RiseFakeAuthorized": True, "RiseFakeUndetermined": False, "RiseScene": "", "RiseShakeCount": 0, "RiseSceneConfig": A, "RiseFakeCamera": False, "RiseChainStep": 0,
              **HEALTHY, "rise.state.v1": json.dumps(scene_state).encode()}
    values.update(extra)
    return values


def capture_scenes(dev, raw, only):
    shots = {}
    for variant, (appearance, text) in VARIANTS.items():
        dev.run("settings", "appearance", appearance)
        dev.run("settings", "text-size", text)
        for name, _, make, extra, actions, settle, which in SCENES:
            if only and name not in only:
                continue
            if which == "dark" and variant == "light":
                continue  # missions are always dark; the light variant would be a duplicate
            dev.launch(base_values(make(), extra))
            time.sleep(settle)
            for action in actions:
                if action[0] == "tap":
                    dev.press(action[1])
                else:
                    dev.run(*action, check=False)
                time.sleep(0.8)
            path = raw / f"{name}--{variant}.png"
            dev.shot(path)
            if path.stat().st_size < 25_000:  # blank frame: the app hadn't drawn yet
                time.sleep(4 * (attempt + 1))
                dev.shot(path)
            shots.setdefault(name, []).append((variant, path))
            print("captured", path.name, flush=True)
    dev.run("settings", "appearance", "light")
    dev.run("settings", "text-size", "large")
    return shots


def solve_math(dev):
    for _ in range(3):
        snap = dev.run("snapshot", "-i")
        m = re.search(r"(\d+) times (\d+) plus (\d+)", snap)
        if not m:
            return
        a, b, c = map(int, m.groups())
        for digit in str(a * b + c):
            dev.press(rf'\[button\] "{digit}"')
        time.sleep(0.7)


def capture_flows(dev, raw):
    flows = {}

    # Flow 1: create an alarm.
    frames = []
    dev.launch(base_values(state(typical()), {}))
    time.sleep(1.0)
    frames.append(("1. Home", dev_shot(dev, raw, "flow-create-1")))
    dev.press(r'"New alarm"')
    time.sleep(1.4)
    frames.append(("2. tap New alarm", dev_shot(dev, raw, "flow-create-2")))
    dev.press(r'"Add a mission"')
    time.sleep(1.2)
    frames.append(("3. tap + Add", dev_shot(dev, raw, "flow-create-3")))
    dev.press(r'"Shake\.')
    time.sleep(1.0)
    frames.append(("4. pick Shake", dev_shot(dev, raw, "flow-create-4")))
    dev.press(r'\[button\] "Save alarm"')
    time.sleep(1.4)
    frames.append(("5. tap Save", dev_shot(dev, raw, "flow-create-5")))
    flows["flow-create"] = ("Flow: create an alarm", frames)

    # Flow 2: the morning, after tapping Stop on the system alarm.
    frames = []
    dev.launch(base_values(ringing_state(), {}))
    time.sleep(1.6)
    frames.append(("1. Open Rise after Stop", dev_shot(dev, raw, "flow-wake-1")))
    # (A wrong answer flashes briefly, too short to catch between snapshot-driven taps.)
    solve_math(dev)
    time.sleep(0.9)
    frames.append(("2. solve 3 sums", dev_shot(dev, raw, "flow-wake-2")))
    time.sleep(4.5)
    frames.append(("3. back home", dev_shot(dev, raw, "flow-wake-3")))
    flows["flow-wake"] = ("Flow: the morning after Stop", frames)
    return flows


def dev_shot(dev, raw, name):
    path = raw / f"{name}.png"
    dev.shot(path)
    print("captured", path.name, flush=True)
    return path


# --- The Caustic Chamber (Rise/Caustic) ---------------------------------------
# One screenshot per screen and moment, dark only, into evals/design/caustic-shots/.
# Run with --caustic (optionally --only <names>). Every key below is a launch
# argument read by Rise/Caustic/CausticDebugScenes.swift or a Caustic mission.

BENCH_CHAIN = [dict(kind="math", difficulty="normal"), dict(kind="photo", difficulty="normal"),
               dict(kind="scan", difficulty="normal"), dict(kind="typing", difficulty="hard")]
CODE = "4006381333931"


def bench_state():
    return state(typical(chain=BENCH_CHAIN, check=10, payload=CODE, photo="debug"))


def bench_oneoff_state():
    s = bench_state()
    s["configs"][0]["weekdays"] = []
    s["configs"][0]["label"] = "DENTIST"
    return s


def mstate(kind, difficulty="normal", **kw):
    return mission_state(kind, chain=[dict(kind=kind, difficulty=difficulty)], **kw)


THREE = [dict(kind="math"), dict(kind="memory"), dict(kind="order")]


def no_missions(s):
    s["configs"][0]["missions"] = []
    return s


def with_check(s):
    s["configs"][0]["wakeCheckMinutes"] = 10
    return s


def scan_state():
    s = mstate("scan")
    s["configs"][0]["scanPayload"] = CODE
    return s


CAUSTIC_SCENES = [
    # name, state factory, extra launch values, settle seconds
    ("zenith", lambda: state(typical(chain=CHAIN, check=10)), {}, 1.5),
    ("zenith-tilt", lambda: state(typical(chain=CHAIN, check=10)), {"RiseCausticTilt": "4,-3"}, 1.5),
    ("empty", lambda: state([]), {}, 1.6),
    ("unauthorized", lambda: state(typical()), {"RiseFakeAuthorized": False, "RiseFakeUndetermined": True}, 1.5),
    ("expiring", lambda: state(typical()), {"RiseFakeExpiryHours": 20.0}, 1.5),
    ("ignition", lambda: ringing_state(chain=CHAIN), {}, 1.6),
    ("nap", lambda: state(typical()), {"RiseScene": "nap", "RiseNapMinutes": 25}, 1.6),
    ("loupe", lambda: state(typical()), {"RiseScene": "loupe"}, 1.6),
    ("loupe-empty", lambda: state(typical()), {"RiseScene": "loupe-empty"}, 1.8),
    ("create", lambda: state(typical()), {"RiseScene": "create"}, 1.2),
    ("delete", lambda: state(typical()), {"RiseScene": "delete"}, 1.6),
    ("ember", lambda: state(typical()), {"RiseScene": "ember"}, 2.2),
    ("bench", bench_state, {"RiseScene": "bench"}, 2.0),
    ("bench-oneoff", bench_oneoff_state, {"RiseScene": "bench"}, 2.0),
    ("bench-echo", bench_state, {"RiseScene": "bench-echo"}, 2.2),
    ("bench-sockets", bench_state, {"RiseScene": "bench-sockets"}, 2.2),
    ("bench-iris", bench_state, {"RiseScene": "bench-iris"}, 2.2),
    ("turret", lambda: state(typical(chain=CHAIN, check=10)), {"RiseScene": "turret"}, 2.4),
    ("closeup", bench_state, {"RiseScene": "closeup"}, 2.4),
    ("inscribe", bench_state, {"RiseScene": "inscribe"}, 2.4),
    ("etch", bench_state, {"RiseScene": "etch"}, 2.4),
    ("obscura", bench_state, {"RiseScene": "obscura", "RiseFakeCamera": True}, 2.6),
    ("obscura-torch", bench_state, {"RiseScene": "obscura", "RiseFakeCamera": True, "RiseTorch": True}, 3.0),
    ("slit", bench_state, {"RiseScene": "slit", "RiseFakeCamera": True}, 2.6),
    ("slit-lock", bench_state, {"RiseScene": "slit", "RiseFakeCamera": True, "RiseFakeScan": CODE}, 3.4),
    ("fuse", bench_state, {"RiseScene": "fuse", "RiseFuseFrozen": 6.4}, 2.2),
    ("archive", lambda: state(typical(chain=CHAIN, check=10), None, history()), {"RiseScene": "archive"}, 2.6),
    ("archive-pop", lambda: state(typical(chain=CHAIN, check=10), None, history()), {"RiseScene": "archive-pop", "RisePlate": 2}, 2.8),
    ("mission-math", lambda: mstate("math"), {"RiseScene": "mission"}, 1.8),
    ("mission-shake", lambda: mstate("shake"), {"RiseScene": "mission", "RiseShakeCount": 17}, 2.0),
    ("mission-memory", lambda: mstate("memory"), {"RiseScene": "mission", "RiseHoldSolved": True}, 1.4),
    ("mission-memory-recall", lambda: mstate("memory"), {"RiseScene": "mission"}, 3.4),
    ("mission-typing", lambda: mstate("typing", "hard"), {"RiseScene": "mission"}, 2.0),
    ("mission-walk", lambda: mstate("walk"), {"RiseScene": "mission", "RiseWalkSteps": 11}, 2.0),
    ("mission-order", lambda: mstate("order", "hard"), {"RiseScene": "mission"}, 1.8),
    ("mission-photo", lambda: mstate("photo", photo="debug"), {"RiseScene": "mission", "RiseFakeCamera": True, "RisePhotoMatch": 0.42}, 2.6),
    ("mission-scan", scan_state, {"RiseScene": "mission", "RiseFakeCamera": True, "RiseFakeScan": CODE}, 1.7),
    ("mission-scan-lock", scan_state, {"RiseScene": "mission", "RiseFakeCamera": True, "RiseFakeScan": CODE, "RiseHoldSolved": True}, 3.0),
    ("mission-hold", lambda: mstate("none", "hard"), {"RiseScene": "mission", "RiseFakeHold": 0.6}, 4.0),
    ("mission-chain", lambda: mission_state("math", chain=[dict(kind="math"), dict(kind="memory"), dict(kind="order"), dict(kind="none")]), {"RiseScene": "mission", "RiseChainStep": 2}, 1.8),
    ("mission-dawngate", lambda: no_missions(mission_state("math")), {"RiseScene": "mission", "rise.caustic.extras.v1": json.dumps([A, {"dawnGate": True, "extraCodes": []}]).encode()}, 1.8),
    ("emergency", lambda: mstate("math"), {"RiseScene": "emergency", "RiseShutterHold": 18}, 2.0),
    ("finale-ribbon", lambda: mission_state("math", chain=THREE), {"RiseScene": "finale"}, 1.0),
    ("finale", lambda: mission_state("math", chain=THREE), {"RiseScene": "finale", "RiseHoldSolved": True}, 3.6),
    ("finale-check", lambda: with_check(mission_state("math", chain=THREE)), {"RiseScene": "caustic-finale-check", "RiseHoldSolved": True}, 5.0),
    ("finale-escaped", lambda: mstate("math"), {"RiseScene": "finale-escaped"}, 2.4),
    ("check", lambda: check_state(False), {"RiseScene": "check", "RiseIrisTwist": 45}, 1.8),
]


def capture_caustic(dev, only):
    out = ROOT / "evals/design/caustic-shots"
    out.mkdir(parents=True, exist_ok=True)
    dev.run("settings", "appearance", "dark")
    dev.run("settings", "text-size", "large")
    for name, make, extra, settle in CAUSTIC_SCENES:
        if only and name not in only:
            continue
        values = base_values(make(), {"RiseCausticTilt": "", "RiseFakeScan": "", "RiseFakeHold": 0, "RiseShutterHold": 0,
                                      "RiseIrisTwist": 0, "RisePhotoMatch": "", "RiseWalkSteps": 0, "RiseHoldSolved": False, "rise.caustic.extras.v1": b"", **extra})
        dev.launch(values)
        time.sleep(settle)
        path = out / f"{name}.png"
        dev.shot(path)
        print("captured", path.relative_to(ROOT), flush=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("round")
    p.add_argument("--ad", required=True)
    p.add_argument("--udid", required=True)
    p.add_argument("--only", nargs="*")
    p.add_argument("--no-flows", action="store_true")
    p.add_argument("--caustic", action="store_true", help="capture the Caustic Chamber scenes into evals/design/caustic-shots/")
    args = p.parse_args()
    if args.caustic:
        capture_caustic(Device(args.ad, args.udid), args.only)
        return

    out = HERE / "rounds" / args.round
    raw, sheets = out / "raw", out / "sheets"
    raw.mkdir(parents=True, exist_ok=True)
    sheets.mkdir(parents=True, exist_ok=True)
    sheet_tool = ROOT / "build/tools/sheet"

    dev = Device(args.ad, args.udid)
    shots = capture_scenes(dev, raw, args.only)
    flows = {} if args.no_flows else capture_flows(dev, raw)

    titles = {name: label for name, label, *_ in SCENES}
    for i, (name, variants) in enumerate(shots.items(), 1):
        subprocess.run([str(sheet_tool), str(sheets / f"{i:02d}-{name}.png"), f"{i:02d} {titles[name]}",
                        *[f"{v}={p}" for v, p in variants]], check=True)
    for j, (name, (title, frames)) in enumerate(flows.items(), len(shots) + 1):
        subprocess.run([str(sheet_tool), str(sheets / f"{j:02d}-{name}.png"), f"{j:02d} {title}",
                        *[f"{label}={p}" for label, p in frames]], check=True)
    print("sheets:", sheets)


if __name__ == "__main__":
    main()
