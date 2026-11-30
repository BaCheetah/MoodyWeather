# MoodyWeather

Weather that feels alive in *Kingdom Come: Deliverance II* — a weather director that picks and blends the game's own weather profiles with believable transitions, without `-devmode`, without forcing your graphics settings, and without fighting quest weather.

**Status:** Phase 1, first director build (0.1.0), in testing.

- Plan: [docs/PLAN.md](docs/PLAN.md)
- Measured facts about the game's weather system: [docs/findings-phase0.md](docs/findings-phase0.md)
- Agent / developer context: [AGENTS.md](AGENTS.md)

Sister project: [MoodyRain](https://github.com/BaCheetah/MoodyRain) — procedural rain shader.

## Build & install
```powershell
python -I tools/build_mod.py director
```
Installs `Mods\moodyweather` and adds it to `mod_order.txt` (game must be closed).

Console: `mw_status`, `mw_set <profile> [blend_h]`, `mw_next`, `mw_regime <high|warm|cold|rear>`, `mw_lock [0|1]`, `mw_off`, `mw_on`. Every decision is logged to `kcd.log` with the tag `[MoodyWeather]`.

## Dev probe
```powershell
python -I tools/build_mod.py probe
```
Installs `Mods\moodyweatherprobe`: `mwp_dump`, `mwp_set`, `mwp_watch`, `mwp_cvar`, `mwp_hold`, `mwp_partial`, `mwp_shot` (tag `[MWProbe]`).
