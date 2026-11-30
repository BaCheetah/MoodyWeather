# MoodyWeather — Agent Context & Architecture Reference

## 1. Project Overview
- **Project**: **MoodyWeather**, an atmosphere suite for *Kingdom Come: Deliverance II* (PC, CryEngine / D3D12). Core: a **weather director** in Lua (Mods folder) that picks and blends the game's time-of-day (TOD) weather profiles. Later: atmosphere modules (fog by time of day, post-rain haze, nights).
- **Repository Path**: `<repo>` (GitHub: `BaCheetah/MoodyWeather`, branch `main`)
- **Game folder**: `C:\Program Files (x86)\Steam\steamapps\common\KingdomComeDeliverance2` (Steam, game 1.5.x)
- **Sister projects** (separate repos/folders, same author):
  - **MoodyRain** — `..\MoodyRain`: rain shader (`SceneRain` in `PostEffectsGame.cfx`), engine pak, released v1.0.2 on Nexus. Its `AGENTS.md` documents the shader build pipeline (ShaderCacheGen, `pak.cfg`). MoodyRain reacts to the engine rain intensity, so whatever rain profile the director picks drives it automatically.
  - **MoodyClouds** (prototype, not a repo): `<game>\MoodyClouds_proto\` — adaptive-resolution cloud raymarching on top of the third-party BohemianSkies shader, plus the `Mods\moodybench` A/B frame-time logger. Becomes a repo only if the FPS gain is proven, and then on vanilla `Clouds.cfx`.
- **Communication Language**: German (concise, GitHub-flavored Markdown, clickable file links). Code, comments and docs in English.
- **Plan**: [docs/PLAN.md](docs/PLAN.md). **Measured facts**: [docs/findings-phase0.md](docs/findings-phase0.md).

## 2. Copyright Rule (IMPORTANT)
- **Never commit Warhorse game files or extracts** (`mission_mission0.xml`, tables, scripts, `.cfx`, `.dds`, paks). Put extracts for analysis into `extract/` (git-ignored). Profile names, numbers and API names may be quoted in docs as facts.
- Third-party mods (ERVWHDO, BohemianSkies, ...) are never committed or redistributed; ideas may be reimplemented from scratch.

## 3. Design Principles (lessons from ERVWHDO)
ERVWHDO ("ENHANCED Realistic Visual And Weather HD Overhaul", removed from the user's install on 2026-11-30) is the anti-example:
1. **No -devmode, no helper-mod dependencies.** ERVWHDO switched weather via console Lua (`System.ExecuteCommand("#EnvironmentModule.BlendTimeOfDay(...)")`), which only works with `-devmode`, and needed a "ConsoleSilence" mod to hide its own console spam. MoodyWeather calls `EnvironmentModule.*` directly (proven to work, see findings).
2. **Never force graphics cvars.** The user's `user.cfg` wins (ERVWHDO set cloud raymarch 256, VRAM budgets, GI values on every load).
3. **No high-frequency timers.** Weather runs on game hours; polling at most every few real seconds (ERVWHDO re-applied a LUT every 16 ms for up to ~11 h).
4. **Quest weather wins.** Quests set weather through Skald (`ChangeWeather`, `HoldWeatherProfileActive` re-applies every 6 h world time); the director must back off.
5. **Patch tables, never replace whole vanilla files** (`<table>__moodyweather.xml` suffix). A level-data override (`Mods\<id>\Data\Levels\<level>\*.pak`) replaces the whole `mission_mission0.xml` and is a last resort.
6. **Small, toggleable modules** with clear logs (`[MoodyWeather]` tag in `kcd.log`).

## 4. How the Game's Weather Works (short; details in findings)
- 32 TOD profiles per level in `Data\Levels\<level>\level.pak` → `mission_mission0.xml` (`<Profile Name Priority BlendTime HoldTime ColorGradingLut>` + 186 spline variables: clouds, fog, volumetric fog, sun, sky, LUT, "Rain probability", wind, exposure...). Identical in all three levels (kutnohorsko, trosecko, klaster). Name list also in `Data\Tables.pak` → `Libs/Tables/time_of_day_profile.xml`.
- Vanilla re-rolls a weighted-random profile every `wh_env_RandomPresetDelay` game hours (= 4). `wh_env_WeatherUpdateEnabled` (= 1) gates the weather system. Profiles with `Priority = 0` (all `q_*`, `foggy_drizzly_B`, `*_no_rain`) are never picked by vanilla.
- Lua API (`EnvironmentModule`, exactly 6 functions): `BlendTimeOfDay(ProfileName, BlendDuration, Force)`, `RebuildClouds()`, `ForceImmediateWeatherUpdate()`, `GetRainIntensity()`, `MakeHole`, `CoverHole`. **No getter for the active profile.**
- `Calendar`: `GetWorldDay`, `GetWorldHourOfDay`, `GetWorldTime`, `GetGameTime`, `GetWorldTimeRatio`, `SetWorldTime`, `SetWorldTimeRatio`, `IsNightTimeOfDay`, `IsWorldTimePaused`, `SetFakeTimeOfDay`, `UnfakeTimeOfDay`, `IsFakedTimeOfDay`, `GetWorldDayOfWeek`.

## 5. KCD2 Lua Mod Mechanics
- A mod = `Mods\<modid>\mod.manifest` + `Mods\<modid>\Data\<name>.pak` (zip, root `data\`). Lua in `Scripts/Mods/*.lua` inside the pak runs at game start, **without -devmode**. Mod ids go into `Mods\mod_order.txt` (one per line).
- The game locks mod paks while running: rebuild/install only with the game closed.
- Console commands: `System.AddCCommand(name, "<lua code>", help)`.
  - With `%1 .. %n` placeholders the command **refuses to run** ("Not enough arguments") unless every argument is given → use `'%line'` for optional arguments.
  - `%line` arrives **wrapped in double quotes** (`"foggy_storm 1"`): strip `"` before splitting.
- Logging: `System.LogAlways(...)` → `<game>\kcd.log` (flushed live, readable while the game runs). Timers: `Script.SetTimer(ms, fn)` / `Script.KillTimer(id)` (real time).
- Lua DB (`Bin\Win64MasterMasterSteamPGO\kcd2db.asi`, kcd2db v0.1.12) is installed on the user's machine; using it would be an optional dependency.
- No local Lua interpreter: Lua syntax is only checked in game (look for the "geladen" log line).

## 6. Repo Layout & Build
- `src/probe/` — **MoodyWeatherProbe** (Phase-0 dev tool): `mwp_dump` (API + weather cvars), `mwp_set <profile> [blend=0] [force=1] [rebuild=1]`, `mwp_watch [sec]` (logs game time, rain intensity and clock state: paused, faked TOD, time ratio, time jumps; 0 = off; `mwp_set` warns on unknown profile names), `mwp_cvar <name> [value]` (read or set a cvar, logs the read-back), `mwp_hold <profile> [every_h=1] [blend=3600]` (re-applies a profile every N game hours, 0 = off), `mwp_partial <A> <B> <C> [at] [blend_h] [blendC_h]` (partial blend spike), `mwp_shot [test|<game_min>|method|partial]` (screenshots via `System.ExecuteCommand("r_GetScreenShot 1")`, saved to `Saved Gameskingdomcome2screenshotsscreenshot_YYMMDD_HHMMSS.jpg` at 2560×1440, logged with number, game time and rain; an open console is captured too; `os.date` is not available in mod Lua). Review: downscale with ffmpeg (`-vf scale=800:-1`) before reading. Tag `[MWProbe]`.
- `src/director/` — **MoodyWeather** director (`moodyweather.lua`, tag `[MoodyWeather]`): weather chain over profile groups, steered by hidden weather situations (REGIMES: high, warm front, cold front, rear side, inversion with grey fog days) and time-of-day moods (MOODS), plus a night fog roll, flash storms and passing storms (`passing` after `storm`), a cloud rebuild once the player is indoors (`REBUILD_INDOORS`), hourly re-apply to hold the profile, back-off on paused world time / time jumps, re-armed on `OnGameplayStarted`. Tuning tables at the top of the file. Console `mw_status`, `mw_set`, `mw_next`, `mw_regime`, `mw_lock`, `mw_off`, `mw_on`.
- `tools/weather_sim.py` — simulates the director over ~2000 game days from the Lua tuning tables (GROUPS, NEXT, MOODS): share per group overall and per time-of-day window, storms per day and when they start, mornings with mist. Run after every tuning change.
- `tools/build_mod.py <director|probe>` — packs `dist\<modid>\` and installs it into `<game>\Mods\<modid>` (+ `mod_order.txt`); refuses while `KingdomCome.exe` runs:
  ```powershell
  python -I tools/build_mod.py director [--game <KCD2 folder>] [--no-install]
  ```
- `docs/` — plan and measured findings. `dist/` and `extract/` are git-ignored.

## 7. User's Game Setup (relevant for testing)
- `<game>\user.cfg`: no intro video, BohemianSkies cloud quality (`r_VolumetricCloudsRaymarchStepNum 96`, shadow res 64, `r_FogShadows 1`, `r_VolumetricClouds 1`).
- BohemianSkies shader pak (locally patched, see MoodyRain project notes) + MoodyRain engine pak. ~50 Vortex-managed mods in `Mods\` (Vortex deploys symlinks; never edit those files, they belong to Vortex's staging folder).
- ERVWHDO: deployed files removed 2026-11-30, but still enabled in Vortex until the user disables it there.
- Test saves: the user has several saves right before heavy rain.

## 8. Commit Rules
- End replies after normal changes with a short `Commit Title:` (≤ 60 chars) and a 1–2 line `Commit Description:`. Commit/push only when the user asks.
