"""Time-of-day (TOD) weather profiles: inspect the vanilla curves and build a patched profile override mod.

The game keeps its 32 weather profiles in each level's `mission_mission0.xml` (inside `Data\\Levels\\<level>\\level.pak`).
This tool never stores that file: it reads it from the game, applies `src/tod/profiles.patch.json` and writes a
level-data override mod (`Mods\\moodyweathertod\\Data\\Levels\\<level>\\moodyweathertod.pak`), which the game opens
after the level's own paks. The patch only touches `<Profile>` variables; everything else in the file stays vanilla.

Usage: python -I tools/tod.py [--game <KCD2 folder>] <command>
  profiles                         profile names with priority / blend / hold
  vars [profile]                   variable names (of one profile)
  show <variable> [--hours 5,9,13,17,21] [--profiles a,b] [--patched]
                                   evaluate a variable per profile at the given hours (linear between keys)
  build [--no-install] [--uninstall]
                                   patch all three levels and install the override mod
  diff <variable>                  vanilla vs patched at 0..24 h for every patched profile

Patch file (JSON):
  {"profiles": {"<name>|<name2>": {"<Variable Name>": <op>, ...}}, "attributes": {"<name>": {"BlendTime": "2"}}}
  ops: {"scale": f}                 multiply every key (colours: every channel)
       {"add": x}                   add to every key (scalars only)
       {"envelope": [[h, f], ...]}  multiply by a factor curve over the day (hours, linear, wraps at 24);
                                    keys are inserted at the envelope points so a flat curve gets the shape
       {"keys": [[h, v], ...]}      replace the spline (scalar keys, hours)
       a list of ops is applied in order.
Standard library only. Warhorse files never go into the repo.
"""
import argparse
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import zipfile
import zlib

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATCH = os.path.join(REPO, 'src', 'tod', 'profiles.patch.json')
MOD_ID = 'moodyweathertod'
LEVELS = ('kutnohorsko', 'trosecko', 'klaster')
MISSION = 'mission_mission0.xml'
GAME_ENV = 'KCD2_GAME'

KEY_RX = re.compile(r'([-\d.eE+]+):(\([^)]*\)|[^:,]+):(\d+)')
PROFILE_RX = re.compile(r'(<Profile Name="([^"]+)"[^>]*>)(.*?)(</Profile>)', re.S)
VAR_RX = re.compile(r'(<Variable Name="([^"]+)"[^>]*>)(.*?)(</Variable>)', re.S)


# ---------------------------------------------------------------- reading the game file
def read_member(pak_path, name):
    """Level paks store 'a\\b' in local headers but 'a/b' centrally; zipfile refuses that, so fall back to raw."""
    with zipfile.ZipFile(pak_path) as z:
        info = next(i for i in z.infolist() if i.filename.replace('\\', '/').lower() == name.lower())
        try:
            return z.read(info)
        except zipfile.BadZipFile:
            f = z.fp
            f.seek(info.header_offset)
            n, m = struct.unpack('<HH', f.read(30)[26:30])
            f.seek(info.header_offset + 30 + n + m)
            raw = f.read(info.compress_size)
            return raw if info.compress_type == zipfile.ZIP_STORED else zlib.decompress(raw, -15)


def vanilla(game, level):
    return read_member(os.path.join(game, 'Data', 'Levels', level, 'level.pak'), MISSION).decode('utf-8')


# ---------------------------------------------------------------- splines
def parse_keys(s):
    keys = []
    for t, v, fl in KEY_RX.findall(s):
        if v.startswith('('):
            val = tuple(float(x) for x in v[1:-1].split(':'))
        else:
            val = float(v)
        keys.append([float(t), val, int(fl)])
    return keys


def fmt_num(x):
    s = ('%.6g' % x)
    return '0' if s in ('-0', '-0.0') else s


def fmt_keys(keys):
    out = []
    for t, v, fl in keys:
        vs = '(' + ':'.join(fmt_num(c) for c in v) + ')' if isinstance(v, tuple) else fmt_num(v)
        out.append('%s:%s:%d' % (fmt_num(t), vs, fl))
    return ','.join(out) + ','


def interp(keys, t):
    """Linear, constant outside the key range (the engine uses tangents; good enough to read curves)."""
    if not keys:
        return None
    if t <= keys[0][0]:
        return keys[0][1]
    if t >= keys[-1][0]:
        return keys[-1][1]
    for (t0, v0, _), (t1, v1, _) in zip(keys, keys[1:]):
        if t0 <= t <= t1:
            a = 0 if t1 == t0 else (t - t0) / (t1 - t0)
            if isinstance(v0, tuple):
                return tuple(x + (y - x) * a for x, y in zip(v0, v1))
            return v0 + (v1 - v0) * a


def env_factor(env, h):
    pts = sorted(env)
    if pts[0][0] > 0:
        pts = [[pts[-1][0] - 24, pts[-1][1]]] + pts
    if pts[-1][0] < 24:
        pts = pts + [[pts[0][0] + 24 if pts[0][0] >= 0 else pts[1][0] + 24, pts[0][1] if pts[0][0] >= 0 else pts[1][1]]]
    h = h % 24
    for (h0, f0), (h1, f1) in zip(pts, pts[1:]):
        if h0 <= h <= h1:
            return f0 + (f1 - f0) * ((h - h0) / (h1 - h0) if h1 != h0 else 0)
    return pts[-1][1]


def mul(v, f):
    return tuple(c * f for c in v) if isinstance(v, tuple) else v * f


def desat(v, f):
    if not isinstance(v, tuple):
        raise ValueError('desaturate needs a colour variable')
    lum = 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
    return tuple(lum + (c - lum) * f for c in v)


def apply_op(keys, op):
    if isinstance(op, list):
        for o in op:
            keys = apply_op(keys, o)
        return keys
    if 'scale' in op:
        return [[t, mul(v, op['scale']), fl] for t, v, fl in keys]
    if 'add' in op:
        return [[t, v + op['add'], fl] for t, v, fl in keys]
    if 'keys' in op:
        return [[h / 24.0, float(v), 36] for h, v in op['keys']]
    if 'envelope' in op or 'desaturate' in op:
        # envelope: value x factor(h); desaturate (colours): mix toward the key's own luminance, 1 = unchanged
        env = op.get('envelope') or op['desaturate']
        fn = mul if 'envelope' in op else desat
        times = sorted(set([round(t, 6) for t, _, _ in keys] + [round((h % 24) / 24.0, 6) for h, _ in env]))
        flag = keys[0][2] if keys else 36
        new = []
        for t in times:
            orig = next((k for k in keys if abs(k[0] - t) < 1e-6), None)
            v = orig[1] if orig else interp(keys, t)
            fl = orig[2] if orig else (36 if flag not in (36, 0) else flag)
            new.append([t, fn(v, env_factor(env, t * 24)), fl])
        return new
    raise ValueError('unknown op %r' % op)


# ---------------------------------------------------------------- profiles in the mission text
def profiles(text):
    return {m.group(2): m for m in PROFILE_RX.finditer(text)}


def variables(body):
    return {m.group(2): m for m in VAR_RX.finditer(body)}


def spline_keys(var_body):
    m = re.search(r'<Spline Keys="([^"]*)"', var_body)
    return parse_keys(m.group(1)) if m else []


def patch_variable(var_block, op):
    def repl_keys(m):
        return m.group(1) + fmt_keys(apply_op(parse_keys(m.group(2)), op)) + '"'
    out = re.sub(r'(<Spline Keys=")([^"]*)"', repl_keys, var_block)
    out = re.sub(r'(<ColorSpaceOverride Type="\d+" Keys=")([^"]*)"', repl_keys, out)
    return out


def apply_patch(text, patch):
    report = []
    profs = profiles(text)
    targets = {}
    for names, ops in patch.get('profiles', {}).items():
        for name in names.split('|'):
            if name not in profs:
                raise SystemExit('patch: unknown profile %s' % name)
            targets.setdefault(name, []).append(ops)
    for name, attrs in patch.get('attributes', {}).items():
        targets.setdefault(name, [])

    def repl_profile(m):
        head, name, body, tail = m.group(1), m.group(2), m.group(3), m.group(4)
        if name not in targets:
            return m.group(0)
        for ops in targets[name]:
            vs = variables(body)
            for var, op in ops.items():
                if var not in vs:
                    raise SystemExit('patch: %s has no variable %r' % (name, var))
                vm = vs[var]
                new_block = patch_variable(vm.group(0), op)
                body = body[:vm.start()] + new_block + body[vm.end():]
                vs = variables(body)
                report.append('%s / %s' % (name, var))
        for attr, val in patch.get('attributes', {}).get(name, {}).items():
            head = re.sub(r'%s="[^"]*"' % attr, '%s="%s"' % (attr, val), head)
            report.append('%s @%s=%s' % (name, attr, val))
        return head + body + tail

    return PROFILE_RX.sub(repl_profile, text), report


# ---------------------------------------------------------------- commands
def load_patch():
    return json.load(open(PATCH, encoding='utf-8')) if os.path.exists(PATCH) else {}


def cmd_show(game, var, hours, only, patched):
    text = vanilla(game, LEVELS[0])
    if patched:
        text, _ = apply_patch(text, load_patch())
    profs = profiles(text)
    hs = [float(h) for h in hours.split(',')]
    print('%-28s' % var + ''.join('%11s' % ('%gh' % h) for h in hs))
    for name, m in profs.items():
        if only and name not in only:
            continue
        vs = variables(m.group(3))
        if var not in vs:
            continue
        keys = spline_keys(vs[var].group(3))
        cells = []
        for h in hs:
            v = interp(keys, h / 24.0)
            if isinstance(v, tuple):
                cells.append('%11s' % ('%.2f/%.2f/%.2f' % v)[:11])
            else:
                cells.append('%11s' % ('%.4g' % v if v is not None else '-'))
        print('%-28s' % name + ''.join(cells))


def install(game, dist):
    mods = os.path.join(game, 'Mods')
    out = subprocess.run(['tasklist', '/FI', 'IMAGENAME eq KingdomCome.exe'], capture_output=True, text=True).stdout
    if 'KingdomCome.exe' in out:
        raise SystemExit('KingdomCome.exe is running and locks the paks: close the game first.')
    target = os.path.join(mods, MOD_ID)
    if os.path.isdir(target):
        shutil.rmtree(target)
    shutil.copytree(dist, target)
    order = os.path.join(mods, 'mod_order.txt')
    lines = [l for l in open(order, encoding='utf-8').read().splitlines() if l.strip()] if os.path.exists(order) else []
    if MOD_ID not in lines:
        open(order, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines + [MOD_ID]) + '\n')
    print('installed:', target)


def uninstall(game):
    mods = os.path.join(game, 'Mods')
    target = os.path.join(mods, MOD_ID)
    if os.path.isdir(target):
        shutil.rmtree(target)
        print('removed:', target)
    order = os.path.join(mods, 'mod_order.txt')
    if os.path.exists(order):
        lines = [l for l in open(order, encoding='utf-8').read().splitlines() if l.strip() and l.strip() != MOD_ID]
        open(order, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')


MANIFEST = '''<?xml version="1.0" encoding="utf-8"?>
<kcd_mod>
  <info>
    <name>MoodyWeather TOD profiles (experimental)</name>
    <modid>%s</modid>
    <description>Patched weather profiles (time-of-day curves) for all three levels, built from the installed game.</description>
    <author>BaCheetah</author>
    <version>0.0.1</version>
    <created_on>2026-12-02</created_on>
  </info>
</kcd_mod>
''' % MOD_ID


def cmd_build(game, no_install):
    patch = load_patch()
    dist = os.path.join(REPO, 'dist', MOD_ID)
    if os.path.isdir(dist):
        shutil.rmtree(dist)
    for level in LEVELS:
        text, report = apply_patch(vanilla(game, level), patch)
        d = os.path.join(dist, 'Data', 'Levels', level)
        os.makedirs(d, exist_ok=True)
        with zipfile.ZipFile(os.path.join(d, MOD_ID + '.pak'), 'w', zipfile.ZIP_DEFLATED) as z:
            z.writestr(MISSION, text.encode('utf-8'))
        print('%-12s %d changes' % (level, len(report)))
    open(os.path.join(dist, 'mod.manifest'), 'w', encoding='utf-8', newline='\n').write(MANIFEST)
    for r in report:
        print('  ' + r)
    if not no_install:
        install(game, dist)


def cmd_diff(game, var):
    v = vanilla(game, LEVELS[0])
    p, _ = apply_patch(v, load_patch())
    pv, pp = profiles(v), profiles(p)
    hs = list(range(0, 24, 2))
    for name in pv:
        a = variables(pv[name].group(3)).get(var)
        b = variables(pp[name].group(3)).get(var)
        if not a or a.group(0) == b.group(0):
            continue
        ka, kb = spline_keys(a.group(3)), spline_keys(b.group(3))
        print(name)
        for label, k in (('  vanilla', ka), ('  patched', kb)):
            print(label + ''.join('%9s' % ('%.3g' % interp(k, h / 24.0) if not isinstance(interp(k, h / 24.0), tuple) else 'rgb') for h in hs))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--game', default=os.environ.get(GAME_ENV))
    ap.add_argument('--patch', help='patch file instead of src/tod/profiles.patch.json (e.g. a probe build)')
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('profiles')
    p = sub.add_parser('vars'); p.add_argument('profile', nargs='?', default='cloudless_sunny')
    p = sub.add_parser('show'); p.add_argument('variable'); p.add_argument('--hours', default='3,6,9,12,15,18,21')
    p.add_argument('--profiles'); p.add_argument('--patched', action='store_true')
    p = sub.add_parser('build'); p.add_argument('--no-install', action='store_true'); p.add_argument('--uninstall', action='store_true')
    p = sub.add_parser('diff'); p.add_argument('variable')
    a = ap.parse_args()
    if a.patch:
        global PATCH
        PATCH = os.path.abspath(a.patch)
    if not a.game:
        sys.exit('No game folder: pass --game or set %s.' % GAME_ENV)
    if a.cmd == 'profiles':
        for m in PROFILE_RX.finditer(vanilla(a.game, LEVELS[0])):
            print(m.group(1)[9:-1])
    elif a.cmd == 'vars':
        print('\n'.join(variables(profiles(vanilla(a.game, LEVELS[0]))[a.profile].group(3))))
    elif a.cmd == 'show':
        cmd_show(a.game, a.variable, a.hours, a.profiles.split(',') if a.profiles else None, a.patched)
    elif a.cmd == 'build':
        if a.uninstall:
            uninstall(a.game)
        else:
            cmd_build(a.game, a.no_install)
    elif a.cmd == 'diff':
        cmd_diff(a.game, a.variable)


if __name__ == '__main__':
    main()
