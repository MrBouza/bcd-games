# Building BCD's app on Linux (MrBouza fork)

GitHub builds the heavy parts (Wine, FEX, DXMT with LLVM, the Windows DLLs); this builds the app itself, links it with
them and puts it into that run's IPA. A change to the app's Swift, Objective-C or C then takes minutes instead of a
full run. **Experimental:** not yet confirmed on a device.

It shares the container and the iOS SDK with Hinoki's Linux build (`~/.cache/hinoki-linux`). Without that, run
`./bcd-linux setup` and `./bcd-linux sdk <Xcode_27.x.xip>` first. Apple's Xcode agreement covers the SDK: read it
before using it on a computer that isn't a Mac.

```sh
cd tools/linux
./bcd-linux parts ~/Downloads/bcd-linux-kit.zip ~/Downloads/bcd-fork-obelisk-unsigned-ipa.zip   # both from one run
./bcd-linux build                                                                               # artifacts/BCD-...-linux.ipa
```

To try an engine from `build-obelisk-core.yml` (the `engine-core` branch) without a new IPA run, download that run's
`ObeliskCore-<commit>` artifact and, after `parts`:

```sh
./bcd-linux engine ~/Downloads/ObeliskCore-<commit>.zip   # checks its SHA-256 against the run's
./bcd-linux build                                         # the IPA now carries that engine
```

`parts` forgets it: run `engine` again after new parts.

Take new parts from GitHub when something outside `app/` changes: `wine`, `FEX`, `dxmt`, `build/`, the Wine DLLs, the
Linux engine in `third-party/obelisk-engine` (unless `engine` covers it), or resources such as the app icon.

`macho_sign.py` is from NXNative for Windows (MIT, its licence is in the file).

## Installing on a device with xtool (free Apple ID)

xtool re-signs an app with only the entitlements it knows on a free team, so BCD lost
`increased-memory-limit` even after GetMoreRam enabled it on the App ID. `xtool-keep-granted.patch` (for
xtool `27c3022`) puts back every entitlement the app asks for that the provisioning profile grants, as SideStore
does; one the profile lacks stays out, so the app still launches. Build the patched AppImage with xtool's own
Dockerfile (about 20 minutes, once):

```sh
git clone https://github.com/xtool-org/xtool.git ~/xtool-src && cd ~/xtool-src && git checkout 27c3022
git apply ~/bcd/tools/linux/xtool-keep-granted.patch
podman build --target build-xtool -t xtool-bcd .
podman create --name xtool-bcd-out xtool-bcd
podman cp xtool-bcd-out:/xtool/Linux/packages/xtool-x86_64.AppImage ~/.local/bin/xtool && podman rm xtool-bcd-out
```

`xtool install` then prints `Keeping entitlements the profile grants: ...`.

