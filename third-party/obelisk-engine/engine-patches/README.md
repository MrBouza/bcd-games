# Our engine patches (MrBouza fork, not Twenty's)

Applied by `.github/workflows/build-obelisk-core.yml` after Twenty's patches, to Zagrios/FEX `2a17283` (`git -C voile/fex apply`).
They stay in this fork: FEX upstream does not take AI-written code.

| Patch | What |
|---|---|
| `fex-game-exe.patch` | The game's program is `OBH_GAME_EXE` (file name, case ignored, `;` between several names) instead of the fixed `RocketLeague.exe`. Unset or empty: `RocketLeague.exe`, so Rocket League behaves as with Twenty's engine. The game process gets what Twenty's engine gives Rocket League: no code cap, multi-block when `OBH_MULTIBLOCK_GAME_ONLY=1`, and no self-modifying-code checks only when `OBH_SMC_GAME_NONE=1`. |
