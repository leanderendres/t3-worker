#!/usr/bin/env bash
# Keeps the Mac Studio's T3 Code linked as an environment of this server's T3.
# A link lasts 30 days; this renews it when fewer than 10 are left, when it is
# missing or when it failed. It mints a five-minute pairing code on the studio
# over SSH (never printed) and links through the studio-tunnel (127.0.0.1:3783).
# First makes sure the studio's agents run at all (studio-dienste.sh: without a
# desktop session of Leander there, none of his LaunchAgents start).
# Run hourly by studio-link.timer; by hand: lib/studio-link.sh [--force]
set -euo pipefail
"$(dirname "$0")/studio-dienste.sh" || echo "studio-link: could not check the studio's agents." >&2
t3=$HOME/.local/bin/t3
url=http://127.0.0.1:3783
force=${1:-}

state=$("$t3" environment list --json 2>/dev/null | python3 -c '
import json, sys, datetime
links = [l for l in json.load(sys.stdin) if "http://127.0.0.1:3783" in l.get("urls", [])]
if not links: print("missing"); raise SystemExit
l = links[0]
left = datetime.datetime.fromisoformat(l["expiresAt"].replace("Z", "+00:00")) - datetime.datetime.now(datetime.timezone.utc)
print("renew" if left.days < 10 or l.get("status") not in ("reachable", None) else f"ok {left.days}")
')
if [[ $state == ok* && $force != --force ]]; then
  echo "studio-link: linked, ${state#ok } days left."
  exit 0
fi
for _ in 1 2 3 4 5 6; do curl -fsS -o /dev/null --max-time 10 "$url/" 2>/dev/null && break; sleep 5; done
curl -fsS -o /dev/null --max-time 10 "$url/" || { echo "studio-link: the studio's T3 does not answer through the tunnel." >&2; exit 1; }
code=$(ssh -o BatchMode=yes studio 'zsh -lc "t3 pair --label t3-worker --ttl 5m 2>&1"' | sed -n 's/^Token: \([A-Z0-9]*\)$/\1/p')
[[ -n $code ]] || { echo "studio-link: no pairing code from the studio." >&2; exit 1; }
"$t3" environment link "$url" --pairing-code "$code" --access full-access 2>&1 | grep -E "^Linked" || { echo "studio-link: linking failed ($state)." >&2; exit 1; }
