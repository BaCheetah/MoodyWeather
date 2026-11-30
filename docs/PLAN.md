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

## Phase 0 — Spikes (in progress)
- [x] Direct `EnvironmentModule.BlendTimeOfDay` from mod Lua without devmode → **works, instant** (findings §1)
- [x] Lua API inventory, weather cvars, where profiles live (findings §3–5)
- [x] Unit of `BlendDuration` → game seconds; no `RebuildClouds` = clouds drift in (findings §1b)
- [x] `Force` does not skip the blend; its effect is unknown and not needed (findings §1b)
- [x] Vanilla's roll overrides our profile within ≤ 10 game h (findings §1c) → decide: run in parallel vs. take over (`wh_env_RandomPresetDelay` high / own scheduling)
- [x] Quest-weather signal: `Calendar.IsWorldTimePaused()` is true in quest scenes (wedding), false in free roam; cutscenes show up as world-time jumps (findings §1d)

## Phase 1 — Director MVP
- Weather as a **Markov chain**: transition table between profiles (sunny → semicloudy → showers ...) instead of independent rolls.
- Hold times in game hours (randomised around a base), soft blends.
- Backs off for quest weather and `q_*` profiles.
- Console: `mw_status`, `mw_set <profile>`, `mw_lock`, `mw_next`; a log line explains every change.
- State: none persisted by default (re-roll after load) — decision open (optional kcd2db).

## Phase 2 — Coupling & character
- Time-of-day and seasonal moods: misty mornings, afternoon thunderstorms, calmer nights.
- MoodyRain already follows engine rain intensity; check the 0.006 "wet tail" for puddles/haze.

## Phase 3 — Atmosphere & clouds
- Post-rain haze (MoodyRain todo: not doable in SceneRain, look at HDRPostProcess).
- Own/edited TOD profiles via a level-data mod (186 variables per profile) — only if worth the whole-file override.
- MoodyClouds if the prototype pays off.

## Open decisions
- Repo: MoodyWeather separate, MoodyRain stays independent (current).
- Persistence: none vs. optional kcd2db.
- UI: console first, menu maybe later.
