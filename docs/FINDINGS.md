# Phase 0 — Measured Findings

All measured on 2026-11-30, Steam version, without `-devmode`, with the MoodyWeatherProbe mod (now in [MoodyLab](https://github.com/BaCheetah/MoodyLab), `src/probe`).

## 1. Direct weather switch works (core question) ✅
- `EnvironmentModule.BlendTimeOfDay("foggy_storm", 0, true)` + `EnvironmentModule.RebuildClouds()` called from mod Lua: fog, storm clouds and rain appear **instantly** (user-confirmed in game). Return values: `nil`.
- `BlendTimeOfDay("cloudless_sunny", 1, true)` + `RebuildClouds()`: also instant. Rain faded out on its own (engine rain controller).
- Invalid profile names (e.g. with quotes) are ignored silently: `ok=true ret=nil`, nothing happens → the director must validate names itself.
- Rain intensity after switching to `foggy_storm` (from 0): 0.16 after 5 s, 0.56 after ~15 s → the engine ramps rain smoothly even on an instant profile switch.

## 1b. Blend without Force / RebuildClouds (day 51, user-observed)
- `mwp_set foggy_storm 1 0 0` (11:34): lighting/fog mood switches **immediately**, wind picks up shortly after. Clouds are **not** regenerated: after ~30 s a dark storm cloud drifts past at a distance. Rain still 0.000 after 5 s.
  → Without `RebuildClouds` the TOD variables change, but the existing volumetric cloud field stays and new clouds only drift in with the wind. That is the soft, natural look we want for the director.
- `mwp_set cloudless_sunny 60 0 0` (12:52): sunny **almost instantly** (felt like ms).
  → 60 game s ≈ 4 real s at time ratio ~15 (5 real s = 0.02 game h in the log), confirmed by the 3600 test below.
- `mwp_set cloudless_sunny 3600 0 0` after an instant `foggy_storm` (day 51, 11:22): smooth, nice-looking transition of roughly **4–5 real minutes** (user estimate) ✅
  → **`BlendDuration` is in game seconds** (3600 = 1 game h ≈ 4 real min at ratio ~15). Profile `BlendTime` 1–2 in the mission file is then most likely game hours (= 3600–7200 here).
  → Rain does not follow the blend directly: it still rose from 0.471 to 0.673 during the first 5 s of the blend to sunny (the engine rain controller lags behind).
- `mwp_set cloudless_sunny 3600 1 0` (day 52, 10:59, after instant `foggy_storm`): **also a smooth ~4 min blend** (user-confirmed), rain curve the same as without force (keeps rising to 0.88, then falls).
  → `Force` does **not** skip the blend. Its effect is unknown (guess: overrides profile priority / hold time or a quest lock). Not needed for soft transitions; the director can pass `false` by default.

## 1c. Vanilla takes over again (day 52, time skip, `mwp_watch 10`)
- 10:59 set `cloudless_sunny` (blend 3600, force). Then two in-game time skips (11:02 → ~16:00, ~16:10 → ~21:10). After the second skip the sky was **cloudy** → vanilla rolled a new profile within ≤ 10 game hours; our profile is **not** sticky.
- The time skip is a continuous fast-forward (watch ticks: 0.14 game h per 10 real s ≈ ratio 50, vs. 0.04 h ≈ ratio 15 normally), so it is a valid substitute for waiting.
- **Rain intensity freezes during a skip** (0.445 for 11.02–15.97 h, 0.029 for 16.13–21.08 h) and only moves between/after skips (0.445 → 0.03 within ~0.1 h at 16:00; 0.029 → 0.006 at 21:10, the same 0.006 "wet tail" as in §6). The director must not read rain during a skip as "stable".

## 1d. Quest weather: the Semine wedding (trosecko, day 33, user save)
- The wedding quest scripts (`Scripts.pak`, `Quests/Final/Barbora/trosecko/svatba/...`) call Skald `ChangeWeather("cloudless_sunny", "0s")` three times (fast travel to the feast, a phase time advance, the Bohuta intermezzo). No `HoldWeatherProfileActive`. Skald `BlendTime` carries a unit suffix (`0s`).
- **World time is paused during the feast**: every watch tick reads day 33, 19.00 h.
- `mwp_set foggy_storm 0 1 1` during the feast **works**: rain 0.39 after 5 s, ~1.0 after ~60 s. The quest does not protect its weather.
- Starting the brawl: rain dropped once from 0.999 to 0.120 and ramped up again within ~30 s (cause unknown; some quest/fight trigger reset the rain controller, but not the profile).
- The end-of-wedding cutscene jumps to day 34, 09:00 and the new scene is **sunny with rain 0 instantly** → the quest's `ChangeWeather` at the next trigger overrides us.
- Conclusion for the director: quest weather is not protected and not re-held here, only set at triggers. Signals to back off: `Calendar.IsWorldTimePaused()` (feast), a cutscene (`Cutscene.cfg` cvar override loads in the log), a world-time jump.
- Second run with clock logging: `IsWorldTimePaused() = true` during the whole feast (18:00 and 19:00 saves) and still `true` right after the end cutscene (day 34, 09:00). `IsFakedTimeOfDay() = false`, `GetWorldTimeRatio() = 15` throughout. The cutscene shows up as a **15 h time jump** (watch mark). Rain again dipped once (0.44 → 0.31 → 0.75) during the brawl.
- `Script.SetTimer` timers **do not survive loading a save** (watch stopped after a game over → reload, had to be restarted). The director must re-arm its timer after every load.
- Clicking on through the post-wedding cutscenes: another jump to day 35, 07:00 (+22 h, with a cutscene). Standing in the open world afterwards, the clock still crawls (07.00 → 07.01 h over minutes) and `IsWorldTimePaused() = true` → the follow-up quest still holds time, or the flag means something else.
- Free-roam control (kutnohorsko save, day 52, 10:36): clock runs (+0.04 h per 10 s) and **`IsWorldTimePaused() = false`** ✅ → the flag is a usable "quest holds the scene" signal: the director does not touch the weather while it is `true`, nor right after a big time jump.
- First attempt arrived as `Set 'foggy' ... force=false` (console input mangled) and did nothing → the probe should warn on unknown profile names.

## 1e. Spike 1.0: `wh_env_RandomPresetDelay` does not stop the change (day 51)
- `System.SetCVar("wh_env_RandomPresetDelay", 10000)` from mod Lua without devmode **works** (read-back 4 → 10000, stays 10000 in every watch line). Cvar writes are not blocked.
- Then `foggy_storm` (blend 3600, no force) at 11:28 and three time skips: storm after skip 1 (15:38), **gone after skip 2** (rain 0.73 → 0.03 within 0.1 h at 19:37), cloudy after skip 3 (23:47). The change happened somewhere between 15:38 and 19:37 (4–8 h after our set; rain is frozen during skips, so no finer timing).
  → Something other than the 4 h random roll changes the profile. Strong suspect: the profile's own `HoldTime` (`foggy_storm`: blend 1 + hold 2 game h). `WHGame.dll` has a weather debug string with `BlendTime, Duration, CurrentTime, RestTime` per state, which fits a per-profile hold timer that picks a new profile when it runs out.
- Time skip runs at `GetWorldTimeRatio() = 43.75` (normal 15).

## 1f. Spike 1.0b: re-applying holds the weather ✅ (day 51–52)
- `mwp_hold foggy_storm 1` (re-apply `BlendTimeOfDay("foggy_storm", 3600, false)` every game hour) from day 51, 11:20 to day 52, 10:53: **storm the whole time, 23.5 game hours**, through several time skips and a longer skip at ratio 101.25. Rain 0.79 → 0.96 → 0.99, never dropped. 23 re-applies, all `ok=true`. User verdict: "großer Erfolg".
- Re-applying the active profile shows no visible jump (user-observed).
  → **Takeover strategy: re-apply our profile about every game hour** (shorter than the shortest vanilla `HoldTime`, 1 h). Re-applying resets the profile's hold timer, so vanilla never gets to its own change. `wh_env_RandomPresetDelay` does not need to be touched.
- Every re-apply must still respect the back-off (paused time / time jump), otherwise we would overwrite quest weather the next hour.

## 2. Open questions
- What `Force` actually does (no visible effect on the blend, see 1b).
- **When exactly** vanilla rolls (4 h after our set, or on its own 4 h grid) → only matters if we run in parallel; taking over (high `wh_env_RandomPresetDelay` or re-applying our profile) avoids the question.
- **Detecting quest weather** without a profile getter (ideas: our own bookkeeping + watching for rain changes we did not cause; paused world time and time jumps, see 1d; is `IsWorldTimePaused` true during the feast? not yet logged; hooking Skald `ChangeWeather` is unknown).
- `wh_env_debugTod 1` showed no overlay (probably cheat-protected without devmode).

## 3. Weather cvars (defaults on the user's install)
| cvar | value | note |
|---|---|---|
| `wh_env_WeatherUpdateEnabled` | 1 | "Enables update of weather system." |
| `wh_env_RandomPresetDelay` | 4 | "Time in game hours after which random TOD preset will be selected." |
| `wh_env_RainCurrentAmount` | 1 | |
| `wh_env_RainIntensityOverride` | -1 | -1 = off |
| `wh_env_DisableRainController` | 0 | |
| `wh_env_RainThreshold` | 0.3 | |

Other `wh_env_*` cvars found in `WHGame.dll`: puddle/dirt creation and dry-up speeds, rain drops/splashes multipliers, rain wind strength, `wh_env_LightningThreshold`, `wh_env_CloudDensitySaturationValue`, `wh_env_LocalCloudinessPeak`, weather layer profile debug/budget.

## 4. Vanilla profiles (identical in kutnohorsko, trosecko, klaster)
`Priority` = weight for the random roll, `HoldTime` / `BlendTime` presumably game hours.

| profile | priority | blend | hold | LUT |
|---|---|---|---|---|
| cloudless_sunny | 0.2 | 1.5 | 2 | lut_02 |
| cloudless_sunny_B | 0.4 | 1.5 | 2 | lut_03 |
| semicloudy_clear | 0.5 | 1.5 | 3 | lut_02 |
| semicloudy_clear_B | 0.6 | 1.5 | 4 | lut_03 |
| cloudy_no_rain | 0.5 | 1.5 | 3 | lut_02 |
| cloudy_no_rain_B | 0.6 | 1.5 | 3.5 | lut_03 |
| cloudy_no_rain_C | 0.2 | 1 | 2 | lut_03 |
| cloudy_frequent_showers | 0.5 | 1.5 | 2 | lut_02 |
| cloudy_frequent_showers_B | 0.5 | 1.5 | 3 | lut_02 |
| summer_overcast | 0.2 | 2 | 1.5 | lut_02 |
| summer_overcast_B | 0.2 | 2 | 1.5 | lut_01 |
| summer_overcast_C | 0.1 | 2 | 1.5 | lut_01 |
| foggy_drizzly | 0.1 | 1.5 | 1 | lut_02 |
| foggy_storm | 0.3 | 1 | 2 | lut_01 |
| foggy_storm_B | 0.2 | 1 | 2 | lut_01 |
| summer_overcast_B_no_rain, foggy_drizzly_B, foggy_storm_no_rain | 0 | – | – | |
| q_* (quest), dream, x_UI_tod, x_enviro_probe_burnin | 0 | – | – (q_S50_Tonies hold 24) | |

`Libs/Tables/time_of_day_profile.xml` additionally lists `foggy_drizzly_light`, `q_M10_Godwin_intermission`, `q_M31_Suchdol_arrival` (not present in the mission files).

## 5. Profile variables (186 per profile)
Groups: sun (color, intensity, specular), skybox, fog (bottom/top/radial), volumetric fog 1 + 2, sky light (Mie/Rayleigh), night sky (horizon, zenith, stars, moon + corona), cloud shading, **volumetric clouds** (global cloudiness, altitude, thickness, turbulence, softness, scattering, wind speed...), sun shafts/rays, film curve, saturation, color balance, exposure/EV, bloom, grain, photofilter, DoF, shadow cascade biases, SVOTI colors, **Temperature, Rain probability, Wind velocity/direction, breeze**, cloud coverage/granularity, key/fill/rim lights, GI multiplier. Each is a spline over the day (0..1).

## 6. Vanilla shower curve (measured, `mwp_watch`, `cloudy_frequent_showers`-type day)
- Day 52, 10:50 → rain 0 → 1 in ~0.15 game h, ~0.3 h at 1.0, back to ~0 in ~0.15 h (whole shower ≈ 35 game minutes).
- Afterwards `GetRainIntensity()` stayed at **0.006 for ~5 game hours**, then dropped to 0 at ~16:30. Possibly a "wet, not raining" tail (not verified).
- Quest Skald scripts use `ChangeWeather(Profile, BlendTime)`; `HoldWeatherProfileActive` re-applies a profile every 6 h world time with BlendTime 2 s.

## 7. Profile curves over the day (kutnohorsko `mission_mission0.xml`, evaluated at 05/07/09/12/15/18/21/00 h)
Values are linear interpolations of the spline keys (time 0..1 = 00:00..24:00).

| profile | Rain probability | Vol. fog 2 global density | Global cloudiness | Wind velocity |
|---|---|---|---|---|
| cloudless_sunny / _B | 0 | 2 / 2.9–3.4 | 0 / 0.08 | 1.1 |
| semicloudy_clear / _B | 0 | 2.5 / 3 | 0.23 / 0.42 | 1.3 / 1.5 |
| cloudy_no_rain / _B / _C | 0 | 2.5 / 4.5–5 / 2.2–3 | 0.6 / 0.63 / 0.7 | 2 / 2–2.5 / 3.2–3.5 |
| summer_overcast | 0 | 4.2–5.7 (10 at 00 h) | 0.67 | 1.7 |
| summer_overcast_B / _C | **0.4 / 0.3** | 4.5 / 6.4–8 | 0.48 / 0.8–0.85 | 1.2 / 2 |
| summer_overcast_B_no_rain (prio 0) | 0 | 3.2 | 0.5 | 2 |
| cloudy_frequent_showers / _B | 0.5 / 0.8 | 6 / 7 | 0.63 / 0.7 | 3 / 4 |
| foggy_drizzly | **0** | **13** (40 at 00 h) | 0.5 | 0.3 |
| foggy_drizzly_B (prio 0) | **0** | **15** | 0.35–0.49 | 0.2–0.3 |
| foggy_storm / _B | 1 | 5 / 3 | 0.76 / 0.9 | 4–4.4 / 4.5–5.7 |
| foggy_storm_no_rain (prio 0) | 0 | 4.5 | 0.75 | 3.5 |

- **`foggy_drizzly` is dry, thick, windless fog** (rain probability 0, fog density 13 vs 2–7 elsewhere), not drizzle. With `foggy_drizzly_B` it is the natural "misty morning" profile. The director's `drizzle` group is really a `mist` group.
- `summer_overcast_B` / `_C` carry rain (0.4 / 0.3): the `overcast` group already rains sometimes.
- `foggy_storm_no_rain` = storm sky and wind without rain: a candidate "storm brewing" step before `foggy_storm`.
- Almost all curves are **flat over the day**: the profiles have no built-in time-of-day mood (only sun/light curves change). Time-of-day character must come from the director.

## 8. Mist and storm build-up, visual check (day 52, 05:37–08:00, director off, user screenshots)
- `foggy_drizzly` at 05:37 (instant): **hardly reads as fog**, a light haze in the forest edge only.
- `foggy_drizzly_B` at 05:41 (instant): **strong golden dawn mist**, sun rays through the trees, low visibility. The misty-morning profile.
- `semicloudy_clear` blend 3600 from `foggy_drizzly_B` at 05:53: the mist **burns off slowly and believably** over the blend (user: "zerfällt langsam und glaubwürdig").
- `foggy_storm_no_rain` blend 3600 at 06:46: wind picks up, dark flat light, east wind. Mood and wind fit a brewing storm; the arriving clouds **could be denser** (clouds drift in, no `RebuildClouds`).
- `foggy_storm` blend 3600 at 07:58 (after 1.2 h of brewing): rain arrives with patience, "feels great".
  → Mist = `foggy_drizzly_B` (main) with `foggy_drizzly` only as a rare light variant. The brewing step works; give it time (≥ 1 h) so the clouds can drift in.

## 9. Partial blends (spike 2.8, day 51 11:15–15:07, director off, `mwp_partial`, user screenshots)
- Test 1: `cloudless_sunny` → blend 1 h to `foggy_storm`, at 50 % (11:58) blend 1 h back to `cloudless_sunny`. User: the turn was **smooth, no pop**. Rain stayed 0.000 during A → B, then **started after the turn** (12:03) and peaked at 0.60 (12:25), back to 0 by 12:48.
  → The engine blends on from the **mixed state**: had it jumped back to A, rain probability would have been 0 and no rain could start. Partial blends work, so the director can mix profiles.
  → The rain controller **lags the sky by ~0.1–0.5 game h**: rain follows the mixed rain probability with a delay, so it can arrive after the sky has already turned. Sky and rain need an offset (rain decisions trail the blend).
- Test 2: `cloudless_sunny` → `foggy_storm` 50 % → `foggy_drizzly_B` 1 h: **very dense fog** ("sehr geil"), rain only a trace (0.008 at 14:33). Half a storm for 0.5 h was too short for the rain controller to start; the storm must run longer before it rains.

## 10. First play run with 0.3.0 and the screenshot series (day 51 11:14 → day 52 01:12, `mwp_shot 15`)
- Start situation `warm`: 12:27 unknown → `summer_overcast` (2 h blend), 17:23 → `summer_overcast_B`, 23:04 → `cloudy_frequent_showers`. A slow warm front as designed: grey sky from noon, light rain from 19:10 (0.03 → 0.14, steady for hours under `summer_overcast_B`), showers 0.06–0.25 after 23:00.
- **Night cloud rebuild is visible**: at 00:35 (`REBUILD_NIGHT`, after the blend to showers) the sky went from an even dark overcast deck (shot 00:26) to moonlit broken clouds (shot 00:41); the user saw a "light jump" around 01:00. → `REBUILD_NIGHT` off.
- Screenshot series: one file per second at most; during a time skip several shots fall into the same second and only one file is kept (64 log shots, 56 files). Match files by time, not by count.

## 11. Indoor cloud rebuild, first test with 0.4.0 (day 51 11:14–15:41)
- `XGenAIModule.IsPointInAreaWithLabel(player:GetPos(), "interior")` works from mod Lua: `indoors yes` inside a house, `no` outside.
- 12:00 → `cloudy_no_rain_B`; rebuild at 13:50 while indoors. Outside afterwards the cloud field matched the profile (broken cumulus → a large deck). From inside, the sky cannot be seen through windows or doors (overexposed), so the rebuild is invisible there.
- **Rain follows the cloud field over the player, not only the profile**: `mw_set foggy_storm` at 14:13 (blend 1 h). With the old clouds still overhead, rain stayed at 0.05–0.18 from 14:59 to 15:31 (it looked like the storm had ended). Rebuild at 15:33 while indoors → rain 0.96 at 15:41. Matches §1 (instant + rebuild = rain within seconds) and §1b / §9 (no rebuild = rain comes late).
  → A storm without a rebuild rains weakly until its clouds have drifted in. Watch whether storms feel too dry outdoors; a longer `brewing` gives the clouds time.
- Passing storm: 16:58 `foggy_storm -> foggy_storm_no_rain` (storm->passing, blend 1 h). Rain 1.00 until 17:31, then 0.81 (17:41), 0.63 (17:46), 0.11 (18:09), 0.05 after the indoor rebuild at 18:10. The rain dies out over ~1 h under the dark sky; user: "wirkt richtig clean".

## 12. Spike 0.4: rain override `wh_env_RainIntensityOverride` (day 53 07:20–07:50, director off, `mwp_rain steps`)
- Dry start: `mwp_set semicloudy_clear 0 1 1` → rain 0.000.
- `System.SetCVar` from mod Lua works without devmode; the read-back equals the written value.
- **(a) `GetRainIntensity()` reports the override exactly** (0.03 → 0.030, 0.06 → 0.060), one 5 s tick after the write. `wh_env_RainCurrentAmount` stays 1. So the director cannot tell its own drizzle from engine rain by reading the intensity: it has to track its own override.
- **(b) 0.03 already shows light rain at once** (user): no fade-in, the override switches rain on immediately even under a clear profile. 0.03 is not a subtle drizzle; a ramp has to start from 0 (or lower than 0.03), and the low end of the planned 0.03–0.1 band is already visible rain.
- First run: only 0.03 and 0.06 were logged (the game was quit during 0.06).
- **Second run** (day 53 07:51–09:14, steps 0.005 / 0.01 / 0.02 / 0.03 / 0.1 / 0.35, 45 real s each; user timestamps = real time since the start of the run):
  - 0.005: nothing noted.
  - ~1:26, end of 0.01 (or the very start of 0.02): first drops, then the first sound; for a moment it sounded like trees dripping after rain. → **visible threshold ≈ 0.01–0.02**, sound follows the drops.
  - ~3:26, during 0.1: puddles seen (maybe earlier, not checked often).
  - ~3:40, around the step to 0.35: the rain jumped clearly.
  - Screenshots (one per step, 15 s in): drops only readable at 0.35; light rain does not show at 640 px.
  - **Decay after `off` (-1)**: no cut. `GetRainIntensity` falls smoothly by ~0.6× per 5 real s (0.35 → 0.21 → 0.13 → 0.078 → 0.047 → 0.028 → 0.017 → 0.010 → 0.006), ~45 real s to near 0. Switching the override off ends rain like a natural shower end.
  - Before the run the save rained a little (0.125 under the `rear` situation); `mwp_set semicloudy_clear 0 1 1` dried it to 0.000 within 5 s.
- **0.1 (persistence) ✅**: after quitting with 0.06 set, the next start reads `wh_env_RainIntensityOverride = -1`. Not saved; an uninstall leaves nothing behind.
- Consequence for drizzle (Phase 3 step 1): useful band ≈ 0.01–0.03 (drops + sound, no heavy rain); 0.1 already makes puddles. Onset is a step (no engine fade-in), so a ramp from 0 over the first minutes is needed. At the end -1 fades out by itself, but from low values within ~10 s (third run): ramp down as well.
- **Third run: slow ramp** (`mwp_rain 0.03 30`, day 53 07:21–08:66 after two aborted starts; user timestamps = real time since the command). The ramp is linear 0 → 0.03 over ~2 real min, then 0.03 held for ~3.8 min, then `off`:
  - 0:40 (≈0.008): first rain, looked good; MoodyRain may need its own tuning for this low end.
  - 0:54 (≈0.011): first sound. There is no real drizzle sound: the first sound is already big single drops.
  - Both grow slowly with the ramp; 1:55 (≈0.03, ramp end): first puddle seen.
  - 2:18 and 3:32: clear boosts in the rain sound although the override stayed at 0.03 → the sound has its own build-up (or reacts to wetness), not only to the intensity.
  - The rain holds steady at 0.03.
  - 5:56 `off`: the visible rain is gone almost at once (0.030 → 0.011 → 0.004 → 0.001 in 5 s steps; from 0.03 the fade is much faster than from 0.35). Dripping sounds (as at the start) until 6:33, then the rain sound fades out until 6:46.
  → **A ramp makes the onset soft and believable**; 0.03 is "light rain", not drizzle, mostly because of the sound. The visual end is abrupt from low values: a soft end needs a ramp down too (not just -1). The sound tail after `off` (~50 s) is natural.
- Open: (c) weather sets rain while the override is on, (d) replace or add: `mwp_rain 0.05`, then `mwp_set summer_overcast_B 600 0 0`.

## 13. Spike 0.2, static part: what the graphics presets set (`Engine.pak` → `Config/CVarGroups/sys_spec_*.cfg`)
- `sys_spec_GlobalIllumination` sets only `e_svoTI_Reflect_Vox_Max`, `e_svoTI_LowSpecMode`, `e_svoTI_ConeMaxLength`, `e_svoTI_DiffuseConeWidth`, `e_svoTI_RsmConeMaxLength`, `e_svoTI_NumStreamingThreads`, `e_svoTI_NumberOfBounces`, `e_svoVoxelPoolResolution` (all quality).
- `sys_spec_VolumetricEffects` sets only `r_volumetricClouds`, `r_VolumetricFogTexDepth`, `r_VolumetricFogSample`, `r_volumetricfogtexscale`, `r_VolumetricFogShadow` (all quality).
- No group or `CVarOverrides/*.cfg` (incl. `Cutscene.cfg`, the level files) sets a look cvar (`e_svoTI_SkyColorMultiplier`, `_Saturation`, `_DiffuseAmplifier`, troposphere, wind). `Cutscene.cfg` only sets `sys_MaxFPS 30` and shadow/cloth/animation budgets; the level overrides are all commented out.
- Expected: a menu change does not reset our look cvars. To confirm in game (the menu may re-run more than the groups): `mwp_look mark` / `diff`.

### 13b. Spike 0.2 in game ✅ (`mwp_look`, one session)
- `mwp_look mark` wrote all 8 look cvars from mod Lua without devmode (read-back = value): `e_svoTI_SkyColorMultiplier`, `_Saturation`, `_DiffuseAmplifier`, `_SpecularAmplifier`, `_InjectionMultiplier`, `_PropagationBooster`, `_Troposphere_Brightness`, `e_WindBendingStrength`.
- Three menu changes, `mwp_look diff` after each: GI quality 5 → 4, volumetric effects 5 → 4, overall preset → High (`sys_spec 3`, all groups 3). The quality cvars changed as the group files say (e.g. `e_svoTI_Reflect_Vox_Max` 500 → 300, `e_svoTI_NumberOfBounces` 2 → 1, `r_VolumetricFogTexDepth` 64 → 48). **All 8 look cvars kept their mark every time (8 kept, 0 reset).** → The atmosphere module does not have to re-apply after a menu change; the "foreign change" rule in the plan stays only as a safety net.
- Side effect for the test setup: changing volumetric effects in the menu set `r_VolumetricClouds` 1 → 2, overriding `user.cfg` until the next start.
- Base values on this install: `e_svoTI_SkyColorMultiplier` = **-0.8001** (negative; the sign probably selects a mode, e.g. sky colour from the TOD profile; a plain factor would flip it, so its meaning needs a check before it goes on the whitelist), the other seven = 1. `e_svoTI_Active` 1, `e_svoTI_IntegrationMode` 1, `e_svoTI_PointLightsMultiplier` 1, `e_svoTI_Troposphere_Active` 0, `e_svoTI_Troposphere_Density` 1, `e_svoTI_Troposphere_Ground_Height` 0, `e_Wind` 1. `e_svoTI_DiffuseBias` and `e_svoTI_SkyLightBottomMultiplier` do not exist here.
- `mwp_look reset` wrote all bases back (read-back ok).

## 14. Spike 0.6: the sign of `e_svoTI_SkyColorMultiplier` (day 49 19:01, outdoors in a village, evening, `mwp_look series e_svoTI_SkyColorMultiplier -0.4 -1.6 0 0.8`)
- Five screenshots, 8 real s apart (exposure has a few seconds to adapt). User: "the light changed very strongly".
  - -0.8 (default): normal evening light on the timber walls.
  - -0.4: houses and ground clearly darker.
  - -1.6: clearly brighter, walls near white.
  - 0: **no ambient light at all**: buildings and ground black silhouettes, the sky blows out.
  - +0.8: looks about like -0.8.
- → **The magnitude is the sky-light strength** (0 = none, 2× = much brighter); the sign changes little or nothing visible (likely a mode bit, e.g. how the sky colour is taken). The atmosphere module scales the magnitude and keeps the sign: `value = base × factor` with base -0.8 stays negative, so a factor relative to the read base already does this. It is the strongest look lever found so far: factors should stay close to 1 (≈ 0.7–1.3), changed slowly.
- The scene ran while world time was paused (a quest scene right after loading); that does not matter for the light check.

## 15. Spike 0.3: what cutscenes, sleep and quest scenes change (`mwp_look watch`, day 49 19:00 → day 50 08:31)
- **A quest scene writes the rain override**: right after loading (world time paused, scene start) `wh_env_RainIntensityOverride` went -1 → 0 → -1 within one 2 s tick pair. Game scripts use this cvar too. → The atmosphere module must treat a foreign value of the override as quest-owned: never write it during a back-off and only restore -1 if the value is still our own last write.
- **Sleep**: `sys_MaxFPS` 240 → 120 when sleeping started (time ratio 15 → 108), back to 240 at the wake-up cutscene.
- **Cutscene** (wake-up in bed, skipped, then a story dialogue clicked through): the log shows `Loading config file 'Config/CVarOverrides/Cutscene.cfg'` at day 50 08:30; world time paused for ~25 real s (the director's new short-pause rule logged "schedule kept"). No look cvar and no quality cvar changed; only `sys_MaxFPS` (the user's own limit is 240; `Cutscene.cfg` asks for 30 at spec 3 but the value read was 240).
- No look cvar (GI, troposphere, wind) changed in any of these. Cutscenes do not reset the atmosphere module's values.
- Open: a cutscene with a weather change (`ChangeWeather`) during a short pause would now keep the director's schedule; the director re-applies its profile within the hour. `sys_MaxFPS` changes are a possible extra "cutscene" signal but depend on the user's limit; not used yet.

## 16. Drizzle in the director, first test (0.6.0, day 53 07:12–09:22, situation `rear`; user timestamps = real time since `mw_drizzle now`)
- `mw_set cloudy_no_rain_B 0`, then `mw_drizzle now` at 07:19: planned peak 0.027, 2.1 h in total; `drizzle starts` at 07:20.
- 0:51 real: rain visible (the ramp reaches ~0.008, the visible threshold from §12, after about a third of its 0.3–0.5 h).
- 09:06 `mw_set summer_overcast_B` while it drizzled: `drizzle ramps down (weather change)`, off at 09:22; `drizzle ended` at 09:22. User: rain over at ~8:02 real, right after the ramp-down. The soft end works; the override was released before the rainy profile had blended in, so replace vs. add (spike 0.4 c/d) was not visible here.
- Whole run as designed: one log line per step, no errors, no foreign-override hand-off.

## 17. Rain intensity vs. MoodyRain's `p1.y` (day 53 07:30–08:40, MoodyRain dev pak with `MR_DEBUG_VIEW 1`, `mwp_rain steps`)
- One screenshot per step; `p1.y` (`sceneRainParams1.y`) read from the last value of MoodyRain's second debug row:

| override / `GetRainIntensity` | `p1.y` | scene rain pass |
|---|---|---|
| 0.005 | – | **not drawn** (no debug rows, no drops) |
| 0.010 | – | **not drawn** |
| 0.020 | 0.160 | drawn |
| 0.030 | 0.240 | drawn |
| 0.100 | 0.800 | drawn |
| 0.350 | 2.800 | drawn |
| 0.078 (decay after `off`) | 0.628 | drawn |

- **`p1.y = 8 × rain intensity`, exactly** (all five points). MoodyRain's measured ranges in intensity: onset 0.36–0.49 → 0.045–0.06, drizzle 0.65–1.6 → 0.08–0.2, rain 4–5.7 → 0.5–0.7, downpour ~8 → 1.0.
- **The engine draws no scene rain at 0.01 or below**; the threshold lies between 0.01 and 0.02 (`p1.y` 0.08–0.16). The vanilla wet tail (0.006, §6) is therefore never drawn as rain, and MoodyRain never sees `p1.y` below ~0.08–0.16. The first drops in the ramp test (§12, "~0.008") were read off a timeline; this run places them just above 0.01.
- Consequence for drizzle: the low end 0.01 of `DRIZZLE.level` is invisible → level 0.015–0.03 (`p1.y` 0.12–0.24). The ramp still starts at 0, so the first ~third of it is dry, which only delays the visible start.
- For MoodyRain: drizzle arrives at `p1.y` 0.12–0.24, all below `MR_HEAVY_DRIZZLE` 0.8 (drizzle floor values); `rainFade = p1.y / MR_FADE_INTENSITY (0.117)` is already ≥ 1 there, so drizzle shows at full density of the drizzle look.
- The 0.006 check (`mwp_rain 0.006`): no rain to see, but **NPCs comment on the rain** (user). NPC barks seem to react to any intensity above 0, also in the invisible band. → The drizzle never stays there: it starts at `floor` 0.012 (just above the last undrawn step) instead of ramping from 0, and ramps down to the same floor before -1; the engine's own fade after -1 passes the invisible band within seconds.

## 18. Drizzle sound spike (day 53, `mwp_snd`, user listening)
- KCD2 audio is **FMOD Studio 2.02** behind CryEngine ATL (log: `Headers: 20221`, only `kcd.bank` + `kcd.strings.bank` loaded at init). Banks: `Data\Sounds.pak` → `Sounds/fmod/Build/pc/`; ATL names → FMOD events: `Data\IPL_GameData.pak` → `Libs/GameAudio/*.xml`.
- Engine rain sound = trigger `rain` → `event:/world/weather/rain/rain`, one event for all intensities, driven by RTPC `rain_intensity`. No drizzle event in the open-world set; no rain-sound cvar.
- Lua (no devmode): `Sound.GetAudioTriggerID / GetAudioRtpcID / SetAudioRtpcValue`, `entity:ExecuteAudioTrigger / StopAudioTrigger / SetAudioRtpcValue / SetAudioSwitchState / SetAudioProxyOffset` on `player` with `GetDefaultAuxAudioProxyID()`. ATL ids are name hashes: an unknown name also gets an id.
- Playing triggers on the player works (`f_water_drops`: one drop per call). Cutscene ambiences (`cin_rain_*`, `cin_m4890k_bgL_rainlight_01`) are silent or wrong in the open world (likely in cutscene banks).
- An own `rain` instance on the player follows `rain_intensity` exactly; **0.05 sounded best as drizzle** (user). Without engine rain it is stable; next to engine rain (`mwp_rain 0.02`) it drops out while turning / moving at every value (0.01 … 1), also with occlusion off (`occl Ignore`) and the proxy at head height → instance limit on the event, not occlusion.
- The engine rain sound cannot be muted: global `rain_intensity` (held 30 s at 0) and `wh_env_DisableRainController 1` change nothing audible (drops stay visible).
- → No drizzle sound from Lua. Only path left: an own FMOD bank (FMOD Studio 2.02; unclear whether the game loads extra banks, bus GUIDs of the master bank, whole-file override of the ATL xml). Not pursued.

## 19. Cloud map speed and transitions (2026-12-02, MoodyBot `experiments/transitions.py`, director off)
- Without `RebuildClouds` the cloud field reshapes toward the new profile only at `wh_e_CloudMapSpeed` (vanilla 56). Fair → cloudy (1.5 h blend) still showed fair cumulus and blue sky at the end of the blend at 56; at 400 it matched a fully rebuilt `cloudy_no_rain` by the end of the blend.
- The cvar does not change how fast clouds visibly travel (bursts 3 s apart at 56 / 150 / 400 look the same); it only sets how fast the field converges.
- → Director: `CLOUD_MAP` raises it to 250 during each of our blends, ramped in over the first 15 % of the blend and back to 56 over 0.5 game h after it; reset on load and `mw_off`. `mw_status` shows the current value. The indoor rebuild stays as a backstop.
- Details and the transition film: MoodyBot `docs/FINDINGS.md` §7–8.
- (2026-12-04, in game) Side effect: the local cloud map is not uniform even with the weather and hour fixed, and at a high time ratio it produces stepped cloud "walls" with vertical ribs. They move with the map, not with the clouds. `wh_r_VolumetricCloudsMapOverride 1` (whole map follows the current config) removes them within 2 s. Details: MoodyClouds findings §9. → Director `MAP_UNIFORM` (2026-12-04): holds the cvar at 1 while it runs its own weather and lets go on back-off, quest scenes and `mw_off`. Not yet seen running in game: world time stayed paused after every load in that session, so the director stayed hands off. (Seen since: §24, `cloud map uniform (was 0)` at the first tick.) MoodyClouds itself no longer reads the map (findings there).

## 20. Rain after the player menu (2026-12-03, day 54, director on, bridge listeners, user watching)
- User report: after the player menu (map, character, inventory, journal: one menu with tabs) the rain disappears and rebuilds over ~5 s, the rain sound too.
- (2026-12-25: the map does stop both, about half a second after opening, §36.) The menu does not pause world time or script timers (timers tick, `IsWorldTimePaused` false, game time runs on). It is not `OnGamePause`/`OnGameResume` either: those `System` events fire only for the real pause (Esc), and there the rain stays as it was.
- **While the menu is open the game writes `wh_env_RainIntensityOverride` = 0 and restores the previous value when it closes.** `GetRainIntensity()` reads exactly 0 during the menu. With vanilla's -1 the restore hands back to the engine's rain filter, which starts from 0: 0.134 before the menu → 0.005 right after → 0.119 after ~17 s (about +0.1 per second at first, `wh_env_RainFilterFreq` 0.1). Picture and sound follow that value.
- The menu consists of the `Apse*` UI elements (`Libs/UI/UIElements/Apse*.xml` in `IPL_GameData.pak`). `UIAction.RegisterElementListener(table, "<element>", -1, "OnShow"|"OnHide", "<fn>")` fires for each of them (map tab: `ApseMapLegendList`, `ApseMap`, `ApseQuestLogList`, `ApseQuestLogDiary`, in that order, all within the same frame).
- Fix tested live: on the first `OnShow`, with the override at -1, write the current rain as override. The menu's zero comes after that `OnShow`, so the game saves and later restores our value: rain 0.2849 is back at once (user: "yes, it worked"), and after releasing to -1 1.5 s later the filter carries on from there (0.2849 → 0.2850 → 0.2854).
- Side effect found on the way: a drizzle running when the menu opens saw the menu's 0 as a quest's value and handed off; the game then restored the old drizzle value on close and nobody cleared it until the next load.
- → Director: `MENU_RAIN` holds the rain over the menu and hands off nothing while the menu is open (drizzle, back-off); a missed `OnHide` is caught when the open menu's override 0 is missing for two ticks.

## 21. Console width (2026-12-03, 2560×1440, ruler line + screenshot)
- The in-game console does not wrap: it cuts each line at the right edge, about **123 characters** at 2560×1440 (tag included). Seen with `mw_drizzle now` (the profile list ran off) and the MoodyProbe beat lines. At lower resolutions it is likely fewer (font size in pixels not measured).
- Lua can only log through `System.LogAlways` / `Log` / `LogToConsole`: there is no file-only logger, so every log line also shows in the console.
- → All Moody Lua mods wrap their log lines at 80 characters (tag included) at a space, continuation lines indented two more (`emit()` behind `log()`). `mw_status` was already one short line per fact; usage messages print one option per line.

## 22. Keeping the director state with a save (2026-12-04, static check, game not running)
Question: can the director put its state (profile, group, regime, next change) into the save, so a load continues the same weather instead of "unknown"?
- **kcd2db `LuaDB`** (v0.1.12, `kcd2db.asi`, optional ASI, not part of the game): `<game>\kcd2db.db` (SQLite) table `Store(key, savefile, type, value, ...)`, `UNIQUE(key, savefile)`. `LuaDB.Set/Get` are keyed by the save file (`%USER%/saves/playline0/autosave245.whs`), `SetG/GetG` by `''` (global). The log shows one `Load Game : <save>` + `Loaded N entries from <save>` per load. It works: ERVWHDO's weather module stored 34–41 keys per autosave (`df_weathermodule:wphase`, `wphase_stage`, `wphase_day`, `ervwhdo_rain:rain_weatherName`, ...). The data lives next to the save, not in the `.whs`: copying a save to another machine or deleting saves loses / orphans it. Using it = a helper-ASI dependency (design rule 1), so only as an optional `if LuaDB then`.
- **Vanilla script save hooks** (`Data\Scripts.pak`): `Player:OnSaveAI(save)` / `Player:OnLoadAI(saved)` copy the whole table `player.AI` into / out of the save; script entities have `OnSave(tbl)` / `OnLoad(tbl)` (`Rain`, `AnimDoor`, `Item`, `Horse`, `AISpawner`, ...; `EntityCommon.lua` wraps them). Whether KCD2's own save system still calls these legacy CryEngine hooks for the player is **not tested** yet. If it does, a small table in `player.AI.moodyweather` would ride along in the `.whs` without any dependency.
- **`Variables.SetGlobal/GetGlobal`** are only used with Skald-defined quest globals (`q_pribBattle_started`, `gTeleport_PR`, debug `gFight*`); `GameUtils.SetLocalVar` is the dialog-sequence context (`g_varContext`). Whether an undeclared name is accepted and saved is **not tested**.
- Look cvars do not help: they are not saved (§12, 0.1).
- Note: the right state on load is the one **at save time**, not at quitting: a value written at exit would be wrong for every older save.
- In-game test results: §23.
- Tooling: `moody data extract ^scripts/.*\.lua$` extracted 300 files, then crashed on `Mods\moodyweatherprobe\...pak` (stale pak index after the probe's rename; `moody data index` should fix it).

## 23. Save round trip (2026-12-04, day 54, kutnohorsko, saves 277 + 278 made by the user, bridge `kcd_lua`)
- **`Variables.SetGlobal(name, number)` with an undeclared name is saved in the `.whs`** ✅. `GetGlobal` of a never-set name returns `0` (no error). Round 1: `mw_test_x = 42` set → user saved (save277) → game restarted → `42`. Round 2: `43`, `1296.75`, `1309.48`, `-3.5`, `123457` all came back exact after save278 → restart.
- **Numbers only**: a string (`"summer_overcast_B"`) or `true` reads back as `0` already in the same session. → Store profile / regime / group as indices into the director's own lists; world hours (~1300 at day 54) fit with two decimals in a single-precision float.
- Undeclared globals stay in every later save of that playthrough (harmless numbers nobody reads; uninstalling the mod leaves them behind). Saves 277/278 now carry the `mw_test_x`, `mw_t_*` test names.
- **`Player:OnSaveAI` is not called** on save: `player.AI.mwtest` was set, came back `nil` (`player.AI = {}` after the load).
- **`player.OnSave(self, tbl)` is called** on save, right after `SaveEntities: 36469 entities saved.` (instance hook through the bridge). The matching `OnLoad` would have to be on the class `Player` (the instance's metatable `__index`) before the save loads; not tested, `Variables` are simpler.
- **The engine restores the active TOD profile itself**: `mw_set foggy_storm 0` → rain 0.99 at the save (save278) → after restart + load the rain started at 0.000 at `OnGameplayStarted` and was at 0.355 seconds later, 0.997 within a minute; screenshot shows the storm sky. So the weather the director left survives a load already; only the director's own bookkeeping (profile, group, regime, schedule) is lost and comes back as "unknown".
- → Persistence path: the director writes its state to a few `mw_*` globals on every change (no save hook needed), reads them in `OnGameplayStarted` and continues without a re-apply. A save made without the mod (or before the update) reads `0` = unknown, the current behaviour.
- **Built and tested (same day, save279 made by the user)**: director `SAVE` writes `mw_v, mw_prof, mw_grp, mw_reg, mw_regend, mw_next, mw_blend, mw_rain` (only changed values, at the end of each tick and after `mw_set/next/regime/off`). Loading save278 (no `mw_*`): all `0` → unknown as before, the first tick wrote the new situation (`mw_reg=2`, `mw_regend=1329.63`). Then `mw_set cloudy_no_rain_B 2` out of the storm (rain 0.83), saved mid-blend at 1310.4 h (blend end 1312.13) → restart + load: `from the save: situation warm, cloudy_no_rain_B (cloudy)`, next change day 54 19:07 as saved, blend resumed for the rest; rain after the load 0.20 → 0.66 → 0.48 a minute later, falling as the blend goes on. No errors.
- Lost on a load by design: the planned drizzle (it was planned for 16:25 before the save), the flash storm queue, the fog roll time (re-rolled).

## 24. Release smoke test of 1.0.0 (2026-12-04, installed from the release zip, day 54, kutnohorsko)
- Zip extracted into the game folder like a user would: everything lands in `Mods\moodyweather\` (manifest, pak, `README.txt`, `CHANGELOG.md`). The game accepts the extra text files in the mod folder (no log line about them).
- `loaded:` line at start, then `gameplay started ... from the save: situation warm, cloudy_no_rain_B` (weather plan restored from a save of §23), `cloud map uniform (was 0)` at the first tick ~5 s after gameplay start. No `ERROR` line.
- The `* mod '<name>', author ..., ver ...` lines after a load list the mods recorded in the save's history, not the installed ones: they still show `MoodyWeather` 0.5.1 and `MoodyWeatherProbe` / `MoodyBench` 0.1.0 with author `MoodyRain`, which are no longer installed.

## 25. Vanilla's hold timer can run out before the hourly re-apply; the back-off comes one tick late (2026-12-05, MoodyBot showcase bot, Kuttenberg pool save, `semicloudy_clear`, time-lapse ratio 400; details MoodyBot FINDINGS §25)
- After a fresh load of the save, `mw_set semicloudy_clear` at 11:01 and the director holding (locked, profile set): vanilla swapped the weather in one frame at **~11:43 game time**, ~0.7 h after the set, in 3 of 3 takes. Takes later in the same session showed no swap at that point. Re-applying `BlendTimeOfDay(profile, 3600, false)` every 1.5 s real time (≈ 10 game min at ratio 400) stopped it: 0 swaps.
  → `REAPPLY_H = 1` (§1f) is not always short enough: some hold timer ran out after ~0.7 h. Open which one: a `HoldTime` under 1 h for `semicloudy_clear`, or the save's own remaining rest time, which a blend to the profile that is already active may not reset. At ratio 15 (normal play) the same timer means a swap ~0.7 game h ≈ 2.8 min real after a set or load. Next step: in normal play, load the save, `mw_set semicloudy_clear`, watch for a change before the first re-apply; if it reproduces, lower `REAPPLY_H` to 0.5 h or re-apply once right after a load.
- **The back-off after a time jump comes one tick late**: the jump is seen at the next `TICK_MS` (5000) tick, later while the game streams after a teleport (> 6.5 s once). A `mw_set` issued between the jump and that tick is dropped by the back-off (`profile nil`, cloud map released), and vanilla's weather runs. Only scripted callers hit this (the bot waits for the back-off line now); a player cannot type `mw_set` that fast after a sleep or a skip.

## 26. Sleep events, offline look (2026-12-06, night 6, no game)
- `OnSleeping` / `OnWake` (PLAN, weather after sleeping): `WHGame.dll` holds both only as bare strings (one each),
  and none of the 300 extracted game scripts (`MoodySuite/extract/Scripts`) defines or calls them. A bed does not
  run Lua for the sleep itself: `Bed:OnUsed` / `Bed:OnUsedHold` only send `player:request ... behavior('player_use_sleep')`
  to the player through `XGenAIModule.SendMessageToEntity`; the sleep runs in the AI behaviour tree and C++.
- So the names are likely script-entity callbacks the engine calls on entities that define them (like `OnSave`),
  not a global event. Still open, in game: define `OnSleeping` / `OnWake` on the MoodyWeather entity table (or a
  probe entity) and sleep once. Until then the director keeps detecting a sleep by the time jump (§25).

## 27. Rain slant per weather through `wh_env_RainWindStrength` (2026-12-06 evening, MoodyBot `experiments/slant_weather.py`, MoodyRain dev pak `MR_DEBUG_VIEW` 1)
- Starting point (MoodyRain `docs/FINDINGS.md` §1, §6): the engine tilts the rain by tan = |wind| /
  `wh_env_RainWindStrength` (30); a hard `BlendTimeOfDay(p, 0)` draws a new wind (foggy_storm 4.4 / 1.7 m/s on two
  sets), a forced blend kept it constant (1.70 m/s over 1.5 game hours; **not a 1 h blend, see below**). The player saw no change of the rain
  angle from storm to overcast.
- New module `RAIN_WIND`: while the director runs its weather the cvar is set so the slant equals that of a wind
  `0.7 × group value + 0.3 × real wind` at the cvar's base (read before the first write), eased from the old to the
  new value over our blend, written on > 2 % change, factor 0.1-8 of the base; back to the base on back-off, quest
  scenes and `mw_off`. Group values (m/s): storm 6, brewing 5, passing 4.5, showers 4, cloudy 2.5, clear / fair 2,
  overcast 1.5, mist / fogday 0.5. MoodyRain reads its extra slant from the engine tilt (`MR_WIND_ENGINE_RWS` 30), so
  the whole slant follows.
- Measured, `mw_set foggy_storm 0`, rain override 1, then `mw_set summer_overcast 1` at time ratio 60 (director on,
  its blend is not forced):

  | Sample | real wind m/s | cvar | slant wind (30 × real / cvar) | engine tilt | total slant |
  |---|---|---|---|---|---|
  | storm | 2.88 | 17.07 | 5.06 (goal 0.7 × 6 + 0.3 × 2.88 = 5.06) | 9.58° | ~33° |
  | blend +8 s / +17 s / +25 s | 3.28 / 3.61 / 3.96 | 19.86 / 25.24 / 31.89 | 4.95 / 4.29 / 3.73 | | |
  | blend mid (+42 s) | 4.00 | 42.54 | 2.82 | 5.38° | ~16° |
  | blend end (+59 s) / after (+67 s) | 2.82 / 2.45 | 44.85 / 42.89 | 1.89 / 1.71 | | |
  | after (+75 s) | 2.08 | 38.57 | 1.62 | 3.09° | ~13° |
  | `mw_off` | 1.70 | 30 (back to the base) | 1.70 | 3.24° | ~11° |

- **Correction (2026-12-25, suite review)**: the test behind "a forced 1 h blend kept it constant" passed 1 to
  `BlendTimeOfDay`, which takes game seconds, so the blend was over at once. The wind does move in a real 1 h blend:
- During the director's own (unforced) blend the game's wind moved too: 2.9 → 4.3 m/s halfway into overcast, then
  down to 2.1 m/s. Without the module the overcast rain would have leaned **more** than the storm's.

## 28. Two game crashes "PANIC: unprotected error during Lua-API call" at ~21 GB process commit (2026-12-08, kcd.log + BugSplat minidumps, no symbols)
- 17:48 (user's play session, 80 min uptime, one save reload at 17:38): `Lua error string: '(null)'`. 02:47 (night 8 bot
  session, 65 min uptime): `'[Error] Lua error. Please run with -lua_storedebug 1 to enable lua debug info.'`.
- Both minidumps: exception code `0xC8` raised from `KERNELBASE` (the engine's fatal-error path), crashing thread = main
  thread inside `WHGame.dll`. Without WHGame symbols the dump does not name the Lua caller.
- Memory at the crash (kcd.log footer): process commit ("PageFile usage") **21.4 GB / 20.7 GB**, working set 8.8 / 8.6 GB;
  system 70 % / 83 % RAM in use (24.5 GB installed), commit 32.0 / 39.4 GB of 44.0 / 47.7 GB limit. Neither hit the
  system commit limit; the two crashes came at almost the same process commit.
- MoodyWeather logged nothing unusual before either crash (17:48: last line 43 s earlier, a normal back-off). The
  only Moody Lua mods loaded at 17:48 were `moodyweather` and `moodyweathertod`; other script mods ran too
  (kcd2db.asi v0.1.12, ~40 Lua mods). Not attributed to any mod.
- Older dumps on this machine: 2026-11-28 three more `0xC8`; 2026-11-30 twenty `0xC0000005` in
  `CryRenderD3D12.dll+0x11ed85` (start-up crash loop); 2026-12-02 one `0xC0000005` in `WHGame.dll+0x1df12a2`.
- Next step: launch with `-lua_storedebug 1` so the next panic names the Lua stack, and sample the process's private
  bytes over a session to see whether commit grows steadily (leak) or jumps (save reload).
- **Third crash, 18:43:34** (user closing the inventory; launched with `-lua_storedebug 1`, MoodyLab `memwatch.py`
  running, CSV in MoodyLab `notes/memwatch/`): a different kind. No panic and no crash footer in kcd.log (last lines
  18:43:21–23 open `GeneralBook.gfx` / `SkipTime.gfx`). Dump: `0xC00000FF` (STATUS_BAD_FUNCTION_TABLE, a malformed
  frame met while unwinding) at `ntdll+0x1d3df` on the main thread, VCRUNTIME140 exception frames on the stack: a C++
  exception's unwind broke. Same code and address as the 01:42 crash of night 8.
- Memory of that session: 14.1 GB commit right after the save load (1.5 min uptime), 14.5 GB at +3 min, 20.7 GB at
  28 min, then nearly flat (20.9–21.2 GB) for the last 15 min; crash at **21.2 GB** (peak 21.2). Working set 8.6 GB,
  handles ~2.5k, system RAM 77 %, system commit 34.1 of 44.0 GB. Third crash at 20.7–21.4 GB process commit, again
  with 10 GB system commit left; whether ~21 GB is a limit or just where a long session levels off is open.
- Native third-party code in the process: Ultimate ASI Loader 9.7.2 (`Bin\Win64MasterMasterSteamPGO\dinput8.dll`)
  + `kcd2db.asi` 0.1.12, both Vortex links created **2026-11-28 21:34**; KCD2FrameGeneration (Streamline DLSS-G,
  2026-12-02); `Quatmosphere.dll` (2026-11-11). Return addresses of the ASI loader sit on the main thread's stack
  near the failed unwind. The first stored crash dump of this machine is from 2026-11-28 22:47, 73 min after the
  kcd2db install; but the whole Vortex mod list (42 mods) was installed 21:04–21:34 that evening, so the timing
  does not single out kcd2db. It is the only one of that batch that injects native code.
- Kuttenberg: in the 18:43 session the game loaded `CVarOverrides/performanceDemandingArea.cfg` at 18:08:45 (entering
  the city); commit went 16.4 → 18.2 GB within the next 60 s, then kept creeping to 21.2 GB. The 17:48 crash came
  3.5 min after the same cfg was loaded (17:45:08).
- Next test (2026-12-08): kcd2db disabled in Vortex; Toggle Aim / EEFCT keep their toggle in the save through a
  local override mod instead (`zzz_local_nodb`, not shared). Their kcd.log init lines end in `(state in save)`.
- **Fourth crash, 20:08:57** (kcd2db still enabled, the override already active: both init lines showed
  `(state in save)`, so a later mod pak does replace another mod's `Scripts/mods/<id>.lua`): again `0xC00000FF` at
  `ntdll+0x1d3df` on the main thread, VCRUNTIME140 exception frames, ASI-loader and Streamline (`sl.common`,
  `sl.interposer`) return addresses on the stack, no kcd.log footer (last line 20:07:03). Entered Kuttenberg
  (`performanceDemandingArea.cfg`) at 20:06:40, commit 18.1 → 19.1 GB, crash 2.3 min later at **19.1 GB** (peak
  19.2; 27.5 min uptime, a save load at 24.5 min). So ~21 GB is not a threshold. All three crashes of the evening came
  in Kuttenberg: two 2–4 min after entering the city, one 35 min after.
- **Fifth crash, 20:25:00, kcd2db removed** (no `dinput8.dll` / `.asi` in Bin; override active, both init lines
  `(state in save)`): save loaded in Kuttenberg (`performanceDemandingArea.cfg` at the load), user out in the country
  at the crash, 11 min uptime, commit **18.4 GB**. A third kind: `0xC0000005` executing at `0xffffffff00000005`
  (a call through a garbage pointer) on a worker thread (thread entry `WHGame+0xa5c0a6`); KCD2FrameGeneration
  return addresses interleave with WHGame frames on that stack. No kcd.log footer (last line 20:24:17). So kcd2db
  is not the only cause.
- KCD2 Frame Generation 1.3.2 (DLSS-G through Streamline; loaded by its own proxy `Bin\...\d3d12.dll`, installed by
  hand, not Vortex): first installed **2026-11-29 17:30**, updated 2026-12-01 04:14 / 12:29 and 2026-12-02 07:48;
  ini `Enabled=true`, `Multiplier=2`. The 2026-11-30 start-up crash loop (20 × `CryRenderD3D12+0x11ed85`) came the
  day after its install, the 2026-12-02 07:51 crash 3 min after an update. The three 2026-11-28 Lua panics predate
  it. `Quatmosphere.dll` (2026-11-11 22:36, same time as the game's `whdlversions.json`) belongs to the game.
- Only two mods call kcd2db (`DB.Create` / `GetG` / `SetG`): `aim` (Toggle Aim) and `eefct`; kcd2db.log shows no
  error.
- **Test without kcd2db and without Frame Generation** (its proxy renamed to `d3d12.dll.off`, so the game loads the
  system `d3d12.dll`; override active, both init lines `(state in save)`), session from 20:30:53: save loaded in
  Kuttenberg (`performanceDemandingArea.cfg` at 20:31:54), **100 min without a crash**, then saved and quit
  normally (22:11; earlier sessions of the evening crashed after 11–45 min). Eight saves and a second load (22:02)
  went through. Commit 13.6 GB after the load → 16.9 GB at 10 min → 20.1 GB at 40 min, then flat: 20.0–21.1 GB from
  40 to 98 min (+0.8 GB in the last hour), i.e. above the 18.4–19.1 GB of the last two crashes. Points at KCD2
  Frame Generation (Streamline frames on the crash stacks) rather than memory; not proven by one session.
- KCD2 Frame Generation writes its own exception report + minidump to `%LOCALAPPDATA%\KCD2FrameGeneration\`
  (`.crash.txt` / `.dmp`, the one before as `.previous.*`) even with `[Diagnostics] Logging=false`; its handler sees
  every process exception first. Reports exist for 20:08:56.502 (`C00000FF` at `ntdll+0x1d3df`, same as BugSplat)
  and 20:25:00.044 (`C0000005` with **RIP = 0**: a call through a null pointer, thread 14792; BugSplat's address
  `0xffffffff00000005` is what the unwind made of it). Neither report names a faulting module (no `instruction
  module=` line for RIP 0), so they do not blame Frame Generation either. Settings at both crashes: Fixed 2×, preset
  Default, Reflex On. `Logging=true` set 2026-12-08 22:15 for the next session with it on
  (log: `KCD2FrameGeneration.log` in the same folder; the last one is from 2026-12-02).
- **Sixth crash, 23:57:26, without kcd2db and without Frame Generation** (loader still `d3d12.dll.off`; the dump's
  module list has neither `kcd2db.asi` nor `KCD2FrameGeneration.dll` / `sl.*`, only the system `dinput8.dll`; OBS's
  `graphics-hook64.dll` was loaded, as in the night-8 dumps but not in 17:48–20:25): again `PANIC: unprotected error
  during Lua-API call`, `Lua error string: '(null)'` (same as 17:48; `-lua_storedebug 1` was on and added nothing),
  `0xC8` from `KERNELBASE+0xc569a`. 55 min after loading `exit.whs` (23:02:33), in the countryside
  (`kutnohorsko.cfg`, no `performanceDemandingArea.cfg` this session), **4 s after a dialogue / quest scene started**
  (MoodyWeather's "world time paused" line at 23:57:22 is the last line before the panic). Process commit 20.4 GB
  (peak 20.5), working set 8.7 GB, system commit 34.4 of 44.0 GB, 78 % RAM in use. No memwatch this session.
- BugSplat's dumps hold only ~11 KB of the raising thread's stack, all BugSplat / dbgcore frames: no WHGame return
  addresses, so the dumps cannot tell whether the panics share a call site.
- So the Lua panics do not need kcd2db, Frame Generation or Moody code: the three 2026-11-28 panics (22:47–22:56)
  predate MoodyWeather (first commit 2026-11-30) and Frame Generation (2026-11-29), and 23:57 had neither native mod.
  They came 73–82 min after the 42 Vortex mods were installed (2026-11-28 21:04–21:34). The `0xC00000FF` and
  null-call crashes (18:43, 20:08, 20:25) all had Streamline / KCD2 Frame Generation in the process and have not
  come back since it is off. Open: which Lua mod (or the game) raises the panic; one panic per ~1–2 h of play.
- The game keeps old logs in `<game>\logbackups\` (508 files since 2026-11-30). Only three contain a panic: 2026-12-02
  11:56 (during a MoodyBot probe dump of the Lua globals, a different cause), 02:47 (bot night, no dialogue) and 17:48
  (43 s after a quest scene ended). No log has any other Lua error line: the release game does not log Lua runtime
  errors, so a failing mod script stays silent until a panic.
- Mod audit (2026-12-09, all 45 mod folders, every whole-file replacement diffed against the game 1.5 files):
  `combofix` is identical to vanilla now (order / format only); `zzz_pizzle_bodyhair_fix` points at `*_pz*` body
  meshes of a mod that is not installed (none exist anywhere); `thieving_contract_quest_fix`'s two quest files have
  no vanilla counterpart in 1.5 any more; the local merge still carried DJB camping's `so_fireplace` /
  `so_smokehouse` after camping / cooking were uninstalled (rebuilt without them); `moodyweathertod` uninstalled from
  the play setup. TavernChat replaces two vanilla AI trees whole: `AI/npc/basic/switch/handlechat.xml` (every NPC
  greeting; vanilla logic intact, only editor data missing) and `AI/profession/tavern/bartender.xml` (a January 2026
  base: ~100 lines of 1.5 logic differ besides its own additions); its Lua (`tavernChat.lua`) runs only from its own
  dialogue exit scripts and logged nothing in the 23:57 session. Talk to beggars has no Lua at all (dialogues,
  quests, Storm roles; its whole `voice.xml` reverts two 1.5 fallback voices). DDV Ammo polls the inventory every
  2 s forever and starts one more loop on every `OnGameplayStarted` without stopping the old one (two loops in the
  17:48 session). Kuttenberg Armor Improved's Lua only registers two cheat commands.
- Removed for the next test (2026-12-09): Toggle Aim, EEFCT, Letters From Theresa, TavernChat, combofix, the
  Pizzles body hair fix, the thieving contract quest fix (Vortex); the local merge now carries particles only.
- MoodyLab `tools/crashcatch.py` (2026-12-09): attaches as debugger and, on `0xC8` / breakpoint / broken unwind /
  second-chance exceptions, reads every Lua 5.1 `lua_State` on the crashing thread's stack (heap size, error
  object, call chain as `script:line`, from the stale CallInfo array after a panic's reset), scans the private
  memory for lingering Lua error texts and writes a minidump. Checked so far only on a synthetic Lua 5.1 state in
  its own process and on a test process raising `0xC8` (caught at `KERNELBASE+0xc569a`, the same address as the
  game's panics; report + 1.5 MB dump).
- On the running game (2026-12-09 ~01:00, launched with `-lua_storedebug 1`, the cleaned mod list): CryEngine's Lua
  keeps the stock Lua 5.1 x64 layout. One `lua_State` (the main state), referenced only from the main thread (115
  threads sampled); panic handler `WHGame.DLL+0x39b1de0`; Lua heap 89.8–90.2 MB (`global_State.totalbytes`). In
  3000 main-thread samples (10 ms apart) the state was on the stack 58 times, always with one C frame
  (`WHGame.DLL+0x3b6e80`) as the live chain; the stale CallInfo array behind it held the last deeper calls, e.g.
  `animdoor.lua` 671–719 (`self, dt, curTime`), `crimedebugger.lua` 57–66, `pickableitem.lua`. **The game strips
  `lineinfo` even with `-lua_storedebug 1`** (`sizelineinfo` 0) but keeps local variable names and each
  function's first / last line, so crashcatch reports `script, function at lines A-B, instruction n; locals`.
- `crashcatch --scan` on that session: 13 123 MB of private memory in 104 s, **no** Lua error text (no silent Lua
  error had happened yet, or none survived in memory).
- **Seventh crash, caught live (2026-12-09 02:16:37, crashcatch attached, 95.8 min uptime):** `PANIC: unprotected
  error during Lua-API call`, `Lua error string: '(null)'`, `0xC8` at `KERNELBASE+0xc569a`, 35 s after a dialogue /
  quest scene started (MoodyWeather "world time paused" at 02:16:02). Findings from the report and its minidump
  (thread names from the dump's thread-name stream):
  - **The panic was raised on the thread named `RenderThread`** (tid 21888, the busiest thread: 3540 s CPU vs
    `Main` 1936 s), not on `Main` (the exe's entry thread), where the live samples had found Lua before. Only
    RenderThread's stack held the `lua_State` pointer (6 slots, panic handler `WHGame+0x39b1de0` among its frames);
    `Main`'s stack held none at that moment. So something ran the (single-threaded) Lua state from the render
    thread: a race with `Main` corrupts the state and explains random panics ~1–2 h apart.
  - **The error object is a table**, not a string: that is why the log says `'(null)'` (`lua_tostring` of a table).
    It sat in the Lua heap, which the minidump does not hold; crashcatch now lists a table error object's fields.
  - No Lua frame was active: the CallInfo array held no stale Lua frame above `base_ci` (the error came from a
    C-API call, not from a running Lua function).
  - The memory scan (16.4 GB, stopped after 120 s) found an older `[Error] Lua error. Please run with
    -lua_storedebug 1` text next to inventory item data (`InventoryId:userdata`, `category_id=9 uiname=@`) and a
    `Libs/UI/...Apse` path: the same message as the 2026-12-08 02:47 panic.
  - Pattern over all logged panics: 23:57 came 4 s, 02:16 35 s after a dialogue started, 17:48 43 s after a quest
    scene ended; the player says they may all be "around the inventory" (trade opens the inventory from a
    dialogue). Lua that runs from UI callbacks: MoodyWeather's `MENU_RAIN` (`UIAction.RegisterElementListener`
    `OnShow` / `OnHide` on 12 `Apse*` elements, inventory included; since 1.1.0), LootInfo
    (`RegisterEventSystemListener` on all events), DDV Ammo (`OnGameplayStarted` only). The 2026-11-28 panics
    predate MoodyWeather, so `MENU_RAIN` cannot be the only source. Open: which callback runs on RenderThread.
- crashcatch `--guard` (2026-12-09): a hardware write breakpoint (DR0, 8 bytes) on the main `lua_State`'s `top` in
  every thread but `Main` reports each thread that touches Lua, with call site and Lua chain. Tested on a test
  process: only the writing worker thread hit, the main thread never; disarm after the limit and detach mid-run
  (STOP file) left the target running.
- **`crashcatch --guard` on the running game (2026-12-09 02:32–02:36, same mod list, a save loaded):** every
  thread but `Main` armed (115). The 12 `JobWorker_NN (Regular)` threads write `L->top` all the time (AI
  behaviour-tree `ExecuteLua` nodes, `scripts/utils/luatreevarsync.lua`): the game itself shares its Lua state
  between `Main` and the job workers (presumably under its own lock); each was disarmed after 50 hits. The
  only other thread that touched Lua was **`RenderThread`**, 27 hits, all at one moment (02:33:47) when the player
  menu closed: the UI dispatcher pushed `'__ui_action_name'`, `'ApsePlayerInfo'`, `'OnHide'`,
  `'MenuHide_ApsePlayerInfo'` and called **MoodyWeather's `MENU_RAIN` listener** (`moodyweather.lua` lines 1208 →
  588–596 `menuHide` → 558 `menuOpen`, then `ApseInventoryList`). So `UIAction.RegisterElementListener` callbacks
  run on the render thread, beside `Main` and the job workers. Vanilla scripts register no UIAction listener at
  all (`Data/Scripts.pak`: none). The RenderThread call path in the guard hits (`WHGame+0x35b4817, 0x477ec44,
  0x568656, 0x3d9054, 0x88ea04, 0x15a3449, 0x1ab5174, 0x16e94c4, 0x3961c1, 0x85ef28, 0x88e717`) is the same as
  on the panicking RenderThread at 02:16:37. **MoodyWeather 1.1.0's `MENU_RAIN` (commit d4bd77a, 2026-12-03)
  runs its Lua (`System.SetCVar`, `Script.SetTimer`) on the render thread: the prime suspect for the `'(null)'`
  panics of 2026-12-08 17:48, 23:57 and 2026-12-09 02:16** (all during dialogues: trade opens the inventory).
  Not explained by it: the 2026-11-28 panics (before MoodyWeather) and 2026-12-08 02:47 (a real error string).
  The game kept running through the guard and after the detach.
- Fix (2026-12-09): `MENU_RAIN = false` in `moodyweather.lua` (the registration block stays behind `if MENU_RAIN`,
  so no UIAction element listener is registered any more); changelog `## Unreleased` (for 1.1.1), README / Nexus
  text without the menu-rain line; built and installed (`MoodyWeather-1.1.0-unreleased.zip`). Next: play with
  `crashcatch` (plain watch mode) attached; one `--guard` run should show no RenderThread hit at all.
- Check of the fix (2026-12-09 02:48–02:53, `crashcatch --guard`, the fixed build, the player opened / closed
  inventory, map, character and journal, talked and traded): **no RenderThread hit at all**; only the 13 job
  workers (12 Regular + `JobWorker_12 (Helper)`) touched Lua, as before. Then plain watch mode for the session.
- First session with the fix (2026-12-09 02:39–03:19, 40 min, crashcatch attached): no crash, normal quit from
  the menu (`exit code: 0`); only the attach breakpoint and 13 thread-name exceptions. Too short to confirm the
  fix alone (the panics came ~1–2 h apart): keep watching the next sessions.
- Follow-up (2026-12-09 15:56 to 2026-12-10 05:19, six play sessions, ~13 h, the 1.1.1 build with `MENU_RAIN` off,
  no crashcatch): **no `PANIC` line in any log**, every session ended with `Quit requested by
  C_UISaveLoad::ExitGame(), exit code: 0`. The longest session ran 7.6 h. Together with the 40 min above this
  supports the fix (the panics came ~1-2 h apart before it).
- Follow-up (2027-01-01): no `PANIC` line in any of the 545 logs since 2026-12-10, play sessions and bot runs together. Closed.

## 29. "Often standing in fog": the director's fog share in a real play day (2026-12-10, offline, kcd.log of 2026-12-09/10 + `tools/weather_sim.py`)
- User (2026-12-10, after ~13 h of play): it felt like standing in fog very often, and since KCD2 also draws fog
  inside many buildings, it is hard to tell where the haze comes from.
- Director log of the five user sessions (2026-12-09 15:56 to 2026-12-10 05:19), real minutes per profile from the
  `->` and `from the save` lines (scratch parser; time after a load before the first change is not counted, ~5 h
  of ~13 h): semicloudy_clear_B 144, cloudy_no_rain_C 91, summer_overcast 44, semicloudy_clear 42,
  summer_overcast_B 42, cloudless_sunny 33, cloudy_no_rain_B 24, **q_M48_foggy_no_rain 23 (5 %)**,
  foggy_storm_no_rain 18, showers 11, rest < 10 min. **No night mist at all**: every night fog roll said "no fog"
  (two at 0 % on overcast, two at 60 % on fair). By situation: high 138, rear 134, **inversion 108**, warm 84,
  cold 23 min.
- The fog-day stretch: situation `inversion` from the first load (day 61 evening) to day 62 19:17, with
  `overcast->fogday` at day 62 04:53 and 07:05 (blend 2 h, hold 4-6 h). From 17:27 to 20:20 real time the world
  clock moved only 42 game minutes (11:03 → 11:45) in a fog day: either the game sat in a menu or the player stayed
  there; with that gap the fog day may have filled more of the afternoon than the 23 min above. The tour at 13:27
  (MoodyBot, night-9 review) also set `q_M48_foggy_no_rain` twice.
- Long run, `weather_sim.py --days 2000 --seed 1`: fogday 8.6 % + mist 3.5 % of game time (fog day ~9 % in every
  daytime window, mist 21 % before dawn); `inversion` is 11 % of the time and 72 % fogday inside it; a grey fog day
  (≥ 8 h fogday / mist between 08 and 18 h) once every 18.3 game days. Vanilla never picks `q_M48_foggy_no_rain`
  (quest profile) and `foggy_drizzly` has priority 0.1, so the director adds fog compared with vanilla.
- Fog density is not only the fog profiles: `Vol. fog 2 global density` (§7) is 2-3.4 on clear / fair, 2.2-5 on
  cloudy, **4.2-8 on overcast (summer_overcast 10 at 00 h)**, 6-7 on showers, 7 on the fog day, 13-15 on mist.
  Overcast + showers + fog day = ~32 % of the simulated time with density ≥ 4.5, 2-3× the clear-sky haze.
- Open (night 10 brief, block N): does the indoor haze follow the profile's volumetric fog density (global froxel
  fog) or does it come from the interiors' own fog volumes? Is there a non-quality lever for it?

## 30. The light jump at 02:20 in the monastery (2026-12-14, MoodyBot night 13 block A)
- User report (2026-12-12 day session, monastery DLC level `klaster`, day 74): a jump of the light in fog at about
  02:20. Start save `autosave415` (01:54, end of quest `artefakt`), loaded as a pool save, nothing changed, OBS PQ
  recording from 01:54 to 02:36 (ratio 15), mean luminance per frame (MoodyBot `notes/night13/lightjump.py`).
- **Reproduced twice, at the same game time**: the frame mean rises from ~3.9 to ~4.7 nits (+20 %, then steady) over
  ~0.5 s at 02:20 (clip second 108 in both passes, clock 2.33-2.34 h). The player stands indoors (a monastery room
  with a window): the window goes from dark blue to bright blue-white and the room's light turns cooler; the band
  of the frame with the window rises up to +139 %.
- Not a profile key: the vanilla profiles (also `q_s90_Monastery`) have no key between 02:17 and 02:28 (keys at
  02:16: fog density ramp, cascade bias 2 -> 2; 02:29: one cloud sky-light key in `foggy_storm`; monastery profile
  next at 03:00). MoodyWeather did nothing (back off after the quest scene, next change 03:15; `kcd.log` has no line
  at 02:20). The 10 s "world pause" of the second pass did nothing (`Calendar.SetWorldTimePaused` does not exist).
- Lead: the engine's night light switching to the moon (moonrise or a moon threshold) at a fixed time of that game
  day, lighting the volumetric fog at once. Check (A2, queued): `System.GetSunColor()` / `GetSkyColor()` every 2 s
  over the same window.

## 31. Storm sky without rain: the rain follows the blend, late (2026-12-14, MoodyBot night 13 block B)
- User report 2026-12-12 (MoodyRain FINDINGS section 21): under `foggy_storm_B` (blend from 10:46) dark rain clouds
  overhead and NPCs talking about rain at 11:19, but no rain drawn; after a restart and load it rained at once.
- Test (`notes/night13/storm_rain.py`, Kutna Hora pool save, director on): `mw_set cloudy_frequent_showers 0`, 40 s,
  then `mw_set foggy_storm_B 1` (the director's own storm blend, no rebuild); `EnvironmentModule.GetRainIntensity()`
  every 5 s: 13.32 h 0.00, 13.43 0.003, 13.56 0.035, 13.70 0.024, 13.83 0.072, 13.97 0.17, 14.10 0.28, 14.23
  0.13, 14.36 0.41, 14.50 0.62, 14.63 0.74, 14.77 0.85, 14.88 0.95 (`RebuildClouds()` at 14.83 h: no jump), 15.01
  1.00. So the engine rain ramps with the blend and reaches 0.1 only ~40 game min after its start, full after ~1.5 h.
  The sky darkens much earlier. Scene rain is drawn from ~0.02 (MoodyRain), clearly visible from ~0.1.
- The user's case fits: 33 game min into the blend = rain ~0.05, barely drawn, while the clouds and the NPC lines
  already say "rain". After a load the blend is over (target profile set), so it rained at once. Not a cloud-map lag.
- Proposal (not built): during a blend into a rain profile, let the director raise the rain override ahead of the
  engine (for example the target's rain at 50 % of the blend), or shorten the rain part of storm blends; check that
  drizzle (`DRIZZLE`) and the override hand-back still work.
- **A2 (13:30-13:36), `System.GetSunColor()` / `GetSkyColor()` every 2-3 s over the same window**: the sun colour (at
  night the moon's light) is constant (0.0009, 0.0016, 0.0035) from 01:54 to 02:20:46 and constant (0.0031, 0.0068,
  0.0121) from 02:21:32 on, x3.5-3.9, a single step between two samples; sky colour 0 throughout. So the light jump is
  the engine's directional night light switching up at a fixed time of that game day (moon rise or a moon threshold),
  seen through the volumetric fog and the window. Not a profile curve, not MoodyWeather, MoodyClouds or MoodyRain.
- Fix ideas (proposal only): `System.SetSunColor` exists in Lua; whether the engine rewrites it every frame from the
  time of day is unknown. If not, the director could ease the step (detect it on its poll and ramp from the old to
  the new colour over ~30 s in a few steps), within the "no high-frequency timers" rule only as a coarse ramp. Test:
  set the sun colour once at 02:25 and read it back a few frames later.

## 32. The 02:20 night-light step cannot be eased from Lua (2026-12-21 07:45-07:48, MoodyBot night 14 X3)
- Pool save `autosave415` (monastery level, 01:54), time ratio 15, `System.GetSunColor()` read every 1 s: constant
  (0.00088, 0.00161, 0.00352) until 2.34 h, then (0.00313, 0.00675, 0.01209) at 2.35 h (x3.4-3.6), the same step as §30-31.
- `System.SetSunColor(old)` right after the step, read back after 0.1 / 0.5 / 1 / 3 s: the new colour every time.
  The engine writes the sun (night: moon) colour from the time of day every frame; a Lua ramp cannot hold it.
- So the step can only be smoothed in the data that drives it (the night light curve of the time-of-day profiles,
  `src/tod`), if it lives there at all; the profiles had no key between 02:17 and 02:28 (§30), which points at the
  engine's moon itself. Left as it is.

## 33. Rain lead in storm blends: prototype works (2026-12-21 08:39-08:47, MoodyBot night 14 X2, not installed)
- `src/dev/rain_lead.lua` (hotloaded next to the installed director 1.1.1): during the director's blend into the
  `storm` group the rain override leads (0 until 15 % of the blend, smoothstep to 1.0 at 50 %), held until blend end
  + 0.6 h, then -1. Test: `mw_set foggy_storm_no_rain 0`, 25 s, prototype, `mw_set foggy_storm 1` (blend 13:15-14:15),
  `GetRainIntensity()` every 5 s real (`notes/night14/x2_lead.py`, MoodyBot):
  - 13:28 0.07, 13:35 0.53, 13:41 0.91, 13:48 1.0 (without the prototype, §31: 0.1 after ~40 game min, full ~1.5 h).
  - Hand-back at 14:51: the engine's own rain was 0.992 there, 0.986 a minute later, 0.999 by 15:00: no visible step.
- Bug found and fixed in the prototype: after the hand-back it picked the same finished blend up again every 5 s (log
  line each time, no writes); it now remembers the finished blend.
- Open before it can go into the director: storms that come straight from `showers` (rain already falling: the lead
  must not lower it), a load during the lead (the override is not saved: the engine's rain takes over at once),
  quest scenes that write the override (hand-off tested only by code), and the drizzle / menu interplay in play.

## 34. Compatible with "Enhanced Global Illumination" (Nexus 942, file 1.3.3): read, not run (2026-12-24, player question)
- EGI is a Lua mod: one script plus cfg profiles. It writes GI cvars (`e_svoTI_InjectionMultiplier`, `_PropagationBooster`,
  `_IndoorSunMultiplier`, `_SpecularAmplifier`, `_DiffuseConeWidth`, `e_svoTI_AsyncCompute` 0), with its experimental block also shadow
  and light distance cvars and `r_VolumetricClouds` 1 (only if a list of shadow cvars fits). F6 / F7 are its keys.
- MoodyWeather writes `wh_env_RainIntensityOverride`, `wh_env_RainWindStrength`, `wh_e_CloudMapSpeed`,
  `wh_r_VolumetricCloudsMapOverride`: **no cvar in common, no file in common, no key**, and EGI never touches the weather. The Moody
  engine paks and MoodyLUT share no file with it either.
- Timers: both mods kill their own old timer id in `OnGameplayStarted`, the pattern that hits other mods (Indoor Rain Fix FINDINGS
  section 16). Modelled for these two (second load 1-120 s after the first, both orders): no hit, because ids grow with play time and are
  low again after a load. MoodyWeather 1.1.1 still has the kill in `startTimer`; replacing it is due with the next release.
- **Checked again with 1.2.0** (2026-12-26): the new `r_SSReflEnvBRDFPowWH` (wet streets) is not in EGI either, still nothing in common; the timer kill is gone.

## 35. Wet streets that shine: `r_SSReflEnvBRDFPowWH` (2026-12-25 09:13-09:26, MoodyBot night 18 L4, OBS)
- Start value 2, help text "1 is neutral". 6 scenes, start pictures between all steps (an earlier run at 06:23 mixed neighbouring steps and is not used).
- In rain (`foggy_storm`, override 1.0) **1 makes wet paving and mud mirror the sky**: a bright band down the lane by the church, the market square in front of the arcades, the village street. Walls, dry
  parts and the foreground stay (brightest 2 % x0.95-0.98). 1.5 hardly differs from 2, 1.25 is about half of it, **0.75 is too much** (a milky haze over grass and road).
- After the rain a puddle in the lane mirrors the sky and the house (the "dry" lane was still drying); the dry pond view does not change beyond the noise. So it could stay on all the time.
- Night, village street with lit windows: nothing to see (x0.91-1.14 inside the noise of passing torches).
- Its partner `r_SSReflEnvBRDFMultWH` (start 3) at 0 or 6 shows nothing by itself.
- Same screen space reflections, only another curve: no extra cost expected, not measured. Look decision of the user open.
- **User (2026-12-25 10:45)**: likes it (seen on the sheet with 1).
- **Built in** (12:02, unreleased): `WET_SHINE` in the director: 1 from the gameplay start on, only over the game's own 2, back with `mw_off` or `mw_shine off`; checked in the game (reads 1 after the load). Still open before a
  release: a night with lamps on wet paving, cost (expected none), the player page.

## 36. A drizzle and the player menu: rain stuck at the drizzle value (2026-12-25, suite review, fake game in LuaJIT)
- The side effect of §20 came back with 1.1.1: `MENU_RAIN` was also the drizzle's guard, and it has been off since the crash fix (§28). A
  tick during a drizzle with the menu open read the menu's 0, took it for a quest's value and let go; the menu then put the drizzle value
  back and nobody cleared it. Simulated: still 0.014 after 31 game hours, `foggy_storm` with engine rain 1.0 gave 0.015, `mw_off`
  did not help. A 20 s menu visit at a random moment of a drizzle hit it in 21 of 60 runs. In play: 4 "hands off" lines with 0 in the logs,
  one of them (2026-12-12 20:05) in mid-ramp; the value after the menu was not logged.
- Fix: 0 is the menu's value, not a quest's: `dzTick` waits, without any listener. A drizzle that has to end meanwhile (fast travel from
  the map, `mw_off`, a load) keeps its value in `S.dzBack` and clears it once the menu has put it back. A quest that writes 0 makes
  the drizzle wait too; any other value is still a hand-off. The `MENU_RAIN` block is removed.
- Test: `tests/test_drizzle.py` (1.1.1 fails 5 of 6, now all pass).
- **Seen in game** (2026-12-25 18:57-19:05, MoodyBot, Kuttenberg pool save, map key by real input, installed build `d1cf97d3`):
  - Fix: 12 map visits in one drizzle, 4 director ticks fell on the menu's 0, no hand-off; 0.0138 before, 0.0138 after, then on to its
    peak and its own end (-1). `mw_off` run in the menu moment: value kept in `S.dzBack`, cleared 1 s after closing.
  - Control, the build from before the fix, hotloaded in the same session: "rain override is 0, set by the game: drizzle hands off" at the
    **first** visit, override left at 0.0121. `foggy_storm` with it: rain 0.0121 for 40 s; with the override set to -1 by hand 0.98 after 40 s.
  - **The map stops world time and script timers** 0.1-1.4 s (mean 0.5) after it has written the 0 (§20 said they run on: not so today). So
    only a tick in that moment sees the 0: about one visit in ten to one in three, not the 21 of 60 of the simulation, which kept ticking.

## 37. The loop's timer and three small faults (2026-12-26, night 19, fake game in LuaJIT, `tests/test_director.py`)
- **Timer**: `startTimer` killed the id it had before a load. Ids start again at 1 on a load, so that could be another mod's new timer (§34). Now nothing is killed: every start of the loop gets a number
  (`S.gen`), a timer of an older start does nothing. Looks after 8 and 13 s start it again when it does not run (another mod may do to us what we did). `mw_on` starts the loop anew instead of trusting `S.timer`;
  `OnGameplayStarted` twice, `mw_on` twice: still 10 ticks in 50 s.
- **Clouds race in a quest**: a back-off in the middle of a blend of ours left `S.blendStartAt`, and with the uniform map released `cmTick` drove `wh_e_CloudMapSpeed` to 300 (94 ticks) while the weather was the
  quest's. The boost now ends with the back-off: stays at 56.
- **Storm slant after a load**: `rwTick` looked at `S.group` alone, which outlives a load. A save without the director's state got the storm's slant (cvar 17.6 instead of 30). It now asks for `S.profile`.
- **Wrong weather in a save**: `S.saved` (what we wrote last) was only emptied in `restore`, which is skipped while the director is off. `mw_off`, load another save, `mw_on`: the save's old profile stayed in the globals
  and the next session restored it. Emptied on every load now; `mw_on` and a load while off write the state at once.
- 1.1.1 fails six of the seven tests, the seventh (a normal save comes back) is the control. Drizzle tests and `tools/weather_sim.py` unchanged.

## 38. Wet streets at night, inventory and time jumps during a drizzle, in game (2026-12-26 09:01-09:35, night 19, MoodyBot, new build of §37 installed)
- **Night with lamps** (22 h, `foggy_storm`, rain 1, value 1 against 2 in turns, four times each, five places in Kuttenberg: two lanterns at the market, square, market, church lane): puddles and worn tracks get a soft sheen,
  the lamp light on the paving stays calm. No haze, no bright patches. Picture median x1.02-1.04, a view without wet ground in it is the same. Several single pictures are useless (lightning, torches of passers-by): the
  comparison uses only calm ones. **No night rule needed.**
- **Inventory** (key `i`, 12 visits in one drizzle): the game writes its 0 there too, one director tick saw it, no hand-off; 0.0130 before, 0.0161 after (the drizzle was still rising).
- **World time jumps 5 h in the moment the menu holds the 0** (what a fast travel from the map does to the director; done by script, not by a click on the map): 3 of 3 cleared, override back at -1 within 5 s, twice through
  `S.dzBack` ("put back by the menu, cleared").
- Old build (1.1.1), from its code: after the hand-off `S.dzLast` is empty, so neither a later load nor `mw_off` clears the value; a restart of the game does. Every update needs a restart anyway, so players need no extra word.
- A bot trap, not ours: the player stands visible for the city guard while the camera is elsewhere and was killed once (game over = silent bridge). Menu tests belong on a meadow.

## 39. How strong the wet shine should be, and why it goes when you look down (2026-12-26 12:20-, user in the game, MoodyBot tour `showcase/shine_tour.toml`)
- **User**: value 1 (built in on 2026-12-25) is too strong, it lightens the whole street. Of the steps 2 (game) / 1.5 / 1.35 / 1.25 / 1.15 / 1 the choice is **1.5**. Built in for 1.2.0.
- **The shine is a reflection of what is on the screen** (screen space reflections): with the sky out of the picture there is nothing to mirror. The same strip of wet lane from one place, camera pitch +4 / -7 / -24 degrees, nits:
  value 2 (game) 3.2 / 2.7 / 1.0, 1.5 8.3 / 7.1 / 1.4, 1 21.7 / 17.9 / 2.5. So the game drops to a third, 1.5 to a sixth, 1 to a ninth. Wet mud beside it: 0.6 / 0.5 / 0.3, 1.5 / 1.0 / 0.3, 4.8 / 2.7 / 0.4.
  No value of this dial cures it, a lower strength hides it better (another dial does, section 40). A cure would be a shader change (the sky as a fallback for rays that leave the picture).
- **Cost: none** (12:40-12:48, MoodyBench A/B, 6 s phases, empty country road, 2560x1440): in full rain -0.10 and -0.12 ms with 1.5, the control 2 against 2 -0.10; on dry ground +0.01, control -0.01. In the lane by the church the first
  readings were +0.52 (value 1) and -0.50 (1.5), but its control reads -0.48: people and lightning, not the shine.
- **Not the shine: the lane by the church gets four times darker two metres to the left** (user's shots, median 4.3 -> 1.0 nits, the sky the same). The game takes the camera for "indoors" there and multiplies the sky's part of the
  bounce light by 0.2 (`e_svoTI_IndoorSkyMultiplier`, sun 0.3). With both at 1 the two places are level (3.9 and 4.3). Seen with our mods' values off, so it is the game's own; a case for MoodyLight, whose own inside test says "outside" there.

## 40. The wet shine can stay when you look down: `e_svoTI_SpecularAmplifier` (2026-12-26 18:58-19:14, night 20, MoodyBot, game's shaders read, then measured)
- **Why it goes** (`Reflection.cfi`, `TiledShading.cfi`): the reflected ray is followed on the screen only. When it leaves the picture at the top it counts as no hit, and the pixel keeps what stood there before: the light of the environment probe, a
  prepared picture of the surroundings, far darker than the real sky. The strength of the screen part (`r_SSReflEnvBRDFPowWH`) has no say in that.
- **`e_svoTI_SpecularAmplifier` (start 1) multiplies exactly this stand-in**, before the screen reflection is laid over it. So it only shows where the screen reflection is missing.
- Church lane, view of section 39, shine 1.5, rain 1.0, the 20 % of the ground that shine most, nits looking up (+4 degrees) / down (-24): 1 (game) 4.9 / 0.94 = 19 % left, 1.5 5.3 / 1.33, 2 5.1 / 1.92 = 38 %, 3 5.2 / 2.89 = 55 %, **4 5.6 / 3.65 = 65 %**. Looking up does not change
  beyond the drift (the same view again ten minutes wetter: 7.9 with 1, 8.5 with 4).
- Another view of the lane (yaw 180): with 4 looking down 14.5 -> 22.1, straight ahead 14.3 -> 15.1. There the shine hardly drops without it, the size of the fault depends on the view.
- Market: ground in the lower third 3.0 -> 3.4 (2) / 4.1 (3) / 4.6 (4), walls the same. Village road: ground 4.6 -> 4.7 / 4.9 / 5.1, walls the same with 2 and 3 (the 4 has a flash of lightning in it).
- Only a multiplier, no extra pass: no cost expected, not measured. `e_svoTI_HighGlossOcclusion` and `r_ssdoAmountReflection` change nothing useful here.
- **Side effects, one place each** (19:16-19:21, start / 2 / 4 / start, median of the picture): hall by day x0.99 / x1.02, tavern at night x0.95 / x0.90 (flickering lights), lanterns in the rain at 22 h x0.90 / x0.92 (torches passing), church lane dry in the sun x1.02 / **x1.05**. No room and no night gets brighter.
- **Metal reacts far stronger than the ground** (2026-12-28 01:59-02:48, MoodyBot night 21, a guard of our own with helmet, mail and arm plates, shine 1.5, start pictures in between, everything back to the start value within 2 % on the ground; the man moves, so his numbers are rough):

  | place, 13 h | ground, 1.5 / 2 / 3 / 4 | brightest steel, 1.5 / 2 / 3 / 4 |
  |---|---|---|
  | market, storm with rain 1.0 | x1.3 / x1.6 / x2.0 / - | 6 -> 9-14 / 8-9 / 11-16 nits / - |
  | church lane, the same rain, very dark | x1.1 / x1.25 / x1.6-1.9 / x2-2.6 | - / - / 0.5 -> 3-4 / 0.5 -> 5-8 nits |
  | market, dry and sunny | x1.09 / x1.18 / x1.32 / - | x1.13 / x1.22 / x1.44 / - |
  | church lane, dry, in the shade | - / - / x1.2 / x1.3, **ground turns bluish** | - / - / x2 / x3-5 |
  | hall | no change up to 4 | no change up to 4 |

  In the sun the steel only looks better polished. **In the rain the helmet turns white from 2 on** and is the brightest thing in a dark street (picture: MoodyBot `reports/night21/shine_steel.jpg`, start / 2 / 3). So the value that saves the shine when looking down (3 or 4) is too much for metal; 1.5 is hardly
  seen on either. **Answer: only in the rain, if at all, and not above 2**, where the ground keeps 38 % instead of 19 % of its shine. A dial that spares metal would have to sit in the shader.
- Henry's own sword did not show up in the pictures (drawn, but not in view), left out: steel is steel.
- **Decided: not built in** (user, 2026-12-29: "only makes trouble"). `e_svoTI_SpecularAmplifier` stays at the game's 1; the shine of 1.2.0 (`r_SSReflEnvBRDFPowWH` 1.5) is another dial and stays. The frame time was never measured. The tour `showcase/down_tour.toml` is no longer needed.

## 41. Rain in sunshine: the drizzle runs on sunny profiles, and heavy showers clear too fast (2026-12-28, player report on 1.x with MoodyRain and MoodyClouds, offline: vanilla curves, `tools/weather_sim.py`, old pictures; then in game)
- **Cause: `DRIZZLE.profiles` holds `cloudy_no_rain` and `cloudy_no_rain_B`, taken for grey because of their name and cloudiness (0.6 / 0.63). They are not.** `Sun intensity` at 10 / 13 / 16 h:

  | profile | 10 h | 13 h | 16 h | sky at 13 h (MoodyBot `notes/matrix/baseline`) |
  |---|---|---|---|---|
  | `cloudless_sunny` | 95100 | 110000 | 96400 | clear |
  | **`cloudy_no_rain`** | 60000 | **80000** | 60000 | white cumulus, blue sky between |
  | **`cloudy_no_rain_B`** | 62000 | **80000** | 62000 | the same, more blue |
  | `summer_overcast` | 24000 | 30000 | 24000 | closed grey deck |
  | `cloudy_no_rain_C` | 16500 | 23000 | 16500 | dark deck, few gaps (other views: many, see below) |
  | `cloudy_frequent_showers` / `_B` | 3250 / 3100 | 4500 / 4000 | 3250 / 3100 | dark |
  | `summer_overcast_B` / `_C`, storms | 58-2000 | 70-2000 | 58-2000 | dark |

  So the game's own rain profiles have 4 % of the clear sun at most; our drizzle falls at up to 73 %.
- **How often** (3000 simulated days): 66 % of the daytime drizzle (7-19 h) is on these two, one such drizzle every 8.8 game days. In the kcd.log files of this machine: 39 of 52 planned drizzles.
- **Fix, built for 1.2.1** (2026-12-28 evening): `DRIZZLE.sunny` = the three `cloudy_no_rain*`, there the drizzle only runs within the clock hours `dark` (20:30-5:30, sun at most 500); by day it needs `summer_overcast` or `summer_overcast_B_no_rain`.
  `chanceDay` is about twice `chance`, because fewer skies fit. Simulation over 6000 game days: drizzle by day 0.27 -> 0.19 h per game day (none of it in the sun any more, before at least two thirds), by night 0.24 -> 0.23 h, one every 4.1 instead of 3.4 game days.
- **Looked at in game** (18:40-18:44, MoodyBot `experiments/rain_sun.py look`, meadow, 9 / 13 / 17 h, override 0.03, towards the sun and away from it, uniform cloud map, MoodyClouds and MoodyLUT on):
  `cloudy_no_rain` blue sky and white clouds; **`cloudy_no_rain_C` the same field of clouds, only dimmer: blue gaps at every hour, at 9 h the sun stands between the clouds** (the "dark deck, few gaps" of the old picture was one view), so it is out by day too, against the first proposal;
  `summer_overcast` milky white without blue, flat light; `summer_overcast_B_no_rain` the darkest and most closed one, small pale gaps.
- **`summer_overcast_B_no_rain` is new in the group `overcast`** (weight 0.2, as `summer_overcast` and `_B`): `summer_overcast_B` without its rain (rain 0 instead of 0.4, fog 3.25 instead of 4.5, wind 2 instead of 1.2, the same LUT). Vanilla never picks it (priority 0). Appended at the end of `SAVE.profiles`.
- **Second source: the game's own rain over a change into a bright sky, stronger than the drizzle** (measured 18:45-18:58, director off, our 2 h blend, normal time 15x, `experiments/rain_sun.py trail`, rain every 5 s, a picture every quarter of an hour):

  | change | rain at the start | rain by hours into the blend | last rain above 0.05 | sun then |
  |---|---|---|---|---|
  | `cloudy_frequent_showers` -> `semicloudy_clear` | 0.29 | 0.24 h 0.21, 0.44 h 0.13, 0.51 h 0.02 | about 0.5 h | about 25000 |
  | **`cloudy_frequent_showers_B` -> `semicloudy_clear`** | 0.68 | 0.38 h 0.53, 0.59 h 0.01, **0.74 h 0.27, 0.96 h 0.19** | **about 1.0 h** | **about 50000** |
  | `foggy_storm` -> `cloudy_no_rain` | 0.95 | 0.30 h 0.82, 0.45 h 0.28, 0.60 h 0.37, 0.75 h 0.01 | about 0.7 h | about 28000 |

  In the second one it rains at 0.27 under blue sky with hard shadows on the field (picture at 0.76 h). At the start rain = (probability - 0.3) / 0.7, so 0.5 / 0.8 / 1 give 0.29 / 0.71 / 1; it then falls with the blend and ends when the mixed probability
  passes 0.3, or sooner where the local clouds are thin (it also comes back once). The storm case looks grey all the way (the picture at 0.75 h has no blue yet).
  Simulation: a rain profile that ends with the sun above 15000 came about 11 times in 100 game days by day, mostly `showers` -> `cloudy` / `fair`.
- **Fix, built for 1.2.1**: new group `clearing` (`summer_overcast_B_no_rain`, 1.5 h blend, 0.3-0.8 h hold), the only way from `showers` to `fair` / `cloudy`, and in place of `storm` -> `cloudy`; storms had `passing` for this since 1.0.0.
  Simulated: 2.0 % of the game time in `clearing`, all other groups within a point, no rain profile goes straight into a bright one any more (test `test_rain_ends_before_the_sun`).
- **1.1.1 and older had a third one**: a drizzle stuck after the map or inventory (§36) rained under every sky until the game was restarted. Fixed in 1.2.0, so ask for the version first.
- For players on 1.2.0: `mw_drizzle off` in the console stops the drizzle until the game is closed, not the second source.
- **Checked in game with the real director** (19:03-19:11, 30x, `experiments/rain_sun.py director`): heavy showers 0.71 -> `clearing` -> `cloudy_no_rain_C`: rain 0.54 at 0.30 h, 0.31 at 0.58 h, 0.03 at 0.87 h, 0 from 1.16 h, the sky dark and closed all the way; the next change came at 1.8 h.

## 42. The game queues blends: most of our changes came up to an hour late (2026-12-28 19:10-19:36, MoodyBot, found because a drizzle still fell under blue sky)
- **Test**: `BlendTimeOfDay` alone (director off, 72x, uniform map), from `cloudless_sunny` (field 141, mean of an SDR shot) to `summer_overcast_B_no_rain` (51), asked for at 0.2 h with a 0.25 h blend, brightness of the field every few seconds:

  | what ran before | the field turns grey |
  |---|---|
  | nothing | 0.2-0.5 h |
  | **a re-apply of the same profile, 1 h blend (what the director does every hour)** | **1.0-1.3 h: it waits for the end of the re-apply** |
  | a re-apply with a 0 h blend | 0.2-0.5 h |
  | another profile, 1 h blend | 1.0-1.3 h, that blend runs to its end first |
  | re-apply 1 h, then `Force` = true | 0.2-0.5 h, smooth |
  | another profile halfway (91), then `Force` = true back to sunny | **jumps to the end of the running blend (46) within one shot**, then blends from there |
  | one running, one waiting, then `Force` = true | at once, the waiting one is dropped |

  So `BlendTimeOfDay` queues, and **`Force` = "do not wait": it ends the running blend at once** (open since §1b).
- **What it did to us, since 1.0.0**: every hold longer than an hour ends inside a re-apply, so the change started up to 1 h after the log line. In the test game (`tests/test_drizzle.py`) 1.2.0 stands about 10 % of the time under another sky than it plans with. The drizzle is timed on that plan, so it could begin while
  the old, sunny sky was still there, also on a grey profile. Earlier measurements of our own blends in here (cloud map speed, slant, rain that trails the sky) can carry this delay when a hold came before.
- **Built for 1.2.1**: a change over a re-apply is forced; a change inside a real blend (a front, the night fog, the console) waits for its end and the plan counts from there (`S.busyUntil`); from an unknown weather (after a load without our state, after a quest) it is never forced, vanilla may be blending, and no drizzle
  is rolled for that one change. `mw_drizzle now` waits for the grey sky. Test `test_the_sky_follows_the_plan`: no hour under another sky, no hard cut.
- **In game** (19:28-19:36): sunny held over a re-apply, then a 0.25 h change: 132 -> 51 within 0.28 h of the command. Held for 7 game hours at 100x afterwards (`summer_overcast_B_no_rain`, no HoldTime of its own): 48-55 all the way, vanilla never took over, so forcing does not break the hold of §1f.
  `mw_drizzle now` in the sun: rain starts 0.26 h later, under the grey sky.

## 43. "Volumetric Fog" / "Morning Fogs Weather" (Nexus 3765, file 2, 8.1.2-test) is not the rain in sunshine: read, not run (2026-12-29, the player of §41 suspected it)
- It ships `mission_mission0.xml` for all three levels, no script, no table, no cvar. Compared with the vanilla files of 1.5: everything outside `<TimeOfDay>` is identical, and the changes are the same in all three levels.
- **All 54 curves for rain, clouds, sun, sky and wind are identical in all 32 vanilla profiles**, so where it rains and how bright the sky is then stays the same. It cannot cause rain in sunshine, and taking it out cannot cure it.
- What it changes: only the 42 fog variables. `Volumetric fog 2: Global fog density` 15 from 04:30 to 07:00 in every profile (at 06:00 vanilla has 2-13 in the weathers we use, only `foggy_drizzly_B` has 15 anyway), back to vanilla by 07:30; **15 all day in every rain profile** (vanilla 3-8). Quest profiles are changed too: morning fog in all, `q_M02_dark_woods` 0 -> 15 all day.
- Priorities for the vanilla draw: `foggy_storm` 0.3 -> 0.2, `foggy_storm_B` 0.2 -> 0, `foggy_drizzly` 0.1 -> 0.2, `cloudless_sunny` 0.2 -> 0.1, and a new `cloudy_frequent_showers_C` (0.2, a copy of `cloudy_frequent_showers` at the end of the list). Vanilla's rain share by priority stays 0.33 -> 0.32. MoodyWeather draws by its own weights, so none of this counts while it runs.
- **Together with MoodyWeather**: no file in common (our pak holds one Lua script), the load order does not matter, profile names and hold times are unchanged. The visible result is their fog under our weather: thick fog every morning, also on clear days, and thick fog in every rain. A matter of taste, not a fault.

## 44. Mods that slow the clock: days of sun are normal then, and a very fast time wheel stops the director (2026-12-31, player report "15 hours, only sun with some clouds" on 1.2.1; offline, the real script in LuaJIT)
- **What such mods do** (Nexus pages read, no file looked at): `Calendar.SetWorldTimeRatio` from the game's 15 down to 1-10: "Real Time Mode" (1423, 1 / 2 / 4 / 7), "Real Time Balance" (3229, 1 / 5 / 10), "Rebalanced Time Scale" (899), "Game Time Speed Commands" (1277). "Change skip wheel speed" (3007) makes the wheel for sleeping and waiting faster or slower, "TimeWheel Framework" (4274) runs it at 600 by default.
- **Everything of ours is in game hours**, as vanilla's own draw every 4 h: at 1:1 a hold of 3-7 h takes 3-7 real hours, a high of 18-48 h as many real ones (at 15x: 1.2-3.2), a blend of 1.5 h one and a half.
- 15 real hours of play, 200-300 runs each, share that only ever saw clear, fair, cloudy or mist:

  | clock | no sleep | 8 h of sleep every 3 real hours, game's wheel (108) | the same, wheel at 750 or more |
  |---|---|---|---|
  | 15 (game) | **0 %** | 0 % | 0 % |
  | 5 | 1 % | 0 % | 1 % |
  | 3 | 5 % | 1 % | 9 % |
  | 2 | 15 % | 1 % | - |
  | **1 (real time)** | **31 %** | 7 % | **52-57 %** |

  So at the game's own speed it cannot be chance (then the mod does not run, `mw_status` tells); at real time it is normal. The last column counts only our own weather; what vanilla shows while we wait is not in it.
- **A fault of ours: above 720 game seconds per real second (`JUMP_H` = 1 h between two ticks of 5 s) every skip looks like the time jump of a quest scene.** Back-off, profile unknown, next change 2-4 game hours later. At 15x that is 8-16 minutes and nobody notices (5 % of the play time), at 5x 16 %, at 3x 27 %, **at 1:1 the director waits 73 % of the time**. 600 and 700 are still fine, but close: a late tick is enough.
  So far only in the fake game. Open in the real one: what a faster wheel does to `GetWorldTimeRatio()` and to our timers. By the help texts the wheel runs in fixed steps (`wh_pl_SkipTimeStep`, `_MaxFPS`, `_MaxUpdatesPerFrame`) with its own top speed (`wh_pl_SkipTimeMaxWorldTimeRatio`); a mod that only raises the frame rate may never reach the limit. Test ready: MoodyBot `experiments/clock_wheel.py` (`wh_pl_ForcedSkipTime 6` starts a skip from the console).
- **Built for 1.2.2** (tests: `tests/test_clock.py`, 14, 1.2.1 fails 12 of them):
  - A jump is only what the clock does not explain: more than `JUMP_H` beyond clock rate x time since the last tick (the higher rate of the two ticks; at most 15 s, so a pause menu explains nothing). A cutscene's 15 h at 15x or right after a sleep still backs off.
  - The wait after a quest scene or jump is divided by how much slower than 15 the clock runs: 8-16 real minutes at every speed.
  - **`mw_pace auto | off | 1-15`**: holds, blends, situations and drizzle are divided by the factor, `auto` = 15 / clock rate (a rate counts when two ticks in a row show it). Clock times stay: night fog and its burn-off, moods, drizzle in the dark. Off by default: who plays in real time may want weather in real time. Kept in the save (`mw_pace`, `mw_pacef` = the factor the schedule was made with); typed in a session it wins over an older save.
  - With the pace off and the game's clock the log and the save are identical to 1.2.1 line by line (6 seeds, about 65 game days each).
  - 15 real hours at 1:1, 200 runs: off 3.3 changes, 30 % only sun and clouds; **auto 45-48 changes, 0 %** (game's clock: 50); a wheel at 1500 no longer costs anything (7 % as with the game's wheel, before 57 %).
- The clock cannot run backwards (`SetWorldTime` ignores that, MoodyBot FINDINGS), so a slowed clock never triggers the back-off by itself.
- Check script: `notes/time_mods/ratio.py` (local): `<ratio> <rest every real h, 0 = none> <game h> <wheel> <runs> [auto]`, from the repo folder.

## 45. A storm gone after a reload: the save did not hold the weather to come (2027-01-01, user report; kcd.log of 2026-12-29 on 1.2.1, then offline, the real script in LuaJIT; built for 1.2.2)
- **The case** (day 97): loaded at 00:03, autosave at 00:17. 00:36 overcast, 04:57 `overcast->brewing` during a skip, 07:13 after the skip, storm due 07:23. Autosave of 00:17 loaded again: next change 01:42 instead of 00:36, `cloudy`, no storm. Not a flash storm, and nothing in progress was lost: the save is from 4.7 h before the storm, and everything after it was drawn anew.
- **Three reasons**, in the code of 1.2.1:
  1. The dice (`math.random`, seeded with the clock) were not in the save: every load was another future. From `brewing` the storm itself is a draw too, unless it is a flash storm.
  2. `restore()` took `mw_next` only together with a profile. A save made while the profile is unknown (after a load or a quest scene, before the first change) rolled its next change again, 0.5-2 h.
  3. Flash storm steps, drizzle plan and fog roll time were not written (§23).
- **Reason 2 is the normal case**: loads in the user's own sessions since 2026-12-20: 69 (24 saves) brought back only the situation, 23 (14 saves) the weather. The page's "loading continues the same weather" promised too much.
- **Built for 1.2.2** (tests: `tests/test_save.py`, 12; 1.2.1 fails all but the last two):
  - Own dice (Wichmann-Hill, three numbers below 30323, products below 2^24, so exact in the game's single floats and in the globals of §23); `weighted` goes over sorted keys, `pairs()` may have another order after a restart.
  - 12 more globals: `mw_dice1-3`, `mw_fog`, `mw_wait` (the wait after a quest scene), `mw_flash`, `mw_dz1-6`. `mw_next` counts without a profile too. Format number unchanged: older saves keep their weather and schedule, only their dice are rolled on the first load.
  - **Planned from the hour a change was due, not from the look that found it** (`dueAt`), and in the order things were due. Asleep the looks are further apart, so the same save brought another weather asleep than awake (saved, slept, annoyed, loaded again, awake: the reported case).
  - A decision always takes the same number of dice, whatever comes of it (drizzle, fog roll).
  - A quest scene longer than a dialogue also takes the drizzle out of the save.
- **Measured** (400 saves from a play day, every load a new start of the game):

  | the same save | 1.2.1 | 1.2.2 |
  |---|---|---|
  | loaded, against the game that went on: same weathers over 24 h | 2 of 400, 74 of 155 storms lost | **398 of 400**, changes at most 0.02 h apart, 0 of 140 storms lost |
  | slept 24 h against awake, looks 0.15 h apart | 1 of 100 | **392 of 400**, 0 of 108 storms lost (without `dueAt` 344 of 400, 4 of 100) |
  | the same, looks 0.35 h apart | - | 378 of 400, 1 of 109 storms lost (without `dueAt` 259 of 400, 8 of 94) |

  The weather itself stays: brewing + storm 5.95 % of the time in both (3 x 400 runs of 19 days each, +-0.05).
- Limits: a quest scene or dialogue that runs differently after the load shifts the plan, so the weather can part from there. A reload no longer changes bad weather (`mw_next` does).
- **Looks during a skip** (own sessions of December, 47 changes at about x2500): a change came 0-10 game minutes after it was due, median 3. So our timers run much denser there than every 5 real seconds (at x2500 those would be 3.5 h apart), and the game's own wheel never reaches `JUMP_H`. That answers the open question of §44 for this setup.
- Not yet seen in the game: the new globals in a real save, a drizzle across a load.
- First prototype and its scripts: `notes/keep_weather/` (local).

## 46. 1.2.2 in the real game: a save keeps the weather, one fault cured (2027-01-01, 07:22-09:05, MoodyBot night 23 block W, `experiments/weather_saves.py`)
Pool save of 2026-12-03, saved only in the bot's own playline. Every load is a new start of the game.
- **A save from before 1.2.2** (no globals of ours) loads clean: dice rolled once, situation and next change drawn, no error.
- **The same save, the same weather**: 16 game hours after the load (clock at 300x), four changes:

  | run | changes | largest distance |
  |---|---|---|
  | the game that went on | 18:05 fair, 00:46 clear, 02:51 night fog, then Henry died | - |
  | loaded, 1st | 18:02 fair, 00:43 clear, 02:48 night fog, 04:53 clear | 0.05 h |
  | loaded, 2nd | the same four | 0.02 h |
  | loaded, slept the 16 h on the wheel | the same four | 0.26 h |
- **Saved in a drizzle**: "drizzle until day 54 19:20" in the log of the load, the rain then the same to the third digit every quarter of an hour, the end at the same minute (19:21).
- **Saved in a flash storm that builds up**: goes on with the three steps left.
  - **Fault found**: storm at the same minute, but the next steps 0.6 h later than in the game that went on. In the first game hour after a load a change waits for our own first blend (`busyUntil`). What comes next is counted from the plan without that wait (`planEndsAt`);
    the save held only the end of the blend with the wait in it. So a save made in such a blend brought the same weathers up to an hour late. Cured with one more global, `mw_plan` (older saves: as before). `test_saved_while_a_change_waits` fails on the build of 2027-01-01 02:51 and is green now.
  - **With the cure, the same test again**: storm, passing, fair at 17:43 / 19:33 / 20:24 in the game that went on, 17:40 / 19:30 / 20:30 after the load: at most 0.1 h apart (one look at 120x is 0.17 h).
- **Time wheel**: `wh_pl_ForcedSkipTime` does nothing in the release build (also no message). With real keys (T, W for each further hour, E): 6 h in 8-10 s, so about 2 200 to 3 300 game seconds per real one, while `Calendar.GetWorldTimeRatio()` says 37 to 58.
  The director looks every 0.4-0.6 game hours meanwhile, below `JUMP_H`. `wh_pl_SkipTimeMaxWorldTimeRatio` at 720, 1500 and 3000 changes nothing (6 h in 8-10 s each): that is not the value that makes the wheel fast. No false time jump in any run.
- **With the real mods "Real Time Mode" (1423, file 1.0) and "Change skip wheel speed" (3007, file 3)**: clock x1 seen within ten seconds after the load. `mw_pace auto`: next change after 5 game minutes instead of 75. 6 h on the wheel in 8 s (`wh_pl_SkipTimeMaxFPS` 720), no false jump.
  Asleep with `auto` the weather runs 15 times as often too (24 changes in 6 h): nobody sees them, each is a soft blend of the game.
- **After a quest scene at 1:1**: `IsWorldTimePaused` answered with true by hand, 12 s: "short pause, schedule kept"; 75 s: "back off", next change 10 minutes later in the game and in real time (at the game's clock 2-4 h = 8-16 real minutes). At the normal clock the user's own session of
  2027-01-01 02:53 shows both (two short pauses, four scenes), no error in 67 minutes of play on 1.2.2. There was no load in it, so nothing to compare.
- Not tried: a whole quest talk by key presses (it waits for answers), a storm across a save at 1:1.
