#!/bin/bash
# ==========================================================================
#  Enchaine les 4 scenarios de l'Annexe C.5, avec une pause entre chacun
#  pour laisser les alertes remonter dans Wazuh.
# ==========================================================================
set -u
cd "$(dirname "$0")" && . ./lib.sh
PAUSE="${PAUSE:-30}"

for s in malware ransomware exfil bruteforce; do
  bash "./$s.sh"
  banner "Pause de ${PAUSE}s avant le scenario suivant"
  sleep "$PAUSE"
done
ext_sim_down
banner "Les 4 scenarios de l'Annexe C.5 ont ete joues"
