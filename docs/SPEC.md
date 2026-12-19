# Survive the Lab: design spec

## Concept
A sci-fi test chamber. The player is a test subject who survives waves of hazards for as long as possible. Input is movement only (move + jump, no aiming), so it is equally fair on PC, mobile and console. The look is an original clean lab built from parts: white and grey panels, cyan light strips, and orange and red hazards.

## Goals
- A simple, replayable dodge game that plays the same on PC, mobile and console.
- A global survival-time leaderboard that keeps players coming back.
- Earn Robux through cosmetics and rewarded ads, never pay-to-win.
- Build rounds, saving, leaderboard and shop so the next game, Night Shift, can reuse them.

## Anti-goals
- No aiming or shooting, and nothing where mouse vs touch decides who wins.
- No pay-to-win: nothing bought with Robux or ads helps survival time or the leaderboard.
- No hazards beyond the 4 in Phase 1 until Phase 4 is done.
- Don't copy another game's lab, characters or announcer. The test chamber and its robots are original designs.

## Success metrics
- A solo run plays start to finish on PC and in Studio's mobile emulator with no errors in Output.
- Leaderboard survival times match the server's own timer.
- A speed or fly exploit test gets the run flagged and kept off the leaderboard.
- Coins and cosmetics survive leaving and rejoining a published test place.

## Definition of done (every phase)
- Plays start to finish in Studio, on PC and in the mobile emulator, with no errors in Output.
- `lune run verify` passes and CI is green.
- Pure shared modules have unit tests.
- Committed in GitHub Desktop before the next phase starts.

## Phases
| Phase | Scope | Status |
|---|---|---|
| 1 | Solo runs: lobby pad, private chamber, 4 hazards, waves, hearts, HUD, results | **Built** |
| 1.5 | Rotating arenas (4 layouts, room changes in place). A dodge roll was tried and dropped | **Built** |
| 2 | Shared arena: everyone in the server plays the same round, last one standing wins | Planned |
| 3 | Saving (ProfileStore), coins, best time, global leaderboard, movement anti-cheat | Planned |
| 4 | Cosmetic shop, Robux coin packs, rewarded ad for 2× coins, lab announcer | Planned |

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
| Server | SoloRunService, HazardService, DamageService, ArenaService | RoundService (2), AntiCheatService, DataService, LeaderboardService (3), ShopService (4) |
| Client | HudController, HazardView, ArenaFx, LobbyController, ResultsScreen | ShopController, CosmeticsController (4) |
| Shared (pure, Lune-tested) | Config, Waves, Geometry, Hazards, Layouts | Economy (3), Cosmetics (4) |
| Shared (Roblox) | Loader, Remotes, Theme | |

**Loader** (`src/shared/Loader.luau`): each system is a table with `Name` and optional `Init()` and `Start()`. Register it with one line in `Main.server.luau` or `Main.client.luau`. Every `Init` runs before any `Start`. Systems find each other with `Loader.get(name)` inside `Start`.

### Server authority
- The server owns the run timer (`os.clock()`), picks each run's seed and start time (so it owns where every hazard is at every moment), and decides every hit and fall from the replicated HumanoidRootPart position and the pure hazard timeline (`Hazards`). No `Touched` events and no client reports. Clients only draw hazards; nothing they compute counts.
- The client sends only `StartRun` (intent). The server validates it: the character is alive, the player isn't already in a run, the 2 s cooldown has passed, and the root is inside the pad bounds (checked on the server). The one exception is the Play Again window (60 s after a run's results).
- The HUD reads player attributes set by the server: `RunState`, `CountdownEndsAt`, `RunStartedAt`, `Hearts`, `Wave`, `InvulnerableUntil`. The client never computes anything that counts.
- **Lag compensation:** each client draws hazards itself at the current server time (`HazardView`), from the replicated `HazardSeed`, `HazardStart` and `ChamberOrigin` attributes. The server sees each character late, by Roblox's own buffering plus half the round-trip ping. So it judges hits against the hazards as they were that long ago: rewind = `Config.Lag.BaseDelaySeconds` (0.17) + `Player:GetNetworkPing()` / 2, smoothed, and capped at `Config.Lag.MaxRewindSeconds` (0.4). The ping is measured by the server, never reported by the client. A hit therefore counts only if the hazard overlapped the character where the player saw it.
- **Lag fairness:** on top of that, every hazard's hit zone is `Config.Damage.HitboxScale` (0.8) of its visible size, to absorb jitter. Laser hit zones shrink only in thickness, not length.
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
- Chambers are built the first time a slot is used and are reused afterwards. Each chamber also builds one cover pillar for every cell that holds a pillar in any layout, parked below the floor until needed. On release, the chamber goes back to the Open Square.

### Hazards (`shared/Hazards.luau`, `Services/HazardService.luau`, client `Controllers/HazardView.luau`, client `World/HazardPool.luau`)
| Hazard | Behaviour | Hit zone | Dodge |
|---|---|---|---|
| Rolling ball | Rolls along a row or column lane from one edge to the opposite edge | Sphere, radius × HitboxScale | Step out of the lane |
| Sweeping laser | A full-width bar at 1.2 studs height sweeps across the arena | Thin box, thickness × HitboxScale | Jump over it |
| Falling block | A pulsing shadow marks a tile for the warning time, then a block drops and stays briefly | Box × HitboxScale, only while falling and for 0.15 s after landing | Leave the shadowed tile |
| Crumbling floor | An outer ring flashes orange and red for 2.5 s, then sinks away until the next room change (in Islands, a whole island sinks and later rises) | Falling through ends the run | Move inward, or to another island |

- Rings crumble in the last wave of a layout's turn: 1 ring on the first trip round the layouts, 2 on the second, then 3 (`Config.Floor.RingsByLoop`), capped per layout. The next room change brings them back. The centre `MinSafeSide` × `MinSafeSide` tiles never crumble.
- `Hazards` (pure) is the run's timeline: waves run back to back from `HazardStart`, each generated by `Waves.generate(wave, seed)`. For any server time it gives every active hazard's position (`centerAt`) and hit shape (`hitAt`), using the same paths the validator uses.
- Hazards are not parts on the server. Each Heartbeat, `HazardService` advances the wave (the `Wave` attribute), `ArenaService` moves the room's real tile and pillar parts to match the timeline, and then `DamageService:CheckRun` judges hits.
- Each client's `HazardView` draws its own run's balls, lasers, blocks and shadows every frame from the timeline. Parts come from the client's `HazardPool` (pre-warmed, grows if empty), and nothing is created or destroyed per wave. Falling blocks collide on the client, which owns the character's physics. At death the client freezes hazards where they were. The next wave's plan is generated a frame ahead of time so the wave boundary doesn't hitch.

### Damage (`Services/DamageService.luau`)
- Body box: ±1 stud around the root on X and Z, from the feet (`root.Y − HipHeight − root.Size.Y/2`) up to 2.5 studs above the root. So jumping lifts the feet over lasers.
- Hit: −1 heart, then 1 s of invincibility (the character blinks on the client) and a knockback impulse. At 0 hearts the run ends.
- Falling ends the run at once. The Humanoid never takes damage, because hearts are separate from health.

### Waves (`src/shared/Waves.luau`, pure)
- `Waves.generate(wave, seed) → WavePlan { duration, intensity, layout, change, events }`. It is deterministic for the same (wave, seed), and the server picks a new seed for every run. `layout` is the wave's room and `change` is true when the wave opens with a room change.
- **Durations:** waves 1–3 last 15–20 s (`EarlyWaves`, `EarlyMinDuration`, `EarlyMaxDuration`). Later waves last 20–30 s.
- **Intensity** ramps linearly from 0 (wave 1) to 1 (wave 6). It drives:
  - the event interval: 1.6 → 0.9 s
  - the burst size: 1 → 3
  - the ball speed: 18 → 30
  - the laser speed: 11 → 20
  - the block warning time: 1.3 → 0.75 s

  After the ramp, the interval keeps shrinking by ×0.92 per wave, down to 0.45 s.
- **Hazard types:** balls and blocks from wave 1, lasers from wave 2. The first events of every wave cycle through all unlocked types in random order, so each type appears within about 10 s.
- **Target:** an average player dies at around 60–90 s (wave 4 starts at about 53 s), and a good player passes 2 minutes (wave 6 ends at about 127 s). An idle player who never moves died at about 33 s in the Phase 1 playtest.
- Every event finishes before its wave ends, so waves never overlap.

**Safe-path rule.** The arena is a 9 × 9 cell grid, and time is split into 0.5 s steps. In one step, a player at WalkSpeed 16 can cross one 8-stud tile. A cell is *threatened* in a step if any of these hold:
- a ball (radius + body half-width) sweeps over it during that step,
- a block is falling on it or lingering there,
- its ring is crumbled or flashing, or its island is sinking, sunk or rising,
- it is floor that is still rising during a room change.

Cells that aren't floor in the wave's layout (pillars, the Donut pit, the space around islands) are never safe. An island gap cell can be crossed with a jump but never stood in: the player can be in it for one step only, coming straight from solid floor, and gap cells don't count as safe ground.

Lasers never threaten a cell, because they are always below jump height (a Config test enforces this). Balls that hit a pillar stop there, so cells behind a pillar are never threatened by that ball. Starting from every safe cell, the player's reachable set moves forward one step at a time. It can grow by one cell (4-neighbour) into cells that are safe in the next step. It must never be empty. The generator adds events one at a time and keeps each one only if the rule still holds. Checks are incremental from the event's first step, which takes about 4 ms per wave in Lune. So every returned plan passes `Waves.validate`.

### UI (client)
- Phones play **landscape only**: `StarterGui.ScreenOrientation = LandscapeSensor`, set in `default.project.json`. That gives a wider view of the arena and the standard thumbstick and jump layout. The UI still scales for narrow screens.
- `Ui.luau` helpers: everything is Scale-sized with `UISizeConstraint` limits. ScreenGuis use `ScreenInsets.CoreUISafeInsets`. Text uses TextScaled with `UITextSizeConstraint`. Buttons are at least 52 px.
- The HUD is a top-centre bar with the wave, the survival time and the hearts, away from the mobile thumbstick and jump button. The countdown shows large in the centre. A red flash plays on each hit.
- The lobby hint sits at the top centre while not in a run. The results panel is a centred modal.

---

## Phase 1.5: rotating arenas (built)

### Arenas (`Services/ArenaService.luau`, shared `Layouts.luau`, client `Controllers/ArenaFx.luau`)
- The chamber changes shape every 2 waves (`Config.Arena.WavesPerLayout`), in a fixed order that loops (`Config.Arena.Order`): **Open Square, Pillar Room, Donut Ring, Islands**. Waves 1–2 are the Open Square, 3–4 the Pillar Room, and so on.
- **Layouts are data** in the pure `Layouts` module: each of the 81 cells is solid floor, an island gap (TRANSIT) or nothing (VOID), plus the pillar cells, islands, ball lanes or ball rings, laser style and how many rings may crumble.
- **The room is part of the timeline.** `Hazards.floorAt(timeline, time)` gives every tile's height, visibility, collision and flash, every pillar's height, and whether the alarm is on. The server (`ArenaService`) moves the real parts to match, and the client (`ArenaFx`) plays the effects from the same function, so they agree without extra remotes.
- **Room change** (the first wave of each layout): no hazards for `FlashSeconds + MoveSeconds` (2.5 + 1.5 = 4 s).
  - Warning (2.5 s): tiles that will vanish flash red and orange, the neon trim turns red, an alarm sounds and a banner names the next room.
  - Move (1.5 s): flashing tiles drop away at once (anyone on one falls and the run ends), new floor rises from below, and pillars slide up or down, with a rumble and a light camera shake. Rings that crumbled in the last wave come back.
  - Every vanishing tile is within a short walk of floor that stays (a test checks every pair of layouts).
- **Pillar Room:** five tall pillars (14 studs, well above jump height) at (3,3), (7,3), (3,7), (7,7) and (5,5). They are real collidable parts, so they block movement. Balls stop at the first pillar in their lane. A sweeping laser shines from one side, and its beam is cut short at the first pillar, so standing behind a pillar is real cover (both drawn and judged). Falling blocks target any open cell. Only rings 1–2 can crumble, so the floor around pillars stays whole.
- **Donut Ring:** the centre 3 × 3 is a death pit. Balls rise out of the floor (harmless while rising, `BallRiseSeconds`) and roll round one of the three rings, clockwise or anticlockwise, for half a lap. Lasers spin around the centre, from the pit edge to the floor edge, for half a turn (jump them as they pass). No crumbling.
- **Islands:** five islands in a plus shape: the 3 × 3 centre and four 3 × 2 outer islands, with 4-stud gaps (a running jump covers about 8 studs). Island edge tiles reach into the gap cells to make the gaps exactly `Config.Arena.Islands.Gap`. Balls roll only along the three lanes through the centre cross. Every `SinkInterval` (9 s) one outer island flashes, sinks, stays down `SunkSeconds` (5 s) and rises again over 1.5 s. Only one island is down at a time, and the centre island never sinks. Falling blocks avoid sinking islands.
- **Testing in Studio:** set the workspace attribute `DebugStartWave` (a number) before starting a run to begin at that wave, and `DebugNoHits = true` to make hazards harmless (falls still count). Both only work in Studio. Remove them afterwards.

### Dodge roll: dropped (2026-12-19)
- A dodge roll with stamina was built, playtested and then removed. Movement stays move + jump only, so positioning is the skill: every hazard is telegraphed, and the rooms (pits, island gaps, sinking islands, flashing tiles) threaten you by distance at walking speed. It also keeps the safe-path rule exact (it assumes walking speed) and the Phase 3 speed check simple.

## Phase 2: shared arena (planned)
- **RoundService:** a lobby queue pad. When `Config.Round.MinPlayers` players are queued, a countdown starts. Everyone is teleported into one large chamber from the same `ChamberBuilder`, with a bigger grid from Config.
- It reuses `Waves`, `HazardService` and `DamageService`. To do that, generalise `Run` to hold a set of players, each with their own hearts and i-frames, while hazards stay shared. Players who are eliminated spectate.
- Last one standing wins. If everyone dies in the same frame, the round is a draw. The round result is shown to everyone.
- Solo runs stay available while a round is running. New joiners wait in the lobby for the next round.
- Up to 12 players per server. Test with Studio's Clients and Servers mode using 2 to 3 players.
- Safe path: same rule. Optionally use a bigger grid with balls in more lanes.

## Phase 3: saving, leaderboard, anti-cheat (planned)
- **DataService:** ProfileStore via Wally. Keys are `Player_<UserId>`, so automated right-to-be-forgotten requests work. The profile holds `coins`, `bestSoloMs`, `ownedCosmetics`, `equipped` and `purchaseHistory`. A session lock is released on leave.
- **Economy** (shared, pure, tested): coins = floor(seconds survived × `Config.Economy.CoinsPerSecond`). Coins are paid on run end by the server only.
- **LeaderboardService:** an OrderedDataStore of the best **solo** time in integer milliseconds. It is written only when the run beats the stored best and isn't flagged. A lobby board shows the top N with cached reads. Rounds never count.
- **AntiCheatService:** samples each running player's root on the server (position, velocity, grounded raycast):
  - **speed:** horizontal speed above WalkSpeed × tolerance, ignoring a short window after knockback.
  - **fly:** airtime longer than the maximum jump airtime plus tolerance while not falling.
  - **noclip:** a raycast between samples crosses a collidable part.

  A flagged run still shows results and pays coins, but is never submitted to the leaderboard. Flags are logged with the reason.
- Anti-cheat lands before the leaderboard goes live, with an exploit pass where speed and fly tests must get flagged.
- **Saving:** every profile carries a version number, so new fields get a migration instead of a wipe. Save on leave and in `BindToClose`. If a save fails, the game keeps running and retries, and the player sees a small "progress not saved" note.

## Phase 4: shop (planned)
- **Cosmetics** (shared, pure catalogue): trails, death effects and auras, with id, price and rarity. **Cosmetic only. Nothing sold may help survival.**
- **ShopService:** buy with coins (validated on the server against the profile) and equip.
- **Robux coin packs:** developer products handled through `MarketplaceService.ProcessReceipt`. It is idempotent through `purchaseHistory` keyed by PurchaseId, and returns `PurchaseGranted` only after the profile has saved.
- **Rewarded ad:** an optional button on the results screen doubles that run's coins. It never grants hearts, shields or anything else that affects gameplay.
- **Client:** ShopController (shop UI in the lobby) and CosmeticsController (applies the equipped trail and aura, plays the death effect).
- **Lab announcer**, voiced by Zach: lines at run start, room changes, last heart and death. Subtitles first, audio clips later. An original character.
- Robux purchases and ads only work in a published game, so publish a private test version first. Check Roblox's rewarded-ad eligibility rules before starting.

---

## Future enhancements (do not build)
Reference only. Don't implement or suggest these until every phase's definition of done is met **and** Zach explicitly picks one.
- More hazards: flame vents, gravity flip zones, robot drones that chase you
- Daily challenge run with a fixed pattern and its own leaderboard
- Hardcore mode (one hit and you're out) with its own leaderboard
- Weekly leaderboard resets with badge rewards
- Co-op mode where two test subjects share one set of hearts
- Reuse rounds, saving, leaderboard and shop for Night Shift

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
- **Conclusion:** `HitboxScale` 0.8 removes only about 0.6 studs from a ball and 0.05 studs from a laser, which is not enough alone.
- **Remeasured after the change (2026-12-19).** The server wrote its own view of the character into attributes every frame, and the client matched each one against its true path, both timed on the server clock. Medians while walking: **0.167 s** with no simulated lag, and **0.263 s** at 204 ms round trip (90% of samples 0.23–0.31 s). The difference is half the ping, so rewind = 0.17 + ping / 2. The earlier figures above were about 0.07 s high, because the old method measured differently.
- **Decided and built (2026-12-19):** lag compensation, as described under Server authority. Clients draw hazards from the replicated timeline, and the server rewinds hazards by each player's delay (cap 0.4 s, so it covers the 200 ms case). Trade-off: clients can compute upcoming hazards from the seed. That gives little in a game where every hazard is already telegraphed.

## Tuning notes
- All numbers live in `src/shared/Config.luau`. Run length is driven mainly by `Waves.RampWaves`, `EventInterval`, `BurstCount` and the hazard speeds.
- Arena numbers live in `Config.Arena` (layout order, room-change timing, pillar cells and height, Donut speeds, island gap and sink timing) and `Config.Floor.RingsByLoop`.
- Playtest tuning still needed: whether the room changes feel readable (4 s pause), whether island sinks every 9 s are too often, whether Donut spinning lasers are too fast late on, whether typical runs land at 1–2 minutes, whether the knockback strength feels right, and whether near-dodges feel fair at 200 ms latency (tune `Config.Lag.BaseDelaySeconds` if hits feel early or late).
