"""Pack a MoodyWeather mod and install it into the game's Mods folder.

Usage: python -I tools/build_mod.py director [--game <KCD2 folder>] [--no-install] [--uninstall]
  The game folder comes from --game or the environment variable KCD2_GAME.
  director  MoodyWeather (src/director, mod id moodyweather); checks VERSION = src/director/mod.manifest and a
            "## <VERSION>" section in CHANGELOG.md, and writes the release zip dist/MoodyWeather-<VERSION>.zip
            (-unreleased while CHANGELOG.md starts with "## Unreleased"; Nexus upload, extracted into the game folder)
  --uninstall removes the mod folder and its mod_order.txt line instead of building.
  The MoodyWeatherProbe dev tool lives in the MoodyLab repo (github.com/BaCheetah/MoodyLab).
The pipeline itself is tools/_moodykit/luamod.py (generated from the MoodySuite toolkit).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _moodykit import luamod  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# name -> (source folder under src/, mod id); the Lua file is <mod id>.lua
MODS = {
    'director': ('director', 'moodyweather'),
}
RELEASE = {'director': 'MoodyWeather'}

if __name__ == '__main__':
    luamod.main(REPO, MODS, release=RELEASE, doc=__doc__)
