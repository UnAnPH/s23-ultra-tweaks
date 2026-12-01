"""Insert the Wi-Fi 7 icon hook into WifiRepositoryImpl.toWifiNetworkModel() (smali, in place).

Samsung's SystemUI already maps WifiNetworkModel$WifiNetworkType.SEVENG to the Wi-Fi 7 status icon,
but toWifiNetworkModel() only ever produces 6E/6/5/NONE, so SEVENG is unreachable and an 802.11be
link shows the Wi-Fi 6 icon. Right before the branch that picks the 6E type, this reads the connected
network's Wi-Fi standard (the same mWifiInfo.getWifiStandard() / mSemFlags.wifiStandard the method
already uses) and, when S23Wifi7.isSeven() says it is Wi-Fi 7 (and the tweak is on), forces the type to
SEVENG and jumps to the join the other branches use. One scratch register is added via .locals.

The method's shape is checked first, and anything unexpected stops the build here instead of producing
smali that assembles but fails the phone's bytecode verifier (tools/chargewatts/fixtures has the cases):
the 6E guard sits right above the SIXGE assignment, that assignment falls straight into the join label,
another type branch sets the same register and jumps to that join, no register range runs across the new
scratch register, every register still fits a 4-bit operand, and p1 still holds the WifiEntry.

usage: wifihook.py WifiRepositoryImpl.smali"""
import re, sys

WIFIENTRY = 'Lcom/android/wifitrackerlib/WifiEntry;'
SEMFLAGS = 'Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;'
HELPER = 'Lcom/android/systemui/statusbar/S23Wifi7;'

p = sys.argv[1]; L = open(p).read().split('\n')
start = next(i for i, l in enumerate(L) if l.startswith('.method') and ' toWifiNetworkModel(' in l)
end = next(i for i in range(start, len(L)) if L[i].startswith('.end method'))
assert not any('S23W' in l for l in L[start:end]), 'already hooked'
code = lambda l: l.strip() and not l.strip().startswith('.line ')   # an instruction or a label

# non-static, one WifiEntry param -> p0 is this and p1 is the WifiEntry
assert ' static ' not in L[start] and ('(%s)' % WIFIENTRY) in L[start], 'unexpected method shape'

# the SIXGE assignment anchors the 6E branch: its enum type is the WifiNetworkType descriptor, and its
# register is the one that carries the picked type to the join
hits = [(i, m) for i in range(start, end)
        for m in [re.match(r'\s*sget-object ([vp]\d+), (L[\w/$]+;)->SIXGE:L[\w/$]+;\s*$', L[i])] if m]
assert len(hits) == 1, 'expected one SIXGE assignment, found %d' % len(hits)
si, dst, TYPE = hits[0][0], hits[0][1].group(1), hits[0][1].group(2)   # e.g. p1, Lcom/.../WifiNetworkModel$WifiNetworkType;

# the controlling branch: the if-eqz right above SIXGE; the block goes in before it
ins = next(i for i in range(si - 1, start, -1) if code(L[i]))
assert re.match(r'\s*if-eqz [vp]\d+, :\w+\s*$', L[ins]), 'SIXGE is not right under its if-eqz guard, but under: ' + L[ins].strip()
# the join the type branches converge on: the label SIXGE falls into (move-object ... goto :goto_8)
j = next(i for i in range(si + 1, end) if code(L[i]))
m = re.match(r'\s*:(\w+)\s*$', L[j])
assert m, 'SIXGE does not fall straight into a label (the join), but into: ' + L[j].strip()
join = m.group(1)
# and the other type branches reach it the way the block will: "sget-object <same register>, <type>; goto :join"
gotos = [i for i in range(start, end) if re.match(r'\s*goto(/16|/32)? :%s\s*$' % join, L[i])]
prev = [next(k for k in range(i - 1, start, -1) if code(L[k])) for i in gotos]
assert any(re.match(r'\s*sget-object %s, %s->\w+:%s\s*$' % (dst, re.escape(TYPE), re.escape(TYPE)), L[k]) for k in prev), \
    'no other branch sets %s to a %s and jumps to :%s' % (dst, TYPE, join)

# the method's own field accesses (reused verbatim, only the register changes)
assert any(('%s->mWifiInfo:Landroid/net/wifi/WifiInfo;' % WIFIENTRY) in l for l in L[start:end]), 'no mWifiInfo'
assert any(('%s->wifiStandard:I' % SEMFLAGS) in l for l in L[start:end]), 'no SemFlags.wifiStandard'
# p1 must still be the WifiEntry where the block reads it. The method's first branch (a MergedCarrierEntry)
# reuses p1 and returns, so look from that return on: nothing up to the guard may write p1.
READS = ('if-', 'invoke-', 'return', 'throw', 'iput', 'sput', 'aput', 'monitor-', 'check-cast', 'packed-switch',
         'sparse-switch', 'fill-array-data', 'filled-new-array')   # these only read their first register
r0 = next((i for i in range(start, ins) if re.match(r'\s*return-object ', L[i])), start)
for i in range(r0, ins):
    m = re.match(r'\s*([a-z][\w/-]*) p1\b', L[i])
    assert not (m and not m.group(1).startswith(READS)), 'p1 is overwritten before the 6E guard: ' + L[i].strip()

# add one scratch register: v<n>. this (p0) and the WifiEntry (p1) move up to v<n+1> and v<n+2>.
mi = [i for i in range(start, end) if re.match(r'\s*\.locals \d+\s*$', L[i])]
assert len(mi) == 1, 'no .locals line in the method (one declared with .registers is not handled)'
mi = mi[0]; n = int(L[mi].split()[1])
# most instructions address registers with 4 bits, and the method uses p0/p1 in such instructions
assert n + 2 <= 15, '.locals %d: one more local pushes p1 to v%d, past the 4-bit registers (v0-v15)' % (n, n + 2)
# a range like {v9 .. p1} counts on the locals and parameters being adjacent; the new local would land inside it
for i in range(start, end):
    m = re.search(r'/range \{([vp])\d+ \.\. ([vp])\d+\}', L[i])
    assert not (m and m.group(1) != m.group(2)), 'a register range runs from the locals into the parameters: ' + L[i].strip()
L[mi] = re.sub(r'\.locals \d+', '.locals %d' % (n + 1), L[mi]); t = 'v%d' % n

block = [
    '    iget-object %s, p1, %s->mWifiInfo:Landroid/net/wifi/WifiInfo;' % (t, WIFIENTRY),
    '    if-eqz %s, :s23_w7flags' % t,
    '    invoke-virtual {%s}, Landroid/net/wifi/WifiInfo;->getWifiStandard()I' % t,
    '    move-result %s' % t,
    '    goto :s23_w7have',
    '    :s23_w7flags',
    '    iget-object %s, p1, %s->mSemFlags:%s' % (t, WIFIENTRY, SEMFLAGS),
    '    iget %s, %s, %s->wifiStandard:I' % (t, t, SEMFLAGS),
    '    :s23_w7have',
    '    invoke-static {%s}, %s->isSeven(I)Z' % (t, HELPER),
    '    move-result %s' % t,
    '    if-eqz %s, :s23_w7no' % t,
    '    sget-object %s, %s->SEVENG:%s' % (dst, TYPE, TYPE),
    '    goto :%s' % join,
    '    :s23_w7no',
    '',
]
L[ins:ins] = block
open(p, 'w').write('\n'.join(L))
print('hooked toWifiNetworkModel at line %d, scratch %s, type register %s, join :%s' % (ins + 1, t, dst, join))
