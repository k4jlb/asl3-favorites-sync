#!/bin/bash
# Builds install-favorites-sync.sh from src/install-template.sh and the files in src/.
# Run from the top of the repo after changing anything in src/:  bash tools/build-installer.sh
set -euo pipefail
cd "$(dirname "$0")/.."
V=$(tr -d ' \r\n' < VERSION)
out=install-favorites-sync.sh
python3 -I - "$V" "$out" <<'PY'
import re, sys
v, out = sys.argv[1], sys.argv[2]
t = open('src/install-template.sh').read()
def emb(m):
    s = open(m.group(1)).read()
    return s.rstrip('\n')
t = re.sub(r'^@@FILE:([^@]+)@@$', emb, t, flags=re.M)
t = t.replace('@VERSION@', v)
open(out, 'w').write(t)
PY
chmod 755 "$out"
bash -n "$out"
echo "Built $out (version $V)"
sha256sum "$out"
