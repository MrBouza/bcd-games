# Wine Linux for BCD: handoff

**One commit on BCD 0.1.1009** (`438afa4`, tag `v0.1.1009`). Written for BCD's maintainer by MrBouza, with help from
Claude (Anthropic's AI assistant), on 14 December 2026.

## 1. What this is

Wine Linux is a **second engine** beside Wine iOS. It is Obelisk's Linux engine, ported to iOS for Madeira by Twenty
(User-8753102 / Twentyrru), with voile-lkd, Neptune and the Voile runtime by Zagrios. It runs:

- **LKD**, a small Linux kernel in user space;
- **FEX**, which translates x86-64 Linux code;
- a real **Linux Wine**, inside the BCD app.

Some games have Easy Anti-Cheat with Linux support, which their publisher turns on (Rocket League does). Those games
run online there with the anti-cheat and every game DLL **unmodified**: nothing is patched, skipped or emulated.

- **Nothing changes until it is turned on.** It is off for every game. A game's page has **Start with Wine Linux**,
  which writes `env.BCD_WINE_LINUX = 1` to that game's file.
- **The frameworks gate it.** Without `ObeliskCore.framework` and `DXMTNative.framework` in the app, the settings
  page, the game page section and the route all stay hidden.
- **One engine per app run.** Wine iOS and Wine Linux can't both run in one app process. After a Wine Linux session,
  BCD asks for a restart. A Wine Linux start refuses to run if anything of Wine iOS ran first.

## 2. Tested

On an iPhone 18 Pro Max (iPhone19,3) with iOS 27.3, using BCD 0.1.1009 plus this commit, built unsigned on GitHub's
Xcode 27 image:

| Test | Result |
|---|---|
| Settings › Wine Linux › Test Wine Linux (`wine --version`, `cmd /c ver`) | passes |
| Notepad through the WSD display, typing | works |
| Rocket League (Epic) online with Easy Anti-Cheat, secondary account | works |
| Rocket League frame rate | about 60 FPS in matches, 100+ in free play |
| Rocket League memory | 4.6–5.1 GB footprint, about 2.1 GB in the engine's swap |
| First frames after Play | about 50 s with an existing Linux prefix, about 95 s on the first start (prefix creation) |
| Touch controls, loading checklist, stats line | work |
| Controller | works |
| Hardware keyboard and mouse | not tested yet |
| Reset Linux prefix | not tested yet |
| Steam route | compiles (CI build passed); **not run on a device yet** |

The device had `extended-va=0`, without the extended virtual addressing entitlement. Wine Linux ran anyway, so the
kit's note that it needs that entitlement is out of date.

## 3. Files

| File | What it is |
|---|---|
| `app/Madeira/ObeliskLinuxBCD.swift` | The whole Wine Linux layer (details below) |
| `app/Madeira/ObeliskLinuxRuntimeBCD.swift` | The Voile v26.3.0-27 Linux runtime, downloaded and unpacked on the device (about 2.5 GB, SHA-256 checked) |
| `app/Madeira.xcodeproj/project.pbxproj` | The two Swift files above |
| `app/Madeira/BCDSettingsSections.swift`, `MadeiraApp.swift` | Settings › Graphics › Experimental › Wine Linux, through `BCDEngineHooks` (so the preview build names no engine type) |
| `app/Madeira/ContentView.swift` | The Play route (see 4) and the device gate order |
| `app/Madeira/BCDGamePageLive.swift` | The game page's Wine Linux section and its rows |
| `app/Madeira/HardwareInput.swift`, `BCDTouchLive.swift` | Keyboard, mouse and touch-control keys through `SessionInput` (Twenty's kit, patch 0007) |
| `app/Madeira/GamepadInput.swift` | Controllers and touch-control sticks to the Linux input server (`setLinuxOutput`) |
| `app/Madeira/StikJITHelper.swift` | `contiguousOnly`: the engine's arena is one JIT region, never a split pool |
| `app/Madeira/BCDEpic/BCDEpicRules.swift` | With the engine in the build, an Epic game whose only blocker is EAC can be installed |
| `app/Madeira/madeira-exports.txt` | Exports `__mh_execute_header`, which ObeliskCore imports (without it, `dlopen` fails: "symbol not found in flat namespace") |
| `third-party/obelisk-engine/` | Twenty's prebuilt `ObeliskCore.framework` (ABI 5, 29 `md_obelisk_*` exports) and `DXMTNative.framework` of 13 Dec 2026, `SHA256SUMS`, `DEPENDENCIES.md` (sources and exact upstream commits) |
| `.github/workflows/build-ipa.yml` | One step: **Add Obelisk's Linux engine (Wine Linux)** |
| `docs/wine-linux/` | This file, licensing (`LICENSE-EXCEPTION-MRBOUZA.md`, `LICENSE-NOTES.md`), `README.md` |

### Inside `ObeliskLinuxBCD.swift`

- **`ObeliskLinuxSession`: the session.**
  - Loads ObeliskCore with `dlopen`. It is a separate image, never linked with Metal Shader Converter.
  - Starts the WSD display, Neptune render and input servers.
  - Opens the JIT arena, detaches the debugger, then checks that a JIT stub returns 42.
  - Runs the launch script in the Linux root through `md_obelisk_run`.
- **The launch script** (`launchScript`):
  - reads the game's arguments from a 0600 file and deletes it;
  - on the first start, makes the game's Linux prefix (`wineboot`) and copies Neptune's d3d11, dxgi and d3d12;
  - starts the game, then waits for the app's stop request.
- **`ObeliskLinuxEpicRoute`: Epic games.**
  - Requests the exchange code right before the start. It is single use and never logged.
  - Passes Epic's ownership token as a `.ovt` file where the game needs one.
  - Uses `BCDEpicSignedLaunch` for the argument list.
- **`ObeliskLinuxSteamRoute`: Steam games** (experimental, see 5).
- **The game screen** (`ObeliskLinuxDesktopView`):
  - BCD's touch controls (`ObeliskLinuxTouchControls`);
  - a loading checklist (`ObeliskLinuxLaunchProgress`, from fixed log markers; the UI never shows raw engine lines);
  - an optional stats line (`ObeliskLinuxStats`: FPS, frame time, memory);
  - a menu with Performance stats and Touch controls toggles.
- **`SessionInput`:** Twenty's router. BCD's keys, mouse and touch-control buttons go to the Linux session while one
  is installed, and to `winios_*` otherwise, exactly as before.
- **`extension BCDGamePageLive`:** the game page's section, which has the **Start with Wine Linux** switch and
  **Reset Linux prefix**. The reset asks first; the prefix is moved aside, then deleted in the background.

Files on the device:
- `Library/Application Support/ObeliskLinux/`:
  - `runtime/`;
  - `games/<key>/` (the prefix and home). The key is Epic's app name, or `steam-<App ID>`.
- Logs: `obelisk-linux-game-<id>.log` next to BCD's logs.

## 4. How a start works (Epic)

1. On Play, `ContentView` sees `env.BCD_WINE_LINUX = 1`. It refuses if a session already ran in this app run, then
   asks for JIT **at that moment**.
2. The JIT helper (built-in or StikDebug) must still be attached when the arena is made. JIT turned on earlier, from
   the JIT screen or StikDebug's app list, leaves no debugger attached; on iOS 27 the start then fails with
   StikJITHelper's "isn't attached" message. Tell players to press Play on a fresh BCD.
3. The arena (768 MB asked; 592–624 MB when the address space is fragmented) and the swap file are set up:
   - swap is the largest of 8, 6, 4, 2 or 1 GiB that still leaves 4 GiB of storage free;
   - with less than 5 GiB free, there is no swap.
4. The engine's environment is Madeira's validated set: `LKD_RAM_BUDGET_MB=4500`, the futex parking options, MULTIBLOCK,
   `LKD_FS_CACHE=1`, and the root read-only.
5. The mounts:
   - `/opt/wine` read-only;
   - `/home/user`, the game's private home;
   - `/opt/game`, the install folder, read-only;
   - `/run/obelisk`, the servers' sockets.
6. The loading screen leaves at the first confirmed 3D frame (Neptune's swapchain). A GDI window such as EAC's
   launcher splash doesn't count.

## 5. Steam route (experimental, not yet run on a device)

`ObeliskLinuxSteamRoute` runs **BCD Dock** inside Wine Linux:

- `dockhost.exe` is already built for x86-64 (`build/madeira-dock/build.sh` uses `x86_64-w64-mingw32-clang`), and
  Valve's `steamclient64.dll` is x86-64. So both run under Linux Wine with no rebuild.
- **Mounts:** Wine iOS's `drive_c` is mounted **writable** at `/opt/game`, because Valve's client writes in its folder.
  The game's Linux prefix gets the symlink `C:\Program Files (x86)\Steam` → `/opt/game/Program Files (x86)/Steam`,
  so Dock and Valve's client see the paths they expect.
- **Registry:** the script writes the six discovery values `SteamRuntimeFiles.registry` names, once per prefix:
  - `InstallPath` under HKLM, both views;
  - `SteamPath`, `SteamExe` and `ActiveProcess\SteamClientDll(64)` under HKCU.
- **Sign-in:** the one-use MDOCK001 transfer is written to the game's private Linux home: 0600, in a 0700 folder,
  created exclusively, using `MadeiraDock.envelope`. Dock opens it delete-on-close through
  `Z:\home\user\.obelisk-dock\launch.auth`. It is never put on a command line, in an environment variable of the app
  or in a log.
- **Settings:** Dock's settings come from `MadeiraDock.configure` and go in a separate file. Only an allow-listed set
  of `MADEIRA_STEAM_HOST_*` and `MADEIRA_DOCK_*` names is passed.
- **Report:** Dock's numbered report (`[steam-host] …`, numbers only) is copied into the game log when Dock ends.
- **Test:** the launch script was run in a sandbox with stand-in Wine programs:
  - first start, second start and an Epic start behave correctly;
  - a prefix reset deletes only the link, never Wine iOS's Steam folder.

**Risks to watch on the first device test:**
- LKD refuses `fork` beyond 16 retained domains (it already blocks Steam Big Picture). Valve's client may need more.
- Valve's client may resolve its folder through the symlink to `Z:\opt\game\…`. Dock would then report a mismatch
  between the expected and resolved install folder.
- Dock's per-game one-time installers (`DockInstallers`) and the CEG service setup are not run in the Linux prefix yet.
- Steam Cloud: the game's saves live in its Linux prefix, not in Wine iOS's.

## 6. Building

- **CI:** the workflow step **Add Obelisk's Linux engine (Wine Linux)**, after the archive:
  - checks `third-party/obelisk-engine/SHA256SUMS`;
  - checks the 29 `md_obelisk_*` exports;
  - copies both frameworks into `Madeira.app/Frameworks`, without their `_CodeSignature`;
  - unpacks `obelisk-guestfiles`, the small runtime for the Settings tests, from Madeira 0.2.183-eac's published IPA,
    pinned by SHA-256 and GPL-3.0 with its source.

  The package step signs everything ad hoc as before.
- **On a Mac:** do the same after archiving. Copy the two frameworks from `third-party/obelisk-engine/` into the app's
  `Frameworks/`, and `obelisk-guestfiles/` into the app. The exports file change is already in the project.
- **Requires** the iOS 27 SDK, as BCD 0.1.1009 already does.

**Not in this commit:** the workarounds MrBouza's fork needed only to build without the owner's Mac:
- the Xcode 27 runner;
- Metal Shader Converter's library taken from a published IPA;
- opt-in DLLs filled in from BCD's IPA;
- check steps removed to save CI time;
- the artifact upload.

## 7. Rules kept, from Twenty's kit and the handoff

- **Anti-cheat:** never modify, patch, skip or emulate around EAC. Never modify Windows DLLs a game loads.
- **Epic exchange code:** single use. It is never logged, never put in a logged command line, never committed.
- **UI text:** the UI shows fixed milestone labels only, never raw engine or game lines.
- **FEX code cache:** Off. On, the engine ends within a second on iPhone (kit, 9 Dec).
- **ObeliskCore** stays a separate, `dlopen`'d image, never linked with Metal Shader Converter.
- **FEX patches** stay out of FEX upstream: FEX-Emu doesn't accept AI-written code.

## 8. Known problems

- **8 GB iPhones** (16 Pro Max): the engine, JIT and Wine start, but Rocket League stopped at
  **"Easy Anti-Cheat Launch Error: Failed to initialize Wine helper buffer"**. That is EAC's shared memory between its
  Windows and Linux halves. The likely cause is the tighter memory; a log is pending. Possible levers: the arena size,
  `LKD_RAM_BUDGET_MB` and swap. EAC itself is not touched.
- **JIT has to be requested at Play** (see 4.2).
- **Memory:** on the 18 Pro Max the arena shrank from 768 MB to 592–624 MB when the address space was fragmented.
  Rocket League ran fine.
- **From the kit:**
  - 32-bit `rundll32` under WoW64 fails in some prefixes;
  - LKD's fork limit (16 domains) blocks Chromium-based launchers.
- **Not ported yet:** the HUD's full BCD layouts (a compact stats line is used instead), donor memory, the memory
  guard, the metrics CSV, and the steering-wheel touch extras.

## 9. Credits and licensing

- **Twenty:** Obelisk, the Wine Linux layer, the porting kit and the prebuilt frameworks.
- **Zagrios:** voile-lkd, Neptune, the Voile runtime, and the FEX and DXMT forks.
- **Madeira:** Will Faust and contributors. FEX-Emu, Wine, DXMT and Debian by their authors.
- **Port to BCD:** MrBouza, with Claude's help.
- **Licence permission:** Twenty granted an additional permission (GPL-3.0 section 7) for the Wine Linux code they
  hold, including its use in BCD under BCD's terms and with Metal Shader Converter (`LICENSE-EXCEPTION-MRBOUZA.md`).
- **Other parts keep their own licences:** Zagrios's GPL-3.0 parts and the MIT parts inside the frameworks keep
  theirs. Whoever ships the frameworks offers their corresponding source (`DEPENDENCIES.md` and the madeira-linux
  repository).

## 10. Where to ask

- Twenty: on Discord, or issues on https://github.com/User-8753102/madeira-linux.
- MrBouza: the pull request on thebcd69/bcd-games.
