# Obelisk engine for Wine Linux (prebuilt, opt-in)

`ObeliskCore.framework` and `DXMTNative.framework`, unchanged from Twenty's porting kit of 13 Dec 2026
(`obelisk-wine-linux-kit-2026-12-13`, its `prebuilt/` folder: built on 8 Dec 2026 for Voile v26.3.0-27; ABI 5,
29 exported `md_obelisk_*` functions). `SHA256SUMS` matches the kit's own sums; the build checks it.

Packaging is **opt-in**: the IPA carries the frameworks and the guest files only when the build workflow runs with
its `wine_linux` input on, or the repository variable `BCD_WINE_LINUX` is `1`. Without them BCD hides Wine Linux.
In the app, Wine Linux is also opt-in per game (game page › Wine Linux), and only on iOS 27.2 or later (the frameworks'
minimum: DXMTNative is built for 27.2) with the Linux runtime this engine was built for (Voile v26.3.0-27).

- ObeliskCore: voile-lkd and Neptune by Zagrios (GPL-3.0), FEX (MIT) with Twenty's iOS patches, Twenty's iOS glue.
  Built as a separate image, loaded with dlopen; not linked with Apple's Metal Shader Converter.
- DXMTNative: DXMT (Zagrios's fork) with Twenty's iOS patch.

| File | What |
|---|---|
| `DEPENDENCIES.md` | Every upstream, pinned to the exact commit or release, with its SHA-256 |
| `source/obelisk/SOURCES.md` | The exact base of each part of each framework and the patches applied to it |
| `source/obelisk/patches/` | Those patches (FEX, fexdarwin, LKD, Neptune, DXMT), with `apply-2a17283.sh` |
| `source/obelisk/ios/`, `source/obelisk/obelisk-ios/` | Twenty's iOS engine glue (Engine.cpp, JIT arena, WSD display server, input) and its history |
| `source/integration/ObeliskCore/` | The CMake recipe that links `ObeliskCore.framework`, its C API and `exports.txt` |
| `source/obelisk/build/`, `source/obelisk/tools/`, `source/tools/obelisk/` | Cross file, build-path scrub, `bundle-core.sh`, `rebuild-lkd.sh`, `stage-guest.py`, `install-linux-runtime.py` |
| `source/runtime/linux-runtime.json` | The pinned Voile runtime (v26.3.0-27) and its SHA-256 |
| `source/tests/host/` | Host checks for the runtime, loading stages and swap |
| `GUEST-FILES.md` | Where `obelisk-guestfiles` comes from, each file's exact package version, source and licence |
| `docs/wine-linux/LICENSE-NOTES.md`, `docs/wine-linux/LICENSE-EXCEPTION-MRBOUZA.md` | Who owns what, and Twenty's additional permission |

`source/` is copied unchanged from Twenty's kit (`source/` minus its Madeira Swift files, which BCD's
`app/Madeira/ObeliskLinuxBCD.swift` and `ObeliskLinuxRuntimeBCD.swift` replace). The same sources are public at
https://github.com/User-8753102/madeira-linux. The Voile runtime is not redistributed: the app downloads it on the
device from Zagrios's release.
