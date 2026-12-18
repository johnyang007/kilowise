#!/usr/bin/env python3
"""Print `udid=` and `name=` for an available simulator on the newest iOS runtime.

Runner images change which devices they ship, so a hard-coded name breaks the
day the image is updated. Usage: pick-simulator.py iPhone|iPad [model-regex]
"""
import json
import re
import subprocess
import sys

family = sys.argv[1] if len(sys.argv) > 1 else "iPhone"
# Plain models first: they are the common screen size, not the largest or smallest.
preferred = sys.argv[2] if len(sys.argv) > 2 else {
    "iPhone": r"^iPhone \d+$", "iPad": r"^iPad Pro 13-inch"
}[family]

listing = json.loads(
    subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
)["devices"]

candidates = []
for runtime, devices in listing.items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match:
        continue
    version = (int(match.group(1)), int(match.group(2)))
    for device in devices:
        if device["name"].startswith(family):
            candidates.append(
                (version, bool(re.match(preferred, device["name"])), device["name"], device["udid"])
            )

if not candidates:
    sys.exit(f"No available {family} simulator")

version, _, name, udid = max(candidates)
print(f"udid={udid}")
print(f"name={name} (iOS {version[0]}.{version[1]})")
