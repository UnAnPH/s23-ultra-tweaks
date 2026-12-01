#!/usr/bin/env python3
"""Run the SystemUI hooks (hook.py, noticehook.py, wifihook.py) on the smali in fixtures/: a method of the
expected shape must come out as the stored .hooked.smali, and each shape a hook must not patch must be
refused with its reason. tools/check.py runs this; it needs only Python.
usage: test_hooks.py [--update]     (--update rewrites the .hooked.smali files from the hooks' output)"""
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__)); FIX = os.path.join(HERE, 'fixtures')
TYPE = 'Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;'

def read(name):
    with open(os.path.join(FIX, name), newline='') as f: return f.read()

def run(hook, text):
    """Run a hook on smali text: (exit status, what it printed, the smali afterwards)."""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, 'x.smali')
        with open(p, 'w', newline='') as f: f.write(text)
        r = subprocess.run([sys.executable, '-I', os.path.join(HERE, hook), p], capture_output=True, text=True)
        with open(p, newline='') as f: return r.returncode, r.stdout + r.stderr, f.read()

def sub(text, old, new, count=1):
    assert text.count(old) >= count, 'fixture no longer has: ' + old
    return text.replace(old, new, count)

WIFI, KSIC, NOTE = 'WifiRepositoryImpl', 'KeyguardSecIndicationController', 'ChargingNotification'
OLD_CALL = '    invoke-static {v0}, Lcom/android/systemui/statusbar/S23Watts;->add(Ljava/lang/CharSequence;)Ljava/lang/CharSequence;\n\n'
# (what it checks, hook, fixture, edit of the fixture or None, text the refusal must contain or None for success,
#  text the hooked smali must contain)
CASES = [
    ('a method of the expected shape', 'wifihook.py', WIFI, None, None, None),
    ('the 6E type lives in another register', 'wifihook.py', WIFI,
     lambda t: sub(sub(t, 'sget-object p1, ' + TYPE, 'sget-object v5, ' + TYPE, 3), 'move-object v7, p1', 'move-object v7, v5'),
     None, '    sget-object v5, %s->SEVENG:%s\n    goto :goto_5\n' % (TYPE, TYPE)),
    ('something sits between the guard and SIXGE', 'wifihook.py', WIFI,
     lambda t: sub(t, '    if-eqz v2, :cond_c\n', '    if-eqz v2, :cond_c\n\n    const/4 v8, 0x0\n'), 'not right under its if-eqz guard', None),
    ('SIXGE does not fall into the join', 'wifihook.py', WIFI,
     lambda t: sub(t, '    :goto_5\n', '    const/4 v8, 0x0\n\n    :goto_5\n'), 'does not fall straight into a label', None),
    ('no other branch uses the join', 'wifihook.py', WIFI,
     lambda t: sub(t, '    goto :goto_5\n', '    goto :goto_8\n', 2), 'no other branch sets p1', None),
    ('a register range crosses into the parameters', 'wifihook.py', WIFI,
     lambda t: sub(t, 'invoke-direct/range {v2 .. v10}', 'invoke-direct/range {v9 .. p1}'), 'register range runs from the locals', None),
    ('one more local leaves the 4-bit registers', 'wifihook.py', WIFI,
     lambda t: sub(t, '    .locals 11\n', '    .locals 14\n'), 'past the 4-bit registers', None),
    ('the method declares .registers', 'wifihook.py', WIFI,
     lambda t: sub(t, '    .locals 11\n', '    .registers 13\n'), 'no .locals line', None),
    ('p1 is overwritten before the guard', 'wifihook.py', WIFI,
     lambda t: sub(t, '    :cond_2\n', '    :cond_2\n    move-object p1, v5\n\n'), 'p1 is overwritten', None),
    ('already hooked', 'wifihook.py', WIFI + '.hooked', None, 'already hooked', None),

    ('the BATTERY call, after another event\'s call', 'hook.py', KSIC, None, None, None),
    ('hooked by v1.8.12-16 (S23Watts)', 'hook.py', KSIC,
     lambda t: sub(t, '    sget-object v6, ', OLD_CALL + '    sget-object v6, '), 'already hooked', None),
    ('already hooked', 'hook.py', KSIC + '.hooked', None, 'already hooked', None),
    ('no BATTERY call', 'hook.py', KSIC, lambda t: sub(t, '->BATTERY:', '->TRUST:'), 'not found in addInitialIndication', None),

    ('the notification text', 'noticehook.py', NOTE, None, None, None),
    ('hooked by v1.8.12-16 (S23Watts)', 'noticehook.py', NOTE,
     lambda t: sub(t, '    move-result-object v1\n', '    move-result-object v1\n\n' + OLD_CALL.rstrip('\n') + '\n'), 'already hooked', None),
    ('already hooked', 'noticehook.py', NOTE + '.hooked', None, 'already hooked', None),
]

def main():
    update = sys.argv[1:] == ['--update']; bad = []
    for what, hook, fixture, edit, refusal, must in CASES:
        src = read(fixture + '.smali'); text = edit(src) if edit else src
        rc, out, got = run(hook, text); label = '%s: %s' % (hook, what)
        if refusal is not None:
            if rc == 0: bad.append(label + ': the hook accepted it')
            elif refusal not in out: bad.append('%s: refused, but not with "%s":\n%s' % (label, refusal, out.strip()))
            elif got != text: bad.append(label + ': refused, but the file was changed')
            continue
        if rc != 0: bad.append('%s: the hook failed:\n%s' % (label, out.strip())); continue
        if must is not None:
            if must not in got: bad.append('%s: the hooked smali lacks:\n%s' % (label, must))
            continue
        want = os.path.join(FIX, fixture + '.hooked.smali')
        if update:
            with open(want, 'w', newline='') as f: f.write(got)
        elif not os.path.isfile(want) or read(fixture + '.hooked.smali') != got:
            bad.append('%s: the output differs from fixtures/%s.hooked.smali (--update rewrites it; review the diff)' % (label, fixture))
    if bad: sys.exit('FAIL: hook fixtures:\n  ' + '\n  '.join(bad))
    print('OK: %d hook fixture cases (tools/chargewatts/fixtures)' % len(CASES))

if __name__ == '__main__':
    main()
