# ==========================================================================
#   MiniSOC-Lab / Etude de cas Solaris SAS - MERIDIAN CONSULTING
#   Un seul projet, un seul Makefile : SIEM Wazuh + IDS/IPS Suricata +
#   serveurs SRV-PARIS-DC01 / SRV-LYON-FS01 + supervision Zabbix/Grafana
# ==========================================================================

-include .env
export

COMPOSE = docker compose -p minisoc \
	-f docker-compose.wazuh.yml \
	-f docker-compose.soc.yml \
	-f docker-compose.zabbix.yml

.PHONY: help check env certs build deploy up wait-wazuh reload-wazuh zabbix-setup suricata-update \
        slack verify stop start restart status logs clean \
        scenario-ransomware scenario-malware scenario-exfil scenario-bruteforce scenario-all capture

help:
	@echo "=========================================================="
	@echo "   MiniSOC-Lab Solaris - Commandes disponibles"
	@echo "=========================================================="
	@echo "  make deploy           Deploie tout le lab (SIEM, IPS, serveurs, Zabbix)"
	@echo "  make verify           Verifie que chaque brique remonte bien"
	@echo "  make status           Etat des conteneurs"
	@echo "  make logs             Journaux en temps reel"
	@echo "  make stop             Arrete le lab (donnees conservees)"
	@echo "  make start            Redemarre le lab arrete"
	@echo "  make clean            Supprime tout (conteneurs, volumes, certificats)"
	@echo ""
	@echo "  make reload-wazuh     Applique une modification des regles/config Wazuh"
	@echo "  make zabbix-setup     (Re)declare les hotes dans Zabbix"
	@echo "  make suricata-update  Telecharge les signatures ET Open dans Suricata"
	@echo "  make slack            Active la remontee d'alertes vers Slack (.env)"
	@echo ""
	@echo "  Scenarios de l'Annexe C.5 (rejouables pour les captures) :"
	@echo "  make scenario-ransomware   Rancongiciel T1486 (SRV-LYON-FS01)"
	@echo "  make scenario-malware      Telechargement de malware EICAR (SRV-PARIS-DC01)"
	@echo "  make scenario-exfil        Exfiltration T1048 + DLP (SRV-LYON-FS01)"
	@echo "  make scenario-bruteforce   Force brute SSH T1110 (SRV-LYON-FS01)"
	@echo "  make scenario-all          Enchaine les 4 scenarios"
	@echo "  make capture               Joue les scenarios + capture ecrans/videos (preuves)"
	@echo "  make capture               Scenarios + captures d'ecran et videos (Playwright)"
	@echo "=========================================================="

check:
	@bash scripts/check-prerequisites.sh

env:
	@if [ ! -f .env ]; then cp .env.example .env; echo ".env cree depuis .env.example"; fi

certs:
	@if [ ! -f config/wazuh_indexer_ssl_certs/root-ca.pem ]; then \
		echo "Generation des certificats TLS Wazuh..."; \
		rm -rf config/wazuh_indexer_ssl_certs && mkdir -p config/wazuh_indexer_ssl_certs && \
		docker compose -p minisoc-certs -f generate-indexer-certs.yml run --rm generator >/dev/null && \
		docker run --rm -v minisoc_certs_tmp:/certs alpine:3.20 tar -C /certs -cf - . \
			| tar -xf - -C config/wazuh_indexer_ssl_certs && \
		chmod 644 config/wazuh_indexer_ssl_certs/* && \
		docker compose -p minisoc-certs -f generate-indexer-certs.yml down -v >/dev/null 2>&1; \
		ls config/wazuh_indexer_ssl_certs/root-ca-manager.pem >/dev/null && echo "  Certificats generes." ; \
	else \
		echo "Certificats Wazuh deja presents."; \
	fi

scenario-ransomware:
	@bash scripts/scenarios/ransomware.sh
scenario-malware:
	@bash scripts/scenarios/malware.sh
scenario-exfil:
	@bash scripts/scenarios/exfil.sh
scenario-bruteforce:
	@bash scripts/scenarios/bruteforce.sh
scenario-all:
	@bash scripts/scenarios/all.sh

# Joue les scenarios ET capture ecrans + videos dans screenshots/ et videos/
capture:
	@bash scripts/capture/run-capture.sh

build:
	@$(COMPOSE) build

up:
	@$(COMPOSE) up -d --build

deploy: check env certs up wait-wazuh zabbix-setup suricata-update
	@if [ -n "$(SLACK_WEBHOOK_URL)" ]; then $(MAKE) --no-print-directory slack; fi
	@echo ""
	@echo "=========================================================="
	@echo " MiniSOC-Lab Solaris deploye"
	@echo "=========================================================="
	@echo "  Wazuh (SIEM)   https://localhost        admin / $(or $(INDEXER_PASSWORD),SecretPassword)"
	@echo "  Zabbix         http://localhost:8080    Admin / zabbix"
	@echo "  Grafana        http://localhost:3000    admin / $(or $(GRAFANA_PASSWORD),admin123)"
	@echo ""
	@echo "  Hotes : SRV-PARIS-DC01 (10.200.30.10)  SRV-LYON-FS01 (10.200.30.20)"
	@echo "  Controle : make verify"
	@echo "=========================================================="

wait-wazuh:
	@echo "Attente du SIEM Wazuh (premier demarrage : 2 a 5 minutes)..."
	@for i in $$(seq 1 90); do \
		if docker exec wazuh.manager /var/ossec/bin/wazuh-control status 2>/dev/null | grep -q "wazuh-analysisd is running" \
		   && curl -sk -o /dev/null https://localhost/ ; then \
			echo "  Wazuh operationnel."; exit 0; \
		fi; \
		sleep 5; \
	done; echo "  Wazuh n'est pas pret apres 7 min 30 : voir 'make logs'."; exit 1

# L'image Wazuh ne recopie config/ qu'a la creation du conteneur : cette cible
# applique a chaud ossec.conf, solaris_rules.xml et la liste de hashs.
reload-wazuh:
	@docker exec wazuh.manager sh -c '\
		cp -r /wazuh-config-mount/etc/* /var/ossec/etc/ && \
		/var/ossec/bin/wazuh-analysisd -t && \
		/var/ossec/bin/wazuh-control restart >/dev/null' \
		&& echo "Configuration Wazuh rechargee." \
		|| echo "ERREUR de configuration : voir le message ci-dessus (ancienne config conservee en memoire)."
	@if [ -n "$(SLACK_WEBHOOK_URL)" ]; then $(MAKE) --no-print-directory slack; fi

zabbix-setup:
	@docker run --rm --network solaris_lan \
		-e ZABBIX_PASSWORD=$(or $(ZABBIX_ADMIN_PASSWORD),zabbix) \
		-v "$(CURDIR)/scripts/zabbix-setup.py:/zabbix-setup.py:ro" \
		python:3.12-alpine python -u /zabbix-setup.py

suricata-update:
	@echo "Telechargement des signatures Emerging Threats Open (equivalent flux FortiGuard)..."
	@docker exec suricata suricata-update -q --no-test && docker restart suricata >/dev/null \
		&& echo "  Signatures chargees, Suricata redemarre." \
		|| echo "  Echec (pas d'Internet ?) : seules les signatures Solaris locales sont actives."

# Remontee d'alerte automatique vers Slack (rapport, Annexe C.5)
# Alertes de niveau >= SLACK_ALERT_LEVEL envoyees au webhook SLACK_WEBHOOK_URL.
slack:
	@if [ -z "$(SLACK_WEBHOOK_URL)" ]; then echo "Renseignez SLACK_WEBHOOK_URL dans .env"; exit 1; fi
	@docker exec -e HOOK="$(SLACK_WEBHOOK_URL)" -e LEVEL="$(SLACK_ALERT_LEVEL)" wazuh.manager sh -c '\
		if ! grep -q "<name>slack</name>" /var/ossec/etc/ossec.conf; then \
		printf "\n<ossec_config>\n  <integration>\n    <name>slack</name>\n    <hook_url>%s</hook_url>\n    <level>%s</level>\n    <alert_format>json</alert_format>\n  </integration>\n</ossec_config>\n" "$$HOOK" "$${LEVEL:-10}" >> /var/ossec/etc/ossec.conf; \
		/var/ossec/bin/wazuh-control restart >/dev/null; fi'
	@echo "Integration Slack active (alertes de niveau >= $(or $(SLACK_ALERT_LEVEL),10))."

verify:
	@bash scripts/verify.sh

stop:
	@$(COMPOSE) stop

start:
	@$(COMPOSE) start
	@if [ -n "$(SLACK_WEBHOOK_URL)" ]; then $(MAKE) --no-print-directory slack; fi

restart: stop start

status:
	@$(COMPOSE) ps --format "table {{.Name}}\t{{.Status}}\t{{.Ports}}"

logs:
	@$(COMPOSE) logs -f --tail=50

clean:
	@echo "Suppression des conteneurs, volumes et certificats du lab..."
	@$(COMPOSE) down -v --remove-orphans
	@rm -rf config/wazuh_indexer_ssl_certs 2>/dev/null || sudo rm -rf config/wazuh_indexer_ssl_certs
	@echo "Nettoyage termine."
