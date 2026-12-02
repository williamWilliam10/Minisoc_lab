#!/bin/bash
# ==========================================================================
#  Demarrage d'un serveur Solaris du lab (SRV-PARIS-DC01 / SRV-LYON-FS01)
#  Variables : WAZUH_MANAGER, ZABBIX_SERVER, SITE, ROLE (fournies par compose)
# ==========================================================================
set -u
NAME="$(hostname)"
echo "[$NAME] Demarrage - site ${SITE:-?}, role ${ROLE:-?}"

# --- Donnees metier fictives (une seule fois) ------------------------------
if [ ! -f /srv/partage/LISEZMOI.txt ]; then
  echo "Partage $NAME - donnees fictives du lab MiniSOC Solaris" > /srv/partage/LISEZMOI.txt
  for i in $(seq -w 1 30); do
    echo "Bordereau de suivi de dechets n°$i - donnees fictives" > "/srv/partage/Tracabilite/bordereau_$i.txt"
  done
  echo "Compte rendu de comite de direction (fictif)" > /srv/partage/Direction/CR_codir.txt
fi

# --- rsyslog (auth.log / syslog) ------------------------------------------
sed -i '/imklog/s/^/#/' /etc/rsyslog.conf
rm -f /run/rsyslogd.pid
rsyslogd

# --- SSH -------------------------------------------------------------------
mkdir -p /run/sshd
/usr/sbin/sshd

# --- Agent Zabbix (supervision technique, lot H) ---------------------------
ZCONF=/etc/zabbix/zabbix_agentd.conf
sed -i -e "s/^Server=.*/Server=${ZABBIX_SERVER}/" \
       -e "s/^ServerActive=.*/ServerActive=${ZABBIX_SERVER}/" \
       -e "s/^Hostname=.*/Hostname=${NAME}/" "$ZCONF"
mkdir -p /run/zabbix && chown zabbix:zabbix /run/zabbix
zabbix_agentd -c "$ZCONF"

# --- Agent Wazuh (SIEM + equivalent EDR) -----------------------------------
OCONF=/var/ossec/etc/ossec.conf
sed -i "s#<address>.*</address>#<address>${WAZUH_MANAGER}</address>#" "$OCONF"
if ! grep -q "<agent_name>" "$OCONF"; then
  sed -i "s#<enrollment>#<enrollment>\n      <agent_name>${NAME}</agent_name>#" "$OCONF"
fi
if ! grep -q "<enrollment>" "$OCONF"; then
  sed -i "0,/<\/server>/s#</server>#</server>\n    <enrollment>\n      <enabled>yes</enabled>\n      <agent_name>${NAME}</agent_name>\n    </enrollment>#" "$OCONF"
fi
/var/ossec/bin/wazuh-control start

echo "[$NAME] Services demarres (sshd, rsyslog, zabbix-agent, wazuh-agent)"
exec tail -n 0 -F /var/ossec/logs/ossec.log
