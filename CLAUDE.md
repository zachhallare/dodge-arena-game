# Survive the Lab

Solo Roblox game: survive waves of lab hazards using movement only (move + jump). Full design: `docs/SPEC.md`. Read it before starting a phase.

## Rules
- **Code is edited in files and synced with Rojo. Never edit scripts in Studio.** Studio MCP is for playtesting and inspection only.
- Every file in `src/` starts with `--!strict`. Use `task.wait`/`task.spawn`/`task.delay` only, never the old `wait`/`spawn`/`delay`.
- **Server authority:** the server owns the timer and each run's hazard seed and start time, and decides every hit and fall (judged on the pure `Hazards` timeline, rewound by each player's delay). Clients only draw hazards. Never trust client reports or Touched events. Clients send intent only (for example `StartRun`), and the server validates it.
- Every tunable number goes in `src/shared/Config.luau`.
- Shared pure modules (`Config`, `Waves`, `Geometry`, `Hazards`, `Layouts`, later `Economy` and `Cosmetics`) use no Roblox APIs, use relative string requires, and are unit tested in `.lune/test.luau`.
- Hazard parts exist only on the client and come from its `HazardPool`. Never create or destroy them per wave.
- New service or controller: one `Loader.register(...)` line in `Main.server.luau` / `Main.client.luau`.
- UI: Scale sizes, `CoreUISafeInsets`, buttons at least 52 px (`Ui.button`).
- Original sci-fi look built from parts. Don't copy any existing game's style.
- **No git commands.** The user commits with GitHub Desktop. Give commands in PowerShell.
- Solo project: no worktrees or multi-person workflow.
- Nothing sold for Robux or ads may help survival. The "Future enhancements" list in the spec is read-only: never build or suggest those items unless Zach picks one.

## Phases
1. Solo runs: **built**.
1.5. Rotating arenas (ArenaService, Layouts): **built**. Dodge roll: tried and dropped, movement stays move + jump.
2. Shared arena rounds (RoundService). 3. ProfileStore saves, coins, leaderboard, anti-cheat. 4. Cosmetic shop, Robux coin packs, rewarded ad, lab announcer.

## Commands (PowerShell)
```powershell
./scripts/bootstrap.ps1        # first time: rokit install, wally install, quick verify
lune run verify                # format check, lint, tests, rojo build, type check
lune run verify --fix          # same, but auto-format
lune run test                  # unit tests only
rojo serve                     # live sync into Studio (Rojo plugin -> Connect)
```
