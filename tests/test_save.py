"""A save keeps the weather to come: the real director in LuaJIT against the fake game of test_drizzle.py, saved and loaded again.

  python -I tests/test_save.py [path of a moodyweather.lua]      needs lupa (pip install lupa)

Every load here is a new start of the game with other dice of its own. 1.2.1 fails all but the last two (docs/FINDINGS.md section 45).
"""
import os
import re
import struct
import sys

from lupa import luajit21

HERE = os.path.dirname(os.path.abspath(__file__))
LUA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'src', 'director', 'moodyweather.lua')
with open(LUA, encoding='utf-8') as f:
    SOURCE = f.read()
with open(os.path.join(HERE, 'test_drizzle.py'), encoding='utf-8') as f:
    FAKE = re.search(r"FAKE = r'''(.*?)'''", f.read(), re.S).group(1)
PLAY = r'''
paused, path = false, {}
function forget() path = {} end
Calendar.IsWorldTimePaused = function() return paused end
local function note()              -- every weather with the hour it was decided
	local s = MoodyWeather.s
	local x = s.profile or "?"
	if #path == 0 or path[#path].name ~= x then path[#path + 1] = { name = x, group = s.profile and s.group or "?", at = T } end
end
function play(hours, tick)         -- tick: game hours between two looks of the director (awake 0.021, asleep up to 0.17)
	local to = T + hours
	while T < to do step(tick or 5 / 3600 * 15); note() end
end
function still(ticks) paused = true; for _ = 1, ticks do step(0) end; paused = false end
'''
AWAKE, ASLEEP = 5 / 3600 * 15, 0.17      # asleep: changes came up to 10 game minutes late in the game (section 45)


def new(seed, saved=None, at=None):
    rt = luajit21.LuaRuntime()
    rt.execute(FAKE)
    rt.execute(SOURCE)
    rt.execute(PLAY)
    rt.execute('math.randomseed(%d)' % seed)
    g = rt.globals()
    for k, v in (saved or {}).items():
        g['globals'][k] = v
    if at is not None:
        g['T'] = at
    g.load()
    return g


def save(g):
    return {k: v for k, v in g['globals'].items()}, g['T']


def names(g):
    return [p['name'] for p in g.path.values() if p['name'] != '?']


def log(g, text):
    return any(text in line for line in g.logs.values())


def with_drizzle(seed):
    g = new(seed)
    g.play(0.1)
    g.run('mw_set', 'summer_overcast 0')
    g.run('mw_drizzle', 'now')
    g.play(0.6)
    return g


def test_same_save_same_weather():
    """Saved at any moment of a play day: two days later it was the same weather, and a change came at most an hour off."""
    for seed in range(60):
        g = new(seed)
        g.play(20 + seed * 0.37)
        sv, t = save(g)
        runs = []
        for s in (1000 + seed, 2000 + seed):
            h = new(s, sv, t)
            h.play(48)
            runs.append(h)
        a, b = (names(h) for h in runs)
        assert len(a) > 5 and a == b, (seed, a, b)
        assert all(abs(x['at'] - y['at']) < 1e-6 for x, y in zip(runs[0].path.values(), runs[1].path.values())), seed


def test_as_if_never_loaded():
    """The same against the game that went on without a load: a change due right after one may start up to an hour later."""
    same = 0
    for seed in range(100):
        g = new(seed)
        g.play(20 + seed * 0.37)
        sv, t = save(g)
        n = len(names(g))
        h = new(5000 + seed, sv, t)
        g.play(24)
        h.play(24)
        a = names(g)[n - 1:]
        b = names(h)
        same += a == b
    assert same >= 90, '%d of 100' % same


def test_saved_before_the_first_change():
    """The report: saved while the weather was still unknown after a load; slept the first time, awake after the next load: the same storm."""
    storms, d = 0, 97 * 24 + 12
    for seed in range(200):
        g = new(seed, dict(mw_v=1, mw_reg=3, mw_regend=d + 30, mw_next=d + 0.6, mw_pacef=1), d + 0.05)
        g.play(0.2)
        sv, t = save(g)
        g.play(14, ASLEEP)
        if not {'foggy_storm', 'foggy_storm_B'} & set(names(g)):
            continue
        storms += 1
        h = new(9000 + seed, sv, t)
        assert abs(h.MoodyWeather.s.nextChangeAt - (d + 0.6)) < 1e-6, 'the next change was rolled again'
        h.play(15)
        assert {'foggy_storm', 'foggy_storm_B'} & set(names(h)), (seed, names(g), names(h))
    assert storms > 20, storms


def test_asleep_or_awake():
    """The looks of the director are far apart while the time wheel turns: the plan must not care."""
    same = 0
    for seed in range(100):
        g = new(seed)
        g.play(20 + seed * 0.37)
        sv, t = save(g)
        runs = []
        for s, tick in ((3000 + seed, ASLEEP), (5000 + seed, AWAKE)):
            h = new(s, sv, t)
            h.play(1)
            h.forget()
            h.play(23, tick)
            runs.append(names(h))
        n = min(map(len, runs))
        same += runs[0][:n] == runs[1][:n]
    assert same >= 95, '%d of 100' % same


def test_flash_storm_goes_on():
    seen = 0
    for seed in range(300):
        d = 97 * 24
        g = new(seed, dict(mw_v=1, mw_prof=7, mw_grp=4, mw_reg=1, mw_regend=d + 60, mw_next=d + 14.1, mw_pacef=1), d + 14)
        g.play(0.5)
        q = g.MoodyWeather.s.queue
        if q is None or len(q) != 3:
            continue
        seen += 1
        h = new(9000 + seed, *save(g))
        q = h.MoodyWeather.s.queue
        assert q is not None and len(q) == 3, seed
        h.play(8)
        assert [p['group'] for p in h.path.values()][:4] == ['brewing', 'storm', 'passing', 'fair'], seed
    assert seen > 10, seen


def test_saved_while_a_change_waits():
    """A change within the first game hour after a load waits for the director's own first blend. Saved in that time and loaded again,
    the next changes came up to an hour later than in the game that went on: the save did not hold the plan, only the end of the
    blend with the wait in it (findings section 46, seen in the real game)."""
    seen = 0
    for seed in range(60):
        first = new(seed)
        first.play(20 + seed * 0.37)
        g = new(3000 + seed, *save(first))
        g.play(0.2)
        g.run('mw_next')
        g.play(0.1)
        s = g.MoodyWeather.s
        if not s.profile or s.blendEndsAt - s.planEndsAt < 0.2:
            continue
        seen += 1
        h = new(7000 + seed, *save(g))
        for x in (g, h):
            x.play(0.05)
            x.forget()
            x.play(12)
        a, b = ([(p['name'], p['at']) for p in x.path.values()] for x in (g, h))
        assert [n for n, _ in a] == [n for n, _ in b], (seed, a, b)
        assert all(abs(x - y) < 0.1 for (_, x), (_, y) in zip(a[1:], b[1:])), (seed, a, b)
    assert seen > 10, seen


def test_drizzle_goes_on():
    for seed in range(20):
        g = with_drizzle(seed)
        rain, off = g.cv.wh_env_RainIntensityOverride, g.MoodyWeather.s.dz.outEnd
        assert rain > 0.01
        h = new(9000 + seed, *save(g))
        h.play(2 * AWAKE)
        dz = h.MoodyWeather.s.dz
        assert dz is not None and dz.outEnd == off and abs(h.cv.wh_env_RainIntensityOverride - rain) < 0.003
        assert not log(h, 'drizzle starts')
        h.play(off - h['T'] + 0.1)
        assert h.cv.wh_env_RainIntensityOverride == -1 and log(h, 'drizzle ended')


def test_drizzle_that_runs_out_goes_on():
    g = with_drizzle(3)
    g.run('mw_set', 'semicloudy_clear')
    g.play(0.1)
    off = g.MoodyWeather.s.dz.outEnd
    h = new(9, *save(g))
    h.play(2 * AWAKE)
    dz = h.MoodyWeather.s.dz
    assert dz is not None and dz.outFrom and h.cv.wh_env_RainIntensityOverride > 0
    h.play(off - h['T'] + 0.1)
    assert h.cv.wh_env_RainIntensityOverride == -1


def test_no_drizzle_into_a_quest_scene():
    g = with_drizzle(4)
    g.still(20)                                         # 100 s: a quest scene, saved in there
    sv, t = save(g)
    assert sv.get('mw_dz4') == 0
    h = new(9, sv, t)
    h.play(0.2)
    assert h.MoodyWeather.s.dz is None and h.cv.wh_env_RainIntensityOverride == -1


def test_the_wait_after_a_quest_scene():
    g = new(5)
    g.play(3)
    g.still(20)
    g.play(0.1)
    due = g.MoodyWeather.s.nextChangeAt
    assert g.MoodyWeather.s.backoff
    h = new(9, *save(g))
    s = h.MoodyWeather.s
    assert s.backoff and s.nextChangeAt == due and s.profile is None
    h.play(due - h['T'] + 0.1)
    assert s.profile and not s.backoff


def test_the_dice_are_exact_in_single_floats():
    def f32(x):
        return struct.unpack('f', struct.pack('f', x))[0]
    line = re.search(r'local DICE = (.*)', SOURCE)
    assert line, 'no dice of its own'
    dice = [tuple(map(int, d)) for d in re.findall(r'\{ (\d+), (\d+) \}', line.group(1))]
    assert len(dice) == 3
    for a, m in dice:
        for x in range(1, m):
            p = a * x
            assert p < 2 ** 24 and int(f32(p / m)) == p // m and p % m, (a, m, x)


def test_a_save_without_dice():
    """From a version before: its weather and schedule come back, the rest is rolled."""
    d = 97 * 24
    old = dict(mw_v=1, mw_prof=7, mw_grp=4, mw_reg=1, mw_regend=d + 60, mw_next=d + 16, mw_pacef=1)
    g, h = new(1, old, d + 12), new(2, old, d + 12)
    for x in (g, h):
        assert x.MoodyWeather.s.profile == 'cloudy_no_rain' and x.MoodyWeather.s.nextChangeAt == d + 16
        x.play(72)
    assert names(g) != names(h)


def test_another_save_brings_its_own_weather():
    """Nothing of the running game leaks into a save loaded in it, not even into one without the mod."""
    g = with_drizzle(6)
    for k in list(g['globals'].keys()):
        g['globals'][k] = None
    g['T'] = 50 * 24 + 12
    g.load()
    s = g.MoodyWeather.s
    assert s.profile is None and s.dz is None and s.queue is None and s.backoff is None
    assert 0 < s.nextChangeAt - g['T'] <= 2 and 0 < s.fogRollAt - g['T'] <= 24
    g.play(0.1)
    assert g.cv.wh_env_RainIntensityOverride == -1


if __name__ == '__main__':
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith('test_'):
            try:
                fn()
                print('ok   ' + name)
            except AssertionError as e:
                failed += 1
                print('FAIL %s %s' % (name, e))
    sys.exit(failed and 1)
