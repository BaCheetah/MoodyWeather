"""Pack a MoodyWeather mod and install it into the game's Mods folder.

Usage: python -I tools/build_mod.py <director|probe> [--game <KCD2 folder>] [--no-install]
  The game folder comes from --game or the environment variable KCD2_GAME.
  director  MoodyWeather (src/director, mod id moodyweather)
  probe     MoodyWeatherProbe dev tool (src/probe, mod id moodyweatherprobe)
"""
import argparse
import os
import shutil
import subprocess
import sys
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# name -> (source folder, mod id); the Lua file is <mod id>.lua
MODS = {
    'director': ('director', 'moodyweather'),
    'probe': ('probe', 'moodyweatherprobe'),
}
GAME_ENV = 'KCD2_GAME'


def game_running():
    if os.name != 'nt':
        return False
    out = subprocess.run(['tasklist', '/FI', 'IMAGENAME eq KingdomCome.exe'],
                         capture_output=True, text=True).stdout
    return 'KingdomCome.exe' in out


def build(src, mod_id, dist):
    os.makedirs(os.path.join(dist, 'Data'), exist_ok=True)
    pak = os.path.join(dist, 'Data', mod_id + '.pak')
    with zipfile.ZipFile(pak, 'w', zipfile.ZIP_DEFLATED) as z:
        z.write(os.path.join(src, mod_id + '.lua'), 'Scripts/Mods/' + mod_id + '.lua')
    shutil.copyfile(os.path.join(src, 'mod.manifest'), os.path.join(dist, 'mod.manifest'))
    return pak


def install(mod_id, dist, game):
    mods = os.path.join(game, 'Mods')
    if not os.path.isdir(mods):
        sys.exit('Mods folder not found: ' + mods)
    if game_running():
        sys.exit('KingdomCome.exe is running and locks the pak: close the game first.')
    target = os.path.join(mods, mod_id)
    os.makedirs(os.path.join(target, 'Data'), exist_ok=True)
    shutil.copyfile(os.path.join(dist, 'Data', mod_id + '.pak'), os.path.join(target, 'Data', mod_id + '.pak'))
    shutil.copyfile(os.path.join(dist, 'mod.manifest'), os.path.join(target, 'mod.manifest'))
    order = os.path.join(mods, 'mod_order.txt')
    lines = open(order, encoding='utf-8').read().splitlines() if os.path.exists(order) else []
    if mod_id not in [l.strip() for l in lines]:
        lines = [l for l in lines if l.strip()] + [mod_id]
        open(order, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
        print('mod_order.txt: added ' + mod_id)
    print('installed: ' + target)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('mod', choices=sorted(MODS))
    ap.add_argument('--game', default=os.environ.get(GAME_ENV),
                    help='KCD2 install folder (default: $%s)' % GAME_ENV)
    ap.add_argument('--no-install', action='store_true')
    a = ap.parse_args()
    folder, mod_id = MODS[a.mod]
    dist = os.path.join(REPO, 'dist', mod_id)
    pak = build(os.path.join(REPO, 'src', folder), mod_id, dist)
    print('built: ' + pak)
    if not a.no_install:
        if not a.game:
            sys.exit('No game folder: pass --game <KCD2 folder> or set %s (or use --no-install).' % GAME_ENV)
        install(mod_id, dist, a.game)


if __name__ == '__main__':
    main()
