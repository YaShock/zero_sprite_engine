#!/usr/bin/env python3
"""Benchmarks the demos with the engine's profiler and summarizes the reports.

    python3 src/tools/benchmark.py run <label> [--demos breakout galcon] [--backend vulkan]
    python3 src/tools/benchmark.py summary <label>... [--against <label>...]
    python3 src/tools/benchmark.py show <report.json>

`run` profiles every demo for 20 s (ZSE_PROFILE_SECONDS) with the profiler's warm-up turned off,
so that each report covers the whole run, startup included. Reports go to
profiles/bench/<label>/<demo>.json, each demo's printed output to <demo>.log. On Linux the demos
run on a virtual X display (xvfb-run, through `nix shell` if it isn't installed) and outside a
Nix shell they run inside `nix develop`; elsewhere they run directly in a window. Each demo's
results are printed as they come in, and at the end the summary of the run, in the form
CHANGELOG.md uses.

`summary` averages runs (several labels; the worst frame is the worst of any run, hitches are
added up) per backend into CHANGELOG.md's tables. With --against, the stress test's table shows
the other runs' figures in parentheses, and a table compares old -> new per demo.

To measure an older commit, check it out with `git worktree` and pass --root <worktree>: its demos
run there and their reports are collected here. Commits from before the JSON reports wrote text
reports to <root>/profiles/*.txt; `run` collects those as <demo>.txt and every command reads them.

Standard library only, so it runs wherever Python 3.8+ does.
"""

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
BENCH = REPO / "profiles" / "bench"

# In the order they run; the stress test is not a game and gets its own table.
DEMOS = ["breakout", "tower_defense", "galcon", "stress", "algo_game", "light_room", "town"]
NAMES = {
    "breakout": "Breakout",
    "tower_defense": "Tower defense",
    "galcon": "Galcon",
    "stress": "Stress test",
    "algo_game": "AlgoGame",
    "light_room": "Light Room",
    "town": "Town",
}
BACKEND_NAMES = {"opengl": "OpenGL", "vulkan": "Vulkan"}
ATTEMPTS = 3  # Xvfb is sometimes not ready in time; raylib then exits at once without a report


# Reports ------------------------------------------------------------------------------------


def load_report(path):
    """Reads a JSON report, or a text report of an older commit, into one form."""
    path = Path(path)
    if path.suffix == ".txt":
        r = parse_text_report(path.read_text())
    else:
        d = json.loads(path.read_text())
        f = d["frame_ms"]
        sh = d["shaders"]
        r = {
            "title": d["title"],
            "gpu": d["gpu"],
            "backend": d["backend"],
            "window": d["window"],
            "duration": d["duration_s"],
            "frames": d["frames"],
            "fps": f["fps"],
            "average": f["average"],
            "median": f["median"],
            "p90": f["p90"],
            "p99": f["p99"],
            "max": f["max"],
            "low_fps": f["low_1pct_fps"],
            "hitches": f["hitches"],
            "verdict": d["verdict"],
            "gpu_ms": d["gpu_ms"],
            "draws": d["draws"],
            "cpu": d["cpu_percent"],
            "rss_peak": d["memory"]["rss_peak_mb"],
            "allocations": d["memory"]["allocations_per_frame"],
            "entities": d["entities"]["peak"],
            "startup": sh["startup_ms"],
            "manifest": sh["manifest"]["count"],
            "manifest_ms": sh["manifest"]["ms"],
            "manifest_used": sh["manifest"]["used"],
            "materials": sh["materials"],
            "compiled": sh["compiled"],
            "compile_ms": sh["compile_ms"],
            "late": sh["late"],
            "zones": d["zones"],
            "looks": d["looks"],
            "stages": d.get("game", {}).get("stress_stages", []),
        }
    if not r["stages"]:
        r["stages"] = parse_stress_log(path.with_suffix(".log"))
    meta = path.parent / "run.json"
    if r["backend"] is None:
        r["backend"] = json.loads(meta.read_text()).get("backend") if meta.exists() else "opengl"
    return r


def parse_text_report(t):
    def num(pattern, default=0.0):
        m = re.search(pattern, t, re.M)
        return float(m[1]) if m else default

    r = {
        "title": re.search(r"profile: (.*)", t)[1],
        "gpu": num_str(r"^GPU: (.*?)\s{2,}window", t),
        "backend": None,  # text reports don't say; see load_report
        "window": [int(v) for v in re.search(r"window (\d+)x(\d+)", t).groups()],
        "duration": num(r"Duration ([\d.]+) s"),
        "frames": int(num(r", (\d+) frames")),
        "fps": num(r"average [\d.]+ \(([\d.]+) FPS\)"),
        "average": num(r"average ([\d.]+) \("),
        "median": num(r"median ([\d.]+)"),
        "p90": num(r"p90 ([\d.]+)"),
        "p99": num(r"p99 ([\d.]+)"),
        "max": num(r"p99\.9 [\d.]+\s+max ([\d.]+)"),
        "low_fps": num(r"1% low ([\d.]+) FPS"),
        "hitches": int(num(r"hitches \(> 2x median\): (\d+)")),
        "verdict": num_str(r"^  ((?:Headroom|[A-Z][a-z]+-bound).*)$", t),
        "gpu_ms": num(r"GPU BY LOOK \(([\d.]+) ms/frame"),
        "cpu": num(r"CPU usage (\d+)%"),
        "rss_peak": num(r"peak ([\d.]+) MB"),
        "allocations": num(r"heap allocations ([\d.]+) per frame"),
        "entities": int(num(r"entities now \d+, peak (\d+)")),
        "startup": num(r"startup \(init to first frame\) (\d+) ms"),
        "manifest": int(num(r"(\d+) shaders compiled ahead")),
        "manifest_ms": num(r"from the shader manifest in (\d+) ms"),
        "manifest_used": int(num(r"ms, (\d+) of them used")),
        "materials": int(num(r"(\d+) materials made")),
        "compiled": int(num(r"(\d+) distinct shaders compiled")),
        "compile_ms": num(r"distinct shaders compiled in (\d+) ms"),
        "late": [],
        "stages": [],
    }
    # CPU zones: indented two spaces per level under the root
    zones, stack = [], []
    section = t.split("CPU ZONES", 1)[1].split("\n\n", 1)[0].splitlines()[1:]
    for line in section:
        m = re.match(r"^( +)(.+?)\s{2,}([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)$", line)
        if not m:
            continue
        depth = len(m[1]) // 2 - 1
        z = {
            "name": m[2],
            "avg_ms": float(m[3]),
            "peak_ms": float(m[4]),
            "calls": float(m[5]),
            "frame_share": float(m[6]) / 100,
            "children": [],
        }
        del stack[depth:]
        (stack[-1]["children"] if stack else zones).append(z)
        stack.append(z)
    r["zones"] = zones
    looks, draws = [], 0.0
    if "GPU BY LOOK" in t:
        for line in t.split("GPU BY LOOK", 1)[1].split("\n\n", 1)[0].splitlines()[2:]:
            m = re.match(r"^\s+(\S+) \((.*?)\)\s+([\d.]+)\s+([\d.]+)%\s+([\d.]+)\s+([\d.]+)", line)
            if m:
                looks.append(
                    {
                        "look": m[1],
                        "created": m[2],
                        "ms": float(m[3]),
                        "share": float(m[4]) / 100,
                        "draws": float(m[5]),
                        "megapixels": float(m[6]),
                    }
                )
                draws += float(m[5])
    r["looks"], r["draws"] = looks, draws
    return r


def num_str(pattern, t):
    m = re.search(pattern, t, re.M)
    return m[1].strip() if m else ""


def parse_stress_log(path):
    """The stress test's stages as it printed them (commits before the JSON reports)."""
    if not path.exists():
        return []
    stages = []
    pattern = (
        r"stress: stage (\d+)/\d+ (.+?)\s+(\d+) entities\s+setup\s+([\d.]+) ms\s+"
        r"frame avg\s+([\d.]+) ms\s+p99\s+([\d.]+) ms\s+\((\d+) frames\)"
    )
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(pattern, line)
        if m:
            stages.append(
                {
                    "stage": int(m[1]),
                    "name": m[2],
                    "entities": int(m[3]),
                    "setup_ms": float(m[4]),
                    "frame_avg_ms": float(m[5]),
                    "frame_p99_ms": float(m[6]),
                    "frames": int(m[7]),
                }
            )
    return stages


def zone_ms(r, name):
    """A top-level zone's average ms per frame, or None."""
    for z in r["zones"]:
        if z["name"] == name:
            return z["avg_ms"]
    return None


def look_totals(r):
    """GPU ms per frame by look name (a look built in several places is one name)."""
    totals = {}
    for look in r["looks"]:
        totals[look["look"]] = totals.get(look["look"], 0.0) + look["ms"]
    return totals


# Printing one report ------------------------------------------------------------------------


def tree_lines(r):
    """The CPU zones as a tree under "frame": (prefix + name, zone) pairs."""
    root = {
        "name": "frame",
        "avg_ms": r["average"],
        "peak_ms": r["max"],
        "calls": 1.0,
        "children": r["zones"],
    }
    lines = [("frame", root)]

    def visit(zones, prefix):
        for i, z in enumerate(zones):
            last = i == len(zones) - 1
            lines.append((prefix + ("└── " if last else "├── ") + z["name"], z))
            visit(z["children"], prefix + ("    " if last else "│   "))

    visit(r["zones"], "")
    return lines


def print_report(r, looks=8):
    title = f"{r['title']} ({BACKEND_NAMES.get(r['backend'], r['backend'])}, {r['gpu']}"
    print(f"{title}, {r['window'][0]}x{r['window'][1]}, {r['duration']:.1f} s, {r['frames']} frames)")
    print(
        f"  {r['fps']:.1f} FPS (1% low {r['low_fps']:.1f}); frame ms median {r['median']:.2f}, "
        f"p90 {r['p90']:.2f}, p99 {r['p99']:.2f}, worst {r['max']:.2f}; "
        f"{r['hitches']} hitch{'' if r['hitches'] == 1 else 'es'}"
    )
    print(
        f"  GPU {r['gpu_ms']:.2f} ms/frame in {r['draws']:.0f} draw calls; CPU {r['cpu']:.0f}%; "
        f"startup {r['startup']:.0f} ms; {shader_text([r])} shaders compiled"
    )
    if r["verdict"]:
        print(f"  {r['verdict']}")
    print()
    lines = tree_lines(r)
    width = max(len(text) for text, _ in lines) + 2
    print(f"{'CPU zone':<{width}}{'avg ms':>8}{'peak ms':>9}{'calls':>8}")
    for text, z in lines:
        print(f"{text:<{width}}{z['avg_ms']:8.3f}{z['peak_ms']:9.2f}{z['calls']:8.1f}")
    if r["looks"] and looks > 0:
        print()
        rows = sorted(r["looks"], key=lambda look: -look["ms"])[:looks]
        width = max(len(f"{look['look']} ({look['created']})") for look in rows) + 2
        print(f"{'GPU by look':<{width}}{'ms':>7}{'share':>8}{'draws':>8}")
        for look in rows:
            name = f"{look['look']} ({look['created']})"
            print(f"{name:<{width}}{look['ms']:7.3f}{look['share'] * 100:7.1f}%{look['draws']:8.1f}")
    if r["late"]:
        print()
        print("Compiled during play:")
        for late in r["late"]:
            print(f"  {late['label']} ({late['ms']:.0f} ms)")
    if r["stages"]:
        print()
        print(f"{'Stage':<24}{'entities':>9}{'setup ms':>10}{'avg ms':>9}{'p99 ms':>9}{'frames':>8}")
        for s in r["stages"]:
            name = f"{s['stage']}. {s['name']}"
            print(
                f"{name:<24}{s['entities']:9d}{s['setup_ms']:10.1f}"
                f"{s['frame_avg_ms']:9.2f}{s['frame_p99_ms']:9.2f}{s['frames']:8d}"
            )


# Summaries in CHANGELOG.md's form -----------------------------------------------------------


def mean(values):
    values = [v for v in values if v is not None]
    return sum(values) / len(values) if values else None


def spread(values, form):
    """"a" if every value formats the same, otherwise "min–max"."""
    texts = sorted(set(values))
    if len(texts) == 1:
        return form.format(texts[0])
    return form.format(min(values)) + "–" + form.format(max(values))


def shader_text(runs):
    compiled = spread([r["compiled"] for r in runs], "{}")
    manifest = spread([r["manifest"] for r in runs], "{}")
    ms = spread([round(r["manifest_ms"]) for r in runs], "{}")
    if all(r["manifest"] == 0 for r in runs):
        return compiled
    return f"{compiled} ({manifest} from manifest in {ms} ms)"


def collect(labels):
    """{backend: {demo: [report, ...]}} for the runs under the given labels."""
    found = {}
    for label in labels:
        folder = Path(label) if Path(label).is_dir() else BENCH / label
        if not folder.is_dir():
            sys.exit(f"benchmark: no runs under {folder}")
        for demo in DEMOS:
            for suffix in (".json", ".txt"):
                path = folder / (demo + suffix)
                if path.exists():
                    r = load_report(path)
                    found.setdefault(r["backend"], {}).setdefault(demo, []).append(r)
                    break
    return found


def run_names(labels):
    return ", ".join(Path(label).name for label in labels)


def games_table(by_demo):
    out = [
        "| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |",
        "|---|---|---|---|---|---|---|---|",
    ]
    for demo in DEMOS:
        runs = by_demo.get(demo)
        if demo == "stress" or not runs:
            continue
        out.append(
            f"| {NAMES[demo]} | {mean(r['fps'] for r in runs):.1f} | "
            f"{mean(r['median'] for r in runs):.2f} / {mean(r['p99'] for r in runs):.2f} / "
            f"{max(r['max'] for r in runs):.2f} | {sum(r['hitches'] for r in runs)} | "
            f"{mean(r['gpu_ms'] for r in runs):.2f} | {mean(r['cpu'] for r in runs):.0f}% | "
            f"{mean(r['startup'] for r in runs):.0f} | {shader_text(runs)} |"
        )
    return out


def top_looks(by_demo):
    parts = []
    for demo in DEMOS:
        runs = by_demo.get(demo)
        if demo == "stress" or not runs:
            continue
        totals = {}
        for r in runs:
            for name, ms in look_totals(r).items():
                totals[name] = totals.get(name, 0.0) + ms / len(runs)
        top = sorted(totals.items(), key=lambda kv: -kv[1])[:3]
        # Two looks, and a third when it is a real part of the frame too
        top = [kv for i, kv in enumerate(top) if i < 2 or kv[1] >= 0.2]
        if top:
            parts.append(f"{NAMES[demo]}: " + ", ".join(f"`{n}` {ms:.2f} ms" for n, ms in top))
    return "; ".join(parts)


def stage_means(runs):
    """Per stage number: the stage's figures averaged over the runs."""
    stages = {}
    for r in runs:
        for s in r["stages"]:
            stages.setdefault(s["stage"], []).append(s)
    result = {}
    for number, rows in sorted(stages.items()):
        result[number] = {
            "name": rows[0]["name"],
            "entities": rows[0]["entities"],
            "setup_ms": mean(s["setup_ms"] for s in rows),
            "avg": mean(s["frame_avg_ms"] for s in rows),
            "p99": mean(s["frame_p99_ms"] for s in rows),
        }
    return result


def stress_section(found, old, labels, against):
    backends = [b for b in ("opengl", "vulkan") if found.get(b, {}).get("stress")]
    backends += [b for b in found if b not in backends and found[b].get("stress")]
    if not backends:
        return []
    main = backends[0]
    new_stages = {b: stage_means(found[b]["stress"]) for b in backends}
    old_stages = {b: stage_means(old.get(b, {}).get("stress", [])) for b in backends}
    count = len(found[main]["stress"])
    words = {1: "one", 2: "two", 3: "three", 4: "four", 5: "five"}
    runs = "one run" if count == 1 else f"the average of {words.get(count, count)} runs"
    heading = f"Stress test, {runs}"
    if against:
        heading += f" ({run_names(against)} in parentheses)"
    if len(backends) == 1 and main != "opengl":
        heading += f", {BACKEND_NAMES.get(main, main)}"
    out = [heading + ":", ""]

    def pair(new, old_value):
        text = f"{new:.1f}"
        return text + (f" ({old_value:.1f})" if old_value is not None else "")

    header = "| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |"
    rule = "|---|---|---|---|---|"
    for b in backends[1:]:
        header += f" {BACKEND_NAMES.get(b, b)} avg / p99 ms |"
        rule += "---|"
    out += [header, rule]
    for number, s in new_stages[main].items():
        o = old_stages[main].get(number)
        setup = "0" if round(s["setup_ms"], 1) == 0 else f"{s['setup_ms']:.1f}"
        row = (
            f"| {number}. {s['name']} | {s['entities']:,} | {setup} | "
            f"{pair(s['avg'], o and o['avg'])} | {pair(s['p99'], o and o['p99'])} |"
        )
        for b in backends[1:]:
            v = new_stages[b].get(number)
            ov = old_stages[b].get(number)
            if v is None:
                row += " |"
                continue
            row += f" {v['avg']:.1f} / {v['p99']:.1f}"
            row += f" ({ov['avg']:.1f} / {ov['p99']:.1f}) |" if ov else " |"
        out.append(row)

    def change(values_new, values_old, form):
        new = form.format(mean(values_new))
        if values_old:
            old_text = form.format(mean(values_old))
            return new if old_text == new else f"{old_text} → {new}"
        return new

    draws, gpu = [], []
    for b in backends:
        new_runs, old_runs = found[b]["stress"], old.get(b, {}).get("stress", [])
        name = BACKEND_NAMES.get(b, b)
        draws.append(
            change([r["draws"] for r in new_runs], [r["draws"] for r in old_runs], "{:,.0f}")
            + f" on {name}"
        )
        gpu.append(
            change([r["gpu_ms"] for r in new_runs], [r["gpu_ms"] for r in old_runs], "{:.2f}")
            + f" ms on {name}"
        )
    out += [
        "",
        f"Over the whole run: draw calls per frame {', '.join(draws)}; GPU {', '.join(gpu)}.",
    ]
    return out


def comparison(found, old):
    out = []
    for backend in found:
        rows = []
        for demo in DEMOS:
            new_runs = found[backend].get(demo)
            old_runs = old.get(backend, {}).get(demo)
            if not new_runs or not old_runs:
                continue

            def cell(get, form):
                a = mean(get(r) for r in old_runs)
                b = mean(get(r) for r in new_runs)
                if a is None or b is None:
                    return ""
                text = f"{form.format(a)} → {form.format(b)}"
                if a > 0 and abs(b - a) / a >= 0.005:
                    text += f" ({(b - a) / a * 100:+.0f}%)"
                return text

            rows.append(
                f"| {NAMES[demo]} | {cell(lambda r: r['fps'], '{:.1f}')} | "
                f"{cell(lambda r: r['gpu_ms'], '{:.2f}')} | "
                f"{cell(lambda r: zone_ms(r, 'update'), '{:.3f}')} | "
                f"{cell(lambda r: zone_ms(r, 'render'), '{:.3f}')} | "
                f"{cell(lambda r: zone_ms(r, 'present'), '{:.2f}')} | "
                f"{cell(lambda r: r['startup'], '{:.0f}')} |"
            )
        if rows:
            out += [
                f"{BACKEND_NAMES.get(backend, backend)}, old → new:",
                "",
                "| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |",
                "|---|---|---|---|---|---|---|",
                *rows,
                "",
            ]
    return out


def summary(labels, against=()):
    found = collect(labels)
    old = collect(against) if against else {}
    if len(found) == 1 and len(old) == 1 and found.keys() != old.keys():
        # One backend against another (e.g. a commit that still had OpenGL): compare them
        old = {next(iter(found)): next(iter(old.values()))}
    out = []
    backends = sorted(found, key=lambda b: (b != "opengl", b))
    found = {b: found[b] for b in backends}
    for backend in backends:
        if any(demo != "stress" for demo in found[backend]):
            out += [f"{BACKEND_NAMES.get(backend, backend)}:", "", *games_table(found[backend]), ""]
    looks = top_looks(found[backends[0]]) if backends else ""
    if looks:
        name = BACKEND_NAMES.get(backends[0], backends[0])
        out += [f"Most expensive looks (GPU ms/frame, {name}): {looks}.", ""]
    stress = stress_section(found, old, labels, against)
    if stress:
        out += stress + [""]
    if against:
        out += comparison(found, old)
    print("\n".join(out).rstrip())


# Running ------------------------------------------------------------------------------------


def run(args):
    out = BENCH / args.label
    out.mkdir(parents=True, exist_ok=True)
    root = Path(args.root).resolve() if args.root else REPO
    headless = args.display == "headless" or (args.display == "auto" and platform.system() == "Linux")

    command = ["odin", "run"]
    if not os.environ.get("IN_NIX_SHELL") and (root / "flake.nix").exists() and shutil.which("nix"):
        command = ["nix", "develop", "-c"] + command
    if headless:
        xvfb = ["xvfb-run", "-a", "-s", f"-screen 0 {args.screen}"]
        if not shutil.which("xvfb-run"):
            xvfb = ["nix", "shell", "nixpkgs#xvfb-run", "-c"] + xvfb
        command = xvfb + command

    commit = subprocess.run(
        ["git", "-C", str(root), "describe", "--always", "--dirty"], capture_output=True, text=True
    ).stdout.strip()
    meta = {
        "label": args.label,
        "backend": args.backend or "opengl",
        "commit": commit,
        "root": str(root),
        "seconds": args.seconds,
        "date": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "headless": headless,
    }
    (out / "run.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(f"benchmark {args.label}: {commit} in {root}, {meta['backend']}, {args.seconds} s per demo")

    env = dict(os.environ)
    env.update(
        ZSE_PROFILE_SECONDS=str(args.seconds),
        ZSE_PROFILE_WARMUP="0",
    )
    if args.backend:
        env["ZSE_BACKEND"] = args.backend
    if headless:
        env.pop("WAYLAND_DISPLAY", None)

    for demo in args.demos:
        if not (root / "src" / "demos" / demo).is_dir():
            print(f"{demo}: not in {root}, skipped")
            continue
        report = out / f"{demo}.json"
        legacy = out / f"{demo}.txt"
        for stale in (report, legacy):
            stale.unlink(missing_ok=True)
        env["ZSE_PROFILE_REPORT"] = str(report)
        path = None
        for attempt in range(1, ATTEMPTS + 1):
            started = time.time()
            with open(out / f"{demo}.log", "w") as log:
                subprocess.run(
                    command + [f"src/demos/{demo}"],
                    cwd=root,
                    env=env,
                    stdout=log,
                    stderr=subprocess.STDOUT,
                    timeout=args.seconds + 900,
                )
            if report.exists():
                path = report
                break
            # A commit from before the JSON reports writes profiles/<title>-<date>.txt
            texts = [p for p in (root / "profiles").glob("*.txt") if p.stat().st_mtime >= started]
            if texts:
                shutil.copy(max(texts, key=lambda p: p.stat().st_mtime), legacy)
                path = legacy
                break
            print(f"{demo}: no report on attempt {attempt}" + (", retrying" if attempt < ATTEMPTS else ""))
        if path:
            print()
            print(f"== {demo}")
            print_report(load_report(path), looks=5)
    print()
    print(f"== summary of {args.label}")
    print()
    summary([args.label], args.against or ())


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # box drawing on Windows
    except AttributeError:
        pass
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("run", help="profile the demos into profiles/bench/<label>/")
    p.add_argument("label")
    p.add_argument("--demos", nargs="+", default=DEMOS, choices=DEMOS, metavar="DEMO")
    p.add_argument("--seconds", type=float, default=20)
    p.add_argument("--backend", choices=["opengl", "vulkan"], help="ZSE_BACKEND (default opengl)")
    p.add_argument("--root", help="the checkout to run (a git worktree of another commit)")
    p.add_argument("--display", choices=["auto", "headless", "window"], default="auto")
    p.add_argument("--screen", default="1600x900x24", help="the virtual display's size")
    p.add_argument("--against", nargs="+", help="labels to compare the summary with")

    p = sub.add_parser("summary", help="the runs' results as CHANGELOG.md tables")
    p.add_argument("labels", nargs="+", help="labels under profiles/bench/, or folders")
    p.add_argument("--against", nargs="+", default=(), help="labels of the version to compare with")

    p = sub.add_parser("show", help="print one report, with its CPU zones as a tree")
    p.add_argument("report")

    args = parser.parse_args()
    if args.command == "run":
        args.seconds = int(args.seconds) if args.seconds == int(args.seconds) else args.seconds
        run(args)
    elif args.command == "summary":
        summary(args.labels, args.against)
    else:
        print_report(load_report(args.report))


if __name__ == "__main__":
    main()
