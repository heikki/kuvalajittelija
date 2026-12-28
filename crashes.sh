#!/bin/zsh
# Shows the crash reports of macOS for Kuvalajittelija that are not marked as handled. It reads no other reports.
# The exit code is 1 when there are some, and 0 when there are none.
#   ./crashes.sh                  Shows the unhandled ones.
#   ./crashes.sh --since <time>   Only those after a time, in seconds since 1970.
#   ./crashes.sh --handled <name> Marks one as handled.
# macOS writes a report some seconds after the crash.
cd "${0:A:h}"
exec python3 -I - "$@" <<'PY'
import datetime, json, pathlib, subprocess, sys

apps = ("Kuvalajittelija",)
symbols, marks = pathlib.Path("build/dSYM"), pathlib.Path("build/handled-crashes.txt")
handled = set(marks.read_text().split()) if marks.exists() else set()
folder = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
reports = sorted((p for a in apps for p in folder.glob(a + "-*.ips")), key=lambda p: p.stat().st_mtime)
args = sys.argv[1:]

def run(*command): return subprocess.run(command, capture_output=True, text=True).stdout.strip()

def frames(body):
    """The first frames of the crashed thread and all frames of our own code."""
    images = body.get("usedImages", [])
    thread = next((t for t in body.get("threads", []) if t.get("triggered")), {"frames": []})
    count = 0
    for f in thread["frames"]:
        image = images[f["imageIndex"]]
        name, symbol, own = image.get("name", "?"), f.get("symbol", ""), image.get("name") in apps
        if symbol in ("__pthread_kill", "pthread_kill", "abort"): continue
        count += 1
        if count > 12 and not own: continue
        if own:
            binary = next((symbols / (image["uuid"].upper() + ".dSYM")).glob("Contents/Resources/DWARF/*"), None)
            if binary: symbol = run("atos", "-o", str(binary), "-arch", "arm64", "-l", hex(image["base"]), hex(image["base"] + f["imageOffset"])) or symbol
        if symbol.startswith("$s"): symbol = run("xcrun", "swift-demangle", "-compact", symbol)
        print(">" if own else " ", f"{name}: {symbol or hex(f['imageOffset'])}"[:220])

if args[:1] == ["--handled"] and len(args) == 2:
    if args[1] not in [p.name for p in reports]: sys.exit("Not found: " + args[1])
    marks.parent.mkdir(exist_ok=True)
    marks.write_text("\n".join(sorted(handled | {args[1]})) + "\n")
    sys.exit(0)
since = 0.0
if args[:1] == ["--since"] and len(args) == 2: since = float(args[1])
elif args: sys.exit("Usage: crashes.sh [--since <seconds> | --handled <name>]")

new = [p for p in reports if p.name not in handled and p.stat().st_mtime >= since]
for path in new:
    body = json.loads(path.read_text().partition("\n")[2])
    e, t = body.get("exception", {}), body.get("termination", {})
    print(f"== {path.name}")
    print("Time:", datetime.datetime.fromtimestamp(path.stat().st_mtime).strftime("%d.%m.%Y %H.%M.%S"))
    print("Exception:", e.get("type", "?"), e.get("signal", ""), "/", t.get("indicator", ""), " ".join(t.get("reasons", [])))
    for texts in body.get("asi", {}).values(): print("Message:", " ".join(texts))
    print("Stack (> own code):")
    frames(body)
print(f"Unhandled crashes: {len(new)}")
sys.exit(1 if new else 0)
PY
