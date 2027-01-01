"""Mods that slow the game's clock or speed up its time wheel, and mw_pace: the real director in LuaJIT against the fake game of
test_drizzle.py, with a clock that can run at any speed.

  python -I tests/test_clock.py [path of a moodyweather.lua]      needs lupa (pip install lupa)

1.2.1 fails all but the first two (docs/FINDINGS.md section 44).
"""
import os
import re
import statistics
import sys

from lupa import luajit21

HERE = os.path.dirname(os.path.abspath(__file__))
LUA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'src', 'director', 'moodyweather.lua')
with open(os.path.join(HERE, 'test_drizzle.py'), encoding='utf-8') as f:
    FAKE = re.search(r"FAKE = r'''(.*?)'''", f.read(), re.S).group(1)
CLOCK = r'''
RATIO, NOW = 15, 0                 -- game seconds per real second, real seconds
Calendar.GetWorldTimeRatio = function() return RATIO end
os.clock = function() return NOW end
changes, last, skies, late = 0, nil, {}, 0
function play(seconds)             -- one tick of the director every 5 s, as in the game
	local s = MoodyWeather.s
	for _ = 1, math.floor(seconds / 5 + 0.5) do
		NOW = NOW + 5
		step(5 / 3600 * RATIO)
		sky_now()
		if s.profile ~= last then changes, last = changes + 1, s.profile end
		if s.profile then
			skies[s.group] = (skies[s.group] or 0) + 5
			if T >= s.blendEndsAt + 0.01 and (sky.to ~= s.profile or (T < sky.t1 and sky.from ~= sky.to)) then late = late + 1 end
		end
	end
end
function reset() changes, skies, late, cuts = 0, {}, 0, 0 end
function wheel(hours, ratio)       -- sleeping or waiting: the clock runs up and goes back
	local r = RATIO
	RATIO = ratio
	play(math.max(5, hours * 3600 / ratio))
	RATIO = r
	play(15)
end
'''


def new(ratio=15, seed=1, saved=None, warm=True):
    rt = luajit21.LuaRuntime()
    rt.execute(FAKE)
    with open(LUA, encoding='utf-8') as f:
        rt.execute(f.read())
    rt.execute(CLOCK)
    rt.execute('math.randomseed(%d)' % seed)
    g = rt.globals()
    for k, v in (saved or {}).items():
        g['globals'][k] = v
    if warm:
        g.load()
        g.play(3 * 3600)                                # the director knows its weather by now
        g.RATIO = ratio
        g.play(60)
    return g


def log(g, text, since=0):
    return [l for i, l in g.logs.items() if i > since and text in l]


def saved(g):
    return {k: v for k, v in g['globals'].items()}


def test_a_quest_jump_still_backs_off():
    for ratio in (15, 1):
        g = new(ratio)
        g['T'] += 15                                    # a cutscene, the clock itself does not run faster
        g.play(5)
        assert g.MoodyWeather.s.profile is None and log(g, 'back off'), ratio
    g = new()
    g.wheel(8, 108)
    g.RATIO = 108                                       # a jump right after a sleep: the wheel explains 0.15 h of it, not 15
    g.play(5)
    g.RATIO = 15
    g['T'] += 15
    g.play(5)
    assert g.MoodyWeather.s.profile is None and log(g, 'back off')


def test_the_game_s_own_wheel():
    g = new()
    g.wheel(8, 108)
    assert not log(g, 'back off')


def test_a_fast_wheel_is_no_quest():
    for ratio in (1, 5, 15):
        for speed in (600, 750, 1500, 3000, 6000):
            g = new(ratio)
            for _ in range(5):
                g.wheel(8, speed)
            assert not log(g, 'back off'), 'clock %d, wheel %d: %s' % (ratio, speed, log(g, 'back off')[0])
            assert g.MoodyWeather.s.profile, (ratio, speed)


def test_a_late_tick_and_a_pause_menu():
    g = new(1)
    g.RATIO = 1500
    g.NOW += 6                                          # the game streams, the tick comes 6 s late
    g['T'] += 6 / 3600 * 1500
    g.play(5)
    assert not log(g, 'back off')
    g = new()
    g.NOW += 7200                                       # two hours in the pause menu explain no jump
    g['T'] += 15
    g.play(5)
    assert log(g, 'back off')


def test_the_wait_after_a_quest_is_real_time():
    for ratio in (15, 5, 1):
        waits = []
        for seed in range(30):
            g = new(ratio, seed)
            g['T'] += 15
            g.play(5)
            waits.append((g.MoodyWeather.s.nextChangeAt - g['T']) * 60 / ratio)      # real minutes
        assert 7.5 < min(waits) and max(waits) < 16.5, '%s: %.0f to %.0f min' % (ratio, min(waits), max(waits))


def per_hour(ratio, pace, hours=60):
    n, skies = [], {}
    for seed in range(12):
        g = new(ratio, seed)
        if pace:
            g.run('mw_pace', pace)
        g.play(1800)
        g.reset()
        g.play(hours * 3600)
        n.append(g.changes / hours)
        assert g.cuts == 0, '%d hard cuts' % g.cuts
        assert g.late <= 1, '%d ticks under another sky than planned' % g.late
        for k, v in g.skies.items():
            skies[k] = skies.get(k, 0) + v
    total = sum(skies.values())
    return statistics.mean(n), {k: v / total for k, v in skies.items()}


def test_pace_auto_is_the_game_s_own_pace():
    game, sky = per_hour(15, None)
    for ratio in (1, 5):
        slow, _ = per_hour(ratio, None)
        auto, sky2 = per_hour(ratio, 'auto')
        assert slow < game * ratio / 15 * 1.5, 'off: %.2f changes an hour at %d, %.2f in the game' % (slow, ratio, game)
        assert 0.8 < auto / game < 1.25, 'auto: %.2f changes an hour at %d, %.2f in the game' % (auto, ratio, game)
        for k in ('clear', 'fair', 'cloudy', 'overcast', 'showers', 'storm'):
            assert sky2.get(k, 0) > sky[k] * 0.4, '%s: %.3f, in the game %.3f' % (k, sky2.get(k, 0), sky[k])


def test_pace_by_hand():
    slow, _ = per_hour(1, None, 100)
    three, _ = per_hour(1, '3', 100)
    assert 2.2 < three / slow < 4, three / slow


def test_auto_at_the_game_s_clock_changes_nothing():
    g = new()
    at = g.MoodyWeather.s.nextChangeAt
    g.run('mw_pace', 'auto')
    g.wheel(1, 108)
    assert g.MoodyWeather.s.pace == 1 and (g.MoodyWeather.s.nextChangeAt == at or g['T'] > at)


def test_the_change_takes_hold_at_once():
    g = new(1)
    s = g.MoodyWeather.s
    s.nextChangeAt, s.regimeEndsAt = g['T'] + 3, g['T'] + 30
    s.blendEndsAt = s.busyUntil = g['T']
    g.run('mw_pace', 'auto')
    assert abs(s.nextChangeAt - g['T'] - 0.2) < 1e-6 and abs(s.regimeEndsAt - g['T'] - 2) < 1e-6
    g.run('mw_pace', 'off')
    assert abs(s.nextChangeAt - g['T'] - 3) < 1e-6 and abs(s.regimeEndsAt - g['T'] - 30) < 1e-6


def test_mist_keeps_its_clock_time():
    g = new(1)
    s = g.MoodyWeather.s
    g['T'] = 200 * 24 + 2
    s.lastTick = g['T']
    s.fogRollAt = g['T'] + 48
    g.run('mw_set', 'foggy_drizzly_B 0')
    g.run('mw_pace', 'auto')
    assert 4.4 < s.nextChangeAt % 24 < 5.1, s.nextChangeAt % 24


def test_the_save_keeps_the_pace():
    g = new(1)
    g.run('mw_pace', 'auto')
    g.play(600)
    while g.MoodyWeather.s.nextChangeAt - g['T'] < 0.15:    # no change while the loaded game is looked at
        g.play(5)
    at, t, sv = g.MoodyWeather.s.nextChangeAt, g['T'], saved(g)
    assert sv['mw_pace'] == -1 and sv['mw_pacef'] == 15
    h = new(saved=sv, warm=False)                       # the game was closed; the time mod sets its rate a moment after the load
    h['T'] = t
    h.load()
    h.play(5)
    h.RATIO = 1
    h.play(20)
    assert h.MoodyWeather.s.pace == 15 and abs(h.MoodyWeather.s.nextChangeAt - at) < 1e-3, h.MoodyWeather.s.nextChangeAt - at
    assert not log(h, 'pace x')


def test_a_typed_pace_outlives_an_older_save():
    g = new(1)
    older = saved(g)
    g.run('mw_pace', 'auto')
    for k in list(g['globals'].keys()):
        g['globals'][k] = older.get(k)
    g.load()
    g.play(15)
    assert g.MoodyWeather.s.pace == 15
    h = new(1, saved=dict(older), warm=False)           # a new start of the game with the older save: off
    h['T'] = g['T']
    h.load()
    h.play(15)
    assert h.MoodyWeather.s.pace == 1


def test_no_drizzle_in_the_sun_at_a_fast_pace():
    for seed in range(3):
        g, wet = new(1, seed), 0
        g.run('mw_pace', 'auto')
        for _ in range(60 * 60 * 2):                    # 120 real hours, looked at every minute
            g.play(60)
            if g.cv.wh_env_RainIntensityOverride > 0:
                wet += 1
                s, now = g.sky, g['T']
                shown = s['to'] if now >= s['t1'] else s['from']
                assert not (6 < now % 24 < 20.4 and shown.startswith('cloudy_no_rain') and now >= s['t1']), (seed, shown, now % 24)
        assert wet, 'no drizzle at all'


def test_words():
    g = new(1)
    n = len(g.logs)
    g.run('mw_pace')
    assert log(g, 'mw_pace auto', n) and g.MoodyWeather.s.pace == 1
    for word, want in (('auto', 15), ('off', 1), ('4', 4), ('99', 15), ('0', 1), ('1', 1), ('0.5', 1), ('2.5', 2.5)):
        g.run('mw_pace', word)
        assert abs(g.MoodyWeather.s.pace - want) < 1e-6, (word, g.MoodyWeather.s.pace)
    g.run('mw_pace', 'nonsense')
    assert abs(g.MoodyWeather.s.pace - 2.5) < 1e-6
    n = len(g.logs)
    g.run('mw_status')
    assert log(g, 'clock x1 (game x15), pace fixed = x2.5', n)
    assert all(len(l) <= 80 for l in g.logs.values()), [l for l in g.logs.values() if len(l) > 80][:2]


if __name__ == '__main__':
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith('test_'):
            try:
                fn()
                print('ok   ' + name)
            except Exception as e:                      # 1.2.1 does not know mw_pace at all
                failed += 1
                print('FAIL %s %s %s' % (name, type(e).__name__, str(e).splitlines()[0] if str(e) else ''))
    sys.exit(failed and 1)
