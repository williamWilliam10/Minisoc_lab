# MiniSOC-Lab : SOC Solaris

Plateforme de démonstration du SOC de l'étude de cas **Solaris SAS / MERIDIAN CONSULTING**
(rapport §13.6, Annexe C.5), déployable en une seule commande sur Mac (Intel ou Apple Silicon) ou sous Linux.

**Le guide de démonstration complet se trouve dans [DEMO.md](DEMO.md)** : correspondance avec le rapport,
substitutions justifiées, démonstrations pas à pas et captures à réaliser.
La documentation technique complète (configuration de A à Z, problèmes rencontrés, tests, limites) se trouve
dans **[CONFIGURATION.md](CONFIGURATION.md)**.

## Stack

| Brique | Outil | Rapport |
|---|---|---|
| SIEM | Wazuh 4.14.11 (manager, indexer, dashboard) | §13.1, Tableau 15bis |
| IDS/IPS | Suricata 7 (substitut de FortiGuard IPS) | Lot E |
| Équivalent EDR | Agent Wazuh : FIM temps réel, hashs, réponse active | Lot D, §9.1 |
| DLP | Signatures Suricata + règles Wazuh | §9.4 |
| Serveurs surveillés | SRV-PARIS-DC01 (siège), SRV-LYON-FS01 (Lyon) | §2, Tableau 25 |
| Supervision | Zabbix 7.0 + Grafana | Lot H, §14.6 |

## Démarrage rapide

```bash
make deploy    # tout le lab (10 à 15 min au premier lancement)
make verify    # contrôle de chaque brique
make stop      # arrêt (données conservées) / make start pour relancer
make clean     # suppression complète (conteneurs, volumes, certificats)
```

| Interface | URL | Identifiants |
|---|---|---|
| Wazuh | https://localhost | admin / SecretPassword |
| Zabbix | http://localhost:8080 | Admin / zabbix |
| Grafana | http://localhost:3000 | admin / admin123 |

Prérequis : Docker Desktop ou Colima avec **8 Go de RAM alloués à Docker**, `make`, `curl`.

## Enrôler une machine externe dans le SIEM

```bash
sudo bash scripts/install-agent.sh <IP_DU_MANAGER>
```

## Auteur

William LOWE KAMGA
- GitHub : [williamWilliam10](https://github.com/williamWilliam10)
- Website : [lowewilliam.com](https://lowewilliam.com)

## Licence

MIT License
