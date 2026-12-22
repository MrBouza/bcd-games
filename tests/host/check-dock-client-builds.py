#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright 2026 thebcd69 (BCD). BCD Material: additional terms under GPL-3.0 section 7 apply; see LICENSE-BCD.md.
# From BCD's tests/host/check-dock-client-status.py (round 660); written again for Madeira by MrBouza with Claude, 2026-12-22.
"""(dock-client-builds) Settings > Madeira Dock > Steam client: the January, September and November 2026 Valve clients.

Source checks (every host):
- SteamRuntimeFiles.builds is exactly the builds the Dock host supports (madeira-dock src/client_layout.c: the same
  steamclient64.dll SHA-256 under the same build id), each with well-formed pins on Valve's one HTTPS host; January is the
  default; every build is kept from Steam's self-update (steam-pin-cfg); the Settings notes name every build.
- A fresh download, the repair and the switch install the chosen build and check steamclient64.dll against it.
Swift (a host with swiftc; on Linux against a CryptoKit stand-in with a real SHA-256, so the installer compiles too):
- the saved choice (January for nothing or an unknown id), build(sha:), installedBuild(root:) for a missing or unknown client;
- a switch to a build when the client is not a supported build, or missing, is refused and moves nothing;
- a repair that stops after the old client was set aside (here: an unstamped registry, so nothing is downloaded) puts every
  file back as it was and leaves no backup folder; the games, saves and settings never moved.
Never downloads anything and never runs Steam or Wine.
"""
from pathlib import Path
import os, re, shutil, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[2]
app = root / 'app/Madeira'
sr = (app / 'SteamRuntime.swift').read_text(encoding='utf-8')
view = (app / 'MadeiraDockView.swift').read_text(encoding='utf-8')
failures = 0


def check(cond, what):
    global failures
    print(('PASS: ' if cond else 'FAIL: ') + what)
    failures += not cond


builds = {}
for m in re.finditer(r'static let (\w+) = Build\(id: (\d+), title: "([^"]+)", packages: \[(.*?)\], clientSHA256: "([0-9a-f]{64})"\)', sr, re.S):
    name, bid, title, body, sha = m.groups()
    pins = re.findall(r'Package\(file: "([^"]+)", bytes: ([0-9_]+),\s*sha256: "([0-9a-f]+)"\)', body)
    builds[int(bid)] = dict(name=name, title=title, sha=sha, pins=pins)
check(sorted(builds) == [202601, 202609, 202611], 'three builds: January, September and November 2026 ' + str(sorted(builds)))
check('static let builds = [january, september, november]' in sr, 'oldest first')
pins = [p for b in builds.values() for p in b['pins']]
check(len(pins) == 7 and len({f for f, _, _ in pins}) == 7
      and all(len(s) == 64 and int(n.replace('_', '')) > 1_000_000 and '/' not in f for f, n, s in pins),
      'seven distinct pins with sizes and SHA-256 sums')
layouts = root / 'madeira-dock/src/client_layout.c'
if layouts.exists():
    host = {sha: int(bid) for sha, bid in re.findall(r'"([0-9a-f]{64})",\s*(\d{6})', layouts.read_text(encoding='utf-8'))}
    check(host == {b['sha']: bid for bid, b in builds.items()},
          'the app installs exactly the builds the Dock host supports, under the same ids ' + str(host))
else:
    print('SKIP: madeira-dock not checked out; the host cross-check is not run')
check('return builds.first { $0.id == id } ?? january' in sr and 'static let buildKey = "MadeiraDockClientBuild"' in sr,
      'the saved choice, January by default')
kept = sr[sr.index('static let keptClientSHA256'):]
kept = kept[:kept.index(']') + 1]
check(all(b['sha'] in kept or (bid == 202601 and '[clientSHA256,' in kept) for bid, b in builds.items())
      and 'static let clientSHA256 = january.clientSHA256' in sr,
      'every build is kept from Steam\'s self-update (steam-pin-cfg)')
check('try await prepareFiles(prefix: prefix, build: SteamRuntimeFiles.selected, keepPlayerFiles: false, progress: progress)' in sr
      and 'try await replaceClient(prefix: prefix, build: SteamRuntimeFiles.selected, switching: false, progress: progress)' in sr
      and 'try await replaceClient(prefix: prefix, build: build, switching: true, progress: progress)' in sr,
      'a download, the repair and a switch install the chosen build')
check('for (index, package) in build.packages.enumerated() {' in sr
      and '== build.clientSHA256,' in sr and 'SteamRuntimeFiles.packages.enumerated()' not in sr,
      'the download takes the chosen build\'s pins and checks steamclient64.dll against it')
check('? SteamRuntimeFiles.installedBuild(root: root).map { $0 != build } ?? false' in sr,
      'a switch replaces only a supported build other than the one chosen')
check('if keepPlayerFiles, let first = name.split(separator: "/").first, Self.reseedKeeps(String(first)) { continue }' in sr,
      'a switch keeps the player\'s files where a package has one of the same name')
notes = set(int(x) for x in re.findall(r'^\s+(\d{6}): \("', view, re.M))
check(notes == set(builds), 'Settings describes every build')
check('Picker("Steam client", selection: Binding(get: { dock.chosenBuild }, set: { dock.setClientBuild($0) }))' in view
      and 'if let installed = dock.installedBuild, installed != dock.chosenBuild {' in view and 'dock.switchClient()' in view,
      'Settings > Madeira Dock: the choice, and Switch when the installed build differs')

CRYPTO = r'''
import Foundation
// SHA-256 (FIPS 180-4), standing in for CryptoKit's on a host without it.
public struct SHA256Digest: Sequence {
    public let bytes: [UInt8]
    public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }
}
public struct SHA256 {
    static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
        0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
        0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
        0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
        0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    public static func hash<D: DataProtocol>(data: D) -> SHA256Digest {
        var m = [UInt8](data)
        let bits = UInt64(m.count) * 8
        m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8((bits >> (UInt64(i) * 8)) & 0xff)) }
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        var w = [UInt32](repeating: 0, count: 64)
        for chunk in stride(from: 0, to: m.count, by: 64) {
            for i in 0..<16 {
                w[i] = UInt32(m[chunk + 4 * i]) << 24 | UInt32(m[chunk + 4 * i + 1]) << 16 | UInt32(m[chunk + 4 * i + 2]) << 8 | UInt32(m[chunk + 4 * i + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
            for i in 0..<64 {
                let t1 = hh &+ (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) &+ ((e & f) ^ (~e & g)) &+ k[i] &+ w[i]
                let t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
                (hh, g, f, e, d, c, b, a) = (g, f, e, d &+ t1, c, b, a, t1 &+ t2)
            }
            for (i, v) in [a, b, c, d, e, f, g, hh].enumerated() { h[i] = h[i] &+ v }
        }
        return SHA256Digest(bytes: h.flatMap { v in (0..<4).map { UInt8((v >> (24 - 8 * UInt32($0))) & 0xff) } })
    }
}
'''

STUBS = r'''
import Foundation
func wine_process_is_running() -> Int32 { 0 }
func wineserver_is_running() -> Int32 { 0 }
func madeira_seed_prefix_if_needed(_ path: UnsafePointer<CChar>!) {}
enum SteamLog { static func event(_ message: String) { print("log: " + message) } }
'''

MAIN = r'''
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
func need(_ ok: Bool, _ what: String, line: Int = #line) { if !ok { print("FAILED (line \(line)): \(what)"); exit(1) } }
let fm = FileManager.default
let defaults = UserDefaults.standard
func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
need(hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 of abc")

// The saved choice.
defaults.removeObject(forKey: SteamRuntimeFiles.buildKey)
need(SteamRuntimeFiles.selected.id == 202601, "January by default")
defaults.set(202609, forKey: SteamRuntimeFiles.buildKey); need(SteamRuntimeFiles.selected == SteamRuntimeFiles.september, "September")
defaults.set(202611, forKey: SteamRuntimeFiles.buildKey); need(SteamRuntimeFiles.selected == SteamRuntimeFiles.november, "November")
defaults.set(5, forKey: SteamRuntimeFiles.buildKey); need(SteamRuntimeFiles.selected == SteamRuntimeFiles.january, "an unknown id: January")
defaults.removeObject(forKey: SteamRuntimeFiles.buildKey)
for b in SteamRuntimeFiles.builds { need(SteamRuntimeFiles.build(sha: b.clientSHA256) == b, "build(sha:) \(b.id)") }
need(SteamRuntimeFiles.build(sha: String(repeating: "0", count: 64)) == nil, "an unknown client")
need(SteamRuntimeFiles.packages.map(\.file) == SteamRuntimeFiles.january.packages.map(\.file), "packages: January's")
need(Set(SteamRuntimeFiles.builds.map(\.clientSHA256)).isSubset(of: SteamRuntimeFiles.keptClientSHA256), "every build kept")

// A prefix whose Steam folder holds a client Dock does not know, the player's games, saves and settings, and an unstamped registry.
let prefix = fm.temporaryDirectory.appendingPathComponent("dock-builds-\(UUID().uuidString)")
let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
let files: [String: Data] = [
    "steamclient64.dll": Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 7) }),
    "steam.exe": Data("exe".utf8), "bin/cef.dll": Data("cef".utf8), "steam.cfg": Data("BootStrapperInhibitAll=Enable\n".utf8),
    "steamapps/appmanifest_10.acf": Data("game".utf8), "userdata/1/7/remote/save.dat": Data("save".utf8),
    "config/config.vdf": Data("settings".utf8), "ssfn123": Data("ssfn".utf8)]
for (name, data) in files {
    let url = steam.appendingPathComponent(name)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}
try Data("WINE REGISTRY Version 2\n".utf8).write(to: prefix.appendingPathComponent("system.reg"))
func unchanged() -> Bool {
    files.allSatisfy { (try? Data(contentsOf: steam.appendingPathComponent($0.key))) == $0.value }
        && !((try? fm.contentsOfDirectory(atPath: steam.path)) ?? []).contains { $0.hasPrefix(".madeira-client-bak-") }
}
need(SteamRuntimeFiles.installedBuild(root: steam) == nil, "an unknown client is no build")
need(SteamRuntimeFiles.installedBuild(root: prefix) == nil, "no client: no build")

// A switch needs a supported client other than the one chosen: refused, nothing moves.
do { try await SteamRuntimeInstaller.shared.switchClient(prefix: prefix, to: SteamRuntimeFiles.november) { _ in }; need(false, "switch accepted") }
catch SteamRuntimeFiles.Failure.conflict { need(SteamRuntimeFiles.lastConflict?.contains("already that build") == true, "switch refused") }
need(unchanged(), "a refused switch moves nothing")

// The repair sets the old client aside, then the install stops (unstamped registry, before any download): all of it comes back.
do { try await SteamRuntimeInstaller.shared.reseed(prefix: prefix) { _ in }; need(false, "repair succeeded offline") }
catch SteamRuntimeFiles.Failure.conflict { need(SteamRuntimeFiles.lastConflict == "an unstamped registry", "stopped before the download") }
need(unchanged(), "the old client is back, file for file, and no backup folder is left")

// No client at all: a switch is refused.
let empty = fm.temporaryDirectory.appendingPathComponent("dock-builds-empty-\(UUID().uuidString)")
try fm.createDirectory(at: empty.appendingPathComponent("drive_c/Program Files (x86)/Steam"), withIntermediateDirectories: true)
do { try await SteamRuntimeInstaller.shared.switchClient(prefix: empty, to: SteamRuntimeFiles.september) { _ in }; need(false, "switch with no client") }
catch SteamRuntimeFiles.Failure.conflict { }
try? fm.removeItem(at: prefix); try? fm.removeItem(at: empty)
print("ok")
'''

swiftc = os.environ.get('SWIFTC') or shutil.which('swiftc')
if not swiftc:
    print('SKIP: no swiftc; the Swift checks are not run')
else:
    with tempfile.TemporaryDirectory(prefix='dock-builds-') as tmp:
        tmp = Path(tmp)
        (tmp / 'module.modulemap').write_text('module zlib [system] { header "/usr/include/zlib.h" export * link "z" }')
        args = [swiftc, '-I', str(tmp)]
        darwin = sys.platform == 'darwin'
        if not darwin:
            (tmp / 'CryptoKit.swift').write_text(CRYPTO)
            r = subprocess.run([swiftc, '-parse-as-library', '-emit-module', '-emit-library', '-static', '-module-name', 'CryptoKit',
                                '-o', str(tmp / 'libCryptoKit.a'), '-emit-module-path', str(tmp / 'CryptoKit.swiftmodule'),
                                str(tmp / 'CryptoKit.swift')], capture_output=True, text=True)
            if r.returncode != 0:
                print(r.stdout + r.stderr)
            args += ['-L', str(tmp), '-lCryptoKit']
        (tmp / 'stubs.swift').write_text(STUBS)
        (tmp / 'main.swift').write_text(MAIN)
        exe = tmp / 'builds'
        r = subprocess.run(args + [str(app / 'SteamRuntime.swift'), str(tmp / 'stubs.swift'), str(tmp / 'main.swift'), '-o', str(exe)],
                           capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
        check(r.returncode == 0, 'SteamRuntime.swift compiles with the installer' + ('' if darwin else ' (CryptoKit stand-in)'))
        if r.returncode == 0:
            run = subprocess.run([str(exe)], capture_output=True, text=True, timeout=120)
            if run.returncode != 0:
                print(run.stdout + run.stderr)
            check(run.returncode == 0 and run.stdout.strip().endswith('ok'),
                  'the choice, the build of a client, refused switches, and a stopped repair puts the old client back')

sys.exit(1 if failures else 0)
