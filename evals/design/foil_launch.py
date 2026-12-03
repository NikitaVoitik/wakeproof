#!/usr/bin/env python3
"""Launch one Foil ("Meet Me Here") scene on a simulator.

    evals/design/foil_launch.py <scene> --ad <agent-device> [--shot out.png]

Scenes are defined in evals/ui-council/capture.py (FOIL_SCENES)."""
import argparse, sys, time, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "ui-council"))
import capture

p = argparse.ArgumentParser()
p.add_argument("scene"); p.add_argument("--ad", required=True); p.add_argument("--shot")
p.add_argument("--settle", type=float, default=None)
p.add_argument("--set", action="append", default=[], help="extra launch default key=value")
a = p.parse_args()
scenes = {s[0]: s for s in capture.FOIL_SCENES}
name, _, make, extra, actions, settle, _ = scenes[a.scene]
dev = capture.Device(a.ad, None)
extra = dict(capture.FOIL_DESIGN, **extra, **dict(kv.split("=", 1) for kv in a.set))
dev.launch(capture.base_values(make(), extra))
time.sleep(a.settle if a.settle is not None else settle)
for action in actions:
    dev.run(*action, check=False); time.sleep(0.8)
if a.shot:
    dev.shot(a.shot)
