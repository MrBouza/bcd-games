# FEX code cache for iOS (ADR-0047), experimental

`fex-ios-diskcache-2a17283.patch` applies to Zagrios/FEX `2a17283` after `../2026-12-05/fex-ios-2a17283.patch`.
It enables FEX's upstream on-disk code cache (`DISKCACHE`, anonymous mode) on iOS:

- `JITPointers::GuestSlotPoolBase` is loaded from the thread state instead of being baked into each block as a
  constant (the 32 GiB guest slot reserve moves between launches);
- the cache key also covers MULTIBLOCK and the per-context SMC choice, and the slot layout is part of the hashed
  configuration;
- the cache reads guest bytes through `G2H` (guest addresses are not host addresses on iOS).

The engine library `libFEXCore.a` inside the ObeliskCore built on 8 Dec includes this patch. Madeira passes the
options through `OBH_FEX_CONFIG` (`DISKCACHE=1;DISKCACHEPATH=…;DISKCACHEFILEMAPPING=0`), set from
Settings › Runtimes › Wine Linux › FEX code cache (Off by default).

Status (9 Dec 2026): with the cache On the engine still ends within a second on an iPhone 18 Pro Max. Keep it Off.
`ADR-0047-fex-code-cache.fr.md` is the design record (French). Private patch, not proposed to FEX (FEX does not take
AI-assisted contributions).
