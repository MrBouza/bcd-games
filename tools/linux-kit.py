#!/usr/bin/env python3
"""MrBouza fork: packs what the app links and includes but the repository doesn't hold, so the app itself can be built
on Linux (the heavy parts - Wine, FEX, DXMT with LLVM, GnuTLS, FFmpeg - stay GitHub's job). Run after "Archive".

    tools/linux-kit.py <output folder> <archive.log>

Writes bcd-linux-kit.tar.zst: the linked archives, files under app/ the build made or changed (resource folders are
left out: they are in the IPA), every header the compiled files read from outside app/, and the xcodebuild log."""
import pathlib
import re
import shutil
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
out, log = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
project = (root / "app/Madeira.xcodeproj/project.pbxproj").read_text()
wanted = set()

# 1. Archives
for name in re.findall(r'isa = PBXFileReference; lastKnownFileType = archive\.ar;[^}]*?path = "?([^";]+\.a)"?;', project):
    for base in ("app/Madeira", "app"):
        path = (root / base / name).resolve()
        if path.is_file():
            wanted.add(path)
            break
    else:
        print(f"archive not found (unused?): {name}")

# 2. Files under app/ that the build made or changed, small ones only
resources = ("windows", "vcruntime", "/nls/", "/gl/", "/compat/", "/vulkan/", "/d3d12/", "fonts-ja", "soundfont", "/licenses/")
listed = subprocess.run(["git", "ls-files", "-m", "-o", "app"], cwd=root, capture_output=True, text=True, check=True).stdout
for name in listed.splitlines():
    path = root / name
    if path.is_file() and not any(part in name for part in resources) and path.stat().st_size < 20 << 20:
        wanted.add(path.resolve())

# 3. Headers from outside app/, from the compiler's own dependency files
derived = pathlib.Path.home() / "Library/Developer/Xcode/DerivedData"
for dep in derived.glob("Madeira-*/**/*.d"):
    text = dep.read_text(errors="replace").replace("\\\n", " ").replace("\\ ", "\0")
    for word in text.split():
        path = pathlib.Path(word.replace("\0", " "))
        if path.is_absolute() and path.is_file() and root in path.resolve().parents and "build-out" not in path.parts:
            if not path.resolve().is_relative_to(root / "app") and path.suffix in (".h", ".hpp", ".inl", ".inc", ".def", ".modulemap"):
                wanted.add(path.resolve())

stage = out / "kit"
shutil.rmtree(stage, ignore_errors=True)
for path in sorted(wanted):
    target = stage / path.relative_to(root)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, target)
shutil.copy2(log, stage / "archive.log")
(stage / "COMMIT").write_text(subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, capture_output=True, text=True).stdout)
archives = sum(1 for p in wanted if p.suffix == ".a")
print(f"{len(wanted)} files, {archives} archives, {sum(p.stat().st_size for p in wanted) >> 20} MB")
kit = out / "bcd-linux-kit.tar.zst"
subprocess.run(f"tar -cf - -C '{stage}' . | zstd -T0 -10 -q -f -o '{kit}'", shell=True, check=True)
print(f"{kit}: {kit.stat().st_size >> 20} MB")

# What the Linux build has to match, for the run's log
app = root / "build-out/Madeira.xcarchive/Products/Applications/Madeira.app"


def show(title, command, limit=60000):
    print(f"::group::{title}")
    text = subprocess.run(command, shell=True, cwd=root, capture_output=True, text=True, errors="replace").stdout
    print(text[:limit])
    print("::endgroup::")


show("app: top level", f"ls -la '{app}' '{app}/PlugIns' '{app}/Extensions' '{app}/Frameworks'")
for program in ["Madeira", *sorted(str(p.relative_to(app)) for p in app.glob("*/*.appex/*") if p.is_file() and not p.suffix), "Madeira.debug.dylib"]:
    if (app / program).is_file():
        show(f"load commands: {program}", f"otool -l '{app / program}' | grep -E 'cmd LC_(LOAD|LAZY|RPATH|BUILD|MAIN|REEXPORT)|^ +(name|path|minos|sdk) '")
        show(f"size: {program}", f"ls -la '{app / program}'; nm -gU '{app / program}' | wc -l")
lines = log.read_text(errors="replace").splitlines()
seen = {}
for line in lines:
    kind = None
    if "/clang" in line and " -o " in line and (" -filelist " in line or " -dynamiclib " in line):
        kind = "link"
    elif "/clang" in line and " -c " in line:
        kind = "C " + line.split(" -c ")[1].split(" ")[0].rsplit(".", 1)[-1]
    elif "swiftc" in line and "-module-name" in line:
        kind = "swiftc"
    if kind:
        target = next((t for t in ("MadeiraJITHelper", "MadeiraMemoryHost") if t + ".build" in line), "Madeira")
        seen.setdefault((target, kind), line.strip())
for (target, kind), line in sorted(seen.items()):
    print(f"::group::command: {target}, {kind}")
    print(line.replace(str(root), "$ROOT")[:24000])
    print("::endgroup::")
show("files kept from app/", f"cd '{stage}' && find . -type f ! -name '*.h' | xargs ls -la | awk '{{print $5, $9}}'")
