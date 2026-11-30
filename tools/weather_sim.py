"""Simulate the MoodyWeather director over many game days, using the tuning tables in the Lua file.

Usage: python -I tools/weather_sim.py [--days 2000] [--seed 1] [path/to/moodyweather.lua]

Reads GROUPS, NEXT and MOODS straight from the Lua source and replays the director's choice
logic (time-of-day weights, holds, holdUntil, far-step blends). Quest back-offs and loads are
not simulated. Prints the share of game time per group, overall and per mood window, plus the
targets from docs/PLAN.md (storms per day and when they start, mist in the morning).
"""
import argparse
import os
import random
import re

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = os.path.join(REPO, 'src', 'director', 'moodyweather.lua')

MAX_BLEND_H = 2.0
FAR_STEP_BLEND = 1.5


# --- minimal parser for Lua table constructors (strings, numbers, names, nested tables) ---

TOKEN = re.compile(r'\s*(?:(--[^\n]*)|("(?:[^"\\]|\\.)*")|(-?\d+(?:\.\d+)?)|([A-Za-z_]\w*)|(.))', re.S)


def tokens(text):
    for m in TOKEN.finditer(text):
        if m.group(1):
            continue
        if m.group(2):
            yield ('str', m.group(2)[1:-1])
        elif m.group(3):
            yield ('num', float(m.group(3)))
        elif m.group(4):
            yield ('name', m.group(4))
        elif m.group(5).strip():
            yield ('sym', m.group(5))


def parse_table(toks, i):
    assert toks[i] == ('sym', '{'), toks[i]
    i += 1
    arr, obj = [], {}
    while toks[i] != ('sym', '}'):
        if toks[i][0] == 'name' and toks[i + 1] == ('sym', '='):
            key = toks[i][1]
            val, i = parse_value(toks, i + 2)
            obj[key] = val
        else:
            val, i = parse_value(toks, i)
            arr.append(val)
        if toks[i] == ('sym', ','):
            i += 1
    return (obj if obj else arr), i + 1


def parse_value(toks, i):
    kind, v = toks[i]
    if (kind, v) == ('sym', '{'):
        return parse_table(toks, i)
    return v, i + 1


def lua_table(src, name):
    m = re.search(r'local ' + name + r' = \{', src)
    if not m:
        raise SystemExit('table %s not found' % name)
    toks = list(tokens(src[m.end() - 1:]))
    return parse_table(toks, 0)[0]


# --- the director's logic, replayed ---

def weighted(rng, weights):
    total = sum(weights.values())
    r = rng.random() * total
    for k, w in weights.items():
        r -= w
        if r <= 0:
            return k
    return k


def hour_of(t):
    return t % 24


def mood_at(moods, t):
    h = hour_of(t)
    for m in moods:
        a, b = m['from'], m['to']
        if (a <= b and a <= h < b) or (a > b and (h >= a or h < b)):
            return m
    return {'name': '-', 'hold': 1, 'mult': {}}


def mood_weights(base, mood):
    out = {g: w * mood.get('mult', {}).get(g, 1) for g, w in base.items()}
    out = {g: w for g, w in out.items() if w > 0}
    return out or dict(base)


def hold_for(rng, group, moods, start):
    if 'holdUntil' in group:
        until = rng.uniform(*group['holdUntil'])
        wait = until - hour_of(start)
        if wait < 0:
            wait += 24
        if wait <= 12:
            return max(wait, group['hold'][0])
    return rng.uniform(*group['hold']) * mood_at(moods, start)['hold']


def simulate(groups, nxt, moods, days, seed):
    rng = random.Random(seed)
    by_id = {g['id']: g for g in groups}
    t, end = 0.0, days * 24.0
    group, profile = 'fair', None
    spans = []          # (start, end, group)
    storm_starts = []
    while t < end:
        mood = mood_at(moods, t)
        to = weighted(rng, mood_weights(nxt[group], mood))
        g = by_id[to]
        choices = {p[0]: p[1] for p in g['profiles'] if p[0] != profile or len(g['profiles']) == 1}
        name = weighted(rng, choices)
        blend = next(p[2] for p in g['profiles'] if p[0] == name)
        if abs(g['level'] - by_id[group]['level']) >= 2:
            blend *= FAR_STEP_BLEND
        blend = min(blend, MAX_BLEND_H)
        hold = hold_for(rng, g, moods, t + blend)
        if to == 'storm' and group != 'storm':
            storm_starts.append(t)
        spans.append((t, t + blend + hold, to))
        t, group, profile = t + blend + hold, to, name
    return spans, storm_starts


def group_at(spans, t):
    lo, hi = 0, len(spans) - 1
    while lo < hi:
        mid = (lo + hi) // 2
        if spans[mid][1] <= t:
            lo = mid + 1
        else:
            hi = mid
    return spans[lo][2]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('lua', nargs='?', default=DEFAULT)
    ap.add_argument('--days', type=int, default=2000)
    ap.add_argument('--seed', type=int, default=1)
    a = ap.parse_args()
    src = open(a.lua, encoding='utf-8').read()
    groups, nxt, moods = lua_table(src, 'GROUPS'), lua_table(src, 'NEXT'), lua_table(src, 'MOODS')
    spans, storms = simulate(groups, nxt, moods, a.days, a.seed)
    order = [g['id'] for g in groups]

    # sample every 6 game minutes
    step = 0.1
    samples = int(a.days * 24 / step)
    total = {g: 0 for g in order}
    by_mood = {m['name']: {g: 0 for g in order} for m in moods}
    for i in range(samples):
        t = i * step
        g = group_at(spans, t)
        total[g] += 1
        by_mood[mood_at(moods, t)['name']][g] += 1

    def row(counts):
        n = sum(counts.values()) or 1
        return '  '.join('%s %4.1f%%' % (g, 100.0 * counts[g] / n) for g in order)

    print('share of game time (%d days):' % a.days)
    print('  all          ' + row(total))
    for m in moods:
        print('  %-12s %s' % (m['name'], row(by_mood[m['name']])))
    changes = len(spans) / a.days
    starts = {m['name']: 0 for m in moods}
    for s0 in storms:
        starts[mood_at(moods, s0)['name']] += 1
    mist_mornings = sum(1 for d in range(a.days) if group_at(spans, d * 24 + 6.5) == 'mist')
    print('changes per game day: %.1f' % changes)
    print('storms: one every %.1f game days; storm starts by window: %s'
          % (a.days / max(len(storms), 1),
             ', '.join('%s %.0f%%' % (k, 100.0 * v / max(len(storms), 1)) for k, v in starts.items())))
    print('mornings with mist at 06:30: %.0f%%' % (100.0 * mist_mornings / a.days))


if __name__ == '__main__':
    main()
