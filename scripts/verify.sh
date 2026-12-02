#!/bin/bash
# ==========================================================================
#  MiniSOC-Lab Solaris - Controle de bon fonctionnement (make verify)
#  A lancer avant la soutenance : chaque brique doit etre au vert.
# ==========================================================================
GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
ok() { echo -e "  ${GREEN}[OK]${NC} $*"; }
ko() { echo -e "  ${RED}[KO]${NC} $*"; }

echo "== 1. Conteneurs =="
for c in wazuh.manager wazuh.indexer wazuh.dashboard suricata srv-paris-dc01 srv-lyon-fs01 \
         mysql-server zabbix-server zabbix-web grafana; do
  st=$(docker inspect -f '{{.State.Status}}' "$c" 2>/dev/null)
  [ "$st" = "running" ] && ok "$c" || ko "$c (${st:-absent})"
done

echo "== 2. SIEM Wazuh : agents (equivalent EDR) =="
AGENTS=$(docker exec wazuh.manager /var/ossec/bin/agent_control -l 2>/dev/null)
for h in SRV-PARIS-DC01 SRV-LYON-FS01; do
  line=$(echo "$AGENTS" | grep "Name: $h,")
  echo "$line" | grep -q "Active" && ok "$h connecte au SIEM" || ko "$h non actif : ${line:-non enrole}"
done

echo "== 3. SIEM Wazuh : regles Solaris chargees =="
if docker exec wazuh.manager grep -q 'id="100240"' /var/ossec/etc/rules/solaris_rules.xml 2>/dev/null \
   && docker exec wazuh.manager /var/ossec/bin/wazuh-control status 2>/dev/null | grep -q "wazuh-analysisd is running"; then
  ok "solaris_rules.xml present, moteur d'analyse actif"
else
  ko "regles absentes ou wazuh-analysisd arrete (docker logs wazuh.manager)"
fi

echo "== 4. IDS/IPS Suricata (substitut FortiGuard) =="
if docker exec suricata test -s /var/log/suricata/eve.json 2>/dev/null; then
  N=$(docker exec suricata sh -c 'wc -l < /var/log/suricata/eve.json')
  ok "eve.json alimente ($N evenements), lu par le manager Wazuh"
else
  ko "eve.json vide : Suricata n'ecoute pas br-solaris (docker logs suricata)"
fi
RULES=$(docker exec suricata sh -c 'grep -h "rules successfully loaded" /var/log/suricata/suricata.log | tail -1' 2>/dev/null)
[ -n "$RULES" ] && ok "${RULES##*<Info> - }" || ko "chargement des signatures non confirme"

echo "== 5. Supervision Zabbix (lot H) =="
docker run --rm --network solaris_lan \
  -e ZABBIX_PASSWORD="${ZABBIX_ADMIN_PASSWORD:-zabbix}" \
  -v "$(cd "$(dirname "$0")" && pwd)/zabbix-setup.py:/zabbix-setup.py:ro" \
  python:3.12-alpine python -u /zabbix-setup.py --check 2>&1 | grep -v "^Attente\|API Zabbix version"

echo "== Interfaces =="
echo "  Wazuh   https://localhost       Zabbix  http://localhost:8080       Grafana  http://localhost:3000"
