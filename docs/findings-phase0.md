# Phase 0 — Measured Findings

All measured on 2026-11-30, Steam version, without `-devmode`, with the MoodyWeatherProbe mod (`src/probe`).

## 1. Direct weather switch works (core question) ✅
- `EnvironmentModule.BlendTimeOfDay("foggy_storm", 0, true)` + `EnvironmentModule.RebuildClouds()` called from mod Lua: fog, storm clouds and rain appear **instantly** (user-confirmed in game). Return values: `nil`.
- `BlendTimeOfDay("cloudless_sunny", 1, true)` + `RebuildClouds()`: also instant. Rain faded out on its own (engine rain controller).
- Invalid profile names (e.g. with quotes) are ignored silently: `ok=true ret=nil`, nothing happens → the director must validate names itself.
- Rain intensity after switching to `foggy_storm` (from 0): 0.16 after 5 s, 0.56 after ~15 s → the engine ramps rain smoothly even on an instant profile switch.

## 2. Open questions
- **Unit of `BlendDuration`** and what `Force` does. Next test: `mwp_set foggy_storm 1 0 0` and `mwp_set cloudless_sunny 60 0 0` (no force, no RebuildClouds). Profile `BlendTime` values in the mission file are 1–2 (game hours?).
- **Does vanilla override us** at its next roll (`wh_env_RandomPresetDelay` = 4 h)? Test: set `foggy_storm`, `mwp_watch 10`, wait 5–8 game hours.
- **Detecting quest weather** without a profile getter (ideas: our own bookkeeping + watching for rain changes we did not cause; hooking Skald `ChangeWeather` is unknown).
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
