#!/bin/bash

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo "=========================================="
echo "   MiniSOC-Lab - Vérification prérequis"
echo "=========================================="

ERRORS=0

# Docker
echo -n "Vérification Docker... "
if command -v docker &>/dev/null; then
    if docker info &>/dev/null; then
        echo -e "${GREEN}OK${NC} ($(docker --version))"
    else
        echo -e "${RED}ERREUR - Docker n'est pas démarré${NC}"
        echo "  → sudo systemctl start docker"
        ERRORS=$((ERRORS+1))
    fi
else
    echo -e "${RED}ERREUR - Docker non installé${NC}"
    echo "  → https://docs.docker.com/engine/install/"
    ERRORS=$((ERRORS+1))
fi

# Docker Compose
echo -n "Vérification Docker Compose... "
if docker compose version &>/dev/null; then
    echo -e "${GREEN}OK${NC} ($(docker compose version))"
else
    echo -e "${RED}ERREUR - Docker Compose non installé${NC}"
    echo "  → https://docs.docker.com/compose/install/"
    ERRORS=$((ERRORS+1))
fi

# Make
echo -n "Vérification Make... "
if command -v make &>/dev/null; then
    echo -e "${GREEN}OK${NC} ($(make --version | head -1))"
else
    echo -e "${RED}ERREUR - Make non installé${NC}"
    echo "  → sudo apt-get install -y make"
    ERRORS=$((ERRORS+1))
fi

# Git
echo -n "Vérification Git... "
if command -v git &>/dev/null; then
    echo -e "${GREEN}OK${NC} ($(git --version))"
else
    echo -e "${RED}ERREUR - Git non installé${NC}"
    echo "  → sudo apt-get install -y git"
    ERRORS=$((ERRORS+1))
fi

# RAM
echo -n "Vérification RAM (minimum 8GB)... "
RAM=$(free -g | awk '/^Mem:/{print $2}')
if [ "$RAM" -ge 8 ]; then
    echo -e "${GREEN}OK${NC} (${RAM}GB disponible)"
else
    echo -e "${YELLOW}ATTENTION${NC} (${RAM}GB disponible, 8GB recommandé)"
fi

# Espace disque
echo -n "Vérification espace disque (minimum 20GB)... "
DISK=$(df -BG / | awk 'NR==2{print $4}' | sed 's/G//')
if [ "$DISK" -ge 20 ]; then
    echo -e "${GREEN}OK${NC} (${DISK}GB disponible)"
else
    echo -e "${YELLOW}ATTENTION${NC} (${DISK}GB disponible, 20GB recommandé)"
fi

# Ports
echo "Vérification des ports..."
PORTS=(443 1514 1515 3000 8080 8888 9200 55000)
for PORT in "${PORTS[@]}"; do
    echo -n "  Port $PORT... "
    if ss -tlnp | grep -q ":$PORT "; then
        echo -e "${RED}OCCUPÉ${NC}"
        ERRORS=$((ERRORS+1))
    else
        echo -e "${GREEN}Libre${NC}"
    fi
done

echo "=========================================="
if [ "$ERRORS" -eq 0 ]; then
    echo -e "${GREEN}Tous les prérequis sont satisfaits !${NC}"
    echo "Vous pouvez lancer : make deploy"
else
    echo -e "${RED}$ERRORS erreur(s) détectée(s). Corrigez-les avant de continuer.${NC}"
fi
echo "=========================================="
