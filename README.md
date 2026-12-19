# Survive the Lab

A solo Roblox game: you're a test subject in a sci-fi lab, and you survive waves of hazards using only movement (move and jump). The longer you last, the faster and denser the hazards get, and every two waves the test chamber reshapes itself around you.

Full design: [docs/SPEC.md](docs/SPEC.md). Working rules and commands: [CLAUDE.md](CLAUDE.md).

## Current features

- **Solo runs:** step on the lobby pad to get your own private test chamber, a 3-2-1 countdown, then survive. You have three hearts, and falling off ends the run. The results screen shows your time and best time, with a play-again button.
- **Four hazards:** rolling balls (step out of the lane), sweeping lasers (jump them), falling blocks with a pulsing shadow warning (leave the tile), and floor that flashes before it drops.
- **Endless waves** that ramp up in speed and density. Every wave is generated from a seed and checked so there is always a way to survive.
- **Rotating arenas:** every 2 waves the chamber changes in place, in a loop:
  - **Open Square:** the plain 9 × 9 floor.
  - **Pillar Room:** five tall pillars you can hide behind. They block balls and lasers.
  - **Donut Ring:** the centre is a death pit, balls roll round the ring both ways, and lasers spin around the centre.
  - **Islands:** five islands with short jumps between them. Outer islands sink one at a time and come back up, and the centre island never sinks.
- **Room changes:** an alarm, a banner naming the next room and red neon. Tiles that will vanish flash red, then the floor sinks and rises and pillars slide, with a rumble and camera shake. Anyone still on a flashing tile falls.
- **Fair on a laggy connection** (see below).
- Works on PC, phone (landscape) and controller.

## Controls

| Action | PC | Controller | Phone |
|---|---|---|---|
| Move | WASD or arrow keys | Left stick | Thumbstick |
| Jump | Space | A | Jump button |

## Setup (PowerShell)

You need Roblox Studio with the Rojo plugin. The command-line tools (Rojo, Lune, Selene, StyLua, luau-lsp) are installed by Rokit from `rokit.toml`.

First time only:

```powershell
./scripts/bootstrap.ps1
```

## Run it

Start live sync, then in Studio open the Rojo plugin and click **Connect**:

```powershell
rojo serve
```

Press **Play** in Studio and walk onto the glowing pad in the lobby.

To try a later room without playing up to it: before pressing Play, select Workspace in Studio and add a number attribute `DebugStartWave` (for example 7 for the first Islands wave). Add a boolean attribute `DebugNoHits` set to true to make hazards harmless while you look around (falls still count). Both only work in Studio. Delete them when you're done.

## Check your changes

```powershell
lune run verify
```

That runs the format check, lint, unit tests, a Rojo build and the type check. Use `lune run verify --fix` to auto-format first, or `lune run test` for the unit tests only.

## How hazards stay fair on a laggy connection

- Every run has a seed and a start time picked by the server. `src/shared/Hazards.luau` turns those into exactly where every hazard is at any moment, and how the room is shaped.
- Your client draws the hazards itself from that timeline (`HazardView`), so they move smoothly with no network delay.
- The server sees your character a little late (Roblox's buffering plus half your ping). So it checks hits against where the hazards were that long ago, which is what was on your screen. The rewind is capped at 0.4 s.
- Hit zones are also 80% of each hazard's visible size, to absorb jitter.
- Tune it in `src/shared/Config.luau`: `Config.Lag` and `Config.Damage.HitboxScale`.

To test it, start a playtest in Studio and set the network simulator to about 200 ms of latency (Studio's Test tab, or `settings().Network` in the command bar). Near-dodges that look clean should not cost a heart, and hazards that clearly touch you still should.

## Phase status

| Phase | What | Status |
|---|---|---|
| 1 | Solo runs, 4 hazards, waves, hearts, HUD, results | Built |
| 1.5 | Rotating arenas | Built |
| 2 | Shared arena rounds for everyone in the server | Planned |
| 3 | Saving, coins, best time, global leaderboard, anti-cheat | Planned |
| 4 | Cosmetic shop, Robux coin packs, rewarded ad, lab announcer | Planned |
