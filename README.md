# MoodyWeather

Weather that feels alive in *Kingdom Come: Deliverance II* — a weather director that picks and blends the game's own weather profiles with believable transitions, without `-devmode`, without forcing your graphics settings, and without fighting quest weather.

**Status:** early research (Phase 0). Nothing to install yet except the dev probe.

- Plan: [docs/PLAN.md](docs/PLAN.md)
- Measured facts about the game's weather system: [docs/findings-phase0.md](docs/findings-phase0.md)
- Agent / developer context: [AGENTS.md](AGENTS.md)

Sister project: [MoodyRain](https://github.com/BaCheetah/MoodyRain) — procedural rain shader.

## Dev probe
```powershell
python -I tools/build_probe.py
```
Installs `Mods\moodyweatherprobe` (game must be closed). In the console: `mwp_dump`, `mwp_set <profile> [blend] [force] [rebuild]`, `mwp_watch [sec]`. Output goes to `kcd.log` with the tag `[MWProbe]`.
