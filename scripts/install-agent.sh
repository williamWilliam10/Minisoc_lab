#!/bin/bash

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

WAZUH_MANAGER_IP=${1:-"127.0.0.1"}
WAZUH_VERSION="4.14.11"

echo "=========================================="
echo "   MiniSOC-Lab - Installation Agent Wazuh"
echo "=========================================="
echo "Manager IP: $WAZUH_MANAGER_IP"
echo "Version: $WAZUH_VERSION"
echo "=========================================="

# Vérification OS
if [ -f /etc/debian_version ]; then
    OS="debian"
elif [ -f /etc/redhat-release ]; then
    OS="redhat"
else
    echo -e "${RED}OS non supporté${NC}"
    exit 1
fi

echo -e "${YELLOW}Installation des prérequis...${NC}"
if [ "$OS" == "debian" ]; then
    apt-get update -q
    apt-get install -y curl gnupg rsyslog openssh-server
fi

echo -e "${YELLOW}Ajout du repo Wazuh...${NC}"
curl -s https://packages.wazuh.com/key/GPG-KEY-WAZUH | gpg --dearmor -o /usr/share/keyrings/wazuh.gpg
echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" | tee /etc/apt/sources.list.d/wazuh.list

echo -e "${YELLOW}Installation de l'agent Wazuh $WAZUH_VERSION...${NC}"
apt-get update -q
WAZUH_MANAGER="$WAZUH_MANAGER_IP" apt-get install -y wazuh-agent=$WAZUH_VERSION-1

echo -e "${YELLOW}Configuration de l'agent...${NC}"
sed -i "s/MANAGER_IP/$WAZUH_MANAGER_IP/" /var/ossec/etc/ossec.conf

# Ajout surveillance auth.log
cat >> /var/ossec/etc/ossec.conf << 'CONF'
<ossec_config>
  <localfile>
    <log_format>syslog</log_format>
    <location>/var/log/auth.log</location>
  </localfile>
</ossec_config>
CONF

echo -e "${YELLOW}Démarrage des services...${NC}"
service rsyslog start
service ssh start
/var/ossec/bin/wazuh-control start

echo "=========================================="
echo -e "${GREEN}Agent Wazuh installé et démarré !${NC}"
echo "Vérifiez dans le dashboard : https://localhost"
echo "=========================================="
