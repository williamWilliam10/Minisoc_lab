#!/bin/bash
# ==========================================================================
#  MiniSOC-Lab / Solaris - Fonctions communes aux scenarios (Annexe C.5)
# ==========================================================================
MANAGER=wazuh.manager
NET=solaris_lan
EXT_IP=10.200.99.10
EXT_NAME=ext-sim
ALERTS=/var/ossec/logs/alerts/alerts.json
# Repertoire du depot (le dossier parent de scripts/)
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

C_B='\033[1;34m'; C_G='\033[0;32m'; C_Y='\033[1;33m'; C_N='\033[0m'

banner() { echo; echo -e "${C_B}============================================================${C_N}";
           echo -e "${C_B} $*${C_N}"; echo -e "${C_B}============================================================${C_N}"; }
info()   { echo -e "${C_Y}>>> $*${C_N}"; }

now_utc() { date -u +%Y-%m-%dT%H:%M:%S; }

# Demarre l'hote externe simule (10.200.99.10) s'il ne tourne pas deja
ext_sim_up() {
  docker rm -f "$EXT_NAME" >/dev/null 2>&1
  docker run -d --name "$EXT_NAME" --network "$NET" --ip "$EXT_IP" \
    -v "$REPO_DIR/scripts/scenarios/ext-sim-server.py:/ext.py:ro" \
    python:3.12-alpine python -u /ext.py >/dev/null
  # Attente que le serveur reponde
  for _ in $(seq 1 20); do
    docker run --rm --network "$NET" curlimages/curl:8.11.0 -s -o /dev/null \
      "http://$EXT_IP/" 2>/dev/null && { info "Hote externe simule pret ($EXT_IP)"; return 0; }
    sleep 1
  done
  info "Hote externe simule injoignable"; return 1
}
ext_sim_down() { docker rm -f "$EXT_NAME" >/dev/null 2>&1; }

# wait_alert <rule_id> <since_iso> [timeout_s] : attend qu'une alerte de cette
# regle, posterieure a since, apparaisse. Affiche la ligne trouvee.
wait_alert() {
  local rid="$1" since="$2" timeout="${3:-90}" t=0
  while [ "$t" -lt "$timeout" ]; do
    local hit
    hit=$(docker exec "$MANAGER" sh -c "grep '\"id\":\"$rid\"' $ALERTS 2>/dev/null || true" \
          | python3 -I -c "
import sys,json
since='$since'
for l in sys.stdin:
    try: a=json.loads(l)
    except: continue
    if a['timestamp'][:19] >= since:
        print(a['rule']['id'], '| niveau', a['rule']['level'], '|', a['rule']['description']); break
" 2>/dev/null)
    if [ -n "$hit" ]; then echo -e "  ${C_G}[ALERTE]${C_N} $hit"; return 0; fi
    sleep 3; t=$((t+3))
  done
  echo -e "  ${C_Y}[!] regle $rid non remontee apres ${timeout}s${C_N}"; return 1
}

# recent_solaris <since_iso> : liste toutes les alertes Solaris depuis since
recent_solaris() {
  docker exec "$MANAGER" sh -c "cat $ALERTS 2>/dev/null" | python3 -I -c "
import sys,json
since='$1'; seen=[]
for l in sys.stdin:
    try: a=json.loads(l)
    except: continue
    if a['timestamp'][:19] < since: continue
    g=a['rule'].get('groups',[])
    if any(x.startswith('solaris') for x in g) or a['rule']['id'] in ('5760','5763','5715','5710','554','550'):
        seen.append((a['timestamp'][11:19], a['rule']['id'], a['rule']['level'], a['rule']['description']))
for ts,i,lv,d in seen[-25:]: print(f'  {ts}  {i:>6}  niv{lv:>3}  {d}')
print(f'  ({len(seen)} alertes Solaris depuis {since[11:]})')
"
}
