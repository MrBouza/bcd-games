#!/usr/bin/env python3
"""Unpacks the kit and the IPA from a GitHub run: parts.py <kit> <ipa> <folder>. Needs only tar with zstd."""
import pathlib
import shutil
import subprocess
import sys
import zipfile

kit, ipa, folder = (pathlib.Path(a) for a in sys.argv[1:4])
shutil.rmtree(folder, ignore_errors=True)
(folder / "kit").mkdir(parents=True)


def take(source, suffix, target):
    """The file itself, or the one inside the .zip GitHub wraps it in"""
    if source.name.endswith(suffix):
        shutil.copyfile(source, target)
        return
    with zipfile.ZipFile(source) as archive:
        names = [n for n in archive.namelist() if n.endswith(suffix)]
        if len(names) != 1:
            sys.exit(f"{source.name} holds no {suffix} file")
        with archive.open(names[0]) as data, open(target, "wb") as out:
            shutil.copyfileobj(data, out, 1 << 20)


take(kit, ".tar.zst", folder / "kit.tar.zst")
take(ipa, ".ipa", folder / "base.ipa")
subprocess.run(["tar", "--zstd", "-xf", folder / "kit.tar.zst", "-C", folder / "kit"], check=True)
(folder / "kit.tar.zst").unlink()
print("Ready, from commit", (folder / "kit/COMMIT").read_text().strip()[:10])
