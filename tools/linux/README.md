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

Take new parts from GitHub when something outside `app/` changes: `wine`, `FEX`, `dxmt`, `build/`, the Wine DLLs, the
Linux engine in `third-party/obelisk-engine`, or resources such as the app icon.

`macho_sign.py` is from NXNative for Windows (MIT, its licence is in the file).
