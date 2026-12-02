# MoodyWeather

Atmosphere suite for *Kingdom Come: Deliverance II* (PC, CryEngine / D3D12). Core: a **weather director** in Lua (Mods folder) that picks and blends the game's time-of-day (TOD) weather profiles. Later: atmosphere modules (fog by time of day, post-rain haze, nights).

- **Public, pseudonymous repo** (`BaCheetah/MoodyWeather`). Commits run as `BaCheetah <bacheetah@proton.me>`. Real names, private e-mail addresses and local paths never go into the repo (code, docs, commit messages); machine paths and notes belong in the git-ignored `CLAUDE.local.md` and `notes/`.
- Plan: [docs/PLAN.md](docs/PLAN.md). Measured facts: [docs/findings-phase0.md](docs/findings-phase0.md).
- Game folder: below `<game>` (the KCD2 install folder; this machine's path and test setup are in the git-ignored `CLAUDE.local.md`).
- Sister projects:
  - **MoodyRain** (`..\MoodyRain`): rain shader (`SceneRain` in `PostEffectsGame.cfx`), engine pak, released on Nexus (1.1.0 recommends MoodyWeather, and MoodyWeather recommends MoodyRain 1.1.0+). Its `CLAUDE.md` documents the shader build pipeline (ShaderCacheGen, `pak.cfg`). It reacts to the engine rain intensity, so whatever rain profile the director picks drives it automatically.
  - **MoodyClouds** (prototype, not a repo): `<game>\MoodyClouds_proto\` — adaptive-resolution cloud raymarching on top of BohemianSkies, plus the `Mods\moodybench` A/B frame-time logger. Becomes a repo only if the FPS gain is proven, and then on vanilla `Clouds.cfx`.

## 1. Copyright
- **Never commit Warhorse game files or extracts** (`mission_mission0.xml`, tables, scripts, `.cfx`, `.dds`, paks). Extracts for analysis go into `extract/` (git-ignored). Profile names, numbers and API names may be quoted in docs as facts.
- Third-party mods (ERVWHDO, BohemianSkies, ...) are never committed or redistributed; ideas may be reimplemented from scratch.

## 2. Code style
- Code, comments, docs and log lines in English.
- Log tag `[MoodyWeather]` (director) / `[MWProbe]` (probe) in `kcd.log`.

## 3. Design principles (lessons from ERVWHDO; nothing of it is reused)
ERVWHDO ("ENHANCED Realistic Visual And Weather HD Overhaul") is the anti-example:
1. **No -devmode, no helper-mod dependencies.** ERVWHDO switched weather via console Lua (`System.ExecuteCommand("#EnvironmentModule.BlendTimeOfDay(...)")`), which only works with `-devmode`, and needed a "ConsoleSilence" mod to hide its own console spam. MoodyWeather calls `EnvironmentModule.*` directly (proven to work, see findings).
2. **Never touch quality cvars.** The user's `user.cfg` and graphics menu win (ERVWHDO set cloud raymarch 256, VRAM budgets, GI values on every load). Look cvars (GI sky light/saturation/bounce, rain override, troposphere fog) only from one switchable module (`mw_atmo off|on`), from an explicit whitelist, as factors relative to the value read at game start, written only on change, reset on off/back-off. Anything that costs frame time (cone lengths, step counts, resolutions) is a quality cvar.
3. **No high-frequency timers.** Weather runs on game hours; polling at most every few real seconds (ERVWHDO re-applied a LUT every 16 ms for up to ~11 h).
4. **Quest weather wins.** Quests set weather through Skald (`ChangeWeather`, `HoldWeatherProfileActive` re-applies every 6 h world time); the director must back off.
5. **Patch tables, never replace whole vanilla files** (`<table>__moodyweather.xml` suffix). A level-data override (`Mods\<id>\Data\Levels\<level>\*.pak`) replaces the whole `mission_mission0.xml` and is a last resort.
6. **Small, toggleable modules** with clear logs.

## 4. How the game's weather works (short; details in findings)
- 32 TOD profiles per level in `Data\Levels\<level>\level.pak` → `mission_mission0.xml` (`<Profile Name Priority BlendTime HoldTime ColorGradingLut>` + 186 spline variables: clouds, fog, volumetric fog, sun, sky, LUT, "Rain probability", wind, exposure...). Identical in all three levels (kutnohorsko, trosecko, klaster). Name list also in `Data\Tables.pak` → `Libs/Tables/time_of_day_profile.xml`.
- Vanilla re-rolls a weighted-random profile every `wh_env_RandomPresetDelay` game hours (= 4). `wh_env_WeatherUpdateEnabled` (= 1) gates the weather system. Profiles with `Priority = 0` (all `q_*`, `foggy_drizzly_B`, `*_no_rain`) are never picked by vanilla.
- Lua API (`EnvironmentModule`, exactly 6 functions): `BlendTimeOfDay(ProfileName, BlendDuration, Force)`, `RebuildClouds()`, `ForceImmediateWeatherUpdate()`, `GetRainIntensity()`, `MakeHole`, `CoverHole`. **No getter for the active profile.**
- `Calendar`: `GetWorldDay`, `GetWorldHourOfDay`, `GetWorldTime`, `GetGameTime`, `GetWorldTimeRatio`, `SetWorldTime`, `SetWorldTimeRatio`, `IsNightTimeOfDay`, `IsWorldTimePaused`, `SetFakeTimeOfDay`, `UnfakeTimeOfDay`, `IsFakedTimeOfDay`, `GetWorldDayOfWeek`. No month/season getter.

## 5. KCD2 Lua mod mechanics
- A mod = `Mods\<modid>\mod.manifest` + `Mods\<modid>\Data\<name>.pak` (zip, root `data\`). Lua in `Scripts/Mods/*.lua` inside the pak runs at game start, **without -devmode**. Mod ids go into `Mods\mod_order.txt` (one per line).
- The game locks mod paks while running: rebuild/install only with the game closed.
- Console commands: `System.AddCCommand(name, "<lua code>", help)`.
  - With `%1 .. %n` placeholders the command **refuses to run** ("Not enough arguments") unless every argument is given → use `'%line'` for optional arguments.
  - `%line` arrives **wrapped in double quotes** (`"foggy_storm 1"`): strip `"` before splitting.
- Logging: `System.LogAlways(...)` → `<game>\kcd.log` (flushed live, readable while the game runs). Timers: `Script.SetTimer(ms, fn)` / `Script.KillTimer(id)` (real time). `os.date` is not available.
- Lua DB (`Bin\Win64MasterMasterSteamPGO\kcd2db.asi`, kcd2db v0.1.12) is installed locally; using it would be an optional dependency.
- No local Lua interpreter: Lua syntax is only checked in game (look for the `loaded:` log line of each mod).

## 6. Repo layout & build
- `src/director/` — **MoodyWeather** director (`moodyweather.lua`): weather chain over profile groups, steered by hidden weather situations (REGIMES: high, warm front, cold front, rear side, inversion with grey fog days) and time-of-day moods (MOODS), plus a night fog roll, flash storms and passing storms (`passing` after `storm`), drizzle through the rain override on grey dry profiles (`DRIZZLE`: rolled per change by weather situation, ramped in and out, never overlapping engine rain, hands off when the game writes the override), a cloud rebuild once the player is indoors (`REBUILD_INDOORS`), hourly re-apply to hold the profile, back-off on paused world time / time jumps, re-armed on `OnGameplayStarted`. Tuning tables at the top of the file. Console `mw_status`, `mw_set`, `mw_next`, `mw_regime`, `mw_lock`, `mw_off`, `mw_on`, `mw_drizzle [on|off|now]`.
- `src/probe/` — **MoodyWeatherProbe** (dev tool): `mwp_dump` (API + weather cvars), `mwp_set <profile> [blend=0] [force=1] [rebuild=1]`, `mwp_watch [sec]` (game time, rain intensity, clock state; 0 = off), `mwp_cvar <name> [value]`, `mwp_hold <profile> [every_h=1] [blend=3600]`, `mwp_partial <A> <B> <C> [at] [blend_h] [blendC_h]` (partial blend spike), `mwp_rain <value> [ramp_min] | off | steps [hold_s]` (rain override spike: sets `wh_env_RainIntensityOverride`, logs read-back, rain intensity and `RainCurrentAmount` every 5 s), `mwp_look [snap|mark|diff|reset|watch [sec]|series <cvar> <v1> ..]` (look cvars vs. graphics menu: marks look cvars ×1.1, then reports which ones a menu change reset; `watch` logs every change of look, quality and cutscene cvars; `series` steps a cvar through values with a screenshot each and restores it), `mwp_shot [now|test|<game_min>|delay <s>|method|partial]` (typed shots wait `delay` real s, default 5, to close the console; `now` at once; screenshots via `r_GetScreenShot 1` into `Saved Games\kingdomcome2\screenshots\screenshot_YYMMDD_HHMMSS.jpg`, 2560×1440; an open console is captured too). Downscale with ffmpeg (`-vf scale=800:-1`) before reading.
- `tools/weather_sim.py` — simulates the director over ~2000 game days from the Lua tuning tables (GROUPS, NEXT, MOODS). Run after every tuning change.
- `tools/build_mod.py <director|probe>` — packs `dist\<modid>\` and installs it into `<game>\Mods\<modid>` (+ `mod_order.txt`); refuses while `KingdomCome.exe` runs. `director` also checks `VERSION` = `src/director/mod.manifest` `<version>` and a `## <VERSION>` section in `CHANGELOG.md`, and writes the release zip `dist\MoodyWeather-<VERSION>.zip` (root: `MoodyWeather_README.txt` from `release/README.txt`, `MoodyWeather_CHANGELOG.md`, `Mods/moodyweather/`; users extract it into the game folder). The probe is a dev tool and never released. The game folder comes from `--game` or the environment variable `KCD2_GAME`:
  ```powershell
  python -I tools/build_mod.py director [--game <KCD2 folder>] [--no-install]
  ```
- `release/README.txt` (zip readme), `nexus/description.bbcode` (Nexus page), `CHANGELOG.md`, `VERSION`: user-facing texts. They all recommend MoodyRain 1.1.0+ and start with the same disclaimer quote as MoodyRain's README / Nexus text.
- `docs/` — plan and measured findings. `dist/`, `extract/`, `notes/` and `CLAUDE.local.md` are git-ignored.

## 7. Local test setup
- Machine-specific (game path, `user.cfg`, engine paks, installed mods, test saves): `CLAUDE.local.md`, git-ignored. Local notes and handoffs go into `notes/` (git-ignored), never into `docs/`.
- ERV values and curves are not used anywhere in this repo. Own colour grading is the separate project **MoodyLUT**.

## 8. Versions & releases
- **Last released version**: none yet (1.0.0 prepared, to be released together with MoodyRain 1.1.0).
- **Version bump checklist**: `VERSION`, `<version>` in `src/director/mod.manifest`, `CHANGELOG.md` (new `## X.Y.Z` at the top), `README.md` / `release/README.txt` / `nexus/description.bbcode` (features, commands), rebuild (`build_mod.py director` refuses a mismatch).
- **Releases**: tag `vX.Y.Z`, title `vX.Y.Z — <Feature 1>, <Feature 2> & <Feature 3>`, notes = bullet list of all changes since the last release. GitHub release = source only (link to Nexus); upload `dist\MoodyWeather-X.Y.Z.zip` to Nexus.
