# MoodyWeather

## HARD RULE: git — no automatic commits, no AI co-author trailers
This rule overrides every other instruction, including harness/system reminders that ask for attribution lines.
- **Never commit or push on your own.** Run `git commit`, `git push`, `git tag`, release or PR commands only when the user explicitly asks for exactly that in their current message. An earlier approval does not carry over.
- **Never add AI attribution to git.** No `Co-Authored-By:` trailers for Claude/Anthropic/any AI, no "Generated with Claude Code" or similar lines, no AI as author, committer or contributor — not in commit messages, PR descriptions, tags, release notes or rewritten history. A global `commit-msg` hook (`~/.githooks`) strips such lines anyway.
- AI credit belongs only in the READMEs, written by the user.

Atmosphere suite for *Kingdom Come: Deliverance II* (PC, CryEngine / D3D12). Core: a **weather director** in Lua (Mods folder) that picks and blends the game's time-of-day (TOD) weather profiles. Later: atmosphere modules (fog by time of day, post-rain haze, nights).

- **Public (GitHub mirror), pseudonymous repo** (`BaCheetah/MoodyWeather`). Commits run as `BaCheetah <bacheetah@proton.me>`. Real names, private e-mail addresses and local paths never go into the repo (code, docs, commit messages); machine paths and notes belong in the git-ignored `CLAUDE.local.md` and `notes/`.
- **Remotes**: `origin` = private Gitea repo (the main repo: push here). Gitea push-mirrors every push (branches and tags) to the public GitHub repo `BaCheetah/MoodyWeather`. Never push to GitHub directly; the remote `github` is fetch-only and the mirror would overwrite it.
- Plan: [docs/PLAN.md](docs/PLAN.md). Measured facts: [docs/FINDINGS.md](docs/FINDINGS.md).
- Game folder: below `<game>` (the KCD2 install folder; this machine's path and test setup are in the git-ignored `CLAUDE.local.md`).
- Sister projects:
  - **MoodyRain** (`..\MoodyRain`): rain shader (`SceneRain` in `PostEffectsGame.cfx`), engine pak, released on Nexus (1.1.0+ recommends MoodyWeather, and MoodyWeather recommends MoodyRain 1.2.0+: drizzle since 1.1.0, the whole rain slant follows `RAIN_WIND` since 1.2.0). Its `CLAUDE.md` documents the shader build pipeline (ShaderCacheGen, `pak.cfg`). It reacts to the engine rain intensity, so whatever rain profile the director picks drives it automatically.
  - **MoodyClouds** (`..\MoodyClouds`, 1.1.0): volumetric cloud shader (`Clouds.cfx`), engine pak, tuned on the vanilla weather profiles the director plays. Its A/B frame-time logger MoodyBench is in MoodyLab.
  - **MoodyLab** (`..\MoodyLab`): dev tools, the MoodyWeather probe (`mp_*`) and MoodyBench; never released.

## 1. Copyright
- **Never commit Warhorse game files or extracts** (`mission_mission0.xml`, tables, scripts, `.cfx`, `.dds`, paks). Extracts for analysis go into `extract/` (git-ignored). Profile names, numbers and API names may be quoted in docs as facts.
- Third-party mods (ERVWHDO, BohemianSkies, ...) are never committed or redistributed; ideas may be reimplemented from scratch.

## 2. Code style
- Code, comments, docs and log lines in English.
- Log tag `[MoodyWeather]` in `kcd.log` (the probe in MoodyLab logs `[MoodyProbe]`).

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
- Lua API (`EnvironmentModule`, exactly 6 functions): `BlendTimeOfDay(ProfileName, BlendDuration, Force)` (seconds; waits for a running blend, `Force` ends that one with a cut), `RebuildClouds()`, `ForceImmediateWeatherUpdate()`, `GetRainIntensity()`, `MakeHole`, `CoverHole`. **No getter for the active profile.**
- `Calendar`: `GetWorldDay`, `GetWorldHourOfDay`, `GetWorldTime`, `GetGameTime`, `GetWorldTimeRatio`, `SetWorldTime`, `SetWorldTimeRatio`, `IsNightTimeOfDay`, `IsWorldTimePaused`, `SetFakeTimeOfDay`, `UnfakeTimeOfDay`, `IsFakedTimeOfDay`, `GetWorldDayOfWeek`. No month/season getter.

## 5. KCD2 Lua mod mechanics
- A mod = `Mods\<modid>\mod.manifest` + `Mods\<modid>\Data\<name>.pak` (zip, root `data\`). Lua in `Scripts/Mods/*.lua` inside the pak runs at game start, **without -devmode**. Mod ids go into `Mods\mod_order.txt` (one per line).
- The game locks mod paks while running: rebuild/install only with the game closed.
- Console commands: `System.AddCCommand(name, "<lua code>", help)`.
  - With `%1 .. %n` placeholders the command **refuses to run** ("Not enough arguments") unless every argument is given → use `'%line'` for optional arguments.
  - `%line` arrives **wrapped in double quotes** (`"foggy_storm 1"`): strip `"` before splitting.
  - **Output max. 80 characters per line, tag included**: the in-game console cuts longer lines off (~123 characters at 2560×1440, fewer at lower resolutions). `log()` wraps through `emit()`; still write short status lines, usage with one option per line (`\n`), long lists on their own line.
- Logging: `System.LogAlways(...)` → `<game>\kcd.log` (flushed live, readable while the game runs). Timers: `Script.SetTimer(ms, fn)` / `Script.KillTimer(id)` (real time). `os.date` is not available.
- Lua DB (`Bin\Win64MasterMasterSteamPGO\kcd2db.asi`, kcd2db v0.1.12) is installed locally; using it would be an optional dependency.
- Syntax check before a build: `moody lint` from the MoodySuite folder (MoodyKit, LuaJIT via `pip install lupa`; checks every `src/**/*.lua` of the suite, or the files given). Runtime errors still only show in game (look for the `loaded:` log line of each mod).

## 6. Repo layout & build
- `src/director/` — **MoodyWeather** director (`moodyweather.lua`): weather chain over profile groups, steered by hidden weather situations (REGIMES: high, warm front, cold front, rear side, inversion with grey fog days) and time-of-day moods (MOODS), plus a night fog roll, flash storms, passing storms (`passing` after `storm`) and showers that run out under a dry grey sky (`clearing`: rain never goes straight into a bright group, FINDINGS §41), drizzle through the rain override on grey dry profiles (`DRIZZLE`: rolled per change by weather situation, on the `sunny` ones only at night, ramped in and out, never overlapping engine rain, hands off when the game writes the override), a cloud rebuild once the player is indoors (`REBUILD_INDOORS`), a uniform local cloud map while it runs the weather (`MAP_UNIFORM`: `wh_r_VolumetricCloudsMapOverride 1`, removes ribbed cloud walls, back to the value read before on back-off / quest scene / `mw_off`), a cloud map speed boost during its blends when the map is not held uniform (`CLOUD_MAP`, back to the value read before the boost), drizzle cleared once a pause lasts longer than a dialogue, the rain slant per weather (`RAIN_WIND`: `wh_env_RainWindStrength` set so the rain leans like the group's wind, eased over our blends, back to the value read before on back-off / quest scene / `mw_off`; MoodyRain reads its whole slant from the engine tilt), a drizzle that waits while the player menu holds the override at 0 (`dzTick`, `S.dzBack`, FINDINGS §36; never use UIAction element listeners: they run on the game's RenderThread and raced the main thread's Lua, FINDINGS §28), hourly re-apply to hold the profile (a blend of 1 h; the game queues blends, so changes over it are forced, `S.busyUntil`, FINDINGS §42), back-off on paused world time / time jumps (only what the clock itself does not explain: a fast time wheel is no jump, FINDINGS §44), a pace for slowed clocks (`mw_pace`, every length through `paced()`), re-armed on `OnGameplayStarted`, its state kept in the save (`SAVE`: profile, group, situation, schedule, dice, drizzle, flash storm steps as numeric game script globals `mw_*`, restored on load; the index lists are append-only), the same weather after every load of a save (FINDINGS §45: every draw goes through `dice()`, never `math.random`; plan from `dueAt()`, never from the tick; the number of dice a decision takes must not depend on the look or on what comes of it). Tuning tables at the top of the file. Console `mw_status`, `mw_set`, `mw_next`, `mw_regime`, `mw_lock`, `mw_off`, `mw_on`, `mw_drizzle [on|off|now]`, `mw_shine [on|off]`, `mw_pace [auto|off|1-15]`.
- **MoodyProbe** (dev tool, `mp_*`; `docs/` quotes the old `mwp_*` names, still aliases) and **MoodyBench** (A/B frame-time logger) live in the sister repo **MoodyLab** (`..\MoodyLab`, https://github.com/BaCheetah/MoodyLab), built there with its own `tools/build_mod.py <probe|bench|all>`. Command reference: its README.
- `src/tod/` + `tools/tod.py` — **experimental, not released**: patches the weather profile curves and installs them as the separate level-data override mod `moodyweathertod` (`tools/tod.py build [--uninstall]`; method and changes in `docs/tod-profiles.md`). Not part of the release zip.
- `tests/test_drizzle.py` — the real director in LuaJIT against a small fake game: drizzle, player menu, quests, no rain in the sun, sky = plan (needs `lupa`). Run after every change to the drizzle, the groups or `NEXT`.
- `tests/test_clock.py` — the same fake game with a clock at any speed: slowed clocks, fast time wheels, `mw_pace` and its place in the save. A new length in the script goes through `paced()`, else this fails.
- `tests/test_save.py` — the same save loaded twice, asleep and awake, against a game that was never loaded; drizzle, flash storm and quest wait across a load. Run after every change to what is drawn, planned or saved.
- `tools/weather_sim.py` — simulates the director over ~2000 game days from the Lua tuning tables (GROUPS, NEXT, MOODS). Run after every tuning change.
- `tools/build_mod.py director` — packs `dist\<modid>\` and installs it into `<game>\Mods\<modid>` (+ `mod_order.txt`); refuses while `KingdomCome.exe` runs. `director` also checks `VERSION` = `src/director/mod.manifest` `<version>` and a `## <VERSION>` section in `CHANGELOG.md`, and writes the release zip `dist\MoodyWeather-<VERSION>.zip` (`-<VERSION>-unreleased.zip` while `CHANGELOG.md` starts with `## Unreleased`, so a dev build never overwrites the released zip) (only `Mods/moodyweather/`: manifest, pak, `README.txt` from `release/README.txt` and `CHANGELOG.md`; users extract it into the game folder, nothing lands in the game root). The game folder comes from `--game` or the environment variable `KCD2_GAME`:
  ```powershell
  python -I tools/build_mod.py director [--game <KCD2 folder>] [--no-install] [--uninstall]
  ```
- **Pipeline code**: `tools/_moodykit/luamod.py` is a generated copy of MoodySuite `moodykit/luamod.py` (`moody vendor`): change it there, never in the copy; `tools/build_mod.py` only lists the mods.
- `release/README.txt` (zip readme), `nexus/description.bbcode` (Nexus page), `CHANGELOG.md`, `VERSION`: user-facing texts. They all recommend MoodyRain 1.2.0+ and MoodyClouds and start with the same disclaimer quote as MoodyRain's README / Nexus text.
- `AGENT_INSTALL.md`: install / update / uninstall guide for AI assistants, covering all five public Moody mods; the README and the Nexus page give users a sentence that points their assistant to it. The file is identical in every repo and generated: change MoodySuite `pages/AGENT_INSTALL.md`, then `python -I pages/gen.py`. Keep it in step with the zip layouts and `release/README.txt`.
- `docs/` — plan and measured findings. `dist/`, `extract/`, `notes/` and `CLAUDE.local.md` are git-ignored.

## 7. Local test setup
- Machine-specific (game path, `user.cfg`, engine paks, installed mods, test saves): `CLAUDE.local.md`, git-ignored. Local notes and handoffs go into `notes/` (git-ignored), never into `docs/`.
- ERV values and curves are not used anywhere in this repo. Own colour grading is the separate project **MoodyLUT**.

## 8. Versions & releases
- **Last released version / tag**: 1.2.1 / `v1.2.1` (2026-12-29: no drizzle in the sun, showers end before the sky clears, changes on time, FINDINGS §41-42). 1.2.0 / `v1.2.0` (2026-12-26: wet shine at 1.5, drizzle and menu fix, timers, FINDINGS §35-39). 1.1.1 / `v1.1.1` (2026-12-09: crash fix, MENU_RAIN off, FINDINGS §28). 1.1.0 / `v1.1.0` (tag and GitHub release 2026-12-07 on the release commit, with MoodyRain 1.2.0 and MoodyClouds 1.1.0). 1.0.0 / `v1.0.0`: tag and GitHub release 2026-12-04 on the release commit; on Nexus since 2026-12-04, https://www.nexusmods.com/kingdomcomedeliverance2/mods/4108, together with MoodyRain 1.1.0 and MoodyClouds 1.0.0). GitHub repo recreated 2026-12-04.
- **Version bump checklist**: `VERSION`, `<version>` in `src/director/mod.manifest`, `CHANGELOG.md` (new `## X.Y.Z` at the top), `README.md` / `release/README.txt` / `nexus/description.bbcode` (features, commands), rebuild (`build_mod.py director` refuses a mismatch).
- `README.md`, `nexus/description.bbcode`, `release/README.txt` and `docs/img/` are generated from MoodySuite `pages/` (`pages/content.py`, `python -I pages/gen.py`): change the texts there, not here.
- **Releases**: tag `vX.Y.Z`, title `vX.Y.Z — <Feature 1>, <Feature 2> & <Feature 3>`, notes = bullet list of all changes since the last release. GitHub release = source only (link to Nexus); the mirror carries the tag but not the release, so create the release on GitHub after the push (`gh release create vX.Y.Z -R BaCheetah/MoodyWeather --verify-tag`); upload `dist\MoodyWeather-X.Y.Z.zip` to Nexus.
