# MiniSOC-Lab

Un SOC (Security Operations Center) complet déployable en une seule commande, conçu pour l'apprentissage et la démonstration des pratiques de cybersécurité.

## Architecture

```mermaid
graph TB
    subgraph MiniSOC-Lab
        subgraph SIEM
            W[Wazuh Manager]
            WI[Wazuh Indexer]
            WD[Wazuh Dashboard]
        end
        subgraph Supervision
            Z[Zabbix]
            G[Grafana]
        end
        subgraph Réseau
            S[Suricata IDS/IPS]
            ZK[Zeek]
        end
        subgraph Cibles
            LT[Linux Target]
            DVWA[DVWA]
        end
    end

    W --> WI
    WI --> WD
    S --> W
    ZK --> W
    LT --> W
    Z --> G
```

## Stack technique

| Outil | Rôle |
|-------|------|
| Wazuh | SIEM, détection d'intrusion, conformité |
| Suricata | IDS/IPS réseau |
| Zeek | Analyse comportementale réseau |
| Zabbix | Supervision infrastructure |
| Grafana | Visualisation métriques |
| DVWA | Application web vulnérable (cible) |
| Linux Target | Serveur Linux (cible) |

## Prérequis

- Docker >= 24.0
- Docker Compose >= 2.0
- make
- git
- 8GB RAM minimum
- 20GB espace disque

### Installation des prérequis

```bash
# Ubuntu/Debian
sudo apt-get install -y docker.io docker-compose-v2 make git

# Démarrer Docker
sudo systemctl start docker
sudo systemctl enable docker
```

## Déploiement

```bash
# Cloner le projet
git clone https://github.com/williamWilliam10/Minisoc_lab.git
cd Minisoc_lab

# Vérifier les prérequis
make check

# Déployer le SOC complet
make deploy
```

## Accès aux interfaces

| Interface | URL | Login | Password |
|-----------|-----|-------|----------|
| Wazuh Dashboard | https://localhost | admin | SecretPassword |
| Grafana | http://localhost:3000 | admin | admin123 |
| Zabbix | http://localhost:8080 | Admin | zabbix |
| DVWA | http://localhost:8888 | admin | password |

## Commandes disponibles

```bash
make help            # Affiche toutes les commandes
make check           # Vérifie les prérequis
make deploy          # Déploie le SOC complet
make install-agents  # Installe les agents Wazuh
make stop            # Arrête tous les services
make restart         # Redémarre tous les services
make status          # Affiche l'état des conteneurs
make logs            # Affiche les logs en temps réel
make clean           # Supprime tout
```

## Installation de l'agent Wazuh sur une cible externe

```bash
sudo bash scripts/install-agent.sh <IP_DU_MANAGER>
```

## Scénarios d'attaque

### Scan de ports
```bash
nmap -sS <IP_CIBLE>
```

### Brute force SSH
```bash
hydra -l root -P /usr/share/wordlists/rockyou.txt ssh://<IP_CIBLE>
```

### Attaque web sur DVWA
```bash
# Ouvrir http://localhost:8888
# Login : admin / password
# Tester SQLi, XSS, CSRF...
```

## Auteur

William LOWE KAMGA
- GitHub : [williamWilliam10](https://github.com/williamWilliam10)
- Website : [lowewilliam.com](https://lowewilliam.com)

## Licence

MIT License
