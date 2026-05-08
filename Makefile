# ==========================================
#   MiniSOC-Lab - Makefile
# ==========================================

.PHONY: help check certs deploy stop restart clean status logs install-agents

# Affiche l'aide par défaut
help:
	@echo "=========================================="
	@echo "   MiniSOC-Lab - Commandes disponibles"
	@echo "=========================================="
	@echo ""
	@echo "  make check           Vérifie les prérequis"
	@echo "  make deploy          Déploie le SOC complet"
	@echo "  make install-agents  Installe les agents Wazuh"
	@echo "  make stop            Arrête tous les services"
	@echo "  make restart         Redémarre tous les services"
	@echo "  make status          Affiche l'état des conteneurs"
	@echo "  make logs            Affiche les logs en temps réel"
	@echo "  make clean           Supprime tout (conteneurs + volumes)"
	@echo ""
	@echo "=========================================="

# Vérifie les prérequis
check:
	@bash scripts/check-prerequisites.sh

# Copie .env.example vers .env si .env n'existe pas
env:
	@if [ ! -f .env ]; then \
		echo "Création du fichier .env depuis .env.example..."; \
		cp .env.example .env; \
		echo ".env créé ! Vous pouvez modifier les mots de passe dans .env"; \
	else \
		echo ".env existe déjà."; \
	fi

# Génère les certificats SSL Wazuh
certs:
	@if [ ! -d config/wazuh_indexer_ssl_certs ] || [ -z "$$(ls -A config/wazuh_indexer_ssl_certs 2>/dev/null)" ]; then \
		echo "Génération des certificats SSL Wazuh..."; \
		docker compose -f generate-indexer-certs.yml run --rm generator; \
		echo "Certificats générés !"; \
	else \
		echo "Certificats déjà existants, on passe."; \
	fi

# Installe les agents Wazuh sur les cibles
install-agents:
	@echo "Attente que linux-target soit prêt..."
	@until docker exec linux-target bash -c "! fuser /var/lib/apt/lists/lock 2>/dev/null"; do \
		echo "  apt en cours, attente 5 secondes..."; \
		sleep 5; \
	done
	@echo "linux-target prêt, installation de l'agent Wazuh..."
	@docker exec linux-target bash -c "$(shell cat scripts/install-agent.sh)" -- $(shell docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' minisoc-lab-wazuh.manager-1 2>/dev/null || echo "wazuh.manager")
	@echo "Agent installé sur linux-target !"

# Déploie le SOC complet
deploy: check env certs
	@echo "Démarrage de la stack Wazuh..."
	@docker compose -f docker-compose.wazuh.yml up -d
	@echo "Attente démarrage Wazuh (60 secondes)..."
	@sleep 60
	@echo "Démarrage des services SOC..."
	@docker compose -f docker-compose.soc.yml up -d
	@echo "Attente démarrage des services SOC (30 secondes)..."
	@sleep 30
	@make install-agents
	@echo "=========================================="
	@echo "MiniSOC-Lab déployé avec succès !"
	@echo ""
	@echo "Accès aux interfaces :"
	@echo "  Wazuh Dashboard : https://localhost"
	@echo "    Login : admin"
	@echo "    Password : SecretPassword"
	@echo ""
	@echo "  Grafana : http://localhost:3000"
	@echo "    Login : admin"
	@echo "    Password : admin123"
	@echo ""
	@echo "  Zabbix : http://localhost:8080"
	@echo "    Login : Admin"
	@echo "    Password : zabbix"
	@echo ""
	@echo "  DVWA : http://localhost:8888"
	@echo "    Login : admin"
	@echo "    Password : password"
	@echo "=========================================="

# Arrête tous les services
stop:
	@echo "Arrêt des services SOC..."
	@docker compose -f docker-compose.soc.yml down
	@echo "Arrêt de la stack Wazuh..."
	@docker compose -f docker-compose.wazuh.yml down

# Redémarre tous les services
restart: stop deploy

# Affiche l'état des conteneurs
status:
	@echo "=== Stack Wazuh ==="
	@docker compose -f docker-compose.wazuh.yml ps
	@echo ""
	@echo "=== Services SOC ==="
	@docker compose -f docker-compose.soc.yml ps

# Affiche les logs
logs:
	@docker compose -f docker-compose.wazuh.yml logs -f &
	@docker compose -f docker-compose.soc.yml logs -f

# Supprime tout
clean:
	@echo "Suppression de tous les conteneurs et volumes..."
	@docker compose -f docker-compose.soc.yml down -v
	@docker compose -f docker-compose.wazuh.yml down -v
	@sudo rm -rf config/wazuh_indexer_ssl_certs
	@echo "Nettoyage terminé !"
