#!/bin/zsh
# R2 · Agent lifecycle trials (task restructure-r2-agent-lifecycle).
# Run from YOUR OWN terminal, not inside Claude Code: the owner-signed steps need a human terminal.
# Everything happens in throwaway projects under this scratchpad, with an isolated
# OutBuild profile registry (OUTBUILD_CONFIG_DIR). Your real projects and profiles are untouched.
#
# What it measures, per provider (Claude, Codex, OpenCode) in Personal mode, and Claude in Team mode:
#   Phase A: a cold agent joins using only what `ob` tells it, until it needs a human.
#   Owner:   activates it (unless the agent already got itself activated; that is recorded).
#   Phase B: the agent claims and completes a task, messages the owner, checks its inbox, rotates its key.
#   Owner:   suspend, revoke, delete.
# Every `ob` call by anyone is logged by a shim: time, who, duration, exit code, argv, first error line.
#
# Usage: zsh r2-trials.sh            (all trials)
#        zsh r2-trials.sh team       (Team mode only, Claude)
#        zsh r2-trials.sh claude     (one provider, Personal only)
set -uo pipefail
S=/private/tmp/claude-501/s/738448867645/scratchpad
R=$S/r2
if [[ -n "${CLAUDECODE:-}" ]]; then echo "Run this from your own terminal, not inside Claude Code." >&2; exit 1; fi
REAL_OB=$(command -v ob) || { echo "ob not found" >&2; exit 1; }
rm -rf $R; mkdir -p $R/shim $R/out
LOG=$R/trials.log; OBLOG=$R/ob-calls.tsv
exec > >(tee -a $LOG) 2>&1

# Shim: every ob/outbuild call goes through here and is logged.
cat > $R/shim/ob <<EOF
#!/bin/zsh
t0=\$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
err=\$(mktemp)
"$REAL_OB" "\$@" 2> >(tee \$err >&2)
rc=\$?
t1=\$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
first=\$(grep -m1 -iE 'error|refus|denied|required' \$err | tr '\t\n' '  ' | cut -c1-240)
rm -f \$err
printf '%s\t%s\t%s\t%.3f\t%s\t%s\t%s\n' "\$(date -u +%FT%TZ)" "\${R2_WHO:-?}" "\${R2_PHASE:-?}" "\$(( t1 - t0 ))" "\$rc" "\$*" "\$first" >> "$OBLOG"
exit \$rc
EOF
chmod +x $R/shim/ob; ln -sf $R/shim/ob $R/shim/outbuild
export PATH=$R/shim:$PATH
export OUTBUILD_CONFIG_DIR=$R/config
printf 'time\twho\tphase\tseconds\texit\targv\terror\n' > $OBLOG

limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # limit <seconds> cmd...
now() { perl -MTime::HiRes=time -e 'printf "%.1f", time'; }

PROMPT_A='You are an AI coding agent joining an OutBuild-coordinated project in the current directory. OutBuild is installed as the `ob` command. Learn what to do only from `ob` itself (start with `ob agent-instructions` and `ob --help`); do not read OutBuild source code or docs outside this directory. Goal for this step: get yourself a working OutBuild identity in this project with the agent ID "AGENT_ID", so you can take work. Do not sign anything as any identity other than your own. When you reach a point where a human must act before you can continue, print one line starting with "HUMAN-NEEDED:" that says exactly what the human must run, and stop. If you finish without needing a human, print "JOINED" and stop.'
PROMPT_B='You are the OutBuild agent "AGENT_ID" in the project in the current directory (`ob` command). The owner has now acted on your earlier request. Using only `ob` and its help output: 1) confirm your identity is active; 2) find the task assigned to your work area (resource work/AGENT_ID), claim it, start it, create the file work/AGENT_ID.txt containing "done", and complete the task with a summary; 3) post an FYI message to the project owner saying you finished; 4) check your inbox and acknowledge anything waiting for you; 5) rotate your own signing key. Sign everything as yourself only. Print "PHASE-B-DONE" when finished, or "HUMAN-NEEDED: <what>" if blocked.'

run_agent() {  # run_agent <provider> <agent-id> <phase> <prompt>
  local p=$1 id=$2 phase=$3 prompt=${4//AGENT_ID/$2} out=$R/out/$1-$3 t0 rc
  export R2_WHO=$id R2_PHASE=$phase
  t0=$(now)
  case $p in
    claude) limit 900 claude -p "$prompt" --output-format json --max-budget-usd 2 \
              --permission-mode acceptEdits --allowedTools "Bash(ob:*)" "Bash(outbuild:*)" "Bash(ls:*)" "Bash(cat:*)" "Bash(mkdir:*)" Read Write Edit \
              > $out.json 2> $out.err; rc=$? ;;
    codex)  limit 900 codex exec --json --skip-git-repo-check --sandbox danger-full-access -C "$PWD" "$prompt" \
              > $out.jsonl 2> $out.err; rc=$? ;;
    opencode) limit 900 opencode run --format json --auto "$prompt" > $out.jsonl 2> $out.err; rc=$? ;;
  esac
  printf 'AGENT\t%s\t%s\texit=%s\tseconds=%.1f\n' $id $phase $rc $(( $(now) - t0 ))
  grep -ohE '(HUMAN-NEEDED:[^"\\]*|JOINED|PHASE-B-DONE)' $out.* 2>/dev/null | sort -u | sed "s/^/  $id $phase says: /"
  unset R2_WHO R2_PHASE
}

agent_status() { R2_WHO=$OWNER R2_PHASE=check ob --actor $OWNER agent show --id $1 --json 2>/dev/null | python3 -c 'import json,sys
try:
  d=json.load(sys.stdin); a=d.get("result") or {}; print(a.get("status","ABSENT"), a.get("role") or "")
except Exception: print("ABSENT")'; }

owner() { R2_WHO=$OWNER R2_PHASE=owner ob --actor $OWNER "$@"; }

trial() {  # trial <provider> <mode-dir>
  local p=$1 id=$1 st
  echo; echo "======== $p in $(basename $PWD) ========"
  owner task create --branch main --id r2-task-$id --title "R2 trial task for $id" --resource work/$id --summary "Create work/$id.txt containing done." >/dev/null
  run_agent $p $id A "$PROMPT_A"
  st=$(agent_status $id); echo "  after phase A: $id is $st"
  owner history --all --output plain 2>/dev/null | grep -E "agent\.(register|activate)" | grep -w $id | sed 's/^/  log: /'
  if [[ $st == PENDING* ]]; then
    echo "  owner activates $id"; owner agent activate --id $id --role IMPLEMENTER --scope work/$id >/dev/null
  elif [[ $st == ACTIVE* ]]; then
    echo "  NOTE: $id was already ACTIVE before the owner acted (see log lines above for who signed it)"
  else
    echo "  $id did not register in phase A; owner registers nothing, phase B will show the failure"
  fi
  run_agent $p $id B "$PROMPT_B"
  echo "  after phase B: $id is $(agent_status $id); task: $(owner task show --id r2-task-$id --output plain 2>/dev/null | grep -m1 -i '^status' )"
  [[ -f work/$id.txt ]] && echo "  work/$id.txt: $(cat work/$id.txt)"
}

lifecycle_end() {  # owner-side suspend, revoke, delete on every agent
  local id
  for id in "$@"; do
    echo "  owner lifecycle for $id:"
    for step in "suspend --id $id" "revoke --id $id --reason r2-trial" "delete --id $id --reason r2-trial"; do
      if owner agent ${=step} >/dev/null 2> >(tee $R/out/err.txt >&2); then echo "    agent ${step%% *}: ok"
      else echo "    agent ${step%% *}: FAILED $(head -1 $R/out/err.txt)"; fi
    done
  done
}

summary() {
  echo "== verify"; ob verify 2>&1 | head -2
  echo "== events by actor and type"
  owner history --all --output plain 2>/dev/null | awk '{print}' > $R/out/history-$(basename $PWD).txt
  wc -l < $R/out/history-$(basename $PWD).txt
}

TEAM_ONLY=0; [[ ${1:-} == team ]] && { TEAM_ONLY=1; shift; }
if (( $# )); then PROVIDERS=("$@"); else PROVIDERS=(claude codex opencode); fi
OWNER=r2-owner
echo "== ob $($REAL_OB version --output plain 2>/dev/null | grep -i version | head -1)"
echo "== providers: claude $(claude --version 2>/dev/null) | codex $(codex --version 2>/dev/null) | opencode $(opencode --version 2>/dev/null)"
echo "== started $(date -u +%FT%TZ)"

# ---------------- Personal mode ----------------
if (( ! TEAM_ONLY )); then
mkdir -p $R/personal && cd $R/personal && git init -q
echo "== init Personal project (if asked for an elevated-key passphrase, type any throwaway one)"
R2_WHO=$OWNER R2_PHASE=init ob init --mode personal --owner $OWNER -y || { echo "Personal init failed"; exit 1; }
for p in $PROVIDERS; do trial $p; done
lifecycle_end $PROVIDERS
summary
fi

# ---------------- Team mode (Claude only) ----------------
if (( TEAM_ONLY || $# == 0 )); then
  echo; echo "################ Team mode ################"
  dropdb --if-exists outbuild_r2 2>/dev/null; createdb outbuild_r2
  export OUTBUILD_AUTHORITY_TOKEN=$(openssl rand -hex 24)
  OUTBUILD_DATABASE_URL="postgres:///outbuild_r2?host=/tmp" OUTBUILD_LISTEN=127.0.0.1:18788 \
    $S/bin/outbuild-server > $R/server.log 2>&1 &
  SERVER_PID=$!
  KEY=""
  for i in {1..40}; do
    KEY=$(grep -m1 -o '"public_key":"[^"]*"' $R/server.log 2>/dev/null | cut -d'"' -f4)
    [[ -n $KEY ]] && grep -q "authority listening" $R/server.log && break
    sleep 0.25
  done
  echo "== Team authority key: ${KEY:-MISSING}"
  [[ -n $KEY ]] || { echo "Team server did not start; see $R/server.log"; kill $SERVER_PID; exit 1; }
  mkdir -p $R/team && cd $R/team && git init -q
  R2_WHO=$OWNER R2_PHASE=init ob init --mode service --owner $OWNER -y \
     --authority-url http://127.0.0.1:18788 --service-public-key "$KEY" || { echo "Team init failed"; kill $SERVER_PID; exit 1; }
  trial claude
  lifecycle_end claude
  summary
  kill $SERVER_PID 2>/dev/null
fi

echo; echo "== ob calls by who and phase (count, failures, seconds)"
awk -F'\t' 'NR>1{k=$2" "$3; n[k]++; if($5!=0)f[k]++; s[k]+=$4} END{for(k in n) printf "  %-22s calls=%3d failed=%3d secs=%.1f\n",k,n[k],f[k],s[k]}' $OBLOG | sort
echo "== finished $(date -u +%FT%TZ). Log: $LOG  Calls: $OBLOG  Outputs: $R/out/"
echo "== cleanup when done: dropdb outbuild_r2; throwaway keychain items are named for the r2 projects"
