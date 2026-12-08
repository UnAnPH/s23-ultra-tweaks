#!/usr/bin/env python3
"""Consistency and syntax checks for s23-ultra-tweaks. module/build.sh and tools/release.sh run this.
  tools/check.py             every check that needs no network
  tools/check.py --release   also compare PAYLOADS (device/tweaks.sh) with the files on the payloads release,
                             by name and SHA-256, in one read-only `gh api` call; and the top CHANGELOG section
                             and README bullet must be for module.prop's version (without --release they may
                             be for a later one: the next release's notes)
It runs every check and lists all that failed; the exit status is 1 if any did."""
import ast
import json
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP_DIRS = {".git", "out", "__pycache__", "node_modules"}
# Phone-side scripts run under Android's mksh: POSIX sh only. So do scripts with an sh shebang.
PHONE_SH = re.compile(r"^(device/.*|module/(?!build\.sh$)[^/]*)\.sh$")
# What .gitattributes must keep LF, and what the CR check covers.
LF_SUFFIXES = (".sh", ".patch", ".prop", ".py")
HEX32 = re.compile(r"^[0-9a-f]{32}$")
HEX64 = re.compile(r"^[0-9a-f]{64}$")


def read(rel_path):
    with open(os.path.join(ROOT, rel_path), "rb") as f:
        return f.read().decode("utf-8")


def exists(rel_path):
    return os.path.isfile(os.path.join(ROOT, rel_path))


def files(suffixes):
    """Repo-relative paths of the files ending in one of the suffixes (not under .git, out, ...)."""
    found = []
    for base, dirs, names in os.walk(ROOT):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for n in sorted(names):
            if n.endswith(suffixes):
                found.append(os.path.relpath(os.path.join(base, n), ROOT).replace(os.sep, "/"))
    return found


def table(src, name):
    """The rows of a NAME="..." table in a shell script, each split into fields."""
    m = re.search(r'^%s="(.*?)"' % name, src, re.M | re.S)
    assert m, f"no {name} table in device/tweaks.sh"
    return [l.split() for l in m.group(1).split("\n") if l.strip()]


def version_tuple(v):
    return tuple(int(x) for x in v[1:].split("."))


def version_code(v):
    x, y, z = version_tuple(v)
    return x * 1000 + y * 100 + z


def check_line_endings():
    """A CR in a script or patch breaks it on the phone: the shell and the patch loops read them byte for byte."""
    bad = []
    for rel in files(LF_SUFFIXES):
        with open(os.path.join(ROOT, rel), "rb") as f:
            if b"\r" in f.read():
                bad.append(rel)
    assert not bad, f"CR (Windows line endings) in: {', '.join(bad)}"
    want = [f"*{s} text eol=lf" for s in LF_SUFFIXES]
    have = read(".gitattributes").splitlines() if exists(".gitattributes") else []
    missing = [w for w in want if w not in have]
    assert not missing, f".gitattributes lacks the line(s): {'; '.join(missing)} (one pattern per line)"
    print(f"OK: no CR in the {', '.join('*' + s for s in LF_SUFFIXES)} files, and .gitattributes keeps them LF")


def check_shell_syntax():
    """bash -n for every script; the phone-side and sh-shebang ones must also parse as POSIX sh (sh -n, dash -n)."""
    scripts = files((".sh",))
    posix = []
    for rel in scripts:
        first = read(rel).split("\n", 1)[0]
        if PHONE_SH.match(rel) or re.match(r"#!\s*(/system)?/bin/sh\b", first):
            posix.append(rel)
    ran = []
    for tool, which in (("bash", scripts), ("sh", posix), ("dash", posix)):
        if not shutil.which(tool):
            print(f"WARN: {tool} not found; skipping its syntax check")
            continue
        for rel in which:
            r = subprocess.run([tool, "-n", os.path.join(ROOT, rel)], capture_output=True)
            assert r.returncode == 0, f"{tool} -n failed for {rel}: {r.stderr.decode('utf-8', 'replace').strip()}"
        ran.append(f"{tool} -n on {len(which)}")
    print(f"OK: shell syntax: {', '.join(ran)} scripts (sh and dash: the phone-side and #!/bin/sh ones)")


def check_python_syntax():
    py_files = files((".py",))
    for rel in py_files:
        try:
            ast.parse(read(rel), filename=rel)
        except SyntaxError as e:
            raise AssertionError(f"Python syntax error in {rel}, line {e.lineno}: {e.msg}")
    print(f"OK: AST parse passed for {len(py_files)} Python files")


def case_labels(src, func):
    """The labels of the `case $1 in` at the top level of a shell function in tweaks.sh."""
    m = re.search(r"^%s\(\) \{\n(.*?)^\}" % re.escape(func), src, re.M | re.S)
    assert m, f"no {func}() in device/tweaks.sh"
    lines = m.group(1).split("\n")
    start = next((i for i, l in enumerate(lines) if re.match(r'\s*case "?\$1"? in\s*$', l)), None)
    assert start is not None, f"no `case $1 in` in {func}()"
    depth = len(lines[start]) - len(lines[start].lstrip())
    labels, indent = [], None
    for l in lines[start + 1:]:
        if re.match(r"\s{%d}esac\b" % depth, l):
            break
        m = re.match(r"^(\s+)([A-Za-z0-9_|*]+)\)", l)
        if m and (indent is None or m.group(1) == indent):
            indent = m.group(1)
            labels += m.group(2).split("|")
    return labels


def install_tweaks(inst_src):
    """install.sh's tweaks in menu order, as (id, cat, gate, optin, text). The records sit between the lines
    "# >>> TWEAKS" and "# <<< TWEAKS", one "id|cat|gate|optin|text" per line; an older install.sh has five
    positional arrays instead (gate and optin come back as None)."""
    m = re.search(r"^[ \t]*# >>> TWEAKS[ \t]*\n(.*?)^[ \t]*# <<< TWEAKS[ \t]*$", inst_src, re.M | re.S)
    if m:
        recs = []
        literal_gates = re.search(r"\bcan_[a-z0-9_]+=", inst_src)    # the gates are plain can_<gate> variables
        for line in m.group(1).split("\n"):
            # the records may sit in a here-document or open a quoted string (NAME="first record)
            f = re.sub(r"^[A-Za-z_][A-Za-z0-9_]*=[\"']", "", line.strip()).split("|")
            if not re.fullmatch(r"[a-z0-9]+", f[0]) or len(f) == 1:
                continue    # not a record: a blank line, a comment, or the shell around the block
            assert len(f) == 5, f'install.sh: a TWEAKS record needs 5 "|"-separated fields (id|cat|gate|optin|text): {line.strip()[:80]!r}'
            tid, cat, gate, optin, text = f
            assert re.fullmatch(r"[A-F]", cat), f"install.sh: {tid}: category {cat!r} is not A-F"
            assert gate == "-" or re.fullmatch(r"[a-z0-9_]+", gate), f"install.sh: {tid}: bad gate {gate!r}"
            assert gate == "-" or not literal_gates or re.search(r"\bcan_%s\b" % gate, inst_src), f"install.sh: {tid}: gate {gate!r} has no can_{gate} variable"
            assert optin in ("0", "1"), f"install.sh: {tid}: optin {optin!r} is not 0 or 1"
            assert text.strip(), f"install.sh: {tid}: no description"
            recs.append((tid, cat, gate, optin, text))
        assert recs, "install.sh: no records between # >>> TWEAKS and # <<< TWEAKS"
        return recs
    m = re.search(r"(^ids=\(.*?^why=\([^\n]*\))", inst_src, re.M | re.S)
    assert m, "Could not locate the tweak records (# >>> TWEAKS) or arrays in install.sh"
    arr_src = m.group(1)
    gates = sorted(set(re.findall(r"\$(?:can|why)_(\w+)", arr_src)))
    probe_sh = (
        " ".join(f"can_{g}=1 why_{g}=''" for g in gates) + "\n"
        f"{arr_src}\n"
        'echo "LEN:${#ids[@]}:${#cat[@]}:${#desc[@]}:${#avail[@]}:${#why[@]}"\n'
        'printf "%s\\n" "${ids[*]}" "${cat[*]}"; printf "%s\\n" "${desc[@]}"\n'
    )
    assert shutil.which("bash"), "bash not found (needed to read install.sh's tweak arrays)"
    r = subprocess.run(["bash", "-s"], input=probe_sh.encode("utf-8"), capture_output=True)
    assert r.returncode == 0, r.stderr.decode("utf-8", "replace")
    out_lines = r.stdout.decode("utf-8").rstrip("\n").split("\n")
    lens = [int(x) for x in out_lines[0].split(":")[1:]]
    assert len(set(lens)) == 1, f"install.sh arrays have different lengths (ids, cat, desc, avail, why): {lens}"
    ids, cats, descs = out_lines[1].split(), out_lines[2].split(), out_lines[3:]
    return [(i, c, None, None, d) for i, c, d in zip(ids, cats, descs)]


_install = []    # install.sh's tweaks, or the error from reading them: read once, reported once


def repo_install_tweaks():
    """install_tweaks() of the repo's install.sh. If the first call failed (and was reported), later ones get None."""
    if _install:
        return _install[0]
    _install.append(None)
    _install[0] = install_tweaks(read("install.sh"))
    return _install[0]


def check_tweak_parity():
    tw_src = read("device/tweaks.sh")
    tweak_ids = re.search(r'^TWEAK_IDS="([^"]+)"', tw_src, re.M).group(1).split()
    stays = re.search(r'^STAYS_TILL_REBOOT="([^"]+)"', tw_src, re.M).group(1).split()
    assert len(tweak_ids) == len(set(tweak_ids)), "Duplicate IDs in tweaks.sh TWEAK_IDS"
    s_tw = set(tweak_ids)

    bad_stays = set(stays) - s_tw
    assert not bad_stays, f"STAYS_TILL_REBOOT has unknown IDs: {sorted(bad_stays)}"

    # is_on decides what status, the module page and the "on:" line report: a tweak without a label there
    # reads "not on" for ever, and a label that isn't a tweak is dead code
    on = [l for l in case_labels(tw_src, "is_on") if l != "*"]
    assert len(on) == len(set(on)), f"is_on() has a label twice: {sorted(x for x in set(on) if on.count(x) > 1)}"
    assert set(on) == s_tw, f"is_on() labels differ from TWEAK_IDS: missing={sorted(s_tw - set(on))}, extra={sorted(set(on) - s_tw)}"
    why = set(case_labels(tw_src, "why_not")) - {"*"}
    assert why <= s_tw, f"why_not() has labels that aren't tweaks: {sorted(why - s_tw)}"

    where = ["tweaks.sh TWEAK_IDS", "is_on()", "why_not()", "STAYS_TILL_REBOOT"]
    if exists("install.sh"):
        inst_ids = [r[0] for r in repo_install_tweaks()]
        assert len(inst_ids) == len(set(inst_ids)), "Duplicate IDs in install.sh"
        assert set(inst_ids) == s_tw, f"install.sh tweaks differ from TWEAK_IDS: missing={sorted(s_tw - set(inst_ids))}, extra={sorted(set(inst_ids) - s_tw)}"
        where.append("install.sh")

    html_src = read("module/webroot/index.html")
    t_block = re.search(r"const TWEAKS = \[(.*?)\];", html_src, re.S).group(1)
    web_ids = re.findall(r'\{\s*id:\s*"([^"]+)"', t_block)
    assert len(web_ids) == len(set(web_ids)), "Duplicate IDs in index.html TWEAKS"
    s_wb = set(web_ids)
    assert s_tw == s_wb, f"index.html TWEAKS differ from TWEAK_IDS: {sorted(s_tw ^ s_wb)}"

    b_block = re.search(r"const BUNDLES = \[(.*?)\];", html_src, re.S).group(1)
    bundle_ids = re.findall(r'ids:\s*\[([^\]]+)\]', b_block)
    for grp in bundle_ids:
        for bid in re.findall(r'"([^"]+)"', grp):
            assert bid in s_wb, f"Bundle ID {bid!r} not in TWEAKS"

    p_block = re.search(r"function probeJson\(\) \{(.*?)\n  \}", html_src, re.S).group(1)
    mock_ids = set(re.findall(r'tw\("([^"]+)"', p_block))
    assert mock_ids == s_wb, (
        f"Mock probeJson() ID mismatch: missing={sorted(s_wb - mock_ids)}, extra={sorted(mock_ids - s_wb)}"
    )
    print(f"OK: {len(tweak_ids)} tweak IDs match across {', '.join(where)}, and index.html TWEAKS/BUNDLES/mock")


def check_tables():
    """The firmware tables: PAYLOADS against the per-file tables it is keyed by, and install.sh's copies."""
    tw = read("device/tweaks.sh")
    tweak_ids = set(re.search(r'^TWEAK_IDS="([^"]+)"', tw, re.M).group(1).split())
    payloads, hks, cw = table(tw, "PAYLOADS"), table(tw, "HIDEKSU_JARS"), table(tw, "CW_ROWS")
    for r in hks:
        assert len(r) >= 3 and HEX32.match(r[0]) and HEX32.match(r[1]), f"HIDEKSU_JARS row isn't <stock md5> <patched md5> <where from>: {' '.join(r)}"
    for r in cw:
        assert len(r) == 5 and r[0] in ("systemui", "aod") and HEX32.match(r[1]) and HEX32.match(r[2]) and r[3].isdigit(), \
            f"CW_ROWS row isn't <systemui|aod> <stock md5> <patched md5> <bytes kept> <where from>: {' '.join(r)}"
    keyed = {"hideksu": {r[0] for r in hks}, "chargewatts": {r[1] for r in cw if r[0] == "systemui"}}
    names, keys = set(), []
    for r in payloads:
        assert len(r) == 3 and HEX64.match(r[2]), f"PAYLOADS line isn't <tweak[:md5]> <file> <sha256>: {' '.join(r)}"
        tweak, _, md5 = r[0].partition(":")
        assert tweak in tweak_ids, f"PAYLOADS: {r[0]} is not a tweak"
        assert r[1] not in names, f"PAYLOADS lists {r[1]} twice"
        names.add(r[1])
        if tweak in keyed:
            assert md5 in keyed[tweak], f"PAYLOADS: {r[0]} ({r[1]}) has no row with that stock md5 in {'HIDEKSU_JARS' if tweak == 'hideksu' else 'CW_ROWS'}"
        else:
            assert not md5, f"PAYLOADS: {r[0]}: only {', '.join(sorted(keyed))} are keyed by an md5"
        # payload_fetch walks the keys with uniq, so one key's lines must sit together
        assert r[0] not in keys[:-1], f"PAYLOADS: the lines of {r[0]} are not next to each other"
        if not keys or keys[-1] != r[0]:
            keys.append(r[0])
    for tweak, md5s in keyed.items():
        lost = sorted(m for m in md5s if f"{tweak}:{m}" not in keys)
        assert not lost, f"PAYLOADS has no {tweak} line for the stock md5(s) {', '.join(lost)}"
    done = [f"{len(payloads)} PAYLOADS lines against HIDEKSU_JARS and CW_ROWS"]

    if exists("install.sh"):
        inst = read("install.sh")
        same = []

        def copy_of(what, mine, theirs):
            assert mine == theirs, f"install.sh's {what} differs from device/tweaks.sh: {mine} != {theirs}"
            same.append(what)

        m = re.search(r"\bAIRDROP_KBASE=([^\s;\"']+)", inst)
        if m:
            copy_of("AIRDROP_KBASE", m.group(1), re.search(r"^AIRDROP_KBASE=(\S+)", tw, re.M).group(1))
        m = re.search(r'\bAIRDROP_FW="([^"]*)"', inst)
        if m:
            copy_of("AIRDROP_FW", m.group(1).split(), re.search(r'^AIRDROP_FW="([^"]*)"', tw, re.M).group(1).split())
        m = re.search(r'"\$\{gms:-0\}" -ge (\d+)', inst)
        if m:
            copy_of("Play services minimum", m.group(1), re.search(r"^GMS_MIN=(\d+)", tw, re.M).group(1))
        m = re.search(r'\bHKS_MD5="([^"]*)"', inst)
        if m:
            # like CW_MD5, it also keeps older patched copies, which stay bound while a phone updates
            lost = sorted({x for r in hks for x in r[:2]} - set(m.group(1).split()))
            assert not lost, f"install.sh's HKS_MD5 lacks the services.jar md5(s) in HIDEKSU_JARS: {', '.join(lost)}"
            same.append("HKS_MD5")
        m = re.search(r'\bCW_MD5="([^"]*)"', inst)
        if m:   # it also keeps older patched copies, which stay bound while a phone updates
            lost = sorted({x for r in cw if r[0] == "systemui" for x in r[1:3]} - set(m.group(1).split()))
            assert not lost, f"install.sh's CW_MD5 lacks the SystemUI md5(s) in CW_ROWS: {', '.join(lost)}"
            same.append("CW_MD5")
        m = re.search(r'can_ct=1;[^\n]*?case "\$build" in ([A-Z0-9|]+)\)', inst)
        if m:
            copy_of("colortone builds", sorted(m.group(1).split("|")), sorted(r[0] for r in table(tw, "SETTINGS_EAD")))
        if same:
            done.append(f"install.sh's {', '.join(same)} against tweaks.sh")
    print(f"OK: tables agree ({'; '.join(done)})")


def git(*args):
    """Output of a git command in the repo, or None without git or outside a checkout."""
    if not shutil.which("git"):
        return None
    r = subprocess.run(["git", "-C", ROOT, *args], capture_output=True)
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def last_release_tag():
    """(tag, its versionCode) of the newest vX.Y.Z release this checkout is built on, or None."""
    tags = git("tag", "--merged", "HEAD", "--list", "v*")
    tags = [t for t in (tags or "").split() if re.fullmatch(r"v\d+\.\d+\.\d+", t)]
    if not tags:
        return None
    tag = max(tags, key=version_tuple)
    m = re.search(r"^versionCode=(\d+)", git("show", f"{tag}:module/module.prop") or "", re.M)
    return (tag, int(m.group(1))) if m else None


def check_versions(release=False):
    """One version in five places (and the module's versionCode in two), so a release can't ship half bumped.
    Outside --release, CHANGELOG.md and README.md may name a later version instead: the next release's notes,
    which tools/release.sh wants written and committed before it sets the version fields."""
    prop = dict(l.split("=", 1) for l in read("module/module.prop").splitlines() if "=" in l)
    v = prop.get("version", "")
    cm = re.fullmatch(r"(v\d+\.\d+\.\d+)(?:-custom\.(\d+))?", v)
    assert cm, f"module/module.prop: version={v!r} is not vX.Y.Z or vX.Y.Z-custom.N"
    base_v, custom_n = cm.group(1), int(cm.group(2)) if cm.group(2) else None
    upd = json.loads(read("module/update.json"))
    places = {"module/update.json": upd.get("version")}
    notes = ("CHANGELOG.md (its first heading)", 'README.md (the first "What\'s new" bullet)')
    m = re.search(r"^## (v\S+)", read("CHANGELOG.md"), re.M)
    places[notes[0]] = m.group(1) if m else None
    m = re.search(r"^- \*\*(v[^*]+)\*\*", read("README.md"), re.M)
    places[notes[1]] = m.group(1) if m else None
    if exists("install.sh"):
        m = re.search(r"^\s*VERSION=(\S+)", read("install.sh"), re.M)
        if m:
            places["install.sh (VERSION=)"] = m.group(1)
    ahead = {}
    if not release:
        ahead = {k: places[k] for k in notes
                 if re.fullmatch(r"v\d+\.\d+\.\d+", places[k] or "") and version_tuple(places[k]) > version_tuple(base_v)}
    off = [f"{k} has {val}" for k, val in places.items()
           if val != (v if k == "module/update.json" else base_v) and k not in ahead]
    assert not off, f"module/module.prop is {v}, but {'; '.join(off)}"
    assert len(set(ahead.values())) < 2, f"the next release's notes name two versions: {'; '.join(f'{k} has {val}' for k, val in ahead.items())}"
    want_zip = f"/releases/download/{v}/s23-ultra-tweaks-{v}.zip"
    assert str(upd.get("zipUrl", "")).endswith(want_zip), f"module/update.json: zipUrl doesn't end in {want_zip}"

    code = prop.get("versionCode", "")
    assert code.isdigit(), f"module/module.prop: versionCode={code!r} is not a number"
    code = int(code)
    assert upd.get("versionCode") == code, f"versionCode: module.prop has {code}, update.json has {upd.get('versionCode')!r}"
    want_code = version_code(base_v) * 100 + custom_n if custom_n is not None else version_code(v)
    assert code == want_code, f"versionCode {code} is not {want_code} for {v}"
    last = last_release_tag()
    if last is None:
        vs = "no git tags to compare the versionCode with"
    else:
        assert code >= last[1], f"versionCode {code} is below the last release's ({last[0]}: {last[1]}); phones would not see the update"
        vs = f"versionCode {code} >= {last[0]}'s {last[1]}"
    nxt = f" ({' and '.join(k.split()[0] for k in ahead)} already at {next(iter(ahead.values()))}, the next release's notes)" if ahead else ""
    print(f"OK: version {v} in module.prop and {len(places) - len(ahead)} other places{nxt}; {vs}")


def check_release_versions():
    """check_versions for --release: the notes at the top of CHANGELOG.md and README.md must be this version's."""
    check_versions(release=True)


def check_readme_numbers():
    """The guide (docs/GUIDE.md) numbers each tweak; the number is its place in install.sh's menu ("pick it by number")."""
    if not exists("install.sh"):
        print("OK: no install.sh, so guide item numbers aren't checked")
        return
    tweaks = repo_install_tweaks()
    if tweaks is None:
        print("SKIP: docs/GUIDE.md item numbers (install.sh's tweak list can't be read: the failure above)")
        return
    order = {tid: i + 1 for i, (tid, *_rest) in enumerate(tweaks)}
    seen, off = {}, []
    for line in read("docs/GUIDE.md").splitlines():
        m = re.match(r"^- .*?\*\*(\d+) · ", line)
        ids = [t for t in re.findall(r"· `([a-z0-9]+)`", line) if t in order]
        if not m or not ids:
            continue
        num, tid = int(m.group(1)), ids[-1]
        assert tid not in seen, f"docs/GUIDE.md numbers {tid} twice"
        seen[tid] = num
        if num != order[tid]:
            off.append(f"{tid} {num} (menu {order[tid]})")
    if not seen:
        print("OK: docs/GUIDE.md has no numbered tweaks to check")
        return
    lost = sorted(set(order) - set(seen))
    assert not lost, f"docs/GUIDE.md numbers its tweaks but has none for: {', '.join(lost)}"
    assert not off, f"docs/GUIDE.md numbers {len(off)} of its {len(seen)} tweaks differently from install.sh's menu: {', '.join(off)}"
    print(f"OK: docs/GUIDE.md numbers its {len(seen)} tweaks as install.sh's menu does")


def check_hook_fixtures():
    """The SystemUI hooks against their smali fixtures (tools/chargewatts/test_hooks.py)."""
    r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools", "chargewatts", "test_hooks.py")], capture_output=True)
    out = (r.stdout + r.stderr).decode("utf-8", "replace").strip()
    assert r.returncode == 0, out[6:] if out.startswith("FAIL: ") else out
    print(out)


def check_release_assets():
    """Every PAYLOADS file must be on the payloads release with the pinned SHA-256: phones download exactly
    these, and until now only they verified them."""
    tw = read("device/tweaks.sh")
    url = re.search(r"^PAYLOAD_URL=(\S+)", tw, re.M).group(1)
    m = re.fullmatch(r"https://github\.com/([^/]+/[^/]+)/releases/download/([^/]+)", url)
    assert m, f"PAYLOAD_URL isn't a GitHub release download URL: {url}"
    repo, tag = m.groups()
    assert shutil.which("gh"), "gh (the GitHub CLI) not found; it reads the payloads release's file list"
    r = subprocess.run(["gh", "api", f"repos/{repo}/releases/tags/{tag}"], capture_output=True)
    assert r.returncode == 0, f"gh api couldn't read the {tag} release of {repo}: {r.stderr.decode('utf-8', 'replace').strip()}"
    rel = json.loads(r.stdout)
    assets = {a["name"]: a for a in rel.get("assets", [])}
    bad = []
    if not rel.get("prerelease"):
        bad.append(f"the {tag} release is not marked pre-release, so it can become Latest (the README links to the latest release for the module zip)")
    for key, name, sha in table(tw, "PAYLOADS"):
        a = assets.get(name)
        if a is None:
            bad.append(f"{name} ({key}) is not on the release: upload it")
        elif a.get("state") != "uploaded":
            bad.append(f"{name} ({key}) is on the release but its upload didn't finish (state {a.get('state')!r})")
        elif not a.get("digest"):
            bad.append(f"{name} ({key}): GitHub has no digest for it, so it can't be checked; upload it again")
        elif a["digest"].split(":", 1)[-1] != sha:
            bad.append(f"{name} ({key}): PAYLOADS pins SHA-256 {sha}, the release has {a['digest'].split(':', 1)[-1]}")
    if any(b.endswith("upload it") for b in bad):
        bad.append(f"(to upload: gh release upload {tag} <file> --repo {repo})")
    assert not bad, f"payloads release {tag} of {repo}:\n  " + "\n  ".join(bad)
    print(f"OK: all {len(table(tw, 'PAYLOADS'))} PAYLOADS files are on the {tag} release with the pinned SHA-256")


def main(argv):
    release = argv == ["--release"]
    if argv and not release:
        sys.exit(__doc__)
    checks = [check_line_endings, check_shell_syntax, check_python_syntax, check_tweak_parity, check_tables,
              check_release_versions if release else check_versions, check_readme_numbers, check_hook_fixtures]
    if release:
        checks.append(check_release_assets)
    failed = 0
    for check in checks:
        try:
            check()
        except AssertionError as e:
            failed += 1
            print(f"FAIL: {e}", file=sys.stderr)
        except Exception as e:    # a file a check reads is missing or not in the shape it expects
            failed += 1
            print(f"FAIL: {check.__name__}: {type(e).__name__}: {e}", file=sys.stderr)
    if failed:
        print(f"{failed} of {len(checks)} checks failed", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv[1:])
