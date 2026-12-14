# Wine Linux guest files (`obelisk-guestfiles`)

The small Linux guest set that the Wine Linux page's diagnostics start (and the Wine copy used when no runtime is
installed). BCD does not build it: the opt-in packaging step copies it, unchanged, from Madeira 0.2.183-eac's IPA.

| | |
|---|---|
| Where the build takes it | https://github.com/User-8753102/madeira-linux/releases/download/0.2.183-eac/Madeira-0.2.183-eac.ipa, `Payload/Madeira.app/obelisk-guestfiles/` |
| IPA SHA-256 (checked by the build) | `c39ed9209e2a38741cd11a91225f98624eadd6e3c2645052fbd087f61817a3f2` |
| Also in Twenty's kit (13 Dec 2026) | `prebuilt/obelisk-guestfiles-0.2.183-eac.tar.xz`, SHA-256 `4368814d73a7fafe7bdea0898ce302888d289fb1f23f580a44476a09320a5f38` |
| `runtime-id.txt` (kit copy) | `c80316d3368bff5920eb4307dd12325cd75c267720442be68548f8ad1fd2b68c` |
| How it was made | `source/tools/obelisk/stage-guest.py` (files copied from the root of a Voile runtime, symlinks replaced by real files) |

It holds the files below, copied from Zagrios's Voile **v26.3.0-24** runtime (its `PROVENANCE.txt`). Voile v26.3.0-24
is tag `100274de9f13495f037851e1a661382e72cc740d` of https://github.com/Zagrios/Voile; its `linux/root/lock.json`
pins the Debian packages and `scripts/build-linux.sh` builds the Linux Wine.

| Files | Package, exact version | Source | Licence |
|---|---|---|---|
| `wine/` (bin, lib, share) | voile-wine, Wine 11.0 (Proton-based), built by Voile's `scripts/build-linux.sh` | https://github.com/Zagrios/voile-wine at `c73715a9189dcdbf406201ff3a15c00e1d41997b` (Voile v26.3.0-24's `wine` submodule) | LGPL-2.1-or-later (Wine); Proton parts under their own licences |
| `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6` | glibc `2.41-12+deb13u4` (Debian trixie) | https://sources.debian.org/src/glibc/2.41-12+deb13u4/ | LGPL-2.1-or-later |
| `dash` | dash `0.5.12-12` | https://sources.debian.org/src/dash/0.5.12-12/ | BSD-3-Clause and GPL-2.0-or-later parts |
| `cat`, `true`, `uname` | coreutils `9.7-3` | https://sources.debian.org/src/coreutils/9.7-3/ | GPL-3.0-or-later |
| `libgcc_s.so.1` | gcc-14 `14.2.0-19` | https://sources.debian.org/src/gcc-14/14.2.0-19/ | GPL-3.0-or-later with the GCC Runtime Library Exception |
| `libfreetype.so.6` | freetype `2.13.3+dfsg-1+deb13u1` | https://sources.debian.org/src/freetype/2.13.3+dfsg-1+deb13u1/ | FreeType License (FTL) or GPL-2.0 |
| `libz.so.1` | zlib `1:1.3.dfsg+really1.3.1-1` | https://sources.debian.org/src/zlib/1:1.3.dfsg+really1.3.1-1/ | Zlib |
| `libbz2.so.1.0` | bzip2 `1.0.8-6` | https://sources.debian.org/src/bzip2/1.0.8-6/ | bzip2-1.0.6 |
| `libpng16.so.16` | libpng1.6 `1.6.48-1+deb13u5` | https://sources.debian.org/src/libpng1.6/1.6.48-1+deb13u5/ | libpng-2.0 |
| `libbrotlicommon.so.1`, `libbrotlidec.so.1` | brotli `1.1.0-2` | https://sources.debian.org/src/brotli/1.1.0-2/ | MIT |

The Debian binary packages are those of `lock.json` (deb.debian.org pool, trixie amd64). Each package's full
copyright file is in its source above (`debian/copyright`). If a source page moves, https://snapshot.debian.org has
every version.

Nothing here is modified: no file is patched, and no Windows DLL a game loads and no anti-cheat file is touched.
