# MoodyWeather — Plan

## Vision
An atmosphere suite for KCD2 where every module stands alone and has one job:

| Module | Kind | Status |
|---|---|---|
| **MoodyRain** | shader (engine pak), own repo | v1.0.2 released |
| **Weather Director** | Lua + data (Mods folder) | this repo, core |
| **MoodyClouds** | shader | prototype, only if the benchmark proves an FPS gain |
| **Atmosphere** (post-rain haze, fog by time of day, nights) | shader / Lua | later |

Rules: see `AGENTS.md` section 3 (no devmode, never force cvars, no high-frequency timers, quest weather wins, patch instead of replace, small toggleable modules).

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
  - `Calendar.IsWorldTimePaused()` is true (quest scene, findings §1d),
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
- `tools/build_mod.py <director|probe>` builds and installs either mod ✅.
- In-game checks: (1) a play session with time skips shows a believable sequence in the log, with no jump bigger than one step; (2) the Semine wedding save: the director backs off while time is paused; (3) loading a save re-arms the timer (`OnGameplayStarted` log line); (4) `mw_off` hands weather back to vanilla (changes within a few game hours).
- Results: (1) ✅ first test; (3) ✅ re-armed on every load (5 loads, incl. level switch); (2) ✅ wedding save (day 33 21:00) logs `world time paused (quest scene), hands off`; time stays paused through the end cutscene, so the `quest scene ended` back-off only comes once the follow-up scene releases the clock (not played); (4) ✅ `mw_off` logs and the director stays off across loads; that vanilla then changes again is not observed yet (needs a few game hours).

### 1.5 Tuning (on the user's list, needs real play time)
- 0.1.1 weights/holds: clear 17 %, fair 23 %, cloudy 19 %, overcast 16 %, showers 13 %, drizzle 6 %, storm 7 % of game time; a change every ~5 game h, a storm every ~2 game days (0.1.0 had storm 2 %, clear 10 %).
- Check every change with `python -I tools/chain_stats.py` (reads the Lua tables) before testing in game.
- Open questions for play testing: do changes come too often/rarely, are storms too short (1.5–3 h), does clear weather last long enough, do the 1–2 h blends feel right?

### Not in the MVP
- Persistence across saves (decided: none; after a load we continue from "unknown").
- Time-of-day and seasonal bias (misty mornings, afternoon storms) → Phase 2.
- Per-level tables: all three levels share the same profiles (findings §4).

## Phase 2 — Coupling & character
- Time-of-day and seasonal moods: misty mornings, afternoon thunderstorms, calmer nights.
- MoodyRain already follows engine rain intensity; check the 0.006 "wet tail" for puddles/haze.

## Phase 3 — Atmosphere & clouds
- Post-rain haze (MoodyRain todo: not doable in SceneRain, look at HDRPostProcess).
- Own/edited TOD profiles via a level-data mod (186 variables per profile) — only if worth the whole-file override.
- MoodyClouds if the prototype pays off.

## Open decisions
- Repo: MoodyWeather separate, MoodyRain stays independent (current).
- Persistence: none in the MVP (continue from "unknown" after a load); optional kcd2db later.
- UI: console first, menu maybe later.
