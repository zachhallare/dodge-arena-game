# Survive the Lab: design spec

## Concept
A sci-fi test chamber. The player is a test subject who survives waves of hazards for as long as possible. Input is movement only (move + jump, no aiming), so it is equally fair on PC, mobile and console. The look is an original clean lab built from parts: white and grey panels, cyan light strips, and orange and red hazards.

## Phases
| Phase | Scope | Status |
|---|---|---|
| 1 | Solo runs: lobby pad, private chamber, 4 hazards, waves, hearts, HUD, results | **Built** |
| 2 | Shared arena: everyone in the server plays the same round, last one standing wins | Planned |
| 3 | Saving (ProfileStore), coins, best time, global leaderboard, movement anti-cheat | Planned |
| 4 | Cosmetic shop, Robux coin packs, rewarded ad for 2× coins | Planned |

---

## Architecture

### Layout and Rojo mapping
| Folder | Roblox location |
|---|---|
| `src/shared` | `ReplicatedStorage.Shared` |
| `Packages` (Wally) | `ReplicatedStorage.Packages` (optional until a dependency exists) |
| `src/server` | `ServerScriptService.Server` |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` |

`Workspace.StreamingEnabled` is off in the project file. Chambers are hundreds of studs from the lobby, and Phase 1 is small enough not to need streaming. If streaming is turned on later, call `Player:RequestStreamAroundAsync` before teleporting players.

### Systems
| Side | Phase 1 | Later |
|---|---|---|
| Server | SoloRunService, HazardService, DamageService | RoundService (2), AntiCheatService, DataService, LeaderboardService (3), ShopService (4) |
| Client | HudController, LobbyController, ResultsScreen | ShopController, CosmeticsController (4) |
| Shared (pure, Lune-tested) | Config, Waves, Geometry | Economy (3), Cosmetics (4) |
| Shared (Roblox) | Loader, Remotes | |

**Loader** (`src/shared/Loader.luau`): each system is a table with `Name` and optional `Init()` and `Start()`. Register it with one line in `Main.server.luau` or `Main.client.luau`. Every `Init` runs before any `Start`. Systems find each other with `Loader.get(name)` inside `Start`.

### Server authority
- The server owns the run timer (`os.clock()`), spawns and moves every hazard, and decides every hit and fall from the replicated HumanoidRootPart position and its own hazard volumes. No `Touched` events and no client reports.
- The client sends only `StartRun` (intent). The server validates it: the character is alive, the player isn't already in a run, the 2 s cooldown has passed, and the root is inside the pad bounds (checked on the server). The one exception is the Play Again window (60 s after a run's results).
- The HUD reads player attributes set by the server: `RunState`, `CountdownEndsAt`, `RunStartedAt`, `Hearts`, `Wave`, `InvulnerableUntil`. The client never computes anything that counts.
- **Lag fairness:** the server sees players 0.1–0.3 s late on mobile data. Every hazard's hit zone is `Config.Damage.HitboxScale` (0.8) of its visible size, so close dodges that looked clean on the player's screen don't cost a heart. Laser hit zones shrink only in thickness, not length. Check feel with Studio's network simulator at about 200 ms.
- Knockback: the server decides direction and strength, and the owning client applies it, because the character is client-owned. Ignoring it gives a cheater nothing important. Phase 3 anti-cheat covers movement.

### Remotes (`src/shared/Remotes.luau`)
| Name | Direction | Payload |
|---|---|---|
| `StartRun` | client → server | none (intent only) |
| `RunEnded` | server → client | survivalSeconds, bestSeconds, wave, isNewBest, reason |
| `Knockback` | server → client | direction, horizontal speed, upward speed |

---

## Phase 1: solo runs (built)

### Flow
1. The player spawns in the lab lobby (built from code by `LobbyBuilder`). They step on the glowing **Solo Pad**.
2. While the player is on the pad, `LobbyController` fires `StartRun` every `Config.Run.PadResendSeconds`. `SoloRunService` validates it and acquires a chamber slot. The server's view of the player lags a few tenths of a second, so if the player is not on the pad yet, the server keeps re-checking its own view for `Config.Run.PadGraceSeconds` before rejecting.
3. The player is teleported to the chamber centre and frozen (WalkSpeed and JumpPower 0) for a 3 s countdown. `TransitionController` covers both teleports (lobby → chamber and back) with "blast doors" (`Config.Transition`). The doors close as soon as the client sends the request, and open once the new position has arrived. They are visual only.
4. Running: the server timer starts, and `HazardService` runs wave 1 with a fresh random seed. A new wave arrives every 20–30 s.
5. The run ends when hearts reach 0, the player falls (below the floor by `FallDepth` or past the edge by `BoundsMargin`), the character resets, or the player leaves.
6. **Death moment** (`Config.Run.DeathSeconds`, 2.5 s). The server fixes the final time and the session best at the instant of death, then sets `RunState = "Dead"` along with `DeathTime` and `DeathReason`. During the moment:
   - Hazards freeze, because only Running runs are stepped.
   - The player can't move. A fall freezes the character mid-air (the root is anchored), and the final hit knocks the character back harder and topples it (`PlatformStand` on the client).
   - The `DeathMoment` client controller shows a big "TEST FAILED" banner with the survival time and plays a short sound through the Audio API, using `rbxasset://sounds/electronicpingshort.wav`, which ships with Roblox.
   - Leaving or resetting during the moment skips the rest of it.
7. The player is teleported back to the lobby. The results screen shows survival time, the session best (server memory) and the wave reached, with **Play Again** and **Lobby** buttons.

### Chambers (`World/ChamberBuilder.luau`)
- Slot `n` has its floor-corner origin at `x = n × Spacing (400) − L/2`, `y = 100`. The arena is 72 studs (9 × 9 tiles of 8 studs). Including hazard margins, a chamber covers under 120 studs, so chambers never overlap each other or the lobby.
- The floor is an open platform floating in the void, with a neon trim along the edges. Falling off the edge ends the run. Decorative glass pillars and lights have no collision.
- Chambers are built the first time a slot is used and are reused afterwards. On release, crumbled tiles are restored.

### Hazards (`Services/HazardService.luau`, `World/HazardPool.luau`)
| Hazard | Behaviour | Hit zone | Dodge |
|---|---|---|---|
| Rolling ball | Rolls along a row or column lane from one edge to the opposite edge | Sphere, radius × HitboxScale | Step out of the lane |
| Sweeping laser | A full-width bar at 1.2 studs height sweeps across the arena | Thin box, thickness × HitboxScale | Jump over it |
| Falling block | A pulsing shadow marks a tile for the warning time, then a block drops and stays briefly | Box × HitboxScale, only while falling and for 0.15 s after landing | Leave the shadowed tile |
| Crumbling floor | An outer ring flashes orange and red for 2.5 s, then disappears for the rest of the run | Falling through ends the run | Move inward |

- Rings crumble on waves 3, 5 and 8, up to `Config.maxCrumbleRings()`. The centre `MinSafeSide` × `MinSafeSide` tiles never crumble.
- All hazard parts come from `HazardPool` (pre-warmed in ServerStorage, grows if empty). Nothing is created or destroyed per wave.
- The server moves anchored parts by CFrame each Heartbeat, along the paths computed by `Waves` (the same maths the validator uses). Right after moving a run's hazards, `DamageService:CheckRun` judges hits.

### Damage (`Services/DamageService.luau`)
- Body box: ±1 stud around the root on X and Z, from the feet (`root.Y − HipHeight − root.Size.Y/2`) up to 2.5 studs above the root. So jumping lifts the feet over lasers.
- Hit: −1 heart, then 1 s of invincibility (the character blinks on the client) and a knockback impulse. At 0 hearts the run ends.
- Falling ends the run at once. The Humanoid never takes damage, because hearts are separate from health.

### Waves (`src/shared/Waves.luau`, pure)
- `Waves.generate(wave, seed) → WavePlan { duration, intensity, startCrumbled, events }`. It is deterministic for the same (wave, seed), and the server picks a new seed for every run.
- **Durations:** waves 1–3 last 15–20 s (`EarlyWaves`, `EarlyMinDuration`, `EarlyMaxDuration`). Later waves last 20–30 s.
- **Intensity** ramps linearly from 0 (wave 1) to 1 (wave 6). It drives:
  - the event interval: 1.6 → 0.9 s
  - the burst size: 1 → 3
  - the ball speed: 18 → 30
  - the laser speed: 11 → 20
  - the block warning time: 1.3 → 0.75 s

  After the ramp, the interval keeps shrinking by ×0.92 per wave, down to 0.45 s.
- **Hazard types:** balls and blocks from wave 1, lasers from wave 2. The first events of every wave cycle through all unlocked types in random order, so each type appears within about 10 s.
- **Target:** an average player dies at around 60–90 s (wave 4 starts at about 53 s), and a good player passes 2 minutes (wave 6 ends at about 127 s). An idle player who never moves died at about 33 s in the playtest.
- Every event finishes before its wave ends, so waves never overlap.

**Safe-path rule.** The arena is a 9 × 9 cell grid, and time is split into 0.5 s steps. In one step, a player at WalkSpeed 16 can cross one 8-stud tile. A cell is *threatened* in a step if any of these hold:
- a ball (radius + body half-width) sweeps over it during that step,
- a block is falling on it or lingering there,
- its ring is crumbled or flashing.

Lasers never threaten a cell, because they are always below jump height (a Config test enforces this). Starting from every safe cell, the player's reachable set moves forward one step at a time. It can grow by one cell (4-neighbour) into cells that are safe in the next step. It must never be empty. The generator adds events one at a time and keeps each one only if the rule still holds. Checks are incremental from the event's first step, which takes about 4 ms per wave in Lune. So every returned plan passes `Waves.validate`.

### UI (client)
- Phones play **landscape only**: `StarterGui.ScreenOrientation = LandscapeSensor`, set in `default.project.json`. That gives a wider view of the arena and the standard thumbstick and jump layout. The UI still scales for narrow screens.
- `Ui.luau` helpers: everything is Scale-sized with `UISizeConstraint` limits. ScreenGuis use `ScreenInsets.CoreUISafeInsets`. Text uses TextScaled with `UITextSizeConstraint`. Buttons are at least 52 px.
- The HUD is a top-centre bar with the wave, the survival time and the hearts, away from the mobile thumbstick and jump button. The countdown shows large in the centre. A red flash plays on each hit.
- The lobby hint sits at the top centre while not in a run. The results panel is a centred modal.

---

## Phase 2: shared arena (planned)
- **RoundService:** a lobby queue pad. When `Config.Round.MinPlayers` players are queued, a countdown starts. Everyone is teleported into one large chamber from the same `ChamberBuilder`, with a bigger grid from Config.
- It reuses `Waves`, `HazardService` and `DamageService`. To do that, generalise `Run` to hold a set of players, each with their own hearts and i-frames, while hazards stay shared. Players who are eliminated spectate.
- Last one standing wins. If everyone dies in the same frame, the round is a draw. The round result is shown to everyone.
- Solo runs stay available while a round is running.
- Safe path: same rule. Optionally use a bigger grid with balls in more lanes.

## Phase 3: saving, leaderboard, anti-cheat (planned)
- **DataService:** ProfileStore via Wally. Keys are `Player_<UserId>`, so automated right-to-be-forgotten requests work. The profile holds `coins`, `bestSoloMs`, `ownedCosmetics`, `equipped` and `purchaseHistory`. A session lock is released on leave.
- **Economy** (shared, pure, tested): coins = floor(seconds survived × `Config.Economy.CoinsPerSecond`). Coins are paid on run end by the server only.
- **LeaderboardService:** an OrderedDataStore of the best **solo** time in integer milliseconds. It is written only when the run beats the stored best and isn't flagged. A lobby board shows the top N with cached reads. Rounds never count.
- **AntiCheatService:** samples each running player's root on the server (position, velocity, grounded raycast):
  - **speed:** horizontal speed above WalkSpeed × tolerance, ignoring a short window after knockback.
  - **fly:** airtime longer than the maximum jump airtime plus tolerance while not falling.
  - **noclip:** a raycast between samples crosses a collidable part.

  A flagged run still shows results and pays coins, but is never submitted to the leaderboard. Flags are logged.

## Phase 4: shop (planned)
- **Cosmetics** (shared, pure catalogue): trails, death effects and auras, with id, price and rarity. **Cosmetic only. Nothing sold may help survival.**
- **ShopService:** buy with coins (validated on the server against the profile) and equip.
- **Robux coin packs:** developer products handled through `MarketplaceService.ProcessReceipt`. It is idempotent through `purchaseHistory` keyed by PurchaseId, and returns `PurchaseGranted` only after the profile has saved.
- **Rewarded ad:** an optional button on the results screen doubles that run's coins. It never grants hearts, shields or anything else that affects gameplay.
- **Client:** ShopController (shop UI in the lobby) and CosmeticsController (applies the equipped trail and aura, plays the death effect).

---

## Toolchain
- Rokit pins rojo, wally, selene, stylua, luau-lsp and lune (see `rokit.toml`).
- `lune run verify` runs the format check, selene lint, Lune tests, `rojo build`, and a luau-lsp type check against the Roblox definitions (downloaded to `.cache/`).
- GitHub Actions runs verify on every push. `scripts/bootstrap.ps1` sets up a fresh clone.

## Lag measurements (Studio playtest, 2026-12-19)
These compare when the client and the server each saw the walking character cross the same spot, both timed with `workspace:GetServerTimeNow()`.
- **No simulated lag:** the server sees the player about **0.2–0.28 s** late. That delay comes from Roblox's own buffering of character movement, not the network.
- **About 200 ms round trip** (100 ms each way): about **0.32–0.40 s** late, so roughly **5–6 studs** behind at walk speed.
- Hazards are moved by the server, so the client also sees them late. The total mismatch between what the player sees and what the server judges adds up both delays.
- **Conclusion:** `HitboxScale` 0.8 removes only about 0.6 studs from a ball and 0.05 studs from a laser. That is not enough alone. **Open decision:** lag compensation. The recommended fix:
  1. Clients render hazards locally from the replicated plan, using the seed and the wave start time in server time. `Waves` is deterministic, so the client and the server agree on where every hazard is at any server time.
  2. The server judges each hit against hazard positions rewound by that player's estimated delay, capped (for example at 0.35 s) so a lagging or cheating client can't gain much.

## Tuning notes
- All numbers live in `src/shared/Config.luau`. Run length is driven mainly by `Waves.RampWaves`, `EventInterval`, `BurstCount` and the hazard speeds.
- Playtest tuning still needed: whether typical runs land at 1–2 minutes, whether the knockback strength feels right, and whether HitboxScale feels fair at 200 ms latency.
