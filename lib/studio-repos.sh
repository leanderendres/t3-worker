#!/usr/bin/env bash
# Brings the repositories in ~/Sites to the Mac Studio, where agents work, and
# connects both copies with plain git remotes:
#   on the studio:  remote "t3-worker" = t3-worker:Sites/<repo> (SSH back through the studio-tunnel)
#   on t3-worker:   remote "studio"    = studio:Sites/<repo>
# The studio clones from GitHub (fast in the data centre) and fetches from here
# only what GitHub does not have (unpushed commits, repositories without a
# remote); then local files git does not track (.env, .dev.vars, secrets/,
# uncommitted work) are copied without dependencies and build output.
# Nothing is pushed anywhere and nothing on the studio is overwritten: a
# repository that already exists there only gets the remote and new files
# (rsync --ignore-existing).
#
# Usage: lib/studio-repos.sh [repo …]   (every git repository in ~/Sites when left out)
set -uo pipefail
cd "$HOME/Sites"
skip='(^|/)(node_modules|\.worktrees|\.wrangler|dist|\.next|\.astro|\.turbo|\.cache|\.venv|__pycache__|\.svelte-kit|coverage)(/|$)|(^|/)\.DS_Store$'
# Output folders of rendered media, per repository: rebuilt where needed.
declare -A heavy=([explainer-studio]='^(out|var)/')

repos=("$@")
if [ ${#repos[@]} -eq 0 ]; then
  for d in */; do d=${d%/}; [ -d "$d/.git" ] && repos+=("$d"); done
fi

failed=()
for d in "${repos[@]}"; do
  [ "$d" = agent-home ] && continue   # has its own install and sync (agent-home/install.sh)
  [ -d "$d/.git" ] || { echo "· $d: no git repository, skipped"; continue; }
  origin=$(git -C "$d" remote get-url origin 2>/dev/null | sed -E 's#https://[^@/]*@#https://#' || true)
  branch=$(git -C "$d" symbolic-ref --short HEAD 2>/dev/null || echo main)
  echo "== $d (${origin:-only here}, branch $branch)"
  # On the studio: clone (GitHub first, this server otherwise), add the remote, take the same branch.
  if ! ssh -o BatchMode=yes studio "zsh -lc '
    set -e; cd ~/Sites
    if [ ! -d \"$d/.git\" ]; then
      if [ -n \"$origin\" ] && git clone -q \"$origin\" \"$d\" 2>/dev/null; then echo \"   cloned from GitHub\"
      else rm -rf \"$d\"; git clone -q -o t3-worker \"t3-worker:Sites/$d\" \"$d\"; echo \"   cloned from t3-worker\"; fi
    fi
    cd \"$d\"
    git remote get-url t3-worker >/dev/null 2>&1 || git remote add t3-worker \"t3-worker:Sites/$d\"
    git fetch -q t3-worker
    if [ -z \"\$(git status --porcelain)\" ] && [ \"\$(git rev-parse --abbrev-ref HEAD)\" = \"$branch\" -o ! -e .git/refs/heads/$branch ]; then
      git checkout -q -B \"$branch\" \"t3-worker/$branch\"
      git rev-parse -q --verify \"origin/$branch\" >/dev/null && git branch -q -u \"origin/$branch\" || git branch -q -u \"t3-worker/$branch\"
      echo \"   at \$(git log --oneline -1)\"
    else
      echo \"   has its own changes there: left as it is (fetched t3-worker/$branch)\"
    fi
  '"; then failed+=("$d"); continue; fi
  git -C "$d" remote get-url studio >/dev/null 2>&1 || git -C "$d" remote add studio "studio:Sites/$d"
  # Local files git does not track, small ones only.
  list=$(cd "$d" && git ls-files -z --others | tr '\0' '\n' | grep -vE "$skip" | { if [ -n "${heavy[$d]:-}" ]; then grep -vE "${heavy[$d]}"; else cat; fi; } || true)
  if [ -n "$list" ]; then
    printf '%s\n' "$list" | rsync -a --ignore-existing --files-from=- "$d/" "studio:Sites/$d/" \
      && echo "   $(printf '%s\n' "$list" | wc -l) local files copied" || failed+=("$d (local files)")
  fi
done
[ ${#failed[@]} -eq 0 ] && echo "All done." || { echo "Not done: ${failed[*]}"; exit 1; }
