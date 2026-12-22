# Madeira's DXMT patches

Changes to DXMT (the `dxmt` submodule) that live in this repository until
they are in DXMT's own repository. `apply.sh` applies them, in file-name
order, to the `dxmt` working tree before `build/dxmt-ios/build.sh` (the
native Direct3D 9 frontend in `libdxmt_combined.a`),
`build/wine-i386/build.sh` (the 32-bit DLLs) and
`build/windows-runtime/build.sh` (the 64-bit DLLs) build DXMT; it skips a
patch that is already applied, and `apply.sh --revert` takes them out. The
`dxmt` submodule pin does not change.

| Patch | What it fixes |
|---|---|
| `0001-d3d9-index-range-per-draw.patch` | A 32-bit Direct3D 9 indexed draw copies only the index bytes it reads, instead of the whole index buffer before every draw after a lock (Call of Duty: Black Ops drew at 2 to 20 FPS). `env.MADEIRA_D3D9_INDEX_RANGE = 0` goes back to the whole copy. Checked by `tests/host/check-d3d9-index-range.py` |
| `0002-d3d11-video-device-fallback.patch` | With `env.MADEIRA_D3D11_NO_VIDEO_DEVICE = 1`, refuse a Direct3D 11 device explicitly requested for video so Unity can fall back to CPU-backed Media Foundation samples. Ordinary rendering devices still work. |
| `0027-d3d9-vertex-range-per-draw.patch` | From BCD (BCD Material; off by default, on for Resident Evil 4 (2005) through the catalog test row): with `env.DXMT_D9_VB_RANGE = 1`, a 32-bit Direct3D 9 non-indexed draw (DrawPrimitive, fans included) copies only the vertices it reads of each bound vertex buffer, instead of the whole buffer before every draw after a lock (Resident Evil 4 (2005) drew at 4 FPS copying a 3.8 MB buffer about 210 times a frame). The vertex counterpart of the index range, with its rules; a stream that cannot be trusted with a range (instancing, a stride of 0, an element past the stride, one buffer on two streams) keeps the whole copy. `[d3d9-vertex-range]` lines in the log. Checked by `tests/host/check-dxmt-d9-vb-range.py` |

A patch must apply on the current `dxmt` pin. When the pin moves, rebase the
patches onto it (or drop a patch the new pin already covers).

0012 pass-time-trace-samplebuf (camhawk): the pass-time counter sample buffer asked for 131072 B (limit 32768), so the trace never started on A.A.U.; now 1024 slots.

0026 ps-pair-types (camhawk): airconv declares a pixel shader input with the paired vertex shader's type (env.MADEIRA_PS_PAIR_TYPES = 1; off = log lines only). Used by Pacific Drive's list v2; the D3D12 side is madeira-d3d12/src/unix/madeira_ir_unix.mm.
