#!/usr/bin/env python3
"""payloads/inputs.txt for CI (.github/workflows/inputs.yml) and payload builds (tools/payload.sh).
  inputs.py plan <asset names file>   JSON {"fetch": firmware ids with an input not pinned or not in the release,
                                      "survey": firmware ids on a "survey <id>" line}
  inputs.py fetch-args <firmware id>  model, region, version, then the image:path of each input to fetch
  inputs.py collect <firmware id> <fetched dir> <out dir> <asset names file>
                                      checks each fetched file against its pin and copies it to <out dir>/<sha256>
                                      (only the ones the release hasn't got); prints the manifest lines
  inputs.py where <name>              sha256 of an input, then its APK signer if it has one (tools/payload.sh)"""
import hashlib, json, os, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, 'payloads', 'inputs.txt')


def load():
    fws, items, survey = {}, [], []
    for n, line in enumerate(open(MANIFEST), 1):
        f = line.split('#', 1)[0].split()
        if not f:
            continue
        if f[0] == 'firmware':
            if len(f) != 5:
                sys.exit(f'inputs.txt:{n}: firmware <id> <model> <region> <version>')
            fws[f[1]] = {'model': f[2], 'region': f[3], 'version': f[4]}
        elif f[0] == 'survey':
            survey.append(f[1])
        else:
            if len(f) != 4:
                sys.exit(f'inputs.txt:{n}: <name> <firmware id> <image>:<path> <sha256>')
            name, fw, where, sha = f
            if fw not in fws and fw != 'upload':
                sys.exit(f'inputs.txt:{n}: unknown firmware {fw}')
            if fw == 'upload' and sha == '-':
                sys.exit(f'inputs.txt:{n}: an uploaded input needs its sha256')
            if sha != '-' and (len(sha) != 64 or any(c not in '0123456789abcdef' for c in sha)):
                sys.exit(f'inputs.txt:{n}: bad sha256')
            items.append({'name': name, 'fw': fw, 'where': where, 'sha': sha, 'line': n})
    names = [i['name'] for i in items]
    if len(names) != len(set(names)):
        sys.exit('inputs.txt: a name is listed twice')
    for fw in survey:
        if fw not in fws:
            sys.exit(f'inputs.txt: survey of unknown firmware {fw}')
    return fws, items, survey


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def assets(path):
    return set(open(path).read().split()) if path and os.path.exists(path) else set()


def todo(items, have):
    return [i for i in items if i['fw'] != 'upload' and (i['sha'] == '-' or i['sha'] not in have)]


def main(a):
    fws, items, survey = load()
    if a[:1] == ['plan']:
        print(json.dumps({'fetch': sorted({i['fw'] for i in todo(items, assets(a[1]))}), 'survey': survey}))
    elif a[:1] == ['fetch-args']:
        fw = fws[a[1]]
        print(fw['model'], fw['region'], fw['version'], *sorted({i['where'] for i in todo(items, set()) if i['fw'] == a[1]}))
    elif a[:1] == ['collect']:
        fw, src, out, have = a[1], a[2], a[3], assets(a[4])
        os.makedirs(out, exist_ok=True)
        bad = 0
        for i in items:
            if i['fw'] != fw:
                continue
            image, path = i['where'].split(':', 1)
            got = sha256(os.path.join(src, image, path) if path else os.path.join(src, image + '.img'))
            if i['sha'] not in ('-', got):
                print(f'::error::{i["name"]}: {got}, but inputs.txt:{i["line"]} pins {i["sha"]}')
                bad = 1
                continue
            if got not in have:
                shutil.copyfile(os.path.join(src, image, path) if path else os.path.join(src, image + '.img'),
                                os.path.join(out, got))
            print(f'{i["name"]} {i["fw"]} {i["where"]} {got}')
        sys.exit(bad)
    elif a[:1] == ['where']:
        for i in items:
            if i['name'] == a[1]:
                signer = [x[7:] for x in i['where'].split(',') if x.startswith('signer=')]
                print(i['sha'], *signer)
                return
        sys.exit(f'no input {a[1]} in inputs.txt')
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
