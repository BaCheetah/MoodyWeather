"""Pack a MoodyWeather mod and install it into the game's Mods folder.

Usage: python -I tools/build_mod.py director [--game <KCD2 folder>] [--no-install]
  The game folder comes from --game or the environment variable KCD2_GAME.
  director  MoodyWeather (src/director, mod id moodyweather); also writes the release zip
            dist/MoodyWeather-<VERSION>.zip (Nexus upload, extracted into the game folder)
  The MoodyWeatherProbe dev tool lives in the MoodyLab repo (github.com/BaCheetah/MoodyLab).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# name -> (source folder, mod id); the Lua file is <mod id>.lua
MODS = {
    'director': ('director', 'moodyweather'),
}
GAME_ENV = 'KCD2_GAME'
# files at the zip root next to Mods/ (prefixed, users extract the zip into the game folder)
RELEASE_DOCS = [('release/README.txt', 'MoodyWeather_README.txt'), ('CHANGELOG.md', 'MoodyWeather_CHANGELOG.md')]


def read_version():
    v = open(os.path.join(REPO, 'VERSION'), encoding='utf-8').read().strip()
    if not re.fullmatch(r'\d+\.\d+\.\d+', v):
        sys.exit('VERSION is not X.Y.Z: %r' % v)
    return v


def check_release(src, version):
    manifest = open(os.path.join(src, 'mod.manifest'), encoding='utf-8').read()
    m = re.search(r'<version>([^<]*)</version>', manifest)
    if not m or m.group(1).strip() != version:
        sys.exit('src/director/mod.manifest version %s != VERSION %s' % (m and m.group(1), version))
    changelog = open(os.path.join(REPO, 'CHANGELOG.md'), encoding='utf-8').read()
    if not re.search(r'^## %s\s*$' % re.escape(version), changelog, re.M):
        sys.exit('CHANGELOG.md has no "## %s" section' % version)


def make_zip(mod_id, dist, version):
    # '-unreleased' while CHANGELOG.md has changes after the release on top ('## Unreleased'): a dev build
    # must never overwrite the zip of the released version
    heads = [l.strip() for l in open(os.path.join(REPO, 'CHANGELOG.md'), encoding='utf-8') if l.startswith('## ')]
    suffix = '' if heads and heads[0] == '## ' + version else '-unreleased'
    path = os.path.join(REPO, 'dist', 'MoodyWeather-%s%s.zip' % (version, suffix))
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as z:
        for rel, name in RELEASE_DOCS:
            z.write(os.path.join(REPO, rel), name)
        z.write(os.path.join(dist, 'mod.manifest'), 'Mods/%s/mod.manifest' % mod_id)
        z.write(os.path.join(dist, 'Data', mod_id + '.pak'), 'Mods/%s/Data/%s.pak' % (mod_id, mod_id))
    return path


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
    src = os.path.join(REPO, 'src', folder)
    dist = os.path.join(REPO, 'dist', mod_id)
    if a.mod == 'director':
        version = read_version()
        check_release(src, version)
    pak = build(src, mod_id, dist)
    print('built: ' + pak)
    if a.mod == 'director':
        print('zip:   ' + make_zip(mod_id, dist, version))
    if not a.no_install:
        if not a.game:
            sys.exit('No game folder: pass --game <KCD2 folder> or set %s (or use --no-install).' % GAME_ENV)
        install(mod_id, dist, a.game)


if __name__ == '__main__':
    main()
