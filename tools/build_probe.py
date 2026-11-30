"""Pack the MoodyWeatherProbe dev mod and install it into the game's Mods folder.

Usage: python -I tools/build_probe.py [--game <KCD2 folder>] [--no-install]
"""
import argparse
import os
import shutil
import subprocess
import sys
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(REPO, 'src', 'probe')
MOD_ID = 'moodyweatherprobe'
LUA_IN_PAK = 'Scripts/Mods/moodyweatherprobe.lua'
DEFAULT_GAME = r'C:\Program Files (x86)\Steam\steamapps\common\KingdomComeDeliverance2'


def game_running():
    if os.name != 'nt':
        return False
    out = subprocess.run(['tasklist', '/FI', 'IMAGENAME eq KingdomCome.exe'],
                         capture_output=True, text=True).stdout
    return 'KingdomCome.exe' in out


def build(dist):
    os.makedirs(os.path.join(dist, 'Data'), exist_ok=True)
    pak = os.path.join(dist, 'Data', MOD_ID + '.pak')
    with zipfile.ZipFile(pak, 'w', zipfile.ZIP_DEFLATED) as z:
        z.write(os.path.join(SRC, 'moodyweatherprobe.lua'), LUA_IN_PAK)
    shutil.copyfile(os.path.join(SRC, 'mod.manifest'), os.path.join(dist, 'mod.manifest'))
    return pak


def install(dist, game):
    mods = os.path.join(game, 'Mods')
    if not os.path.isdir(mods):
        sys.exit('Mods-Ordner nicht gefunden: ' + mods)
    if game_running():
        sys.exit('KingdomCome.exe laeuft: das Pak ist gesperrt. Erst das Spiel beenden.')
    target = os.path.join(mods, MOD_ID)
    os.makedirs(os.path.join(target, 'Data'), exist_ok=True)
    shutil.copyfile(os.path.join(dist, 'Data', MOD_ID + '.pak'), os.path.join(target, 'Data', MOD_ID + '.pak'))
    shutil.copyfile(os.path.join(dist, 'mod.manifest'), os.path.join(target, 'mod.manifest'))
    order = os.path.join(mods, 'mod_order.txt')
    lines = open(order, encoding='utf-8').read().splitlines() if os.path.exists(order) else []
    if MOD_ID not in [l.strip() for l in lines]:
        lines = [l for l in lines if l.strip()] + [MOD_ID]
        open(order, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
        print('mod_order.txt: ' + MOD_ID + ' ergaenzt')
    print('installiert: ' + target)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--game', default=DEFAULT_GAME)
    ap.add_argument('--no-install', action='store_true')
    a = ap.parse_args()
    dist = os.path.join(REPO, 'dist', MOD_ID)
    pak = build(dist)
    print('gebaut: ' + pak)
    if not a.no_install:
        install(dist, a.game)


if __name__ == '__main__':
    main()
