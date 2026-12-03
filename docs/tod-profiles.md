# TOD profile patch (experimental, 2026-12-02)

The director chains vanilla weather profiles, but the profiles themselves were never tuned: almost every curve is flat over the day (findings §7), a few have errors, and neighbouring groups jump in light. This module patches the profile curves themselves.

## How
- The 32 profiles live in each level's `mission_mission0.xml` (inside `level.pak`). A mod can override it per level: the game opens `Mods\<id>\Data\Levels\<level>\*.pak` with root `data\levels\<level>\` after the level's own paks (measured: `Pak 'mods\moodyweathertod\data\levels\kutnohorsko\moodyweathertod.pak' is opened`, and a patched `cloudless_sunny` showed in game).
- `tools/tod.py build` reads the vanilla file of each level from the installed game, applies `src/tod/profiles.patch.json` and installs the separate mod `moodyweathertod` (whole-file override, CLAUDE.md §3.5 "last resort": it is a separate, removable mod; `tools/tod.py build --uninstall`). Only `<Profile>` variables change; the patch file holds operations, never game data.
- The three levels' mission files differ outside the profiles, so each level is patched from its own file.
- Caveat: a game update that changes `mission_mission0.xml` needs a rebuild (the override would otherwise ship the old mission file).
- Inspect curves: `tools/tod.py show "<variable>" [--patched] [--profiles ..] [--hours ..]`, `tools/tod.py diff "<variable>"`.

## Review method
- MoodyBot `tools/profile_matrix.py`: 18 profiles × 06/09/13/17/20 h × 2 views (sky / landscape) at the camp field (save262), HUD off, time ratio 1 during capture, instant set with cloud rebuild.
- Three independent second opinions (Fable sub-agents, art-director brief) on the baseline sheets plus my own review; changes below are where at least two agreed or the data showed a clear error. Numbers are deliberately moderate.

## v1 changes and why
| Profiles | Change | Why |
|---|---|---|
| clear, fair, cloudy (7) | `Volumetric fog 2: Global fog density` × 1.5 at 05 h → × 1.4 at 07 h → × 1.0 from 10 to 18 h → × 1.1 at 21 h, × 1.3 at night | Dawn and dusk were mirror images; no morning haze/dew. Midday stays vanilla. |
| `cloudless_sunny_B` | cloudiness × 0.3 at dawn/night, × 0.75 at 10 h, × 1.25 at 14 h, × 0.4 at 20 h | Fair-weather cumulus grow through the day and dissolve in the evening (all three reviews: identical "popcorn" at 06 h and 13 h). |
| `semicloudy_clear` / `_B` | same diurnal arc (0.6 / 0.68 at dawn → 1.2 / 1.0 at 14 h) | `_B` at dawn/dusk read as a pre-storm slab; `_B` overlapped `cloudy` at midday. |
| `cloudy_no_rain` / `_B` | cloudiness × 0.92–0.95 at dawn, × 1.1 at 13–15 h | Constant 0.6 looked like overcast at dawn and like fair at noon. |
| `cloudy_no_rain` / `_B` / `_C` | `Global illumination multiplier` 0.2 → 0.45 / 0.4 / 0.3 | Fair has 1.0, cloudy 0.2 although cloudy still has ~70 % of fair's sun at noon: the most common change (fair → cloudy) dimmed the ground in one step. |
| `summer_overcast` | sky light × 0.85 at 13 h (× 0.9 at 9/17 h), saturation × 0.96 | Near-clipped white sky over a dark ground, saturated blue horizon band. |
| `summer_overcast_B` | cloudiness 0.48 → 0.58, fog 2 × 1.15, saturation × 0.96 | Rain (0.03–0.14) fell from a fair, blue-gapped sky: weakest fit to "overcast". |
| `summer_overcast_C` | saturation × 0.97 | Magenta cast at dawn/dusk. |
| `cloudy_frequent_showers` | fog 2 × 1.15 | Far ridge crisp in rain. |
| `cloudy_frequent_showers_B` | cloudiness × 1.085, fog 2 × 1.2, sky light × 1.3, saturation × 0.93 | Blue hole + dazzling cumulus at rain 0.56 over a dusk-dark ground; navy sky. |
| `foggy_drizzly` | sun × 0.6 from 9 to 17 h, cloudiness × 1.15, saturation × 0.96 | As the brighter half of `fogday` it read as a fair hazy day. |
| `foggy_drizzly_B` (mist) | saturation × 0.92 and cloudiness × 0.75 at dawn/dusk/night | Sepia cast; radiation fog forms under a clear sky. |
| `q_M48_foggy_no_rain` (fogday) | EV compensation +0.3 (2.4 → 2.7), cloudiness × 1.1, saturation × 0.95 | Read close to dusk, pink cloud scraps at dawn. Kept dim on purpose (approved earlier as "sieht gut aus"); only a small lift. |
| `foggy_storm_no_rain` (brewing / passing) | fog 2 × 0.7, sun scattering blend × 0.5, sky light × 0.75–0.8 at day, EV −0.4, saturation × 0.92, wind × 1.25 | Brighter and milkier than plain overcast at midday: no menace, no cloud base. |
| `foggy_storm` | fog 2 × 1.3, saturation × 0.95 | Horizon too clear at rain 1.0. |
| `foggy_storm_B` | sun × 0.3 and sky light × 0.65 at 06/20 h, fog 2 × 1.33, saturation × 0.93 | **Data error**: sun 100 at 06/20 h vs 54–70 at day, orange → brown "dust storm" glow at dawn/dusk. |

Not changed (deliberately): sun at dawn under overcast (raising it adds an orange rim with no visible source), the vertical light seam at 20 h in the storm profiles (probably sun-side fog scattering; needs a closer look), cloud shapes (MoodyClouds' job).

## v2 changes (after two comparison reviews of baseline vs v1)
| Profiles | Change vs v1 | Why |
|---|---|---|
| clear, fair, cloudy (7) | morning fog 2 peak × 2.0 at 05 h (× 1.7 at 07 h, × 1.2 at 09 h), volumetric fog 1 × 1.5 at 05 h | v1's morning haze was not visible in any review. |
| `cloudless_sunny_B` | stronger arc: × 0.8 at 10 h, × 1.45 at 14 h | Midday cumulus still read as "almost clear". |
| `semicloudy_clear_B` | midday × 1.0 instead of 1.1 (stays below `cloudy`) | v1 raised it into `cloudy` territory. |
| `cloudy_no_rain` / `_B` | midday cloudiness × 1.05 / × 1.0 (v1: × 1.1); GI × 2.25 / × 2.0 / × 1.5 | v1's midday increase made `_B` read as overcast; GI needs a shadowed view to judge (view C added). |
| `summer_overcast_B` | cloudiness × 1.3 (v1 × 1.2), saturation × 0.94 | Still blue gaps under rain in v1. |
| `cloudy_frequent_showers_B` | cloudiness × 1.25 from 11 to 15 h | The blue hole at midday remained. |
| `foggy_drizzly` | fog 2 × 1.2, saturation × 0.93 | Still read as a fair hazy day. |
| `foggy_drizzly_B` | saturation × 0.8 at dawn/dusk, Mie scattering and the added sun term × 0.5 at dawn/dusk | Sepia cast survived v1's × 0.92: it comes from Mie 10 + an orange added-sun term, not from saturation. |
| `q_M48_foggy_no_rain` | sun × 0.7 at 06/20 h | Pink cloud scraps at dawn/dusk. |
| `foggy_storm_no_rain` | EV Max 7.5 → 9.5, bloom × 0.5 | The milky look comes from the low EV Max (the image cannot get darker) and bloom 6, not from fog alone. |
| `foggy_storm` | sun × 0.6 at 06 h, sky light × 0.9 | Orange dawn rim under a storm. |
| `foggy_storm_B` | + Mie and added sun term × 0.45 at dawn/dusk, sky light × 1.15 at day | Brown cast was still there in v1; day was darker than `foggy_storm`. |

## v3 changes (after the v1/v2 comparison reviews, the haze probe and the transition film)
Measured first (MoodyBot findings §9): `Global fog density` is **not** the haze lever. Doubling it (v1/v2) and even a live override up to 32 changed nothing visible. A probe build with one lever per profile showed that `Fog layer density (bottom)` and `In-scattering factor` make bright distance haze, while `Extinction factor` darkens the distance. All v1/v2 `Global fog density` ops were replaced.

| Profiles | Change | Why |
|---|---|---|
| clear, fair, cloudy (7) | `Fog layer density (bottom)` × 3 at 06 h (× 2.5 at 04 h, × 2 at 08 h, × 1 from 10 to 18 h, × 1.4 at dusk); `In-scattering factor` × 1.6 at 05–07 h | Morning haze that actually shows (probe: far ridge +22 … +39 luma). |
| showers, mist, fog day, storms (8) | `Sun color` desaturated to 50 % at dawn/dusk (new `desaturate` op), `Cloud shading: Sun light multiplier` × 0.6 at dawn/dusk | Both reviews: warm orange/pink sun and lit cloud scraps leaking through heavy cover at 06/20 h in every heavy profile. |
| `cloudless_sunny_B` | stronger arc: × 1.8 at 13.5 h, × 0.15 at 19.5 h | Midday cumulus still weak; pink cumulus left at 20 h. |
| `semicloudy_clear` | × 1.15 at 17 h | Read almost like clear in the afternoon. |
| `semicloudy_clear_B` | × 0.55 at 20 h | One heavy dark cloud on the sun at dusk. |
| `cloudy_no_rain` | midday × 0.95 (v2 × 1.05) | Read as bright overcast at 13 h (about 90 % cover). |
| `cloudy_no_rain_B` | × 0.92 at 17 h | Heavier at 17 h than at 13 h. |
| `cloudy_no_rain_C` | GI × 2.0, sky light × 1.2 by day, saturation × 0.94 | Darker and moodier than overcast in the shade. |
| `summer_overcast` | sky light × 0.78 at 13 h, EV compensation × 1.07 (+0.2 EV) at 06/20 h | Midday sky still bright; ground near black at dawn/dusk. |
| `summer_overcast_C` | EV compensation +0.2 EV at 06/20 h | Same dark dawn/dusk ground. |
| `cloudy_frequent_showers` | bottom fog × 1.8, cloud sun light × 0.8 | Crisp ridge and sunlit cumulus under rain. |
| `cloudy_frequent_showers_B` | cloudiness boost widened to 08:30–17:30, saturation × 0.86, bottom fog × 1.4 | Navy sky, white scraps at 09/17 h. |
| `foggy_drizzly` | bottom fog × 2.5, sky light × 0.85, saturation × 0.88 | Still a fair hazy day. |
| `foggy_drizzly_B` | dawn/dusk saturation × 0.68 | Brown-pink at 06/20 h. |
| `q_M48_foggy_no_rain` | bottom fog × 2, in-scattering × 1.3, sun × 0.4 at 06/20 h | Read as dull dusk, not as fog; pink scraps at dawn. |
| `foggy_storm_no_rain` | EV Max × 1.2 (v2 × 1.27), EV −0.2 (v2 −0.4), added-sun term × 0.5 at dawn/dusk, bottom fog × 0.7 | v2 made brewing darker than the storm itself; ladder showers → brewing → storm should darken. |
| `foggy_storm` | EV −0.3, sun × 0.5 and Mie × 0.5 at 20 h, bottom fog × 1.5 | Lightest and greenest storm by day; pale pink glow at 20 h. |
| `foggy_storm_B` | sun × 0.15 at 20 h, added-sun term × 0.3 at dawn/dusk, bottom fog × 1.5 | Brown-peach glow at 20 h remained. |

Director (same date): `CLOUD_MAP` raises `wh_e_CloudMapSpeed` 56 → 250 during each blend, so the cloud field reaches the new profile within the blend instead of staying on the old look until an indoor rebuild (MoodyBot findings §8).

## v4 changes (after the v3 matrix reviews)
The dawn/dusk orange under heavy cover survived v3's `Sun color` desaturation: the clouds have their own sun colour (`Cloud shading: Sun custom color`, 0.62/0.15 at 06/20 h with influence 0.7–0.9) and the sun-radial fog albedo adds to it.

| Profiles | Change vs v3 | Why |
|---|---|---|
| showers, mist, fog day, storms (8) | `Cloud shading: Sun custom color` desaturated to 20 % at 06/20 h (full colour 09–17 h), `Sun color` to 30 %, `Fog albedo color (sun radial)` to 30 %, cloud sun light × 0.4 at dawn/dusk | The real source of the orange leak. |
| `cloudless_sunny_B` | cloudiness 0.05 at night and 19 h → 0.9 at 10 h → 1.8 at 13:30 → 0.6 at 17:30 | Pink cumulus left at 20 h. |
| `semicloudy_clear` | cloudiness 0.65 at night → 1.25 at 14 h → 1.5 at 17 h → 1.0 at 19 h | Read as clear in the afternoon. |
| `semicloudy_clear_B` | clouds thickness × 0.6 at 20 h | Heavy dark cloud on the sun at dusk. |
| `cloudy_no_rain_C` | half of the morning haze, GI × 2.0, sky light × 1.2 by day, EV compensation +0.1 at 06/20 h, saturation × 0.86 | Blue and dark compared with its siblings. |
| `summer_overcast` | EV compensation × 1.12 at 20 h (v3 × 1.07) | Dusk ground still near black. |
| `cloudy_frequent_showers` | cloud sun light × 0.6 (v3 × 0.8) | Sunlit cumulus under rain. |
| `cloudy_frequent_showers_B` | sun × 0.3 at 19 h, × 0.1 at 20 h | Sunset glow under 0.5 rain. |
| `foggy_drizzly` | sun × 0.35 by day, bottom fog × 4, sky light × 0.65, saturation × 0.78 | Still read as a fair hazy day; should be a grey drizzle day. |
| storm ladder | `foggy_storm_no_rain` EV 3.0 by day / 3.3 at dawn/dusk, `foggy_storm` 2.5, `foggy_storm_B` 3.15 / 3.47 | Brewing was darker than the storm at dawn/dusk; the order is now brewing > storm, with dawn/dusk lifted. |
| `foggy_storm_B` | sun × 0.3 at 06 h, Mie × 0.45 at dawn/dusk | Brown glow at dusk. |

## v5 changes (after the v3/v4 comparison review, 2026-12-03)
| Profiles | Change vs v4 | Why |
|---|---|---|
| `summer_overcast` / `_B` / `_C` | `Global illumination multiplier` × 1.75 (0.2 → 0.35), × 1.4 more at 06/20 h; sun × 0.5 at 06 h, × 0.25 at 20 h; EV compensation × 1.1 / × 1.15 at 06 / 20 h | Near-black ground at dawn/dusk under full cover; a sun disc and a warm sunlit hut showed through the closed deck. |
| `cloudy_no_rain_C` | GI × 1.4 more at 06/20 h, EV × 1.1 / × 1.12, cloud sun light × 0.75 | Still dark at dawn/dusk; bright sunlit "sticker" patches on the dark deck. |
| `cloudy_frequent_showers` / `_B` | sun × 0.5 at 06 h, × 0.25 / × 0.1 at 20 h; cloud sun light × 0.45 (v4 × 0.6) | Sun disc at 20 h; cream highlights on the deck. |
| `q_M48_foggy_no_rain` | EV + 1.0 (v4 + 0.6), in-scattering × 1.6, GI × 2.5 (more at 06/20 h) | As dark as the storm; a fog day should be the brightest grey. |
| `foggy_storm_no_rain` | GI × 1.75, sky light × 0.85-0.9 by day (v4 0.75-0.8) and × 1.1 at 06/20 h, EV Max × 1.1 (v4 × 1.2), sun × 0.6 / × 0.35 at 06 / 20 h, cloud sun light × 0.75 | Storm ladder still inverted: brewing was as dark as or darker than the storm. |
| `foggy_storm` | sun × 0.35 / × 0.25 at 06 / 20 h, Mie × 0.5 at 05-07 h and × 0.35 at 19-21 h | Red streak at 06 h, sky blown white at 20 h. |
| `foggy_storm_B` | sun × 0.15 at 06 h, Mie × 0.3 at dawn/dusk | Brown at 06 h. |
| `foggy_drizzly_B` | bottom fog × 1.5 at 05 h → × 0.6 from 12 h (burn-off), day saturation × 0.85 | Mist as thick at 17 h as at 06 h; green-yellow cast. |
| `foggy_drizzly` | in-scattering × 1.5 | Crisp ridge: read as plain overcast. |
| `semicloudy_clear` | cloudiness × 0.5 at 20 h | Cumulus did not dissolve by dusk. |

## v6 / v7 (2026-12-03) and a correction
- v6: `Sun rays visibility` × 0.3 at dawn/dusk in the overcast, showers, storm, drizzle and fog profiles (smaller halo; the sun disc itself stays); fog colours desaturated in `foggy_storm_B` at dawn/dusk and `foggy_drizzly_B` all day (dawn/dusk neutral, day still cream; storm_B still brown: the tint has another source).
- v7: `EV Min` lowered at dawn/dusk under full cover. **No effect**, and neither had any EV op since v1: the game runs `r_HDREyeAdaptationMode 1`, which ignores `EV Min` / `EV Max` / `EV Auto compensation` (MoodyBot findings §13). The EV rows in the tables above did nothing; the changes that showed came from GI, sky light, sun, fog and cloud variables.
- Next: exposure per weather through the director (`wh_r_ExposureBias`, measured to work) instead of the EV variables.

## v8: dusk ends earlier (2026-12-03)
In game, NPCs already greet with night lines while the clouds still glow deep red (shot at 21:57 under `semicloudy_clear`; `Calendar.IsNightTimeOfDay()` is true at 22:02). Vanilla keeps the clouds sunlit in red until ~22:15 although `Sun intensity` is ≈ 0 from 21:30, then switches to the night colours at 22:30.

Lever probe (one lever per profile, 21:54, view A, 45 s settle so the eye adaptation catches up; mean sky RGB):
| Lever (× 0.05 at 22 h) | Profile | Result |
|---|---|---|
| `Cloud shading: Sun light multiplier` (× 0.12) | all six | no visible change (22.8/4.5/1.8 ≈ v7) |
| `Cloud shading: Sun custom color` desaturated to 0 | `cloudless_sunny` | red gone, but the clouds glow grey-white in the dark (11/8/6.5) |
| `Volumetric clouds: Sun single / low-order / high-order scattering multiplier` | `cloudy_no_rain` | **clouds turn dark blue-grey**, thin red band on the horizon stays (6.7/2.5/4.0 → 3.1/1.9/3.7) |
| `Volumetric clouds: Sky lighting multiplier` | `semicloudy_clear` | no visible change |
| `Sky light: Sun intensity multiplier` | `summer_overcast` | no change at all |

| Profiles | Change | Why |
|---|---|---|
| the 18 director profiles | `Volumetric clouds: Sun single / low-order / high-order scattering multiplier` × 1.0 at 21 h → × 0.45 at 21:30 → × 0.12 at 22 h → × 0.5 at 22:30 → × 1.0 from 23 h (moonlight unchanged) | The sunset peak stays at 20:30–21 h; by 21:45 the clouds are dark and only a dim horizon band is left (21:54 `cloudless_sunny` red 22.8 → 9.9). No light jump at 23 h. |

