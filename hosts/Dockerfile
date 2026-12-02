# ==========================================================================
#  MiniSOC-Lab / Solaris - Image des serveurs surveilles
#  SRV-PARIS-DC01 (siege) et SRV-LYON-FS01 (site regional) partagent cette image.
#  Base multi-architecture (amd64 / arm64) : ubuntu:22.04
#    - agent Wazuh 4.14.11 (SIEM + equivalent EDR : FIM, rootcheck, reponse active)
#    - agent Zabbix (supervision technique, lot H)
#    - OpenSSH + rsyslog (journaux d'authentification remontes au SIEM)
# ==========================================================================
FROM ubuntu:22.04

ARG WAZUH_AGENT_VERSION=4.14.11-1
ENV DEBIAN_FRONTEND=noninteractive TZ=Europe/Paris

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg lsb-release tzdata \
      openssh-server rsyslog iptables iproute2 procps net-tools jq \
      zabbix-agent \
 && curl -fsSL https://packages.wazuh.com/key/GPG-KEY-WAZUH \
      | gpg --dearmor -o /usr/share/keyrings/wazuh.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" \
      > /etc/apt/sources.list.d/wazuh.list \
 && apt-get update \
 && apt-get install -y wazuh-agent=${WAZUH_AGENT_VERSION} \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# Configuration specifique Solaris de l'agent Wazuh (FIM temps reel, journaux)
COPY agent-solaris.conf /tmp/agent-solaris.conf
RUN cat /tmp/agent-solaris.conf >> /var/ossec/etc/ossec.conf && rm /tmp/agent-solaris.conf

# Script de reponse active "remove-threat" (equivalent remediation EDR)
COPY remove-threat.sh /var/ossec/active-response/bin/remove-threat.sh
RUN chown root:wazuh /var/ossec/active-response/bin/remove-threat.sh \
 && chmod 750 /var/ossec/active-response/bin/remove-threat.sh

# Arborescence metier simulee (donnees fictives)
RUN mkdir -p /srv/partage/Direction /srv/partage/Tracabilite /srv/partage/RH /srv/sysvol /run/sshd /run/zabbix \
 && chown zabbix:zabbix /run/zabbix

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 22 10050
ENTRYPOINT ["/entrypoint.sh"]
