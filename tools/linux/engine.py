#!/usr/bin/env python3
"""MrBouza fork: takes an ObeliskCore (Wine Linux engine) built by build-obelisk-core.yml for the next ./bcd-linux build:
engine.py <artifact> <folder>. <artifact> is the run's ObeliskCore-<commit> download (.zip as GitHub gives it) or the
ObeliskCore.framework.zip inside it. The engine's SHA-256 is checked against the run's SHA256 file when the download has
one. Without this the IPA keeps the engine of the run the parts came from."""
import hashlib
import io
import pathlib
import shutil
import sys
import zipfile

artifact, folder = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
if not (folder / "base.ipa").is_file():
    sys.exit("Run ./bcd-linux parts <kit> <ipa> first: the engine goes into those parts")

outer = zipfile.ZipFile(artifact)
names = outer.namelist()
want = None
if "ObeliskCore.framework.zip" in names:
    inner = zipfile.ZipFile(io.BytesIO(outer.read("ObeliskCore.framework.zip")))
    if "SHA256" in names:
        want = outer.read("SHA256").decode().split()[0].lower()
else:
    inner = outer
binary = "ObeliskCore.framework/ObeliskCore"
if binary not in inner.namelist():
    sys.exit(f"{artifact.name} holds no {binary}: give the ObeliskCore-<commit> download of a build-obelisk-core.yml run")
data = inner.read(binary)
got = hashlib.sha256(data).hexdigest()
if want and got != want:
    sys.exit(f"The engine's SHA-256 is {got}, the run says {want}: download it again")
if data[:4] != b"\xcf\xfa\xed\xfe":
    sys.exit("ObeliskCore is not a 64-bit Mach-O file")
target = folder / "engine"
shutil.rmtree(target, ignore_errors=True)
target.mkdir()
for name in inner.namelist():
    if not name.startswith("ObeliskCore.framework/") or name.endswith("/") or "/_CodeSignature/" in name or ".." in name.split("/"):
        continue
    path = target / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(inner.read(name))
(target / "SHA256").write_text(got + "\n")
marks = [m for m in (b"spilled a live source", b"NoExec report: block at", b"OBH_SLOT_POOL_MB", b"OBH_GAME_EXE") if m in data]
print(f"Engine ready: ObeliskCore {got[:16]}{' (checked against the run)' if want else ' (the download has no SHA256 file: not checked)'}")
print("  has: " + (", ".join(m.decode() for m in marks) or "none of our engine changes"))
