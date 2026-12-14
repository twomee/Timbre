#!/usr/bin/env python3
"""Generates Prefs/Resources/Root.plist.

The Settings pane has ten near-identical band sliders; generating them keeps
band frequencies in one place (must match geq_band_freqs in Shared/geq_dsp.c).
Run: python3 scripts/gen_root_plist.py
"""

import plistlib
from pathlib import Path

DOMAIN = "com.timbreeq.prefs"
BANDS = [
    "32 Hz",
    "64 Hz",
    "125 Hz",
    "250 Hz",
    "500 Hz",
    "1 kHz",
    "2 kHz",
    "4 kHz",
    "8 kHz",
    "16 kHz",
]
GAIN_MIN, GAIN_MAX = -12, 12
# Manual preamp range; geq_compute_preamp_db clamps to the same -24..+6 dB.
PREAMP_MIN, PREAMP_MAX = -24, 6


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


def slider(key, default=0, lo=GAIN_MIN, hi=GAIN_MAX, *, global_key=True, spec_id=None):
    """A slider. Global sliders are bound to a plist key; the band sliders have
    only an id and are read/written by the controller (per-device profile)."""
    cell = {"id": spec_id} if spec_id else {}
    if global_key:
        cell.update({"key": key, "defaults": DOMAIN})
    return {
        **cell,
        "cell": "PSSliderCell",
        "default": default,
        "min": lo,
        "max": hi,
        "showValue": True,
        "isSegmented": True,
        "segmentCount": hi - lo,
    }


items = [
    group(
        "",
        "The band sliders and presets below edit the EQ of the output that is "
        "playing right now. Changes apply live, no respring needed.",
        id="currentOutputGroup",
    ),
    {
        "cell": "PSTitleValueCell",
        "id": "currentOutput",
        "label": "Now playing through:",
        "get": "currentOutputName:",
    },
    {
        "cell": "PSSwitchCell",
        "id": "profileEnabled",
        "label": "EQ on this output",
        "default": True,
    },
    group("System", "Master switch for the whole equalizer, on every output."),
    switch("enabled", "Enabled", True),
    group(
        "Level",
        "Auto preamp lowers the volume by the largest boost so "
        "loud tracks do not clip. Leave it on unless you know why.",
    ),
    switch("autoPreamp", "Auto Preamp", True),
    group("Preamp (dB)"),
    slider("preamp", lo=PREAMP_MIN, hi=PREAMP_MAX),
    group("Presets"),
    {"cell": "PSButtonCell", "label": "Choose Preset…", "action": "showPresets:"},
]
for i, name in enumerate(BANDS):
    items += [
        group(f"{name} (dB)"),
        slider(f"band{i}", global_key=False, spec_id=f"band{i}"),
    ]

items += [
    group(
        "Advanced",
        "Target selects which stage of the audio server is "
        "equalized. Keep Auto: it equalizes the final mix once, even when "
        "mixers feed each other. Mixer and All process every candidate and "
        "are for diagnosis; if Mixer sounds stronger than Auto, the mixers "
        "are chained. Verbose logging writes unit diagnostics to the system "
        "log (filter by 'Timbre').",
    ),
    {
        "cell": "PSSegmentCell",
        "key": "target",
        "default": 0,
        "defaults": DOMAIN,
        "validValues": [0, 1, 2, 3],
        "validTitles": ["Auto", "Mixer", "Output", "All"],
    },
    switch("audiomxd", "Process audiomxd", True),
    switch("mediaserverd", "Process mediaserverd", True),
    switch("verbose", "Verbose Logging", False),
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
