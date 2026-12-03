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
BUNDLE = "dev.nikitavoitik.rise"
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

# Foil ("Meet Me Here") scenes: launched with `-RiseScene foil-*`; see Rise/Foil/FoilDebug.swift.
def foil_typical():
    """Weekday commute (five pleats), Sunday swimming, two Tuesday alarms sharing 06:43, one off."""
    out = typical(chain=CHAIN, check=8)
    out[0].update(hour=6, minute=43, label="First train", weekdays=[2, 3, 4, 5, 6],
                  touchPrint=dict(samples=[dict(x=0.46, y=0.42, radius=21, t=0), dict(x=0.455, y=0.421, radius=22, t=0.15),
                                           dict(x=0.44, y=0.423, radius=20, t=0.3), dict(x=0.43, y=0.424, radius=17, t=0.42)]))
    out[0]["missions"] = [dict(kind="math", difficulty="normal"), dict(kind="photo", difficulty="normal"), dict(kind="walk", difficulty="easy")]
    out[0]["backupsUntilDone"] = False
    out[0]["backupCount"] = 3
    out[0]["backupIntervalMinutes"] = 3
    out[2].update(hour=9, minute=10, weekdays=[1], label="Swimming")
    out[1].update(hour=6, minute=43, weekdays=[3], label="Bins out", enabled=True,
                  touchPrint=dict(samples=[dict(x=0.47, y=0.43, radius=19, t=0), dict(x=0.475, y=0.432, radius=18, t=0.3)]))
    out.append(config("44444444-4444-4444-8444-444444444444", 22, 30, [2, 3, 4, 5, 6, 7, 1], "Wind down", False, "none", 1, 3))
    return out


def foil_state(session=None, hist=None, mission=None, chain=None, check=8, photo=None):
    cs = foil_typical()
    if chain:
        cs[0]["missions"] = chain
    if photo:
        cs[0]["photoID"] = photo
    cs[0]["wakeCheckMinutes"] = check
    return state(cs, session, hist)


def foil_ringing():
    n = now()
    return foil_state(dict(occurrence=n - 400, backupsStart=n - 220, interval=180, count=3, completed=False,
                           armed={str(i): n - 220 + 180 * i for i in range(3)}, observed={"0": n - 220, "1": n - 40}))


def foil_ringing_due_soon():
    """Ringing, with another alarm ("Kettle") due inside the next minute, which the finish must frame."""
    st = foil_ringing()
    soon = time.localtime(time.time() + 65)
    st["configs"].append(config("55555555-5555-4555-8555-555555555555", soon.tm_hour, soon.tm_min, [], "Kettle", True, "none", 1, 3))
    st["configs"][-1]["oneShotDate"] = now() + 65 - soon.tm_sec
    st["configs"][-1]["touchPrint"] = dict(samples=[dict(x=0.62, y=0.5, radius=26, t=0), dict(x=0.66, y=0.505, radius=25, t=0.25)])
    return st


def foil_ringing_chain(solved):
    n = now()
    chain = [dict(kind="math", difficulty="normal"), dict(kind="typing", difficulty="normal"), dict(kind="none", difficulty="easy")]
    return foil_state(dict(occurrence=n - 400, backupsStart=n - 220, interval=180, count=3, completed=False,
                           armed={str(i): n - 220 + 180 * i for i in range(3)}, observed={"0": n - 220},
                           progress=dict(solved=solved)), chain=chain)


def foil_check(ringing):
    n = now()
    occ = n - 20 if ringing else n + 420
    return foil_state(dict(occurrence=occ, backupsStart=occ + 120, interval=180, count=3, completed=False, phase="check"), history())


def foil_history():
    h = history()
    n = now()
    for r in h:
        r["configID"] = A
        r["label"] = "First train"
    # A restarted morning: check missed at +18 min, finished again at +26.
    h[2]["marks"] = [dict(kind="backup", at=h[2]["ringAt"] + 180), dict(kind="backup", at=h[2]["ringAt"] + 360),
                     dict(kind="checkRang", at=h[2]["ringAt"] + 1260 + 600), dict(kind="checkMissed", at=h[2]["ringAt"] + 1260 + 720),
                     dict(kind="restartDone", at=h[2]["ringAt"] + 1260 + 1100)]
    h[6]["marks"] = [dict(kind="backup", at=h[6]["ringAt"] + 180), dict(kind="checkRang", at=h[6]["ringAt"] + 260 + 480),
                     dict(kind="checkPassed", at=h[6]["ringAt"] + 260 + 540,
                          print=dict(samples=[dict(x=0.52, y=0.61, radius=23, t=0), dict(x=0.526, y=0.607, radius=24, t=0.08),
                                              dict(x=0.534, y=0.6, radius=22, t=0.2), dict(x=0.538, y=0.594, radius=17, t=0.31)]))]
    # A second alarm on the same date branches from the same mark.
    extra = dict(h[6]); extra["id"] = "00000000-0000-4000-8000-0000000000aa"; extra["configID"] = B; extra["label"] = "Bins out"
    extra["ringAt"] = h[6]["ringAt"] + 1800; extra["startedAt"] = extra["ringAt"] + 30; extra["doneAt"] = extra["ringAt"] + 150
    extra["backupsRung"] = 0; extra.pop("marks", None); extra["check"] = None; extra["checkMinutes"] = 0
    h.append(extra)
    return foil_state(hist=h)


def foil_mission(kind, diff="normal", step=None, photo=None):
    n = now()
    chain = [dict(kind=kind, difficulty=diff, **(step or {}))]
    return foil_state(dict(occurrence=n - 300, backupsStart=n - 190, interval=180, count=3, completed=False,
                           armed={str(i): n - 190 + 180 * i for i in range(3)}, observed={"0": n - 190, "1": n - 10}),
                      chain=chain, photo=photo)


def foil_cold_open():
    """06:54: the 06:52 final backup rang two minutes ago (seen: its Stop); Math done, Photo part-way."""
    n = now()
    return foil_state(dict(occurrence=n - 660, backupsStart=n - 480, interval=180, count=3, completed=False,
                           armed={str(i): n - 480 + 180 * i for i in range(3)}, observed={"0": n - 470, "2": n - 115},
                           evidence={"0": "opened", "2": "stopped"}, progress=dict(solved=1, partial=0.4)), photo="debug")


def foil_morning_partial():
    """Ringing; backup 1 seen, the system holds only one of the two still to come."""
    n = now()
    return foil_state(dict(occurrence=n - 300, backupsStart=n - 120, interval=180, count=3, completed=False,
                           armed={"0": n - 120, "1": n + 60}, observed={"0": n - 110}, evidence={"0": "alerting"}))


def foil_two_mornings():
    """First train ringing now (backup 1 seen); Swimming's earlier chain spent and unfinished (one of two done)."""
    n = now()
    st = foil_state(dict(occurrence=n - 300, backupsStart=n - 120, interval=180, count=3, completed=False,
                         armed={"0": n - 120, "1": n + 60, "2": n + 240}, observed={"0": n - 110}, evidence={"0": "alerting"}))
    swim = next(c for c in st["configs"] if c["label"] == "Swimming")
    swim["missions"] = [dict(kind="shake", difficulty="easy"), dict(kind="order", difficulty="easy")]
    spent = dict(occurrence=n - 5400, backupsStart=n - 5280, interval=120, count=2, completed=False,
                 armed={"0": n - 5280, "1": n - 5160}, progress=dict(solved=1), origin=n - 5400)
    spent["held"] = dict(swim)
    st["unfinished"] = [swim["id"], [spent]]
    return st


def foil_ridge_coverage():
    """First train's next morning planned; the system accepted two of its three backups."""
    n = now()
    occ = n + 5 * 3600
    return foil_state(dict(occurrence=occ, backupsStart=occ + 180, interval=180, count=3, completed=False,
                           armed={"0": occ + 180, "1": occ + 360}))


def foil_history_restart():
    """Today: finished 06:50, check missed, restarted with one backup seen (one armed, unseen), then I'm up."""
    s = foil_history()
    r = s["history"][6]
    ring, m = r["ringAt"], 60
    tp = foil_typical()[0]["touchPrint"]
    wake = dict(samples=[dict(x=0.52, y=0.61, radius=23, t=0), dict(x=0.526, y=0.607, radius=24, t=0.08),
                         dict(x=0.534, y=0.6, radius=22, t=0.2), dict(x=0.538, y=0.594, radius=17, t=0.31)])
    r.update(doneAt=ring + 7 * m, backupsRung=1, backupsUnknown=1, check="passed", checkMinutes=8, eveningPrint=tp)
    r["marks"] = [dict(kind="finished", at=ring + 7 * m, attempt=0, print=wake),
                  dict(kind="checkRang", at=ring + 15 * m, attempt=0), dict(kind="checkMissed", at=ring + 17 * m, attempt=0),
                  dict(kind="backup", at=ring + 20 * m, attempt=1, ordinal=1, observedAt=ring + 20 * m + 10, evidence="stopped"),
                  dict(kind="armed", at=ring + 23 * m, attempt=1, ordinal=2),
                  dict(kind="finished", at=ring + 24 * m, attempt=1), dict(kind="restartDone", at=ring + 24 * m, attempt=1),
                  dict(kind="checkRang", at=ring + 32 * m, attempt=1),
                  dict(kind="checkPassed", at=ring + 33 * m, attempt=1, print=wake)]
    return s


FOIL = {"RiseScene": "foil"}
# Foil scenes run the Foil design (the app default is the Caustic Chamber).
FOIL_DESIGN = {"RiseDesign": "foil"}
FOIL_SCENES = [
    ("foil-empty", "Empty sheet", lambda: state([]), {}, [], 1.5, "dark"),
    ("foil-fresh", "Fresh install: nothing asked yet", lambda: state([]), {"rise.onboarded": False, "RiseFakeAuthorized": False, "RiseFakeUndetermined": True}, [], 1.8, "dark"),
    ("foil-denied", "Not allowed to ring, said on the sheet", lambda: foil_state(), {"RiseFakeAuthorized": False}, [], 1.8, "dark"),
    ("foil-home", "Face-on: next alarm", lambda: foil_state(), {}, [], 1.5, "dark"),
    ("foil-edge", "Edge-on week", lambda: foil_state(), {"RiseScene": "foil-edge"}, [], 2.2, "dark"),
    ("foil-roll", "Mid-roll: the week fanning at an intermediate angle", lambda: foil_state(), {"RiseScene": "foil-roll"}, [], 1.8, "dark"),
    ("foil-roll-planted", "Mid-gesture: off-centre thumb planted, roll at 0.6; the thumb's material point stays under it", lambda: foil_state(), {"RiseScene": "foil-roll-planted"}, [], 1.8, "dark"),
    ("foil-roll-contact", "Thumb planted on the 06:43 contact, roll at 0.5: the week opens around it", lambda: foil_state(), {"RiseScene": "foil-roll-contact"}, [], 1.8, "dark"),
    ("foil-edge-nolabels", "Edge-on week with every name hidden: the commute's five lips and Swimming's diagonal", lambda: foil_state(), {"RiseScene": "foil-edge", "RiseHideLabels": True}, [], 2.2, "dark"),
    ("foil-roll-nolabels", "Mid-roll with every name hidden", lambda: foil_state(), {"RiseScene": "foil-roll", "RiseHideLabels": True}, [], 1.8, "dark"),
    ("foil-seal-coverage", "Just sealed: what AlarmKit accepted (the main alarm and 2 of 3 backups), engraved under the sheet", lambda: foil_state(), {"RiseScene": "foil-seal-coverage"}, [], 1.6, "dark"),
    ("foil-roll-gesture", "The real gesture path: thumb held on the saved 06:43 ridge, second finger rolling from the dated edge (60%)", lambda: foil_state(), {"RiseScene": "foil-roll-gesture", "RiseRoll": 0.6}, [], 2.4, "dark"),
    ("foil-roll-gesture-nolabels", "The same real gesture, names hidden", lambda: foil_state(), {"RiseScene": "foil-roll-gesture", "RiseRoll": 0.6, "RiseHideLabels": True}, [], 2.4, "dark"),
    ("foil-roll-back", "Rolled to the edge and laid flat again: the intact clock", lambda: foil_state(), {"RiseScene": "foil-roll-back"}, [], 2.6, "dark"),
    ("foil-pin-minutes", "Mid-gesture: off-centre thumb, hour open, three minute detents; the contact stays under the thumb", lambda: foil_state(), {"RiseScene": "foil-pin-minutes"}, [], 1.8, "dark"),
    ("foil-splay", "Coincident folds fanned apart", lambda: foil_state(), {"RiseScene": "foil-splay"}, [], 2.2, "dark"),
    ("foil-ridge", "Touched ridge readout", lambda: foil_state(), {"RiseScene": "foil-ridge"}, [], 1.5, "dark"),
    ("foil-scrub", "Scrubbing the dated edge", lambda: foil_state(), {"RiseScene": "foil-scrub"}, [], 1.5, "dark"),
    ("foil-make", "Making: hour sweep", lambda: foil_state(), {"RiseScene": "foil-make"}, [], 1.8, "dark"),
    ("foil-make-minutes", "Making: minute ridges", lambda: foil_state(), {"RiseScene": "foil-make-minutes"}, [], 1.8, "dark"),
    ("foil-leaves", "Weekday leaves", lambda: foil_state(), {"RiseScene": "foil-leaves"}, [], 1.8, "dark"),
    ("foil-edit", "Editing a saved ridge", lambda: foil_state(), {"RiseScene": "foil-edit"}, [], 1.8, "dark"),
    ("foil-off", "Off shim slipped in", lambda: foil_state(), {"RiseScene": "foil-off"}, [], 1.8, "dark"),
    ("foil-spent", "Re-arming a spent one-off", lambda: foil_state(), {"RiseScene": "foil-spent"}, [], 1.8, "dark"),
    ("foil-loose", "Erased: loose impression (undo)", lambda: foil_state(), {"RiseScene": "foil-loose"}, [], 1.8, "dark"),
    ("foil-undo-seat", "Undo: the cut patch seating back into its void (60% of the way)", lambda: foil_state(), {"RiseScene": "foil-loose", "RiseSeat": 0.6}, [], 1.8, "dark"),
    ("foil-peel", "Erase: the ridge peeling from its place, its void showing", lambda: foil_state(), {"RiseScene": "foil-peel"}, [], 1.8, "dark"),
    ("foil-label", "Making: typing the label with the keyboard open", lambda: foil_state(), {"RiseScene": "foil-label"}, [], 2.6, "dark"),
    ("foil-label-high", "Making: typing the label from a high hold, the face carried down to the keyboard", lambda: foil_state(), {"RiseScene": "foil-label-high"}, [], 2.6, "dark"),
    ("foil-label-low", "Making: typing the label from a low hold the keyboard covers, the face still full height", lambda: foil_state(), {"RiseScene": "foil-label-low"}, [], 2.6, "dark"),
    ("foil-chain", "Inside the contact: mission chain", lambda: foil_state(), {"RiseScene": "foil-chain"}, [], 2.2, "dark"),
    ("foil-sample", "Plate sample demonstrating", lambda: foil_state(), {"RiseScene": "foil-sample"}, [], 2.2, "dark"),
    ("foil-insert", "Inside the contact: an impression carried to its insertion point", lambda: foil_state(), {"RiseScene": "foil-insert"}, [], 2.4, "dark"),
    ("foil-chain-open", "Passing through the contact's crease into the gap (frozen part-way)", lambda: foil_state(), {"RiseScene": "foil-chain-open"}, [], 2.0, "dark"),
    ("foil-chain-photo", "Photo layer looking out through its own opening (capture in place)", lambda: foil_state(), {"RiseScene": "foil-chain-photo", "RiseFakeCamera": True}, [], 2.4, "dark"),
    ("foil-chain-turned", "Inside the contact: the third layer turned toward the reader, the others by their numbered lips", lambda: foil_state(), {"RiseScene": "foil-chain-turned"}, [], 2.2, "dark"),
    ("foil-chain-lift", "A tool lifting off the plate: its own contour, its socket left empty", lambda: foil_state(), {"RiseScene": "foil-chain-lift"}, [], 2.4, "dark"),
    ("foil-chain-full", "Four layers and a 30-minute check: the return fold's caption clear of its stroke", lambda: foil_state(), {"RiseScene": "foil-chain-full"}, [], 2.2, "dark"),
    ("foil-chain-carry", "Carrying a fourth tool below the last layer with the check at 30 minutes", lambda: foil_state(), {"RiseScene": "foil-chain-carry"}, [], 2.4, "dark"),
    ("foil-chain-scan", "A Scan layer with a registered code: its observed modules raised in the opening", lambda: foil_state(), {"RiseScene": "foil-chain-scan"}, [], 2.2, "dark"),
    ("foil-nap", "Nap corner pulled", lambda: foil_state(), {"RiseScene": "foil-nap"}, [], 1.5, "dark"),
    ("foil-test", "Test in 10 s", lambda: foil_state(), {"RiseScene": "foil-test"}, [], 1.5, "dark"),
    ("foil-crease", "Turned away: Missions unfinished", foil_ringing, {"RiseScene": "foil-crease"}, [], 1.5, "dark"),
    ("foil-history", "History on the reverse", foil_history, {"RiseScene": "foil-history"}, [], 2.2, "dark"),
    ("foil-history-trace", "History: touched trace", foil_history, {"RiseScene": "foil-history-trace"}, [], 2.2, "dark"),
    ("foil-morning", "06:43: replayed print + math", foil_ringing, {"RiseScene": "mission"}, [], 1.2, "dark"),
    ("foil-check", "Wake-up check", lambda: foil_check(True), {"RiseScene": "check"}, [], 1.5, "dark"),
    ("foil-emergency", "Emergency stop held", foil_ringing, {"RiseScene": "foil-emergency"}, [], 3.5, "dark"),
    ("foil-cold-open", "Cold open at 06:54 after the 06:52 final backup: settled, then straight back to the partly done Photo", foil_cold_open,
     {"RiseScene": "foil-cold-open", "RiseFakeCamera": True}, [], 2.4, "dark"),
    ("foil-two-mornings", "Two open mornings: Swimming (the second, spent and unfinished) opened, then Week; its crease and the stop strip stay bound to it",
     foil_two_mornings, {"RiseScene": "foil-two-mornings"}, [], 1.8, "dark"),
    ("foil-morning-partial", "Ringing: backup 1 seen; the system holds one of the two still to come (said in the header)", foil_morning_partial,
     {"RiseScene": "foil-morning-partial"}, [], 1.8, "dark"),
    ("foil-ridge-coverage", "Touched ridge: what the system holds for its next morning (2 of 3 armed)", foil_ridge_coverage,
     {"RiseScene": "foil-ridge-coverage", "RiseSceneConfig": A}, [], 1.5, "dark"),
    ("foil-history-restart", "History: miss, restart with one backup seen (one unknown), then I'm up (attempt 2's paired print selected)",
     foil_history_restart, {"RiseScene": "foil-history-restart"}, [], 2.2, "dark"),
    ("foil-finale", "Finishing", foil_ringing, {"RiseScene": "finale"}, [], 2.5, "dark"),
] + [
    (f"foil-m-{k}", f"Mission {k}", (lambda k=k, d=d, st=st, ph=ph: foil_mission(k, d, st, ph)), {"RiseScene": "mission", "RiseFakeCamera": True, **x}, [], 2.0, "dark")
    for k, d, st, ph, x in [("math", "normal", None, None, {}), ("shake", "normal", None, None, {"RiseShakeCount": 2}),
                            ("memory", "normal", None, None, {}), ("typing", "hard", {"phrase": "First train, 06:58!"}, None, {}),
                            ("walk", "normal", {"steps": 40}, None, {}), ("order", "hard", None, None, {}),
                            ("photo", "normal", None, "debug", {}), ("scan", "normal", None, None, {}), ("none", "normal", None, None, {})]
] + [
    (f"foil-m-{k}-held", f"Mission {k}, mid-interaction", (lambda k=k, d=d, st=st, ph=ph: foil_mission(k, d, st, ph)),
     {"RiseScene": "mission", "RiseFakeCamera": True, "RiseHeld": True}, [], 2.4, "dark")
    for k, d, st, ph in [("memory", "normal", None, None), ("typing", "hard", {"phrase": "First train, 06:58!"}, None),
                         ("order", "hard", None, None), ("photo", "normal", None, "debug"), ("scan", "normal", None, None),
                         ("none", "normal", None, None)]
] + [
    ("foil-m-scan-qr-raised", "Scan, the raised instant: a QR held in the cut, its observed modules rising from the cut's rim",
     lambda: foil_mission("scan"), {"RiseScene": "mission", "RiseFakeCamera": True, "RiseHeld": True, "RiseScanSymbol": "qr"}, [], 2.4, "dark"),
    ("foil-m-scan-bars-raised", "Scan, the raised instant: a linear code held in the cut, its observed bars rising from the cut's rim",
     lambda: foil_mission("scan"), {"RiseScene": "mission", "RiseFakeCamera": True, "RiseHeld": True, "RiseScanSymbol": "bars"}, [], 2.4, "dark"),
    ("foil-meet", "Finishing: the two surfaces meet (lips touching, the beat)", foil_ringing, {"RiseScene": "finale", "RiseHeld": True}, [], 2.0, "dark"),
    ("foil-meet-closing", "Finishing: the last release, the gap closing (0.15 s after it)", foil_ringing, {"RiseScene": "finale", "RiseHeld": True, "RiseBeat": 0.15}, [], 2.0, "dark"),
    ("foil-meet-gap", "Mid-morning: one of three layers solved, the opposing faces and the gap still open", lambda: foil_ringing_chain(1), {"RiseScene": "mission", "RiseChainStep": 1}, [], 2.2, "dark"),
    ("foil-meet-contact", "Finishing: the faces in contact (0.9 s after the last release), the centre clear of text", foil_ringing, {"RiseScene": "finale", "RiseHeld": True, "RiseBeat": 0.9}, [], 2.0, "dark"),
    ("foil-meet-due-soon", "After the beat with another alarm due inside the next minute: that impression framed, with its own radius and skid", foil_ringing_due_soon, {"RiseScene": "finale", "RiseHeld": True, "RiseBeat": 2.6}, [], 2.0, "dark"),
    ("foil-meet-handsfree", "A hands-free finish at the instant of contact: the withdrawing layer closes the gap, last night's slip on the lit lip", foil_ringing, {"RiseScene": "finale", "RiseHeld": True, "RiseBeat": 0.9, "RiseHandsFree": 1}, [], 2.0, "dark"),
    ("foil-meet-after", "After the beat: today's deformation removed, the next impression held", foil_ringing, {"RiseScene": "finale", "RiseHeld": True, "RiseBeat": 2.6}, [], 2.0, "dark"),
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
    # RiseDesign: caustic (the app default) unless a scene list says otherwise (Foil scenes: foil).
    values = {"RiseDesign": "caustic", "rise.onboarded": True, "RiseFakeAuthorized": True, "RiseFakeUndetermined": False, "RiseScene": "", "RiseShakeCount": 0, "RiseSceneConfig": A, "RiseFakeCamera": False, "RiseChainStep": 0, "RiseHeld": False, "RiseHideLabels": False, "RiseScanSymbol": "", "RiseSeat": -1.0, "RiseHandsFree": -1.0, "RiseBeat": -1.0, "RiseRoll": -1.0,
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
        values = base_values(make(), {"RiseDesign": "caustic", "RiseCausticTilt": "", "RiseFakeScan": "", "RiseFakeHold": 0, "RiseShutterHold": 0,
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
