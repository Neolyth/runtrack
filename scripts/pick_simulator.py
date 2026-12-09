"""Prints NAME_UDID=<udid> for an available simulator: `pick_simulator.py iPhone` or `Watch`."""
import json
import subprocess
import sys

kind = sys.argv[1]
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]

candidates = []
for runtime, entries in devices.items():
    for device in entries:
        name = device["name"]
        if kind == "iPhone" and name.startswith("iPhone") and "iOS" in runtime:
            # Prefer a current standard-size Pro, then any Pro, then anything.
            score = (("Pro" in name) * 2 + ("Max" not in name) + ("17" in name) * 4, runtime)
            candidates.append((score, device["udid"], name, runtime))
        if kind == "Watch" and name.startswith("Apple Watch") and "watchOS" in runtime:
            score = (("Series" in name) * 2 + ("46mm" in name or "45mm" in name), runtime)
            candidates.append((score, device["udid"], name, runtime))

if not candidates:
    sys.exit(f"no {kind} simulator available")
candidates.sort()
_, udid, name, runtime = candidates[-1]
print(f"{kind.upper()}_UDID={udid}")
print(f"{kind.upper()}_NAME={name} ({runtime.rsplit('.', 1)[-1]})")
