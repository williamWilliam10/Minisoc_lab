#!/usr/bin/env bash
# ==========================================================================
#  MiniSOC-Lab / Solaris - Orchestrateur de captures (preuves pour la soutenance)
#  Produit, dans screenshots/ et videos/, les preuves attendues par le jury :
#    - 4 scenarios Annexe C.5 : capture d'ecran + video (etat "avant" -> alerte)
#    - la carte MITRE ATT&CK de Wazuh
#    - la supervision Zabbix (hotes + donnees recentes) et le dashboard Grafana
#
#  Usage :
#    bash scripts/capture/run-capture.sh            # tout
#    bash scripts/capture/run-capture.sh scenarios  # seulement les 4 scenarios
#    bash scripts/capture/run-capture.sh static     # seulement MITRE/Zabbix/Grafana
#    bash scripts/capture/run-capture.sh a          # un seul scenario (a|b|c|d)
# ==========================================================================
set -u

CAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$CAP_DIR/../.." && pwd)"
SHOTS="$REPO_DIR/screenshots"
VIDS="$REPO_DIR/videos"
TMPV="$(mktemp -d)"
mkdir -p "$SHOTS" "$VIDS"

cd "$CAP_DIR"   # pour que node trouve node_modules/playwright

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m    [OK] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m    [!] %s\033[0m\n' "$*"; }

# Convertit la video brute webm en mp4 (H.264), en gardant les dernieres 35 s
# (le moment "avant -> alerte") pour un clip court exploitable en soutenance.
to_mp4() {
  local src="$1" dst="$2"
  if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -y -loglevel error -sseof -35 -i "$src" \
      -c:v libx264 -pix_fmt yuv420p -movflags +faststart "$dst" </dev/null \
      && ok "video -> $dst" || warn "conversion mp4 echouee pour $src"
  else
    warn "ffmpeg absent : video laissee en .webm uniquement"
  fi
}

# --- Un scenario : nom de fichier, requete KQL Wazuh, script declencheur -----
capture_scenario() {
  local key="$1" query="$2" script="$3" title="$4" settle="${5:-0}"
  local base="c5-scenario-$key"
  local webm="$TMPV/$base.webm"
  log "Scenario $key : $title"
  WZ_QUERY="$query" \
  WZ_OUT="$SHOTS/$base.png" \
  WZ_VIDEO="$webm" \
  WZ_VIDEO_DIR="$TMPV" \
  WZ_TRIGGER="bash '$REPO_DIR/scripts/scenarios/$script'" \
  WZ_TITLE="$title" \
  WZ_SETTLE="$settle" \
    node "$CAP_DIR/capture-wazuh.mjs" || { warn "echec capture scenario $key"; return 1; }
  ok "capture -> $SHOTS/$base.png"
  if [ -f "$webm" ]; then
    cp "$webm" "$VIDS/$base.webm"
    to_mp4 "$webm" "$VIDS/$base.mp4"
  fi
}

# --- Une capture statique -----------------------------------------------------
capture_static() {
  local target="$1" out="$2"
  log "Capture statique : $target -> $out"
  TARGET="$target" OUT="$SHOTS/$out" node "$CAP_DIR/capture-static.mjs" \
    && ok "capture -> $SHOTS/$out" || warn "echec capture $target"
}

run_scenarios() {
  capture_scenario a-ransomware "rule.groups:solaris_ransomware" ransomware.sh "A - Ransomware (T1486)"
  sleep 8
  capture_scenario b-malware    "rule.groups:solaris_malware"    malware.sh    "B - Telechargement malware / EICAR (T1105)"
  sleep 8
  capture_scenario c-exfil      "rule.groups:solaris_exfil"      exfil.sh      "C - Exfiltration de donnees (T1048)"
  sleep 8
  capture_scenario d-bruteforce "rule.id:5760 or rule.id:5763 or rule.id:5715" bruteforce.sh "D - Compromission de compte / brute-force SSH (T1110)" 45
}

run_static() {
  capture_static mitre          c5-mitre-attck.png
  capture_static zabbix-hosts    monitoring-zabbix-hosts.png
  capture_static zabbix-latest   monitoring-zabbix-latest-data.png
  capture_static grafana         monitoring-grafana-dashboard.png
}

case "${1:-all}" in
  all)        run_scenarios; run_static ;;
  scenarios)  run_scenarios ;;
  static)     run_static ;;
  a) capture_scenario a-ransomware "rule.groups:solaris_ransomware" ransomware.sh "A - Ransomware (T1486)" ;;
  b) capture_scenario b-malware    "rule.groups:solaris_malware"    malware.sh    "B - Malware / EICAR (T1105)" ;;
  c) capture_scenario c-exfil      "rule.groups:solaris_exfil"      exfil.sh      "C - Exfiltration (T1048)" ;;
  d) capture_scenario d-bruteforce "rule.id:5760 or rule.id:5763 or rule.id:5715" bruteforce.sh "D - Brute-force SSH (T1110)" 45 ;;
  *) echo "cible inconnue: $1 (all|scenarios|static|a|b|c|d)"; exit 1 ;;
esac

log "Termine. Preuves dans :"
echo "    $SHOTS"
echo "    $VIDS"
rm -rf "$TMPV"
