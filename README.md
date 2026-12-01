# Tidebound

Roblox source for *Tidebound: Relics of the Shattered Sea*. The design doc is the source of truth for rules and numbers; config files in `src/shared/Config` hold every number so they can be tuned without touching logic.

## Setup

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then run `rokit install` (Rojo, Selene, StyLua).
2. Run `rojo serve` and connect the Rojo plugin in Studio.
3. In Studio: Game Settings → Security → turn on **Enable Studio Access to API Services** (DataStores and MemoryStores). Without it, everything still runs, but nothing saves.
4. Add `ProfileStore.luau` (github.com/MadStudioRoblox/ProfileStore) to `src/server/Vendor/` for saved player data.
5. Press Play in an empty place: the server builds this sea's islands.

## Before going live

| What | Where |
| --- | --- |
| Place IDs for every place (Tide Gate, 4 seas, Crucible, match place, Raid place) | `src/shared/Config/Places.luau` |
| Developer products: Doubloon packs, the Tide Pass; the Supporter game pass | `src/shared/Config/EconomyConfig.luau` |
| Game passes: 2x Gold (400 R$), Triple Blade (700), 2x Mastery (450), +3 Fruit Storage (250), Fast Sailing (300). Create each on the Creator Dashboard (Monetization → Passes), set the price there, paste its ID into `GamePasses` | `src/shared/Config/EconomyConfig.luau` |
| Admin user IDs | `src/server/Services/AdminService.luau` (`ADMINS`) |
| Update log, Discord link, community vote | `src/shared/Config/UpdateLog.luau` |
| Private servers | Creator Dashboard → game settings |

Each place runs the same code; it picks its role from its place ID (or `workspace.PlaceRole` / `workspace.Sea` attributes in Studio): `TideGate`, `VerdantReach`, `SunscarSea`, `GalewindExpanse`, `TheFracture`, `Crucible`, `CrucibleMatch`, `Raid` (raids and crew sieges).

## Testing

* **Data self-test** runs by itself on every Play in Studio. Failures appear in the red box on screen and in Output.
* **UI self-test**: press F8 (Admin panel) → *Run UI test*. It opens every screen and lists text that's cut off, overlapping or outside its panel. Use Studio's Device Emulator to test phone and tablet sizes.
* **Test a game pass before it exists**: Admin panel → type your name and the pass key (`DoubleGold`, `TripleBlade`, `DoubleMastery`, `FruitStorage`, `FastSailing`) → *Give pass*.

## Controls

Every screen also opens from the side menu (left of the screen), so touch and gamepad players can reach everything. On phones the helm has Oars / Ship ability / Repair buttons, and you tap the sea to fire a cannon.

| Key | |
| --- | --- |
| Click / 1–5 / T / Y | basic attack, abilities, ultimate, Awakened ultimate |
| K | mastery tree and Sea Disciplines |
| C / F | Relic Compass / fruit storage |
| I | inventory, professions, crafting, trades |
| J | titles |
| L | crew panel (also at any Crew Board) |
| B / P / V | Bounty Ledger / Crucible / spectate |
| U | shop and Tide Pass |
| N | Journal: gear, Renown, Codex, Awakening, bounties, calendar, logbook, mentors, news, New Tide |
| E / Q | prompts (Q at Crew Boards opens the Grand Bazaar) |
| At the helm | W/S sails, A/D rudder, R row, G legendary ability, Jump to leave |
| Aboard | H repair with planks; click to fire when seated at a cannon |
| F2 | photo mode (WASD/QE fly, H hide yourself, Enter screenshot) |
| F8 | admin panel (admins; everyone in Studio) |

## Testing in Studio

- Fruit cycles run every 30–60 s, Vagrant Isles every few minutes, ocean events and world bosses every few minutes.
- `workspace.ForceEclipse = true` starts an eclipse (Hollowmoon rises, the riddle hunt starts).
- `workspace.CrucibleTest = true` runs Crucible queues and matches inside the current server.
- `workspace.PlaceRole = "Siege"` or `"TideGate"` tests those places; `workspace.Sea = "SunscarSea"` builds another sea.
- The F8 panel spawns fruits, sets weather and time, starts events, gives items, inspects profiles, teleports between islands and flips feature flags live.
- Odds check: `require(game.ServerScriptService.Server.Dev.RollSimulation)(100000)`

## Layout

| Path | What |
| --- | --- |
| `src/shared/Config` | All game data: rarities, fruits and abilities, enemies, islands' style, ships and parts, crews, PvP, economy, endgame, places |
| `src/shared/Rolls`, `Ocean`, `Ships`, `Util` | Pure roll logic, the shared wave function, ship physics and builder, helpers |
| `src/server/Services` | One ModuleScript per system (init, then start); `init.server.luau` lists the order |
| `src/server/World` | Island builder and the 18 island specs, arenas |
| `src/server/Util` | Store (DataStore/MemoryStore with Studio fallback), feature flags, Glicko-2 |
| `src/client` | Controllers per system, the VFX library (`Fx.luau`) and UI helpers |
