#!/usr/bin/env python3
"""State of the agent machine Mac Studio for Oleander's service card (manifest
~/.config/datenbank/dienste/studio-agenten.json): the tunnel, the T3 link, the
logins of Claude and Codex there, the repositories. Prints one JSON object
(docs/api/dienste.md, "What a status command prints"). Never prints secrets."""
import datetime
import json
import subprocess
import urllib.request

HOME_T3 = "/home/leander/.local/bin/t3"


def run(argv, timeout=20):
    try:
        done = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
        return done.returncode, done.stdout.strip()
    except Exception:
        return 1, ""


facts, problems = [], []

tunnel = run(["systemctl", "--user", "is-active", "studio-tunnel.service"])[1] == "active"
facts.append({"label": "Tunnel", "value": "steht" if tunnel else "unterbrochen"})
if not tunnel:
    problems.append("Der Tunnel zum Studio ist unterbrochen (studio-tunnel.service).")

link = None
code, out = run([HOME_T3, "environment", "list", "--json"])
if code == 0:
    try:
        link = next((l for l in json.loads(out) if "http://127.0.0.1:3783" in l.get("urls", [])), None)
    except ValueError:
        link = None
if link:
    left = datetime.datetime.fromisoformat(link["expiresAt"].replace("Z", "+00:00")) - datetime.datetime.now(datetime.timezone.utc)
    facts.append({"label": "T3-Verbindung", "value": f"{'erreichbar' if link.get('status') == 'reachable' else 'gestört'}, noch {left.days} Tage"})
    if link.get("status") != "reachable":
        problems.append("Die T3-Umgebung des Studios antwortet nicht.")
else:
    problems.append("Das Studio ist nicht als T3-Umgebung verbunden.")

# One SSH round for everything on the studio.
script = r'''
claude auth status --json 2>/dev/null | python3 -c 'import json,sys
try: print("claude", "ja" if json.load(sys.stdin).get("loggedIn") else "nein")
except Exception: print("claude ?")'
[ -s ~/.codex/auth.json ] && echo "codex ja" || echo "codex nein"
echo "repos $(ls -d ~/Sites/*/.git 2>/dev/null | wc -l | tr -d " ")"
'''
code, out = run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "studio", script], timeout=25)
seen = dict(line.split(" ", 1) for line in out.splitlines() if " " in line) if code == 0 else {}
if seen:
    facts.append({"label": "Claude-Login", "value": {"ja": "angemeldet", "nein": "fehlt"}.get(seen.get("claude"), "unklar")})
    facts.append({"label": "Codex-Login", "value": {"ja": "angemeldet", "nein": "fehlt"}.get(seen.get("codex"), "unklar")})
    facts.append({"label": "Repositories", "value": seen.get("repos", "?")})
    missing = [n for n in ("claude", "codex") if seen.get(n) == "nein"]
    if missing:
        problems.append(f"Auf dem Studio fehlt noch die Anmeldung für {' und '.join(m.capitalize() for m in missing)}: im Terminal dort `agenten-anmelden`.")
else:
    problems.append("Das Studio antwortet nicht über SSH.")

try:
    with urllib.request.urlopen("http://127.0.0.1:4780/api/studio", timeout=5) as answer:
        view = json.load(answer)
    facts.append({"label": "Auslastung", "value": view.get("title", "")})
except Exception:
    pass

level = "crit" if not tunnel or not link else "warn" if problems else "ok"
line = "Das Studio ist bereit für Agenten." if not problems else problems[0]
print(json.dumps({"line": line, "level": level, "facts": facts, "problems": problems}, ensure_ascii=False))
