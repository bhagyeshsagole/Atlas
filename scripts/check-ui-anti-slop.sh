#!/bin/sh
# Limit ordinary checks to the new layers and changed lines outside them.
# Reserve the whole active target scan for AS-SWEEP.
set -eu
cd "$(dirname "$0")/.."
exec python3 - "$@" <<'PY'
import argparse
from collections import Counter
from pathlib import Path
import re
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument("--all-active", action="store_true")
parser.add_argument("--self-test", action="store_true")
options = parser.parse_args()

# This expression also works with grep -Ei. Keep punctuation literal.
terms = """
quiet|quietly|elevate|seamless|unlock|supercharge|effortless|reimagine|empower
harness|delve|streamline|frictionless|game-changer|next-gen|thoughtfully|intentional
real work|real clarity|chaos|clarity|noise|signal|not just|craft
Get Started|Learn More|Start Your Journey|Explore
Sparkles|Wand2|sparkles|wand.and.stars|wand.and.sparkles|Zap|bolt.fill
ArrowRight|ChevronRight|arrow.right|arrow.up.right|chevron.right
Instrument Serif|animate-ping|animate-pulse|blur-3xl|bg-clip-text|border-l-2|border-l-4
whileInView|IntersectionObserver|FAF8F5|F5F2EB|0A0A0A|from-indigo-500|via-purple-500
repeatForever|RadialGradient|MeshGradient|rotation3DEffect|backdrop-blur|text-transparent
""".strip().replace("\n", "|").replace(".", r"\.").replace(" ", "[[:space:]]+")
pattern = (r"(^|[^[:alnum:]_])(" + terms + r")([^[:alnum:]_]|$)"
           r"|✨|→|↗|·|•|—|–|\.blur[[:space:]]*\(|\.tracking[[:space:]]*\("
           r"|\.opacity\([[:space:]]*0(\.0+)?[[:space:]]*\)|\.mask\(.*Gradient"
           r"|\.system\([[:space:]]*size:[[:space:]]*[0-9]|TODO\(user\)")
note = "// TODO(user): replace with verified metric"
# A reviewed exception must match one exact source line, path and feature.
# Add entries here only with recorded tracker evidence for the same feature.
exceptions = {}  # (path, stripped line): (F-ID, documented reason)

def grep(lines):
    if not lines:
        return []
    run = subprocess.run(["grep", "-nEi", pattern], input="\n".join(lines)+"\n",
                         capture_output=True, text=True)
    if run.returncode not in (0, 1):
        raise SystemExit(run.stderr)
    return [int(row.split(":", 1)[0])-1 for row in run.stdout.splitlines()]

if options.self_test:
    flagged = ['Text("Get Started")', 'Image(systemName: "arrow.up.right")',
               'Text("a • b")', 'Text("a · b")', 'Text("Fast — easy")',
               ".repeatForever()", "RadialGradient(", 'Text("Learn More")',
               "Instrument Serif", "✨", "Wand2", "blur-3xl", "FAF8F5",
               "ArrowRight", "whileInView", "signal", ".system(size: 15)", note]
    allowed = ['Text("Add a set")', "QuietHours.self", ".font(.headline)",
               ".system(size: titleSize, design: .serif)", "activity.signalStrength"]
    if grep(flagged + allowed) != list(range(len(flagged))):
        raise SystemExit("Unexpected grep matches")
    print(f"UI scan fixtures passed {len(flagged)+len(allowed)}")
    sys.exit(0)

def git(*args):
    return subprocess.check_output(["git", *args], text=True)

def relevant(p):
    if p == "Atlas.xcodeproj/project.pbxproj":
        return True
    if p.startswith(("Atlas/", "AtlasWidgetExtension/", "Atlas.icon/")):
        return p.endswith((".swift", ".xcstrings", ".strings", ".stringsdict", ".plist", ".json"))
    return (p.startswith("supabase/functions/notify-") and p.endswith(".ts")
            or p.startswith("fastlane/metadata/") and p.endswith((".txt", ".md", ".json")))

def updated_rows(path, lines):
    if options.all_active or any(s == "DesignSystem" or s.endswith("V2") for s in path.split("/")):
        return list(enumerate(lines, 1))
    if path not in new_ranges:
        return []
    return [(i+1, lines[i]) for first, length in new_ranges[path]
            for i in range(first-1, first-1+length) if 0 <= i < len(lines)]

paths = {p for p in git("ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0")
         if relevant(p) and Path(p).is_file() and not Path(p).is_symlink()}
if not any("/FeaturesV2/" in path for path in paths):
    raise SystemExit("No feature sources found")
new_ranges = {}
if not options.all_active:
    base = "bb648b86c51b53150dbf138234d369c97f78b90b"
    # Only changes since the owner introduced the contract, never the retiring tree.
    changes = git("-c", "core.quotePath=false", "diff", "--no-ext-diff", "--no-renames",
                  "-U0", base, "--", "Atlas", "AtlasWidgetExtension", "Atlas.icon", "Atlas.xcodeproj/project.pbxproj",
                  "supabase/functions/notify-*", "fastlane/metadata")
    current = None
    for row in changes.splitlines():
        if row.startswith("+++ b/"):
            current = row[6:].rstrip("\t")
        elif current and row.startswith("@@ "):
            span = re.search(r" \+(\d+)(?:,(\d+))? @@", row)
            if span:
                new_ranges.setdefault(current, []).append((int(span[1]), int(span[2] or 1)))
    for path in git("ls-files", "-z", "--others", "--exclude-standard").split("\0"):
        if path in paths:
            new_ranges[path] = [(1, len(Path(path).read_text().splitlines()))]

rows, counts, seen = [], Counter(), set()
for path in sorted(paths):
    if not options.all_active and path not in new_ranges and not re.search(r"/(?:DesignSystem|\w+V2)/", path):
        continue
    data = Path(path).read_bytes()
    if data.startswith(b"bplist"):
        import plistlib
        data = plistlib.dumps(plistlib.loads(data))
    text = data.decode("utf-16" if data.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8")
    for i, line in updated_rows(path, text.splitlines()):
        rows.append((path, i, line))
        counts[path] += 1

failures = 0
dashes = Counter()
for idx in grep([row[2] for row in rows]):
    path, i, line = rows[idx]
    key = path, line.strip()
    if "—" in line:
        dashes[path] += line.count("—")
    if key in exceptions:
        feature, reason = exceptions[key]
        if not re.fullmatch(r"F-\d{3}", feature) or not reason.strip():
            raise SystemExit("Missing feature or reason for review")
        seen.add(key)
        print(f"{path}:{i} reviewed {feature} {reason}")
    elif line.strip() == note and path.endswith((".swift", ".ts")):
        print(f"{path}:{i} metric evidence needed for final report")
    else:
        failures += 1
        print(f"{path}:{i} review required")
for path, n in sorted(dashes.items()):
    print(f"{path} em dashes {n} in {counts[path]} scanned lines")
if options.all_active and set(exceptions) != seen:
    raise SystemExit("Remove stale UI exceptions")
print(f"UI scan {len(counts)} files, {len(rows)} lines, {failures} unresolved. Review copy and renders separately.")
if not rows or failures:
    sys.exit(1)
PY
