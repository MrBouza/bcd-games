# Wine Linux for BCD: handoff

**Epic-only revision for the first private test: one commit on BCD 0.1.1009** (`438afa4`, tag `v0.1.1009`). First
game: Rocket League. Written for BCD's maintainer by MrBouza, with help from Claude (Anthropic's AI assistant), on
14 December 2026.

## 0. What changed since the first handoff (BCD's requests)

| Request | What this revision does |
|---|---|
| Epic only | The Steam route is not in this commit. Wine Linux starts Epic games that BCD installed, nothing else. |
| Opt-in per game | Unchanged: off for every game until its page's **Start with Wine Linux** is turned on. |
| Supported iOS | Wine Linux needs **iOS 27.2 or later** (DXMTNative.framework's minimum, `minos 27.2`). Below that: the game page's switch is locked with the reason, Play refuses with it, Settings' tests refuse, and an Easy Anti-Cheat game is not offered for install. |
| Matching runtime | The switch can only be turned on when the Linux runtime this engine was built for (Voile v26.3.0-27) is installed; Play still checks it (an older runtime is named, with where to update it). Turning the switch off is always possible. |
| Double Play | A second Play while a start is on its way (Epic's sign-in) is ignored, so one Epic exchange code is asked per start. Play while the Linux game runs behind BCD brings its screen back instead of an error. |
| Quitting during setup | **Quit game** now works at every stage: before the engine starts (nothing starts; the stop request is no longer deleted by the setup), while Wine makes the prefix (Wine is stopped within a second), and in the game as before. A prefix whose creation was interrupted is marked (`prefix.creating`) and made again from nothing at the next start. |
| Update, uninstall, cloud checks | `ObeliskLinuxSession.engineRunning` is true while a Linux session runs. Every check that asked "is a game running" (Wine iOS processes or a library session) also asks it: the app update prompt, Epic/GOG uninstall, Epic, GOG, Steam, EA and itch download queues (they pause), Epic cloud saves, storage moves and deletes, prefix tools, launchers, Steam desktop. |
| Sources and notices | `third-party/obelisk-engine/source/`: Twenty's engine sources, every patch with its exact upstream commit, the CMake recipe and build scripts. `GUEST-FILES.md`: each guest file's exact Debian or Voile version, source and licence. |
| Opt-in packaging | The workflow step runs only when the build asks for it (`wine_linux` input, or repository variable `BCD_WINE_LINUX = 1`). Off, the IPA is plain BCD and the app shows nothing of Wine Linux. |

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
| On-screen touch controls | work |
| Bluetooth or MFi controller | wired in (`GamepadInput.setLinuxOutput`), **not tested yet** |
| Hardware keyboard and mouse | not tested yet |
| Reset Linux prefix | not tested yet |
| This revision's changes (iOS gate, double Play, Quit during setup, session checks, opt-in packaging) | **not built or run yet**: launch script checked in a sandbox (Quit before the start, during prefix creation, the start after an interrupted creation, Quit in game) |
| Packaged app on an older iOS (below 27.2) running a Wine iOS game | **not tested**: see 8 |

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
| `app/Madeira/BCDEpic/BCDEpicRules.swift` | With the engine in the build and iOS 27.2 or later, an Epic game whose only blocker is EAC can be installed |
| BCD's session checks (`BCDLiveFrontEnd`, `BCDEpicDriver`, `BCDEpicCloud`, `BCDEpicStart`, `BCDGOG`, `SteamOwnedLibrary`, `EALibrary`, `ItchLibrary`, `BCDSettingsLive`, `BCDPrefixToolsLive`, `BCDGamePageLiveSetup`, `BCDLaunchersLive`, `BCDSteamDesktopLive`) | The condition also asks `ObeliskLinuxSession.engineRunning`; nothing else changes |
| `app/Madeira/madeira-exports.txt` | Exports `__mh_execute_header`, which ObeliskCore imports (without it, `dlopen` fails: "symbol not found in flat namespace") |
| `third-party/obelisk-engine/` | Twenty's prebuilt `ObeliskCore.framework` (ABI 5, 29 `md_obelisk_*` exports) and `DXMTNative.framework` of 13 Dec 2026, `SHA256SUMS`, `DEPENDENCIES.md` (exact upstream commits), `source/` (engine sources, patches, build recipe and scripts), `GUEST-FILES.md` (guest files' versions, sources, licences); see its `README.md` |
| `.github/workflows/build-ipa.yml` | A `wine_linux` input (default off) and one step, **Add Obelisk's Linux engine (Wine Linux)**, that runs only when it is on or `vars.BCD_WINE_LINUX == '1'` |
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
  - starts the game, then waits for the app's stop request;
  - checks the stop request at every step, so Quit works during setup too.
- **`ObeliskLinuxEpicRoute`: Epic games.**
  - Requests the exchange code right before the start. It is single use and never logged.
  - Passes Epic's ownership token as a `.ovt` file where the game needs one.
  - Uses `BCDEpicSignedLaunch` for the argument list.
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
  - `games/<key>/` (the prefix and home). The key is Epic's app name.
- Logs: `obelisk-linux-game-<id>.log` next to BCD's logs.

## 4. How a start works (Epic)

1. On Play, `ContentView` sees `env.BCD_WINE_LINUX = 1`. It ignores the Play if a start is on its way, shows the game
   again if it runs, refuses below iOS 27.2 or if a session already ran in this app run, then asks for JIT **at that
   moment**.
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

## 5. Steam

Not in this revision. A Steam route (BCD Dock inside Wine Linux) is being worked on separately: Dock loads Valve's
client, then Proton's lsteamclient bridge stops it; the next try turns that bridge off (`PROTON_DISABLE_LSTEAMCLIENT`).
It comes back only once it starts reliably.

## 6. Building

- **CI:** opt-in. Run the workflow with **wine_linux** on (or set the repository variable `BCD_WINE_LINUX` to `1`).
  Off, the step is skipped and the IPA is BCD without Wine Linux. When on, the step **Add Obelisk's Linux engine
  (Wine Linux)**, after the archive:
  - checks `third-party/obelisk-engine/SHA256SUMS`;
  - checks the 29 `md_obelisk_*` exports;
  - copies both frameworks into `Madeira.app/Frameworks`, without their `_CodeSignature`;
  - unpacks `obelisk-guestfiles`, the small runtime for the Settings tests, from Madeira 0.2.183-eac's published IPA,
    pinned by SHA-256 (sources and licences: `third-party/obelisk-engine/GUEST-FILES.md`).

  The package step signs everything ad hoc as before.
- **On a Mac:** only for a Wine Linux build, do the same after archiving. Copy the two frameworks from `third-party/obelisk-engine/` into the app's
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

- **Older iOS:** the IPA with Wine Linux packaged carries `DXMTNative.framework`, whose minimum is iOS 27.2. BCD never
  loads it below 27.2 (the frameworks are only `dlopen`'d at a Wine Linux start, which is refused there), so Wine iOS
  games should be unaffected; whether iOS installs an app with an embedded framework above the app's own minimum has
  **not been checked** on a device yet. That is the older-iOS test to run. A build without the opt-in carries
  neither framework.
- **8 GB iPhones** (16 Pro Max): the engine, JIT and Wine start, but Rocket League stopped at
  **"Easy Anti-Cheat Launch Error: Failed to initialize Wine helper buffer"**. That is EAC's shared memory between its
  Windows and Linux halves. The likely cause is the tighter memory; a log is pending. Possible levers: the arena size,
  `LKD_RAM_BUDGET_MB` and swap. EAC itself is not touched. No log from that device yet.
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
