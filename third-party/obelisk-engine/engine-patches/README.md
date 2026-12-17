# Our engine patches (MrBouza fork, not Twenty's)

Applied by `.github/workflows/build-obelisk-core.yml` after Twenty's patches: `fex-*.patch` to Zagrios/FEX `2a17283`
(`git -C voile/fex apply`), then `voile-*.patch` to voile-lkd `6748f96` (`git -C voile apply`: fexdarwin and LKD), each in
name order.
They stay in this fork: FEX upstream does not take AI-written code.

| Patch | What |
|---|---|
| `fex-game-exe.patch` | The game's program is `OBH_GAME_EXE` (file name, case ignored, `;` between several names) instead of the fixed `RocketLeague.exe`. Unset or empty: `RocketLeague.exe`, so Rocket League behaves as with Twenty's engine. The game process gets what Twenty's engine gives Rocket League: no code cap, multi-block when `OBH_MULTIBLOCK_GAME_ONLY=1`, and no self-modifying-code checks only when `OBH_SMC_GAME_NONE=1`. |
| `fex-ra-dest-spill.patch` | Register allocator: iOS leaves FEX four dynamic GPRs (x18, x23 and x24 are taken; seven on Linux). When an op's sources held all four and stayed live past it, the spill search for its destination found nothing and the JIT thread died on a null node in `ConstrainedRAPass::AssignReg` (PaladinsEAC.exe, 32-bit, multi-block off, Dec 2026). For a destination it now spills the source used furthest away (stored before the op; the register is read by the op, then holds the result) and logs `[ra] ... spilled a live source` up to 8 times. If nothing at all can be spilled it logs the op and stops with a trap instead of a null access. |
| `fex-rep-string-regs.patch` | REP MOVS and REP STOS in 32-bit code: with segment bases the MemCpy op held six GPRs at once (two addresses, count, direction and two result registers) and MemSet five sources plus its result, against the four iOS leaves FEX, so the allocator had nothing to spill (`[ra] no spill candidate for IR op MemCpy (6 sources, pool of 4)`, PaladinsEAC.exe at guest rip 0x425bb1, Dec 2026). With a segment, MemCpy now gets no result registers and the final addresses are computed after it (address + count × DF × size, what the JIT wrote); MemSet gets the segment added beforehand and taken off its result. 64-bit code without segments is unchanged. |
| `fex-rip-store-64.patch` | CPUID, SYSCALL/INT and breakpoints store the guest RIP into the context before calling out. In 32-bit code that store was 4 bytes, so the upper half of `CPUState::rip` kept whatever 64-bit code (Wine's WoW64 side) had left there, and the CPUID handler's 64-bit `rip += size` resumed at a non-guest address: PaladinsEAC.exe went to 0x6fff0041a5ae right after a CPUID (registers still holding "GenuineIntel"), reported as `NoExec instruction in entry block` (Dec 2026). The store is now 8 bytes; the value is the 32-bit-masked entry offset, so the upper half is zero. |
| `fex-noexec-report.patch` | The decoder calls `obh_noexec_report` (if set) after `NoExec instruction in entry block`, with the address and whether it is inside the guest window. |
| `voile-noexec-report.patch` | fexdarwin sets `obh_noexec_report` to a report of the guest thread: process, registers, the module and VMA of the block address and of RIP, code around RIP, return addresses on the stack. At most 4 per process; reads only. |

`obelisk/ios/ObeliskHello/App/Engine.cpp` (not a patch, our copy of Twenty's source): `OBH_SLOT_POOL_MB` sizes the guest memory
pool (64 MiB blocks; 4096 to 49152, a multiple of 64; 32768 when unset, as before).
