#!/usr/bin/env python3
"""MrBouza fork: builds BCD's app (Swift, Objective-C, C) with clang, swiftc and LLD, links it with the archives
GitHub built (the kit), and puts the result into that run's IPA. Runs in the container: use ./bcd-linux build."""
import json
import os
import pathlib
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import time
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import macho_sign  # noqa: E402

repo = pathlib.Path("/src") if pathlib.Path("/src/app").is_dir() else pathlib.Path(__file__).resolve().parents[2]
cache = pathlib.Path(os.environ.get("BCD_LINUX_CACHE", "/cache"))
kit, base, work = cache / "parts/kit", cache / "parts/base.ipa", cache / "work"
tree, objects = work / "tree", work / "obj"
env = os.environ
sdk, platform, resources = env["HINOKI_IOS_SDK"], env["HINOKI_PLATFORM_DIR"], env["HINOKI_SWIFT_RESOURCES"]
clang_bin, swiftc, linker = env["HINOKI_CLANG_BIN"], env["HINOKI_SWIFTC"], env["HINOKI_LD"]
jobs = env.get("JOBS") or str(os.cpu_count())
sdk_version = json.loads(pathlib.Path(sdk, "SDKSettings.json").read_text())["Version"]


def git(*command, check=True):
    return subprocess.run(["git", "-c", "safe.directory=*", "-C", str(repo), *command], capture_output=True, text=True, check=check)


# ---- The sources: the repository's, plus what the GitHub build generated ----
# The app's resources stay out: they come from the IPA
resource_dirs = ["aarch64-windows", "arm64ec-windows", "i386-windows", "x86_64-vcruntime", "nls", "gl", "vulkan", "d3d12",
                 "compat", "fonts-ja", "soundfont", "licenses"]
tree.mkdir(parents=True, exist_ok=True)
objects.mkdir(parents=True, exist_ok=True)
subprocess.run(["rsync", "-a", "--delete", *(f"--exclude=/app/Madeira/{d}" for d in resource_dirs), "--exclude=*.a",
                "--exclude=/kit-applied", f"{repo}/app", f"{tree}/"], check=True)
subprocess.run(["rsync", "-a", "--include=*/", "--include=*.h", "--include=*.inc", "--exclude=*", "--prune-empty-dirs",
                f"{repo}/build", f"{tree}/"], check=True)
kit_commit = (kit / "COMMIT").read_text().strip()
for source in sorted(p for p in kit.rglob("*") if p.is_file()):
    name = source.relative_to(kit)
    target = tree / name
    if name.name in ("COMMIT", "archive.log"):
        continue
    # A file that is also in the repository: the GitHub build changed it. Yours wins if you edited it since
    original = subprocess.run(["git", "-c", "safe.directory=*", "-C", str(repo), "show", f"{kit_commit}:{name}"], capture_output=True)
    if original.returncode == 0 and (repo / name).is_file() and (repo / name).read_bytes() != original.stdout:
        continue
    if target.is_file() and target.read_bytes() == source.read_bytes():
        continue
    target.parent.mkdir(parents=True, exist_ok=True)
    if source.suffix == ".a":
        target.unlink(missing_ok=True)
        target.symlink_to(source)
    else:
        shutil.copy2(source, target)

# ---- The Xcode project ----
project = (tree / "app/Madeira.xcodeproj/project.pbxproj").read_text()
app_dir = tree / "app"


def section(kind):
    match = re.search(rf"/\* Begin {kind} section \*/(.*?)/\* End", project, re.S)
    return match.group(1) if match else ""


def field(text, name):
    match = re.search(rf'\b{name} = ("(?:[^"\\]|\\.)*"|[^;]+);', text)
    return match.group(1).strip('"') if match else None


references, parents, folders = {}, {}, {}
for match in re.finditer(r"^\t\t(\w+) (?:/\*.*?\*/ )?= \{isa = PBXFileReference; (.*?)\};$", section("PBXFileReference"), re.M):
    references[match.group(1)] = match.group(2)
for match in re.finditer(r"^\t\t(\w+) (?:/\*.*?\*/ )?= \{\n(.*?)^\t\t\};$", section("PBXGroup") + section("PBXVariantGroup"), re.S | re.M):
    folders[match.group(1)] = match.group(2)
    children = re.search(r"children = \((.*?)\);", match.group(2), re.S)
    for child in re.findall(r"^\s*(\w+)", children.group(1) if children else "", re.M):
        parents[child] = match.group(1)


def place(identifier):
    text = references.get(identifier) or folders[identifier]
    path, origin = field(text, "path") or "", field(text, "sourceTree")
    if origin == "SOURCE_ROOT" or identifier not in parents:
        return app_dir / path
    return place(parents[identifier]) / path


build_files = {m.group(1): m.group(2) for m in re.finditer(r"^\t\t(\w+) (?:/\*.*?\*/ )?= \{isa = PBXBuildFile; (.*)\};$", section("PBXBuildFile"), re.M)}


def target_parts(name):
    """Sources (path, flags), archives, frameworks and system libraries of a target"""
    body = next(b for b in re.findall(r"= \{\n\t\t\tisa = PBXNativeTarget;(.*?)\n\t\t\};", section("PBXNativeTarget"), re.S) if field(b, "name") == name)
    sources, archives, system = [], [], []
    for phase in re.findall(r"^\s*(\w+) /\* (Sources|Frameworks) \*/", body, re.M):
        text = re.search(rf"^\t\t{phase[0]} /\*.*?\*/ = \{{\n(.*?)^\t\t\}};", project, re.S | re.M).group(1)
        listed = re.search(r"files = \((.*?)\);", text, re.S).group(1)
        for build_file in re.findall(r"^\s*(\w+)", listed, re.M):
            entry = build_files[build_file]
            reference = field(entry, "fileRef").split()[0]
            path = field(references[reference], "path")
            weak = "Weak" in entry
            if phase[1] == "Sources":
                flags = re.search(r'COMPILER_FLAGS = ("(?:[^"\\]|\\.)*"|[^;]+);', entry)
                sources.append((place(reference).resolve(), shlex.split(flags.group(1).strip('"')) if flags else []))
            elif path.endswith(".a"):
                # Some paths in the project only work through Xcode's library search paths: from app/Madeira
                candidates = [pathlib.Path(os.path.normpath(p)) for p in (place(reference), app_dir / "Madeira" / path)]
                archives.append(str(next((p for p in candidates if p.exists()), candidates[-1])))
            elif path.endswith(".framework"):
                system.append(("-weak_framework " if weak else "-framework ") + pathlib.Path(path).stem)
            elif path.endswith(".tbd"):
                system.append("-l" + pathlib.Path(path).stem.removeprefix("lib"))
    return sources, archives, system


# ---- Compiling ----
includes = ["FEX/FEXCore/include", "FEX/FEXHeaderUtils", "FEX/CodeEmitter", "FEX/External/fmt/include", "FEX/External/range-v3/include",
            "FEX/External/unordered_dense/include", "FEX/build-ios", "FEX/build-ios/include", "FEX/build-ios/FEXCore/Source", "FEX"]


def run(command, title):
    started = time.time()
    print(f"== {title}", flush=True)
    result = subprocess.run([str(c) for c in command])
    if result.returncode:
        sys.exit(f"Stopped at: {title}")
    print(f"   {time.time() - started:.0f} s", flush=True)


def compile_c(name, sources, minimum, extra=()):
    """Through ninja, which follows header changes"""
    out = objects / name
    out.mkdir(parents=True, exist_ok=True)
    common = ["-target", f"arm64-apple-ios{minimum}", "-isysroot", sdk, "-O0", "-DDEBUG=1", "-fobjc-arc", "-fstack-protector-strong", "-DOBJC_OLD_DISPATCH_PROTOTYPES=0", "-Wno-everything", *extra]
    quote = lambda items: " ".join(shlex.quote(str(i)) for i in items).replace("$", "$$")  # noqa: E731
    lines = ["rule c", f"  command = {clang_bin}/clang {quote(common)} $flags -MMD -MF $out.d -c $in -o $out",
             "  depfile = $out.d", "  deps = gcc", "  description = $in", ""]
    made = []
    for path, flags in sources:
        # C++ without modules: this clang is stricter than Apple's about what libc++'s modules show (FEX's fmt stops on std::declval)
        standard = ["-std=gnu17", "-fmodules", f"-fmodules-cache-path={work}/modules"] if path.suffix in (".c", ".m") else ["-std=gnu++20"]
        target = out / (str(path.relative_to(tree.resolve())).replace("/", "_") + ".o")
        include = [f"-I{tree / i}" for i in includes]
        lines += [f"build {target}: c {path}", f"  flags = {quote([*standard, *include, *flags])}"]
        made.append(target)
    ninja = out / "build.ninja"
    text = "\n".join(lines) + "\n"
    if not ninja.is_file() or ninja.read_text() != text:
        ninja.write_text(text)
    run(["ninja", "-C", out, "-j", jobs, *env.get("NINJA_ARGS", "").split()], f"{name}: C and Objective-C ({len(sources)} files)")
    return made


def compile_swift(name, sources, minimum, extra=()):
    out = objects / f"{name}-swift"
    out.mkdir(parents=True, exist_ok=True)
    made, output_map = [], {"": {"swift-dependencies": str(out / "module.swiftdeps")}}
    for path, _ in sources:
        stem = out / str(path.relative_to(tree.resolve())).replace("/", "_")
        output_map[str(path)] = {"object": f"{stem}.o", "swift-dependencies": f"{stem}.swiftdeps", "dependencies": f"{stem}.d"}
        made.append(pathlib.Path(f"{stem}.o"))
    map_file, list_file = out / "map.json", out / "sources.rsp"
    map_file.write_text(json.dumps(output_map))
    list_file.write_text("\n".join(f'"{p}"' for p, _ in sources))
    plugins = f"{platform}/Developer/usr/lib/swift/host/plugins#{platform}/Developer/usr/bin/swift-plugin-server"
    defines = ["-DDEBUG"] + (["-DBCD_SDK_IOS27_1"] if sdk_version.startswith("27.") else [])
    run([swiftc, "-target", f"arm64-apple-ios{minimum}", "-sdk", sdk, "-resource-dir", resources, "-external-plugin-path", plugins,
         "-module-cache-path", work / "swift-modules", "-module-name", name, "-swift-version", "5", "-Onone", "-enable-testing", "-enable-bare-slash-regex",
         "-parse-as-library", "-suppress-warnings", "-incremental", "-enable-batch-mode", "-j", jobs, "-output-file-map", map_file,
         "-Xfrontend", "-enable-cross-import-overlays", *defines, *extra, "-c", f"@{list_file}"],
        f"{name}: Swift ({len(sources)} files)")
    return made


def link(name, made, minimum, flags, output):
    response = objects / f"{name}.link"
    response.write_text("\n".join(f'"{o}"' for o in made))
    runtime = shlex.split(env.get("HINOKI_EXTRA_LDFLAGS", ""))
    command = [f"{clang_bin}/clang++", "-target", f"arm64-apple-ios{minimum}", "-isysroot", sdk, "-fuse-ld=lld", f"--ld-path={linker}",
         "-fobjc-arc", "-fobjc-link-runtime", f"-L{sdk}/usr/lib/swift", f"-L{resources}/iphoneos", "-Xlinker", "-rpath", "-Xlinker", "/usr/lib/swift",
         "-Xlinker", "-adhoc_codesign", "-Xlinker", "-dead_strip", "-Xlinker", "-export_dynamic",
         "-Xlinker", "--dead-strip-duplicates", "-Xlinker", "--error-limit=0", f"@{response}", *flags, *runtime, "-o", output]
    print(f"== {name}: linking", flush=True)
    result = subprocess.run([str(c) for c in command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    log = work / f"{name}-link.log"
    log.write_text(result.stdout)
    if result.returncode:
        # One warning per object about frameworks Apple keeps private hides the errors
        lines = [line for line in result.stdout.splitlines() if "warning:" not in line]
        errors = sum("error:" in line for line in lines)
        print("\n".join(lines[:60]))
        sys.exit(f"Stopped at: {name}: linking ({errors} errors; all of it is in ~/.cache/bcd-linux/work/{log.name})")


def merge_duplicates(archive, names):
    """A copy of an archive whose definitions of these symbols give way to another library's (N_WEAK_DEF). libwineserver.a and
    libntdll_unix.a both define a few variables. Apple's linker keeps the first and sends every use to it; LLD stops instead"""
    data = bytearray(pathlib.Path(archive).read_bytes())
    position, changed = 8, set()
    while position + 60 <= len(data):
        header = data[position:position + 60]
        size, start = int(header[48:58]), position + 60
        name_size = int(header[3:16]) if header[:3] == b"#1/" else 0
        macho = start + name_size
        if data[macho:macho + 4] == b"\xcf\xfa\xed\xfe":
            command, count = macho + 32, struct.unpack_from("<I", data, macho + 16)[0]
            for _ in range(count):
                kind, length = struct.unpack_from("<II", data, command)
                if kind == 2:  # LC_SYMTAB
                    symbols, total, strings = struct.unpack_from("<III", data, command + 8)
                    for entry in range(macho + symbols, macho + symbols + total * 16, 16):
                        text, info, _, description = struct.unpack_from("<IBBH", data, entry)
                        begin = macho + strings + text
                        # An external definition in a section
                        if info & 0x0F == 0x0F and (name := data[begin:data.index(0, begin)].decode()) in names:
                            struct.pack_into("<H", data, entry + 6, description | 0x80)
                            changed.add(name)
                command += length
        position = start + size + (size & 1)
    if changed != set(names):
        print(f"   {pathlib.Path(archive).name} no longer defines {', '.join(sorted(set(names) - changed))}")
    target = work / pathlib.Path(archive).name
    target.write_bytes(data)
    return str(target)


def split(sources):
    return [s for s in sources if s[0].suffix == ".swift"], [s for s in sources if s[0].suffix in (".c", ".m", ".mm", ".cpp")]


flat = lambda items: [word for item in items for word in item.split(" ")]  # noqa: E731
rpath = lambda path: ["-Xlinker", "-rpath", "-Xlinker", path]  # noqa: E731
programs = work / "programs"
programs.mkdir(exist_ok=True)
extension = ["-fapplication-extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]

sources, archives, system = target_parts("Madeira")
missing = [a for a in archives if not pathlib.Path(a).exists()]
if missing:
    sys.exit("The kit is missing: " + ", ".join(missing))
archives = [merge_duplicates(a, {"_supported_machines_count", "_native_machine", "_server_start_time"}) if a.endswith("/libntdll_unix.a") else a
            for a in archives]
swift, c = split(sources)
made = compile_c("Madeira", c, "18.0")
clang_includes = [word for i in includes for word in ("-Xcc", f"-I{tree / i}")]
made += compile_swift("Madeira", swift, "18.0", ["-import-objc-header", app_dir / "Madeira/Madeira-Bridging-Header.h", *clang_includes])
link("Madeira", made, "18.0", [*archives, *flat(system), "-Xlinker", "-exported_symbols_list", "-Xlinker", app_dir / "Madeira/madeira-exports.txt",
                               *rpath("@executable_path/Frameworks")], programs / "Madeira")

sources, _, system = target_parts("MadeiraMemoryHost")
link("MadeiraMemoryHost", compile_c("MadeiraMemoryHost", split(sources)[1], "17.0", ["-fapplication-extension"]), "17.0",
     [*flat(system), *extension, *rpath("@executable_path/Frameworks"), *rpath("@executable_path/../../Frameworks")], programs / "MadeiraMemoryHost")

stikjit = app_dir / "Frameworks/StikJIT.xcframework/ios-arm64"
sources, _, system = target_parts("MadeiraJITHelper")
swift, c = split(sources)
made = compile_swift("MadeiraJITHelper", swift, "26.0", ["-F", stikjit, "-application-extension"])
made += compile_c("MadeiraJITHelper", c, "26.0", ["-fapplication-extension"]) if c else []
link("MadeiraJITHelper", made, "26.0",
     [*flat(system), f"-F{stikjit}", "-framework", "StikJIT", app_dir / "Madeira/libmadeira_rppairing.a", "-framework", "SystemConfiguration",
      *extension, *rpath("@executable_path/../../Frameworks")], programs / "MadeiraJITHelper")

# ---- The IPA: the one GitHub made, with these programs in it ----
print("== IPA", flush=True)
commit = git("rev-parse", "HEAD").stdout.strip()
with zipfile.ZipFile(base) as archive:
    names = archive.namelist()
    info_name = next(n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    root = info_name.rsplit("/", 1)[0]
    info = plistlib.loads(archive.read(info_name))
version = info["CFBundleShortVersionString"]
info.update(MadeiraCommit=commit, MadeiraRepo="MrBouza/bcd-games (Linux build)", MadeiraBuilt=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))
stage = work / "stage"
shutil.rmtree(stage, ignore_errors=True)
inside = {"Madeira": f"{root}/{info['CFBundleExecutable']}"}
for helper in ("MadeiraMemoryHost", "MadeiraJITHelper"):
    inside[helper] = next(n for n in names if n.endswith(f"{helper}.appex/{helper}"))
entitlements = {"Madeira": "Madeira/Sideload.entitlements", "MadeiraMemoryHost": "MadeiraMemoryHost/MemoryHost.entitlements",
                "MadeiraJITHelper": "MadeiraJITHelper/JITHelper.entitlements"}
for program, name in inside.items():
    target = stage / name
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(programs / program, target)
    with zipfile.ZipFile(base) as archive:
        plist = plistlib.loads(archive.read(name.rsplit("/", 1)[0] + "/Info.plist"))
    # Sideloaders keep only the entitlements an app already asks for (tools/ota-variants.py says why)
    macho_sign.sign(str(target), plist["CFBundleIdentifier"], plistlib.loads((app_dir / entitlements[program]).read_bytes()))
    target.chmod(0o755)
(stage / info_name).write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))

# The Wine Linux engine from a build-obelisk-core.yml run (./bcd-linux engine), in place of the parts' own
engine_dir = cache / "parts/engine/ObeliskCore.framework"
engine_note = ""
if engine_dir.is_dir():
    shutil.copytree(engine_dir, stage / root / "Frameworks/ObeliskCore.framework")
    (stage / root / "Frameworks/ObeliskCore.framework/ObeliskCore").chmod(0o755)
    engine_note = f", engine {(cache / 'parts/engine/SHA256').read_text().strip()[:12]}"
    info["MadeiraEngine"] = (cache / "parts/engine/SHA256").read_text().strip()
    (stage / info_name).write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))

# Lists that change in the repository without compiling
for source, name in ((repo / "recommended/recommendations.json", "recommendations.json"), (repo / "app/Madeira/BCDThemes.json", "BCDThemes.json")):
    if f"{root}/{name}" in names:
        shutil.copy2(source, stage / root / name)
artifacts = repo / "artifacts"
artifacts.mkdir(exist_ok=True)
ipa = artifacts / f"BCD-{version}-{commit[:9]}-linux.ipa"
shutil.copyfile(base, ipa)
if engine_note:
    # The parts' engine goes first, so none of its files outlive the new one
    subprocess.run(["zip", "-q", "-d", str(ipa), f"{root}/Frameworks/ObeliskCore.framework/*"], stdout=subprocess.DEVNULL, check=True)
subprocess.run(["zip", "-q", "-r", str(ipa), "Payload"], cwd=stage, check=True)
# The bundles' seals no longer match; the sideloader makes new ones
subprocess.run(["zip", "-q", "-d", str(ipa), f"{root}/_CodeSignature/*", *(f"{n.rsplit('/', 1)[0]}/_CodeSignature/*" for p, n in inside.items() if p != "Madeira")],
               stdout=subprocess.DEVNULL, check=False)
print(f"IPA: artifacts/{ipa.name} ({ipa.stat().st_size >> 20} MB), BCD {version}, commit {commit[:9]}{engine_note}")
