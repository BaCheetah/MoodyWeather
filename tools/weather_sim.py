"""Simulate the MoodyWeather director over many game days, using the tuning tables in the Lua file.

Usage: python -I tools/weather_sim.py [--days 2000] [--seed 1] [path/to/moodyweather.lua]

Reads GROUPS, NEXT, MOODS, NIGHT_FOG, FLASH, REGIMES and the numbers it needs straight from the
Lua source and replays the director tick by tick (weather situations, time-of-day weights, trend,
holds, holdUntil, far-step blends, the night fog roll on wet ground, flash storms, drizzle). Quest back-offs and
loads are not simulated. Prints the share of game time per group, overall and per mood window, plus the targets from docs/PLAN.md (storms per
day and when they start, mist in the morning, longest unchanged weather).
"""
import argparse
import os
import random
import re

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = os.path.join(REPO, 'src', 'director', 'moodyweather.lua')

STEP = 0.05     # game hours per simulated tick (3 game minutes)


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


def lua_number(src, name):
    m = re.search(r'local ' + name + r' = (-?\d+(?:\.\d+)?)', src)
    if not m:
        raise SystemExit('number %s not found' % name)
    return float(m.group(1))


# --- the director's logic, replayed tick by tick ---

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


def in_window(h, a, b):
    return a <= h < b if a <= b else (h >= a or h < b)


def mood_at(moods, t):
    for m in moods:
        if in_window(hour_of(t), m['from'], m['to']):
            return m
    return {'name': '-', 'hold': 1, 'mult': {}}


def mood_weights(base, mood):
    out = {g: w * mood.get('mult', {}).get(g, 1) for g, w in base.items()}
    out = {g: w for g, w in out.items() if w > 0}
    return out or dict(base)


class Director:
    def __init__(self, tables, rng):
        self.t = tables
        self.rng = rng
        self.by_id = {g['id']: g for g in tables['GROUPS']}
        self.blend_of = {}
        for g in tables['GROUPS']:      # first group wins, like PROFILE in the Lua file
            for p in g['profiles']:
                self.blend_of.setdefault(p[0], p[2])
        self.group, self.profile, self.queue = 'fair', None, None
        self.next_change = 0.0
        self.blend_end = 0.0
        self.fog_roll = self.next_fog_roll(0.0)
        self.regimes = {r['id']: r for r in tables['REGIMES']}
        self.regime = 'high'
        self.regime_ends = rng.uniform(*self.regimes['high']['len'])
        self.last_rain = None
        self.events = []     # (time, kind): storm starts, flash storms, night fog
        self.dz = None       # running drizzle: [start, end]
        self.drizzles = []   # (start, end, regime)

    def hold_for(self, g, start):
        if 'holdUntil' in g:
            wait = self.rng.uniform(*g['holdUntil']) - hour_of(start)
            if wait < 0:
                wait += 24
            if wait <= 12:
                return max(wait, g['hold'][0])
        hold = self.rng.uniform(*g['hold']) * mood_at(self.t['MOODS'], start)['hold'] * self.regimes[self.regime]['hold']
        return min(hold, self.t['MAX_HOLD_H'])

    def next_fog_roll(self, now):
        t = (now // 24) * 24 + self.rng.uniform(*self.t['NIGHT_FOG']['at'])
        return t + 24 if t <= now else t

    def pick(self, gid):
        g = self.by_id[gid]
        choices = {p[0]: p[1] for p in g['profiles'] if p[0] != self.profile or len(g['profiles']) == 1}
        return weighted(self.rng, choices)

    def far_blend(self, name, frm, to):
        b = self.blend_of[name]
        if frm and abs(self.by_id[to]['level'] - self.by_id[frm]['level']) >= 2:
            b *= self.t['FAR_STEP_BLEND']
        return min(b, self.t['MAX_BLEND_H'])

    def apply(self, now, gid, name, blend, hold=None):
        if hold is None:
            hold = self.hold_for(self.by_id[gid], now + blend)
        if gid == 'storm' and self.group != 'storm':
            self.events.append((now, 'storm'))
        dzr = self.t['DRIZZLE']
        if self.dz and now < self.dz[1]:        # an early change ramps a running drizzle down
            if now < self.dz[0]:
                self.drizzles.pop()
            else:
                self.dz[1] = min(self.dz[1], now + self.rng.uniform(*dzr['rampOut']))
                self.drizzles[-1] = (self.dz[0], self.dz[1], self.drizzles[-1][2])
        self.group, self.profile = gid, name
        busy = max(now, self.blend_end)         # the game finishes a running blend first (findings 42)
        self.blend_end = busy + blend
        self.next_change = self.blend_end + hold
        start = self.blend_end + self.rng.uniform(*dzr['delay'])
        end, h = self.next_change, hour_of(start)
        dark = in_window(h, *dzr['dark'])
        if name in dzr['sunny']:        # only in the dark, over before the sun is up
            end = min(end, start + (dzr['dark'][1] - h) % 24) if dark else start
        if name in dzr['profiles'] and not (self.dz and now < self.dz[1]) \
                and self.rng.random() < dzr['chance' if dark else 'chanceDay'].get(self.regime, 0):
            ramp = self.rng.uniform(*dzr['rampIn']) + self.rng.uniform(*dzr['rampOut'])
            plateau = min(self.rng.uniform(*dzr['plateau']), end - 0.1 - start - ramp)
            if plateau >= dzr['minPlateau']:
                self.dz = [start, start + ramp + plateau]
                self.drizzles.append((self.dz[0], self.dz[1], self.regime))

    def flash_step(self, now):
        gid, blend, hold = self.queue.pop(0)
        if not self.queue:
            self.queue = None
        self.apply(now, gid, self.pick(gid), blend, self.rng.uniform(*hold))

    def change(self, now):
        if self.queue:
            return self.flash_step(now)
        fl = self.t['FLASH']
        r = self.regimes[self.regime]
        if self.group in fl['from'] and in_window(hour_of(now), *fl['window']) and self.rng.random() < fl['chance'] * r['flash']:
            self.events.append((now, 'flash'))
            self.queue = [list(s) for s in fl['steps']]
            return self.flash_step(now)
        w = mood_weights(mood_weights(self.t['NEXT'][self.group], mood_at(self.t['MOODS'], now)), r)
        lvl = self.by_id[self.group]['level']
        for g in w:
            d = self.by_id[g]['level'] - lvl
            w[g] *= r['up'] if d > 0 else r['down'] if d < 0 else 1
        allowed = {g: v for g, v in w.items() if self.by_id[g].get('regime') in (None, self.regime)}
        to = weighted(self.rng, allowed or w)
        name = self.pick(to)
        self.apply(now, to, name, self.far_blend(name, self.group, to))

    def fog(self, now):
        due = self.fog_roll
        self.fog_roll = self.next_fog_roll(now)
        if self.fog_roll - due < 12:      # next night, not later the same night
            self.fog_roll += 24
        if self.group == 'mist':
            return
        wet = self.last_rain is not None and now - self.last_rain <= self.t['WET_GROUND_H']
        chance = self.t['NIGHT_FOG']['chance'].get(self.group, 0) * self.regimes[self.regime]['fog']
        if wet:
            chance *= self.t['WET_GROUND_FOG']
        if self.rng.random() < chance:
            self.queue = None
            self.events.append((now, 'fog'))
            name = self.pick('mist')
            self.apply(now, 'mist', name, self.far_blend(name, self.group, 'mist'))

    def tick(self, now):
        if self.group in ('showers', 'storm'):
            self.last_rain = now
        if now >= self.regime_ends:
            self.regime = weighted(self.rng, self.regimes[self.regime]['next'])
            r = self.regimes[self.regime]
            self.regime_ends = now + self.rng.uniform(*r['len'])
            self.events.append((now, 'regime:' + self.regime))
            # like setRegime: no kick when the weather already belongs to the new situation
            if 'kick' in r and self.by_id[self.group].get('regime') != self.regime:
                self.next_change = min(self.next_change, now + self.rng.uniform(*r['kick']))
        if now >= self.fog_roll:
            self.fog(now)
        elif now >= self.next_change:
            self.change(now)


def simulate(tables, days, seed):
    d = Director(tables, random.Random(seed))
    timeline, regimes = [], []
    for i in range(int(days * 24 / STEP)):
        d.tick(i * STEP)
        timeline.append(d.group)
        regimes.append(d.regime)
    return timeline, regimes, d.events, d.drizzles


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('lua', nargs='?', default=DEFAULT)
    ap.add_argument('--days', type=int, default=2000)
    ap.add_argument('--seed', type=int, default=1)
    a = ap.parse_args()
    src = open(a.lua, encoding='utf-8').read()
    tables = {k: lua_table(src, k) for k in ('GROUPS', 'NEXT', 'MOODS', 'NIGHT_FOG', 'FLASH', 'REGIMES', 'DRIZZLE')}
    for k in ('MAX_HOLD_H', 'WET_GROUND_H', 'WET_GROUND_FOG', 'MAX_BLEND_H', 'FAR_STEP_BLEND'):
        tables[k] = lua_number(src, k)
    moods = tables['MOODS']
    order = [g['id'] for g in tables['GROUPS']]
    timeline, regimes, events, drizzles = simulate(tables, a.days, a.seed)

    total = {g: 0 for g in order}
    by_mood = {m['name']: {g: 0 for g in order} for m in moods}
    for i, g in enumerate(timeline):
        total[g] += 1
        by_mood[mood_at(moods, i * STEP)['name']][g] += 1

    def row(counts):
        n = sum(counts.values()) or 1
        return '  '.join('%s %4.1f%%' % (g, 100.0 * counts[g] / n) for g in order)

    print('share of game time (%d days):' % a.days)
    print('  all          ' + row(total))
    for m in moods:
        print('  %-12s %s' % (m['name'], row(by_mood[m['name']])))
    rids = [r['id'] for r in tables['REGIMES']]
    by_regime = {r: {g: 0 for g in order} for r in rids}
    for g, r in zip(timeline, regimes):
        by_regime[r][g] += 1
    print('by weather situation:')
    for r in rids:
        n = sum(by_regime[r].values())
        print('  %-5s %3.0f%%   %s' % (r, 100.0 * n / len(timeline), row(by_regime[r])))
    trend = {'up': 0, 'down': 0, 'flip': 0}
    lv = {g['id']: g['level'] for g in tables['GROUPS']}
    last_dir = 0
    for i in range(1, len(timeline)):
        if timeline[i] != timeline[i - 1] and timeline[i] != 'mist' and timeline[i - 1] != 'mist':
            d = 1 if lv[timeline[i]] > lv[timeline[i - 1]] else -1 if lv[timeline[i]] < lv[timeline[i - 1]] else 0
            if d:
                trend['up' if d > 0 else 'down'] += 1
                if last_dir and d != last_dir:
                    trend['flip'] += 1
                last_dir = d
    print('direction changes ("pendulum"): %.0f%% of level steps reverse the previous one'
          % (100.0 * trend['flip'] / max(trend['up'] + trend['down'], 1)))

    per_day = int(round(24 / STEP))
    changes = sum(1 for i in range(1, len(timeline)) if timeline[i] != timeline[i - 1])
    storms = [t for t, k in events if k == 'storm']
    passing = sum(1 for i in range(1, len(timeline)) if timeline[i] == 'passing' and timeline[i - 1] == 'storm')
    flashes = sum(1 for _, k in events if k == 'flash')
    starts = {m['name']: 0 for m in moods}
    for s0 in storms:
        starts[mood_at(moods, s0)['name']] += 1
    mist_mornings = sum(1 for d in range(a.days) if timeline[d * per_day + int(4 / STEP)] == 'mist')
    late_mist = sum(1 for i in range(1, len(timeline))
                    if timeline[i] == 'mist' and timeline[i - 1] != 'mist' and not hour_of(i * STEP) < 4)
    mist_ends = [hour_of(i * STEP) for i in range(1, len(timeline))
                 if timeline[i - 1] == 'mist' and timeline[i] != 'mist']
    longest = cur = 0
    for i in range(1, len(timeline)):
        cur = cur + 1 if timeline[i] == timeline[i - 1] else 0
        longest = max(longest, cur)

    print('group changes per game day: %.1f' % (changes / a.days))
    print('storms: one every %.1f game days, %.0f%% of them flash storms; storm starts by window: %s'
          % (a.days / max(len(storms), 1), 100.0 * flashes / max(len(storms), 1),
             ', '.join('%s %.0f%%' % (k, 100.0 * v / max(len(storms), 1)) for k, v in starts.items())))
    print('storms that pass through `passing`: %.0f%%' % (100.0 * passing / max(len(storms), 1)))
    fog_days = sum(1 for d in range(a.days) if sum(1 for g in timeline[d * per_day + int(8 / STEP):d * per_day + int(18 / STEP)] if g in ('fogday', 'mist')) >= int(8 / STEP))
    print('grey fog days (>= 8 h of fogday/mist between 08:00 and 18:00): one every %.1f game days' % (a.days / max(fog_days, 1)))
    print('mornings with mist at 04:00: %.0f%%; mist starting after 04:00: %d' % (100.0 * mist_mornings / a.days, late_mist))
    if mist_ends:
        print('mist burn-off starts: earliest %.2f, latest %.2f (clock hours)' % (min(mist_ends), max(mist_ends)))
    print('longest unchanged group: %.1f h' % ((longest + 1) * STEP))
    hours = a.days * 24
    dz_total = sum(e - s0 for s0, e, _ in drizzles if e <= hours)
    lens = sorted(e - s0 for s0, e, _ in drizzles if e <= hours)
    if lens:
        print('drizzle: %.1f%% of game time, one every %.1f game days, length median %.1f h (%.1f-%.1f)'
              % (100.0 * dz_total / hours, a.days / len(lens), lens[len(lens) // 2], lens[0], lens[-1]))
        reg_time = {r: sum(1 for x in regimes if x == r) * STEP for r in rids}
        print('  by weather situation: ' + ', '.join(
            '%s %.1f%%' % (r, 100.0 * sum(e - s0 for s0, e, rr in drizzles if rr == r) / max(reg_time[r], 1)) for r in rids))
        day = sum(max(0, min(e, (s0 // 24) * 24 + 19) - max(s0, (s0 // 24) * 24 + 7)) for s0, e, _ in drizzles if e <= hours)
        print('  by day (7-19 h): %.2f h per game day, by night %.2f h' % (day / a.days, (dz_total - day) / a.days))
        rain_groups = ('showers', 'storm')
        rainy = sum(1 for i in range(len(timeline)) if timeline[i] in rain_groups) * STEP
        print('  rain incl. drizzle: %.1f%% of game time (showers/storm groups %.1f%%)'
              % (100.0 * (rainy + dz_total) / hours, 100.0 * rainy / hours))
    else:
        print('drizzle: none')


if __name__ == '__main__':
    main()
