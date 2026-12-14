#!/usr/bin/env python3
"""Generates Prefs/Resources/Root.plist.

The Settings pane is deliberately small: the Timbre app is the single writer of
profiles, presets and every global except the master switch (docs/STORE.md).
The pane shows what is playing, owns the master switch, opens the app and runs
"Check my setup".
Run: python3 scripts/gen_root_plist.py
"""

import plistlib
from pathlib import Path

DOMAIN = "com.timbreeq.prefs"


def group(label="", footer=None, id=None):
    g = {"cell": "PSGroupCell", "label": label}
    if id:
        g["id"] = id
    if footer:
        g["footerText"] = footer
    return g


def switch(key, label, default):
    return {
        "cell": "PSSwitchCell",
        "key": key,
        "label": label,
        "default": default,
        "defaults": DOMAIN,
    }


items = [
    group(
        "",
        "Open the Timbre app to change the sound, presets and everything else.",
        id="currentOutputGroup",
    ),
    {
        "cell": "PSTitleValueCell",
        "id": "currentOutput",
        "label": "Now playing through:",
        "get": "currentOutputName:",
    },
    {
        "cell": "PSTitleValueCell",
        "id": "currentSound",
        "label": "Sound:",
        "get": "currentSoundName:",
    },
    group("System", "Master switch for the whole equalizer, on every output."),
    switch("enabled", "Enabled", True),
    group(""),
    {"cell": "PSButtonCell", "label": "Open Timbre", "action": "openTimbre:"},
    group(
        "Diagnostics",
        "Asks the audio daemons whether Timbre is loaded and how much CPU "
        "they and Timbre have used. Tap twice, a few minutes apart, to see "
        "the share of one core in between.",
    ),
    {"cell": "PSButtonCell", "label": "Check my setup", "action": "checkSetup:"},
]

root = {"title": "Timbre", "items": items}
out = Path(__file__).resolve().parent.parent / "Prefs" / "Resources" / "Root.plist"
with out.open("wb") as f:
    plistlib.dump(root, f, sort_keys=True)
print(f"wrote {out}")
