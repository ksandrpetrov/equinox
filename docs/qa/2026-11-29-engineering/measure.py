"""Paired local measurements of two Xcode-built Release EquinoxKit frameworks."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

PROBES = ("Panel", "Timer", "Cache", "Builder", "Scroll", "Core", "Provider")
HERE = Path(__file__).resolve().parent


def compile_clients(side, root, products, work, probes):
    developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
    platform = developer / "Platforms/MacOSX.platform/Developer"
    for name in probes:
        command = [
            "xcrun", "swiftc", "-O", "-target", "arm64-apple-macos26.0",
            "-module-cache-path", work / "modules", "-F", products, "-I", products,
            "-framework", "EquinoxKit", "-Xlinker", "-rpath", "-Xlinker", products,
            "-D", "BASELINE" if side == "before" else "NEW",
            HERE / (name + "Probe.swift"), "-o", work / (name + side)
        ]
        if name in ("Panel", "Timer", "Scroll"):
            command.append("-parse-as-library")
        if name == "Panel":
            # Reuse the project's synthetic calendar, injected clock, and isolated preferences.
            frameworks = platform / "Library/Frameworks"
            libraries = platform / "usr/lib"
            command += ["-F", frameworks, "-I", libraries, "-L", libraries,
                        "-Xlinker", "-rpath", "-Xlinker", frameworks,
                        "-Xlinker", "-rpath", "-Xlinker", libraries,
                        root / "equinoxTests/StubCalendarEventStore.swift",
                        root / "equinoxTests/CalendarTestContext.swift"]
        subprocess.run(command, check=True)


def read_sample(name, output):
    if name == "Timer":
        return {mode: int(count) for mode, count in (line.split() for line in output.splitlines())}
    if name == "Cache":
        first, warm, memory_delta = map(float, output.split())
        return {"first_ms": first, "warm_ms": warm, "first_footprint_delta_mib": memory_delta}
    if name == "Scroll":
        samples = {}
        for line in output.splitlines():
            prefix, values = line.split("[", 1)
            array, bounds = values.split("]", 1)
            days = prefix.split()[1]
            samples[days] = {"milliseconds_per_1024": json.loads("[" + array + "]"),
                             "final_range": list(map(int, bounds.split()[1:]))}
        return samples
    return json.loads(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for side in ("before", "after"):
        parser.add_argument("--" + side, nargs=2, required=True, metavar=("SOURCE_ROOT", "RELEASE_PRODUCTS"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--first-panel-only", action="store_true",
                        help="Measure just the first offscreen layout in 20 fresh processes per version.")
    args = parser.parse_args()
    env = dict(os.environ, TZ="UTC", SWIFT_DETERMINISTIC_HASHING="1", LLVM_PROFILE_FILE="/dev/null")
    probes = ("Panel",) if args.first_panel_only else PROBES
    order = ("before", "after", "after", "before") * 10 if args.first_panel_only else (
        "before", "after", "after", "before", "before", "after")
    results = {side: {name: [] for name in probes} for side in ("before", "after")}
    with TemporaryDirectory(prefix="equinox-bench-") as temp:
        work = Path(temp)
        for side, locations in (("before", args.before), ("after", args.after)):
            root, products = (Path(path).resolve() for path in locations)
            compile_clients(side, root, products, work, probes)
        for side in order:
            for name in probes:
                repeats = 4 if name == "Cache" else 1
                for _ in range(repeats):
                    command = [work / (name + side)]
                    if args.first_panel_only:
                        command.append("--first-layout-only")
                    output = subprocess.check_output(command, env=env, text=True, timeout=90)
                    sample = read_sample(name, output)
                    if name == "Core" and sample["checksum"] != 5000:
                        raise ValueError("Unexpected focus or indicator result")
                    results[side][name].append(sample)
    args.output.write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
