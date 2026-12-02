#!/bin/bash
# ==========================================================================
#  MiniSOC-Lab Solaris - Verification des prerequis (macOS et Linux)
# ==========================================================================
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
ERRORS=0
ok()   { echo -e "${GREEN}OK${NC} $*"; }
warn() { echo -e "${YELLOW}ATTENTION${NC} $*"; }
ko()   { echo -e "${RED}ERREUR${NC} $*"; ERRORS=$((ERRORS+1)); }

echo "=========================================="
echo "   MiniSOC-Lab Solaris - Prerequis"
echo "=========================================="

echo -n "Docker... "
if ! command -v docker >/dev/null; then ko "Docker non installe"
elif ! docker info >/dev/null 2>&1; then ko "moteur Docker arrete (Docker Desktop ou 'colima start')"
else ok "$(docker --version)"; fi

echo -n "Docker Compose v2... "
docker compose version >/dev/null 2>&1 && ok "$(docker compose version --short)" || ko "absent"

echo -n "make, curl... "
command -v make >/dev/null && command -v curl >/dev/null && ok "" || ko "make ou curl absent"

if docker info >/dev/null 2>&1; then
  echo -n "Architecture du moteur Docker... "
  ok "$(docker info --format '{{.Architecture}}') (images du lab multi-architecture)"

  # Memoire allouee a la VM Docker (Docker Desktop / Colima), pas celle du Mac
  MEM=$(docker info --format '{{.MemTotal}}')
  MEM_GB=$((MEM / 1024 / 1024 / 1024))
  echo -n "Memoire allouee a Docker (8 Go minimum)... "
  if [ "$MEM_GB" -ge 7 ]; then ok "${MEM_GB} Go"
  else ko "${MEM_GB} Go : augmentez-la (Docker Desktop > Settings > Resources, ou 'colima start --memory 10')"; fi

  echo -n "vm.max_map_count (indexeur Wazuh, 262144 requis)... "
  MMC=$(docker run --rm alpine:3.20 sysctl -n vm.max_map_count 2>/dev/null)
  if [ "${MMC:-0}" -ge 262144 ]; then ok "$MMC"
  else
    warn "${MMC:-inconnu} : correction automatique..."
    docker run --rm --privileged alpine:3.20 sysctl -w vm.max_map_count=262144 >/dev/null 2>&1 \
      && ok "fixe a 262144 (a refaire apres redemarrage de la VM Docker)" \
      || ko "impossible : 'colima ssh -- sudo sysctl -w vm.max_map_count=262144'"
  fi
fi

echo "Ports locaux utilises par le lab..."
for PORT in 443 1514 1515 3000 8080 9200 10051 55000; do
  if [ -n "$(docker ps -q --filter publish="$PORT" 2>/dev/null)" ]; then
    # Port publie par un conteneur (le lab deja lance) : pas un conflit
    echo -e "  port $PORT ${GREEN}utilise par le lab ($(docker ps --filter publish="$PORT" --format '{{.Names}}' | head -1))${NC}"
  elif lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    ko "  port $PORT deja occupe par une autre application ($(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN | awk 'NR==2{print $1}'))"
  else
    echo -e "  port $PORT ${GREEN}libre${NC}"
  fi
done

echo "=========================================="
if [ "$ERRORS" -eq 0 ]; then echo -e "${GREEN}Prerequis satisfaits.${NC}"; exit 0
else echo -e "${RED}$ERRORS erreur(s) a corriger avant 'make deploy'.${NC}"; exit 1; fi
