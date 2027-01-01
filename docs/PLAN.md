# MoodyWeather — Plan

## Vision
An atmosphere suite for KCD2 where every module stands alone and has one job:

| Module | Kind | Status |
|---|---|---|
| **MoodyRain** | shader (engine pak), own repo | v1.0.2 released, 1.1.0 prepared |
| **Weather Director** | Lua + data (Mods folder) | this repo, core; v1.0.0 released on GitHub (= director 0.6.0) |
| **MoodyClouds** | shader (engine pak), own repo | v1.0.0 released |
| **Atmosphere** (post-rain haze, fog by time of day, nights) | shader / Lua | later |

Rules: see `CLAUDE.md` section 3 (no devmode, never force cvars, no high-frequency timers, quest weather wins, patch instead of replace, small toggleable modules).

## Phase 0 — Spikes (done)
- [x] Direct `EnvironmentModule.BlendTimeOfDay` from mod Lua without devmode → **works, instant** (findings §1)
- [x] Lua API inventory, weather cvars, where profiles live (findings §3–5)
- [x] Unit of `BlendDuration` → game seconds; no `RebuildClouds` = clouds drift in (findings §1b)
- [x] `Force` does not skip the blend; its effect is unknown and not needed (findings §1b)
- [x] Vanilla's roll overrides our profile within ≤ 10 game h (findings §1c) → decide: run in parallel vs. take over (`wh_env_RandomPresetDelay` high / own scheduling)
- [x] Quest-weather signal: `Calendar.IsWorldTimePaused()` is true in quest scenes (wedding), false in free roam; cutscenes show up as world-time jumps (findings §1d)

## Phase 1 — Director MVP (0.1.1, in-game checks passed, tuning open)

First test (day 51 11:14 → day 52 15:00, time skips): loads, re-arms after a save load, five believable changes (fair → overcast → showers → cloudy → showers), user: "felt ok", no visible jump from the hourly re-apply. No storm: by the chain math storm gets ~2 % of the time (~1.7 storms per 10 game days), clear ~10 %, cloudy+overcast ~48 %. Vanilla's priorities give storm ~10 % and clear ~12 % of rolls → tuning needed (1.5).

Goal: a separate mod `moodyweather` (`Scripts/Mods/moodyweather.lua`, tag `[MoodyWeather]`) that replaces vanilla's independent random rolls with weather that develops: clear skies cloud over, showers come and go, storms build up and clear off. Every change is a soft blend, and quest weather is never touched.

### 1.0 Spike: take over from vanilla ✅ (findings §1e, §1f)
- `wh_env_RandomPresetDelay = 10000` can be set but does **not** stop the change; the profile's own hold timer does it.
- **Re-applying our profile every game hour holds it** (storm for 23.5 game hours, no visible jump). That is the takeover: the director re-applies its current profile each game hour, no cvars touched, so nothing to restore when the mod is removed.
- Do not touch `wh_env_WeatherUpdateEnabled`: it gates the whole weather system, rain controller included.

### 1.1 Weather chain (data)
- Groups of vanilla profiles, ordered from clear to stormy:
  `clear` (cloudless_sunny, _B) → `fair` (semicloudy_clear, _B) → `cloudy` (cloudy_no_rain, _B, _C) → `overcast` (summer_overcast, _B, _C) → `showers` (cloudy_frequent_showers, _B) → `drizzle` (foggy_drizzly) → `storm` (foggy_storm, _B).
- Transition table between **groups** (Markov chain): mostly stay or move one step, rarely two, never clear → storm. Inside a group a variant is picked at random (weighted by the vanilla `Priority`).
- Hold time per group in game hours (random within a range, e.g. clear 3–8 h, storm 1–2 h).
- Blend time = vanilla `BlendTime` of the target profile × 3600 game s (1–2 game h ≈ 4–8 real min), longer for big steps.
- Never: `q_*`, `dream`, `x_*`, `*_no_rain`, `foggy_drizzly_B` (priority 0, quest/special use).
- Everything in one Lua table at the top of the file so it can be tuned without touching the logic.

### 1.2 Director loop
- Timer every 5 real s (`Script.SetTimer`). Work happens in game hours: compare world time (`day * 24 + hour`) with `nextChangeAt`.
- **Hold** (findings §1f): re-apply the current profile every game hour so vanilla's hold timer never runs out. While a blend is still running, re-apply with the remaining blend time, not the full one.
- **Re-arm after each load**: timers die on load (findings §1d). Hook `UIAction.RegisterEventSystemListener(..., "System", "OnGameplayStarted", ...)` (the pattern several installed mods use); on every event, kill the old timer and start a new one.
- **Back off** (nothing changes, timer keeps running):
  - `Calendar.IsWorldTimePaused()` is true (quest scene, findings §1d). Dialogues pause it too: a pause of at most `SHORT_PAUSE_S` (60 real s) keeps the profile and the schedule (one play session had ~17 dialogue pauses of a few seconds, each re-rolled the next change 2–4 h ahead and the weather stood still for hours); a longer pause lets go of the profile and waits 2–4 h,
  - the world time jumped more than 1 h between two ticks (cutscene/quest/fast travel). After a jump the current weather may come from the quest, so the director waits one full hold time before the next change.
- After a load the active profile is unknown (no getter): the state becomes "unknown", the first change comes after a short random hold (0.5–2 h) and blends softly from whatever is there.
- No `RebuildClouds` and `Force = false` (findings §1b).
- One log line per decision: `[MoodyWeather] 14.20 h  cloudy_no_rain → cloudy_frequent_showers (cloudy→showers, blend 1.5 h, hold 2.6 h)`.

### 1.3 Console
- `mw_status`: current group/profile (or "unknown"), next change in game hours, last re-apply, back-off reason.
- `mw_set <profile> [blend_h]`: set a profile now (name validated), the chain continues from there.
- `mw_next`: pick the next transition now.
- `mw_lock [0|1]`: freeze the current weather.
- `mw_off` / `mw_on`: stop re-applying, so vanilla takes over at its next hold timeout / take weather over again.

### 1.4 Build & test
- `tools/build_mod.py director` builds and installs the director ✅ (the probe moved to [MoodyLab](https://github.com/BaCheetah/MoodyLab) and is built there).
- In-game checks: (1) a play session with time skips shows a believable sequence in the log, with no jump bigger than one step; (2) the Semine wedding save: the director backs off while time is paused; (3) loading a save re-arms the timer (`OnGameplayStarted` log line); (4) `mw_off` hands weather back to vanilla (changes within a few game hours).
- Results: (1) ✅ first test; (3) ✅ re-armed on every load (5 loads, incl. level switch); (2) ✅ wedding save (day 33 21:00) logs `world time paused (quest scene), hands off`; time stays paused through the end cutscene, so the `quest scene ended` back-off only comes once the follow-up scene releases the clock (not played); (4) ✅ `mw_off` logs and the director stays off across loads; that vanilla then changes again is not observed yet (needs a few game hours).

### 1.5 Tuning (on the user's list, needs real play time)
- 0.1.1 weights/holds: clear 17 %, fair 23 %, cloudy 19 %, overcast 16 %, showers 13 %, drizzle 6 %, storm 7 % of game time; a change every ~5 game h, a storm every ~2 game days (0.1.0 had storm 2 %, clear 10 %).
- Check every change with `python -I tools/weather_sim.py` (reads the Lua tables) before testing in game.
- Open questions for play testing: do changes come too often/rarely, are storms too short (1.5–3 h), does clear weather last long enough, do the 1–2 h blends feel right?

### Not in the MVP
- Persistence across saves (decided: none; after a load we continue from "unknown"). Superseded 2026-12-04: state kept in the save, see Open decisions.
- Time-of-day and seasonal bias (misty mornings, afternoon storms) → Phase 2.
- Per-level tables: all three levels share the same profiles (findings §4).

## Phase 2 — Character: time-of-day moods (0.4.0 built, in-game test pending)

0.2.0 simulation (`tools/weather_sim.py`, 2000 days): clear 13 %, fair 24 %, mist 8 %, cloudy 21 %, overcast 14 %, showers 11 %, brewing 4 %, storm 6 % of game time; 4.6 changes per day; a storm every ~3 game days, ~72 % of them start between 12:00 and 22:00; mist on ~30 % of mornings at 06:30. Storm hold raised to 2–4 h (a storm felt over too quickly in the visual check, partly because the director was off then).

Goal: the day has a rhythm. Mist in the early morning that burns off, afternoon thunderstorms, quiet nights, evenings that clear up. The profiles themselves are flat over the day (findings §7), so the rhythm comes from the director: the chain's weights and holds depend on the hour of the day.

### 2.0 Data (done, findings §7)
- `foggy_drizzly` (+ `foggy_drizzly_B`) is dry thick fog: the misty-morning profile already exists.
- `foggy_storm_no_rain` = storm sky and wind without rain, a "storm brewing" candidate.
- `summer_overcast_B` / `_C` already carry light rain.

### 2.1 Rename `drizzle` → `mist`, make it a morning thing
- Group `mist` = `foggy_drizzly_B` (weight 0.85, golden dawn mist) + `foggy_drizzly` (0.15, barely visible haze) ✅ checked in game (findings §8). Burn-off into `fair` with a 1 h blend looks right.
- Mist is likely only between ~03:00 and 08:00 and dissolves into `fair` / `cloudy` by mid-morning: its hold ends at a clock time (random 08:30–10:30) instead of after a duration.
- Outside the morning, mist is (almost) never chosen; fog-heavy rain stays in `showers` / `storm`.

### 2.2 Hour-of-day weight multipliers
One table at the top of the Lua file, applied to the transition weights (target group) and holds:

| window | effect (first guess, tune in play) |
|---|---|
| night 22–04 | holds × 1.5 (fewer changes), storm × 0.5, mist × 2 from 02:00 |
| morning 04–09 | mist × 4, storm × 0.3 |
| late morning 09–13 | mist × 0, clear/fair × 1.5 |
| afternoon 13–19 | storm × 2.5, showers × 1.5 |
| evening 19–22 | clear/fair × 1.5 (clearing up), storm × 0.7 |

The weights for a change are taken at the hour the change happens; holds use the hour they start.

### 2.3 Storm build-up
- `overcast` → `brewing` (`foggy_storm_no_rain`, hold 1–2 h) → `storm`: dark sky and wind before the rain ✅ checked in game (findings §8). Clouds could be denser on arrival; a longer brewing hold gives them time to drift in. Most storms go through `brewing`, a few still come straight from `showers`.

### 2.4 Tooling
- ✅ `tools/weather_sim.py` replaces `chain_stats.py`: Monte-Carlo run of the real Lua tables (GROUPS, NEXT, MOODS), shares overall and per time window, storms per day and their start window, mornings with mist.

### 2.5 Tests
- ✅ `weather_sim` hits the targets: mist on ~30 % of mornings, ~72 % of storms start 12:00–22:00.
- In game, first run (day 51 23:02 → day 53 09:21, time skips): loads clean; mist came on both nights (01:02 `foggy_drizzly`, 02:04 `foggy_drizzly_B`), burn-off started 08:37 / 09:21 (1.5 h blend). Visually `foggy_drizzly_B` was still dense just before 09:00, thinning before 11:00, gone before 12:00 (the fog trails the blend by ~1 h). Afternoon `fair → cloudy`, evening clearing; no storm yet (one in ~3 days).
- In game: a morning from 04:00 with time skips shows mist and burn-off; one afternoon with a storm; the log names the time window for each decision.

### 2.6 Play notes round 1 → 0.3.0 (built, in-game test pending)
Play notes (day 52): mist appeared at 08:21 in full daylight; nothing changed from 21:25 to 08:17; too few clouds overall, clouds take long to drift in; wish for chance "flash storms" and more variety. Cause of the first two: the night hold factor 1.5 (clear up to 13.5 h) jumped over the before-dawn window, and mist could still be chosen at 08:21 by the morning multiplier.
- **Night fog roll** (`NIGHT_FOG`): mist is no longer in the chain. Once per night at a random time 02:00–04:30 the director rolls for mist, also in the middle of a hold: clear 50 %, fair 35 %, cloudy 15 %, unknown (dry, after a load) 20 %, never in rain, back-off or lock. Missed rolls are skipped, never made up later.
- **Shorter nights**: night hold factor 1.2, every hold capped at `MAX_HOLD_H` = 6 h, clear hold 3–6 h.
- **More clouds**: clear+fair 37 % → 31 %, cloudy+overcast 35 % → 44 %.
- **Clouds rebuilt at night** (`REBUILD_NIGHT` 23–04): when a blend ends in that window, `RebuildClouds` makes the cloud field match at once (in daylight they keep drifting in). To check in game: is the rebuild visible at night? → **Visible** (findings §10), switched off.
- **Flash storm** (`FLASH`): 12 % of changes from fair/cloudy between 13:00 and 18:00 run brewing 0.5 h → storm 1–1.5 h → fair.
- Simulation (2000 days): clear 7 %, fair 24 %, mist 7 %, cloudy 27 %, overcast 17 %, showers 9 %, brewing 4 %, storm 5 %; 4.5 changes per day; a storm every ~2.8 game days, 22 % of them flash storms, 78 % start 12:00–22:00; mist on 28 % of mornings, never starting after 06:00.
- New profiles (fog + drizzle): only via a level-data override of `mission_mission0.xml` (whole file per level) → Phase 3, if the existing profiles are not enough.

### 2.7 Weather situations (Wetterlagen), 0.3.0 (built, in-game test pending)
The chain alone has no memory: the next step only depends on the current group and the hour, so the weather can swing up, down, up. Real weather in central Europe follows pressure systems that give it a direction for hours to days. `REGIMES` adds that as a hidden state above the chain:

| situation | length | character | trend | next |
|---|---|---|---|---|
| `high` | 18–48 h | fair/clear, fog nights, afternoon heat storms (flash × 1.5) | slight clearing | warm 4 : high 1 |
| `warm` (front) | 10–20 h | clouds thicken slowly into overcast and steady showers | up × 2.5, down × 0.3 | cold 4 : high 1 |
| `cold` (front) | 4–10 h | fast and stormy; on entry the next change comes within 0.3–1.5 h | up × 2.5 | rear |
| `rear` (side) | 12–30 h | showers, then clearing, clouds and clear air | down × 2 | high 3 : warm 1 |

- Each situation multiplies the target weights (after the time-of-day mood), applies the trend (`up` / `down` by level difference), scales holds, the night fog chance and the flash storm chance.
- Wet ground: night fog chance × 1.5 if it rained in the last 12 game hours.
- After a load the situation is picked by rain (dry: high/warm/rear, wet: warm/cold/rear). Console `mw_regime <id>` sets it for testing; every switch is logged.
- Night fog base chances lowered (clear 40 %, fair 25 %, cloudy 10 %) because the high situation and wet ground raise them.
- Simulation (2000 days): high 47 %, warm 21 %, cold 8 %, rear 24 % of the time. Overall clear 10 %, fair 26 %, mist 7 %, cloudy 26 %, overcast 15 %, showers 9 %, brewing 2.5 %, storm 4 %. In the warm front overcast+showers are 47 %, in the cold front storm+brewing 34 %. A storm every ~3.1 game days (20 % flash storms, 68 % start 12:00–22:00), mist on 28 % of mornings, 4.4 changes per day. Level steps that reverse the previous direction: 54 % (61 % without the trend).

### 2.8 Spike: partial blends ✅ works (findings §9)
The director already decides on its own every 5 real s; the hourly re-apply only holds the same profile. What is coarse is the set of ~20 whole profiles. If a new blend started mid-blend continues from the mixed state, the director could mix profiles freely (e.g. stop a blend to `showers` halfway and steer elsewhere). `mwp_partial <A> <B> <C> [at] [blend_h] [blendC_h]` sets A at once, blends A → B, and at `at` of that blend starts a blend to C; the log shows phase, progress and rain every 5 s.
- Test 1: `mwp_partial cloudless_sunny foggy_storm cloudless_sunny 0.5 1 1`: does the half storm fade back smoothly, or does the sky pop?
- Test 2: `mwp_partial cloudless_sunny foggy_storm foggy_drizzly_B 0.5 1 1`: half storm into dense fog.
- Result: the engine blends on from the mixed state (smooth turn, and rain started after turning back, which is only possible from the half storm). Rain lags the sky by ~0.1–0.5 game h. Storm → dense fog looks great.
- Next: the director could steer by partial blends (aim at a profile, turn before it is reached) and must give rain time: storms need a longer run before the rain starts, and rain may keep falling for a while after the sky turns.

### 2.9 Passing storms and indoor cloud rebuild (0.4.0, in-game checks passed)
Ideas checked against the game data (2026-11-30): six suggestions, these two first.
- **Passing storm** (group `passing`, `foggy_storm_no_rain`, hold 0.5–1 h): storms mostly leave through the same dark, windy sky that brewing uses, then move on to cloudy / showers / overcast (rarely fair). It is its own group because `brewing` leads back into `storm` (weight 6) and the cold front pushes upward. The rain trails the sky (findings §9), so it dies out under the dark sky. Flash storms get a 0.3–0.6 h `passing` step before `fair`. `foggy_storm_no_rain` now sits in two groups, so the director tracks the group (`S.group`) next to the profile.
- **Indoor cloud rebuild** (`REBUILD_INDOORS`): after every blend a rebuild is pending; it runs once the player stands in an area labelled `interior` (`XGenAIModule.IsPointInAreaWithLabel(player:GetPos(), "interior")`, the call vanilla's `StashInventoryCollector.lua` uses). Replaces `REBUILD_NIGHT`. `mw_status` shows `indoors yes/no` and whether a rebuild is pending.
- Simulation (2000 days): clear 9.5 %, fair 25.5 %, mist 7 %, cloudy 26 %, overcast 14 %, showers 9 %, brewing 2.6 %, storm 4 %, passing 1.5 %; 77 % of storms leave through `passing`; a storm every ~3.1 game days; 4.6 changes per day.
- In-game checks (findings §11): ✅ (1) a storm ends in a dark sky while the rain fades over ~1 h ("wirkt richtig clean"); ✅ (2) `indoors yes` inside a house; ✅ (3) `indoors: clouds rebuilt`, the sky matches outside, and through windows/doors the sky cannot be seen at all. New: rain follows the cloud field overhead, so a rebuild can bring a storm's full rain at once.
- Next from the same list: whole fog/grey days (done, 2.10); weather after sleeping (`OnSleeping` / `OnWake` exist in `WHGame.dll`, listener source to probe). Night quest profiles (`q_M01_M02_dreamy_moonlight`, `q_M12_Apolena_night`) are frozen looks with single-key sun curves: only a narrow night window, if at all. A light module (GI, sky light) would force cvars or replace `mission_mission0.xml`: not now (since planned as Phase 3 with a look-cvar whitelist).

### 2.10 Grey fog days: the inversion situation (0.5.0, in-game check passed)
- New weather situation `inversion` (24–48 h, after a high with weight 1.5 next to warm 4 / high 1; afterwards warm 3 : high 1): calm cold air under fog or low grey cloud. Effects: fogday × 6, clear × 0.2, fair × 0.3, no storms or flash storms, holds × 1.3, night fog × 2.5, and on entry the next change comes within 1–3 h (`kick`).
- New group `fogday` (level 3, hold 3–6 h): `q_M48_foggy_no_rain` (0.7; full day curves, fog 7, clouds 0.7, sun only 1500 at noon vs ~20000 in `summer_overcast`, no LUT, no rain) and `foggy_drizzly` (0.3; brighter haze). Groups with a `regime` field are only chosen inside that situation, so fog days never appear in other weather. From `mist` the chain goes to `fogday` with weight 6, so on an inversion day the morning fog does not burn off.
- Simulation (2000 days): inversion 10 % of the time, fogday 68 % of it (7.6 % overall); a full grey day (≥ 8 h of fogday/mist between 08:00 and 18:00) every ~20 game days; storms every ~3.4 game days, mist on 26 % of mornings, 4.4 changes per day.
- In-game check (day 51 11:28–15:00, screenshots): `q_M48_foggy_no_rain` at noon reads as a grey fog day, not too dark (user: "sieht gut aus"); `mw_regime inversion` logs the switch; 14:23 fogday → `summer_overcast_B`. The entry `kick` had cut the running fog hold short (17:28 → 14:23), so it is now skipped when the current group already belongs to the new situation. Open: a morning mist that stays on an inversion day.
- Original checks: (1) `mw_set q_M48_foggy_no_rain` at noon and in the evening: does the dim sun read as a grey fog day or as too dark? (2) `mw_regime inversion`: within 1–3 h a change towards fog, the log names the situation; (3) a morning mist inside an inversion stays instead of burning off.

### 2.11 Fix: one night fog roll per night (0.5.1, built, not installed yet)
- AFK run (day 51 23:02 → day 52 09:14): the night fog roll fired three times in one night (02:46, 02:51, 03:26). The next roll was drawn as a random time "today" and could land later in the same night. Now the next roll is at least 12 h after the last one (director and `weather_sim.py`).
- The bug had inflated mist in the simulation too (mist on 28 % of mornings; 14 % without it), so the chances were raised to clear 0.75, fair 0.5, cloudy 0.2, unknown 0.3 → mist on 31 % of mornings, grey fog days every ~17.5 game days, storms every ~3.4 game days.
- Otherwise the run looked right (user: "tutti"): cloudy at night, mist at 03:26 under a high, burn-off into fair at 09:14.

### Decided against / later
- Seasons: KCD2 has no season system in the calendar API (`Calendar` has no month/season getter, CLAUDE.md §4), so no seasonal moods.
- MoodyRain coupling (0.006 "wet tail" for puddles/haze) → Phase 3 together with post-rain haze.

## Phase 3 — Atmosphere module (planned 2026-12-01)

Rule (CLAUDE.md §3.2): no quality cvars, ever. Look cvars only from one switchable module (`mw_atmo off|on`), from an explicit whitelist. All curves and values are our own (no ERV values; the ERV extracts are uninstalled). Colour grading (LUTs) is not part of this module: separate project **MoodyLUT** (own repo).

### Structure
- Drizzle is a weather decision → lives in the **director** (`DRIZZLE` table, simulated by `weather_sim.py`).
- Light is pure look → second Lua file in the same pak (`moodyweather_atmo.lua`). It reads the director state (`S.group`, `S.regime`, `S.backoff`, blend progress) only inside its tick, never at load (script order in the pak is not guaranteed).
- One shared cvar helper:
  - Reads each whitelisted cvar **once per game start** (on script load, kept in a global), not per save load: cvars survive a load, so re-reading would take our own value as the base.
  - Targets are factors relative to that base; writes only on change; remembers the last written value.
  - Foreign change (graphics menu, cutscene): ignored during a back-off; afterwards a value that differs from our last write for 3 ticks in a row becomes the new base (logged).
  - On save load: the target is set at once (the loading screen hides it), no base → ramp.
  - `mw_atmo off`: back to the base at once. Back-off: the weather part fades back to factor 1 over a few real minutes; the time-of-day night curve keeps running (it does not fight quest weather). Rain override → −1 at once.
  - If another mod writes the same cvars (e.g. the global `ErvNights` exists), stay away from those cvars and log it.
  - The game writes `wh_env_RainIntensityOverride` itself in quest scenes (findings §15): any value that is not our last write is quest-owned; we never write during a back-off and restore -1 only if the value is still ours.
- Tick: 5 s (2 s only if steps become visible during a blend). No 1 s timer (CLAUDE.md §3.3).
- Director has to export the blend: `S.blendFrom`, `S.blendStartAt`, `S.blendH` next to `S.blendEndsAt`. On an interrupted blend (fog roll, `mw_set`) the module lerps from its own current value to the new target.

### Step 0 — Spikes (probe mod)
Status: 0.1 ✅ (not saved), 0.4 a/b ✅ + ramp test (findings §12), 0.4 c/d moved into the step-1 test. 0.2 ✅ (findings §13), 0.3 ✅ (§15: quest scenes write the rain override themselves), 0.6 ✅ (§14: magnitude = sky-light strength, keep the sign). Next: 0.5 (performance) before step 2.
Order: 0.4 and 0.1 first (only they gate step 1), the rest before step 2.
- 0.1 Do written cvars survive a restart? Check `game.cfg`, `attributes.xml` / profile files after quitting with changed values (decides whether uninstalling is clean).
- 0.2 What does the graphics menu reset? Change the GI / volumetric preset, read the whitelisted cvars. ✅ (findings §13): the presets only list quality cvars, and in game no menu change reset any look cvar. Tool: `mwp_look`. Run: `mwp_look mark`, change overall preset, GI and volumetric quality in the menu (apply each), `mwp_look diff` after each; at the end `mwp_look reset`.
- 0.3 What do cutscenes change? Extend `mwp_watch` with a cvar list, log through a cutscene (`Cutscene.cfg` overrides). Tool: `mwp_look watch` (changes of look, quality and `Cutscene.cfg` cvars every 2 s). Run: start the watch, play a story stretch with a cutscene or a dialogue, compare.
- 0.6 Meaning of the negative `e_svoTI_SkyColorMultiplier` (-0.8 by default): `mwp_look series e_svoTI_SkyColorMultiplier -0.4 -1.6 0 0.8` outdoors at day, screenshots per value.
- 0.4 `wh_env_RainIntensityOverride`: (a) does `GetRainIntensity()` report the override? (b) do rain sound, MoodyRain and wet surfaces follow 0.03–0.1? (c) what happens if a quest sets rain while it is active? (d) does it replace or add to engine rain (expected: replace)? Tool: `mwp_rain` (probe). Run: `mw_off`, a dry profile, `mwp_rain steps` (0.005 → 0.35, screenshot per step) for a–b; `mwp_rain 0.05` then `mwp_set summer_overcast_B 600 0 0` for c–d; quit with the override still set for 0.1.
- 0.5 Performance with `moodybench` A/B: troposphere fog (`e_svoTI_Troposphere_Active`), higher GI propagation. Anything measurable → quality cvar, off the whitelist.

### Step 1 — Drizzle (director)
Built (0.6.0, first in-game test passed, findings §16; still open: natural drizzle in normal play, a load during drizzle): `DRIZZLE` table in the director, `mw_drizzle on|off|now`, drizzle in `weather_sim.py`.
- Chances per eligible change: high 0.04, warm 0.45, cold 0.15, rear 0.3, inversion 0.1. Simulation (2000 days): drizzle 2.1 % of game time, one every ~3.5 game days, median 1.7 h; warm front 4.8 %, rear 3.7 %, high 0.6 % of their time.
- Ownership: every write first reads the cvar; a value that is not our last write = the game's → drizzle lets go (findings §15). Back-off, `mw_off`, `mw_lock`, a load: -1 only if the value is still ours.
- Early change (front kick, fog roll, `mw_set`): the running drizzle ramps down over 0.2–0.3 h; no new drizzle is planned while one is still ending.
- Extra state `drizzle` on `cloudy_*` and `summer_overcast` (A) only: `summer_overcast_B` / `_C` rain on their own (0.4 / 0.3), and the override replaces engine rain, so drizzle there would suppress real rain. Start only when engine rain ≈ 0.
- Override 0.015–0.03 (findings §17: no rain drawn at 0.01 or below; §12: drops from ~0.008, sound from ~0.011 and already big drops, no real drizzle sound; puddles at 0.03 after ~2 real min). Start at the floor 0.012 (no invisible rain: NPCs comment on any intensity above 0, findings §17) and ramp up over 0.3–0.5 h (the engine has no fade-in), ramp down over 0.2–0.3 h to the floor before setting -1 (from low values -1 ends the visible rain within ~10 s), lasts 0.5–2 h, never across a change into a drier group.
- MoodyRain may need a look at the drizzle end (very low intensity); check once the director drives it.
- Mostly warm front (steady rain) and rear side (last drops), rarely high, never in back-off, lock or `mw_off`.
- Our own drizzle does not count as rain for `lastRainAt`, `START_WET`, `REGIME_START_WET`: `GetRainIntensity()` reports the override (findings §12a), so the director tracks its own override value.
- Replace or add (spike 0.4 c/d, not measured): the design does not depend on it. While the override is on, `GetRainIntensity()` cannot show engine rain, so the director never lets the two overlap: drizzle only on profiles with rain probability 0, it ramps down and ends before every change of profile (also a change into a rainy group), and any foreign weather change (back-off: quest scene, time jump) sets -1 at once. Check c/d once in the step-1 test with `mwp_rain 0.05` + `mwp_set summer_overcast_B 600 0 0`; if the override adds, nothing changes, if it replaces, the rules above already cover it.
- Safety: −1 on every `OnGameplayStarted`, at once on back-off, `mw_off`, `mw_lock`.
- `weather_sim.py`: drizzle share and length per situation.
- Test: a warm-front day: is the drizzle visible, does MoodyRain carry it, does it stop after a load?

### Step 2 — Own nights
- Own curves (not ERV's): darker, less saturated GI sky light at night, a little bounce boost around dusk/dawn. Made by screenshot series at fixed places and hours.
- Coupled to the weather: clear night = the base curve; cloudy / rain = sky light × 0.7–0.8; fog night = a little more scattered light so the fog glows slightly.

### Step 3 — Light per weather group (day)
- One table per group: GI sky light, GI saturation, bounce (whitelisted cvars only), as factors relative to the base. Clear = more contrast and bounce, storm = flat and diffuse.
- Blends with the profile blend, so partial blends follow the mixed state.
- `e_svoTI_Saturation` only colours bounce light, not the whole image: check whether a rare "after the rain everything glows" moment (1–2 h after a shower when the sun comes out) is visible at all.
- Test: `mwp_shot` series at the same places, with and without `mw_atmo`.

### Step 4 — Troposphere fog by time of day (only if 0.5 is green)
- Low layered fog in the morning, a thin veil in the evening; stronger under a high and on wet ground (same logic as the night fog roll). Adds to the mist profile, does not replace it.
- The SVO troposphere is height/noise based, it does not know valleys: expect "low layer fog", not valley fog. No effect when SVO GI is off at low graphics settings.

### Later, optional
- Wind and gusts before thunderstorms (`e_Wind`, `e_WindBendingStrength`).
- Rain angle in storms, only if MoodyRain handles it well.

## Phase 4 — Clouds & haze
- Post-rain haze (MoodyRain todo: not doable in SceneRain, look at HDRPostProcess).
- MoodyRain coupling: use the 0.006 "wet tail" after showers (findings §6) for puddles/haze.
- Own/edited TOD profiles via a level-data mod (186 variables per profile) — only if worth the whole-file override.
- MoodyClouds if the prototype pays off.

## Open decisions
- Repo: MoodyWeather separate, MoodyRain stays independent (current).
- Persistence: built 2026-12-04 (`SAVE` in the director): profile, group, weather situation and schedule as game script globals `mw_*` in the save, numbers only (findings §22/§23). A load restores them; a save mid-blend blends on for the rest. Since 1.2.2 also the dice, the next change without a profile, the wait after a quest scene, flash storm steps, fog roll time and drizzle: the same save brings the same weather (findings §45). Not kept: `mw_off`/`mw_lock`/`mw_drizzle` (per session). kcd2db not needed.
- UI: console first, menu maybe later.
