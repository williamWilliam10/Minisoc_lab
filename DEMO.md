# MiniSOC-Lab : démonstration du SOC Solaris

> **Étude de cas Solaris SAS / MERIDIAN CONSULTING : plateforme de test du SOC (§13.6, Annexe C.5)**
>
> Ce dépôt est **l'unique projet** de la démonstration : SIEM, sonde IDS/IPS, équivalent EDR, règle DLP,
> serveurs des deux sites et supervision Zabbix/Grafana se lancent avec une seule commande (`make deploy`).
>
> **Détail technique complet (chaque fichier, chaque règle, problèmes rencontrés, tests, limites) :
> [CONFIGURATION.md](CONFIGURATION.md).**

---

## 1. Démarrage et arrêt

### Prérequis

- **Moteur Docker** : Docker Desktop (Mac) ou Colima, avec au moins **8 Go de RAM alloués à Docker**
  (Docker Desktop > Settings > Resources, ou `colima start --cpu 4 --memory 10`).
- `make`, `curl` (déjà présents sur macOS).
- Accès Internet au premier lancement (images, paquets de l'agent, signatures ET Open).

### Commandes

| Action | Commande | Effet |
|---|---|---|
| Déployer tout le lab | `make deploy` | prérequis, `.env`, certificats TLS, construction de l'image des serveurs, démarrage des 10 conteneurs, attente du SIEM, déclaration des hôtes dans Zabbix, signatures Suricata |
| Contrôler avant la soutenance | `make verify` | chaque brique doit être `[OK]` |
| État des conteneurs | `make status` | |
| Journaux en direct | `make logs` | |
| Arrêter (données conservées) | `make stop` | |
| Relancer après un arrêt | `make start` | |
| Appliquer une modification des règles/config Wazuh | `make reload-wazuh` | recopie `config/` dans le manager, valide puis redémarre les services |
| **Tout supprimer** (conteneurs, volumes, certificats) | `make clean` | équivaut à `docker compose -p minisoc -f docker-compose.wazuh.yml -f docker-compose.soc.yml -f docker-compose.zabbix.yml down -v` puis suppression de `config/wazuh_indexer_ssl_certs` |

Sans le Makefile, la commande brute est :

```bash
docker compose -p minisoc -f docker-compose.wazuh.yml -f docker-compose.soc.yml -f docker-compose.zabbix.yml up -d --build
docker compose -p minisoc -f docker-compose.wazuh.yml -f docker-compose.soc.yml -f docker-compose.zabbix.yml down -v
```

> Le premier `make deploy` prend environ 10 à 15 minutes (téléchargements). Les suivants prennent 2 à 4 minutes.
> **La veille de la soutenance** : `make deploy` puis `make verify`. Le jour J : `make start` puis `make verify`.

### Accès

| Interface | URL | Identifiants |
|---|---|---|
| Wazuh (SIEM) | https://localhost (accepter le certificat autosigné) | `admin` / `SecretPassword` |
| Zabbix | http://localhost:8080 | `Admin` / `zabbix` |
| Grafana | http://localhost:3000 | `admin` / `admin123` |

---

## 2. Architecture du lab

```mermaid
graph LR
  subgraph LAN["Réseau solaris_lan 10.200.0.0/16 (pont br-solaris)"]
    subgraph V30["10.200.30.0/24 : zone serveurs (VLAN 30 du rapport)"]
      DC["SRV-PARIS-DC01<br/>10.200.30.10<br/>agent Wazuh + agent Zabbix"]
      FS["SRV-LYON-FS01<br/>10.200.30.20<br/>agent Wazuh + agent Zabbix"]
    end
    subgraph V50["10.200.50.0/24 : zone sécurité/SOC (VLAN 50 du rapport)"]
      WM["Wazuh manager<br/>(SRV-SIEM) .10"]
      WI["Wazuh indexer .11"]
      WD["Wazuh dashboard .12"]
      ZS["Zabbix server .21"]
      ZW["Zabbix web .22"]
      GF["Grafana .23"]
      DB[(MySQL .20)]
    end
  end
  IPS["Suricata<br/>(substitut FortiGuard IPS)<br/>écoute br-solaris"]
  DC -- "journaux, FIM, réponse active" --> WM
  FS -- "journaux, FIM, réponse active" --> WM
  IPS -- "eve.json" --> WM
  WM --> WI --> WD
  ZS -- "agent Zabbix :10050" --> DC
  ZS -- "agent Zabbix :10050" --> FS
  ZS -- "checks de disponibilité" --> WM
  ZW --> ZS
  ZS --> DB
  GF --> ZW
  WM -. "alertes niveau ≥ 10 (optionnel)" .-> SL["Slack"]
```

- Le troisième octet des adresses reprend les **numéros de VLAN du plan d'adressage du rapport** (Annexe B.1,
  Tableau 23) : 30 pour les serveurs, 50 pour la sécurité/SOC, 40 pour la DMZ (destinations « référencées » de l'IPS).
- La sonde Suricata écoute le pont réseau du lab, donc **tous les flux** entre serveurs, vers le SOC et vers
  l'extérieur, comme le FortiGate placé en coupure sur les flux des deux sites.

### Compatibilité des images (Mac Intel et Apple Silicon)

Toutes les images sont **multi-architecture amd64/arm64** (vérifié sur Docker Hub) :

| Image | amd64 | arm64 |
|---|---|---|
| `wazuh/wazuh-manager`, `wazuh-indexer`, `wazuh-dashboard` **4.14.11** | ✔ | ✔ |
| `wazuh/wazuh-certs-generator:0.0.5` | ✔ | ✔ |
| `jasonish/suricata:7.0` | ✔ | ✔ |
| `zabbix/zabbix-server-mysql`, `zabbix-web-nginx-mysql` `ubuntu-7.0-latest` | ✔ | ✔ |
| `mysql:8.0` | ✔ | ✔ |
| `grafana/grafana:11.4.0` | ✔ | ✔ |
| `minisoc/solaris-host` (construite localement depuis `ubuntu:22.04`) | ✔ | ✔ |

> Le projet d'origine utilisait **Wazuh 4.7.3**, publiée **uniquement en amd64** (de même que toutes les versions
> jusqu'à 4.14.2). Il a été migré vers **4.14.11**, la version stable multi-architecture, avec la configuration
> officielle `wazuh-docker` correspondante.

---

## 3. Correspondance entre les briques du lab et le rapport

| Brique du lab | Ce qu'elle fait dans la démo | Section / lot / tableau du rapport illustré |
|---|---|---|
| **Wazuh** (manager, indexer, dashboard) | SIEM central : collecte, corrélation, alertes, MITRE ATT&CK | **§13.1** Architecture du SOC ; **Tableau 15bis** (Wazuh retenu face à Sentinel et Splunk) ; **§9.5** ; **Tableau 25** (`SRV-SIEM`) |
| Règles Wazuh `solaris_rules.xml` | Règles de détection alignées sur les scénarios prioritaires | **§13.1bis, Tableau 15ter** (sources et règles prioritaires) ; **§13.1ter, Tableau 15quater** (EBIOS RM / MITRE ATT&CK) |
| **Suricata** + `solaris.rules` + ET Open | Sonde IDS/IPS sur tous les flux, alertes vers le SIEM | **Lot E** (FortiGuard IPS du FortiGate 100F) ; **Annexe B.2, Tableau 24** (règles périmétriques, anti-exfiltration) ; **§11.13** (IDS/IPS entre zones) ; **Tableau 23** (VLAN 50 : « sondes IDS/IPS ») |
| **Agent Wazuh** sur les serveurs (FIM temps réel, base de hashs, rootcheck, réponse active) | Équivalent fonctionnel de l'EDR/XDR | **Lot D, Tableaux 9 et 9bis** (EDR, « connecteur Wazuh disponible ») ; **§9.1** (corrélation XDR) |
| **Règle DLP** (Suricata 9200020/9200021 → Wazuh 100220, corrélation 100240) | Détection de données sensibles (« confidentiel », n° de sécurité sociale) en sortie | **§9.4** DLP ; **Tableau 15quater, scénario 2** (exfiltration, T1048) ; **Tableau 15ter** (flux sortants non référencés) |
| **SRV-PARIS-DC01** | Serveur du siège, rôle contrôleur de domaine | **§2.1 / §2.3** (siège de Paris, AD sur les deux sites) ; **Tableau 25** (DC1, contrôleur de domaine Paris) |
| **SRV-LYON-FS01** | Serveur du site régional, rôle serveur de fichiers (`/srv/partage`) | **§2.1** (site de Lyon) ; **§6.4** (partage non maîtrisé depuis Lyon) ; **Tableau 25** (SRV-FICHIERS) |
| **Zabbix** (server, web, MySQL) + agents sur les deux serveurs | Supervision technique : disponibilité, performance, capacité ; supervision du SIEM lui-même | **Lot H, Tableau 20bis** (Zabbix retenu face à Centreon) ; **Tableau 15ter** priorité 3 (supervision de disponibilité) |
| **Grafana** (source de données Zabbix préconfigurée) | Tableaux de bord de mesure de la performance | **§14.6** (« tableaux de bord Grafana adossés au SIEM et aux équipements réseau ») |
| **Slack** (optionnel, `make slack`) | Remontée automatique des alertes de niveau ≥ 10 | **Annexe C.5** (« remontée d'alerte automatique vers Slack ») |
| `make verify` | Tests unitaires de chaque source de collecte | **§13.3** Plan de test global (tests unitaires des sources) |

---

## 4. Substitutions de démonstration et phrases pour l'oral

Règle suivie : **chaque fois qu'un outil retenu dans le rapport n'est pas accessible gratuitement en local, un
équivalent open source est utilisé et documenté ici.** Aucune substitution n'est implicite.

| Production (rapport) | Démo (lab) | Pourquoi |
|---|---|---|
| FortiGuard IPS sur FortiGate 100F (lot E) | Suricata 7 + ET Open + signatures Solaris | boîtier physique et licence FortiGuard |
| Microsoft Defender for Endpoint (lot D) | Agent Wazuh : FIM, hashs, rootcheck, réponse active | tenant Microsoft 365 E5 et enrôlement cloud |
| DLP (solution non nommée, §9.4) | Signatures Suricata + règles Wazuh DLP | pas de produit nommé, aucune licence locale |
| Windows Server 2022 / Active Directory (Tableau 25, lot 2) | Ubuntu 22.04 nommés SRV-PARIS-DC01 / SRV-LYON-FS01 | licences Windows Server ; Docker Desktop ne fait tourner que des conteneurs Linux |
| Wazuh hébergé en SecNumCloud 3.2 (§13.1) | Wazuh en conteneurs sur le poste | démonstration locale |
| Segmentation VLAN + pare-feu (lot A) | Réseau unique 10.200.0.0/16, plages reprenant les numéros de VLAN | simplicité du lab |
| Supervision managée MSSP 24/7 (§13) | non reproduite | service humain |
| GLPI (ticketing, lots H et I) | non inclus dans cette version | hors périmètre de la démo SOC |

### Phrases prêtes à dire

**Suricata au lieu de FortiGuard IPS.**
> « En production, nous retenons le moteur FortiGuard IPS intégré au FortiGate 100F, pour ne pas multiplier les
> équipements à administrer. Le rapport cite lui-même Suricata, au lot E, comme alternative aux capacités
> équivalentes. Sur la plateforme de test, j'utilise Suricata parce qu'un FortiGate est un boîtier physique sous
> licence. La chaîne démontrée reste celle de la production : signatures mises à jour, inspection de tous les flux
> et remontée des événements vers le SIEM pour corrélation. Seul le moteur change, pas l'architecture. Le lab
> fonctionne d'ailleurs en détection seule, ce qui correspond au mois 5 de notre plan de déploiement, avant le
> passage en blocage au mois 6. »

**Agent Wazuh au lieu de Microsoft Defender for Endpoint.**
> « Defender for Endpoint existe sous Linux, mais il exige un tenant Microsoft 365 E5 et un enrôlement cloud,
> impossibles à monter dans un lab local gratuit. Dans notre architecture, l'EDR n'est de toute façon pas isolé :
> il remonte ses alertes dans Wazuh, comme l'indique le tableau 9bis. J'utilise donc l'agent Wazuh comme capteur
> endpoint, avec surveillance d'intégrité en temps réel, détection de fichiers malveillants par hash, détection
> d'un chiffrement de masse et réponse automatique. En production, Defender ajoute l'analyse comportementale
> cloud et l'isolation de poste, mais le flux capteur endpoint, SIEM, puis réponse reste le même. »

**Règle Wazuh au lieu d'une solution DLP commerciale.**
> « Le rapport définit la politique DLP (trois niveaux de classification, contrôle systématique avant toute sortie
> des données réglementées) sans imposer d'éditeur. Je démontre ici la logique de contrôle : un fichier marqué
> "confidentiel" ou un numéro de sécurité sociale qui sort vers une destination non référencée déclenche une
> alerte DLP, puis le SIEM la corrèle avec l'alerte IPS du même flux. En production, la solution DLP retenue
> appliquera ce contrôle directement sur la messagerie, le partage de fichiers et le poste, mais le principe de
> détection et de corrélation est celui que vous voyez. »

**Serveurs Linux au lieu de Windows Server / Active Directory.**
> « Les deux serveurs portent les noms et les rôles de l'étude de cas, SRV-PARIS-DC01 pour le siège et
> SRV-LYON-FS01 pour Lyon, mais ils tournent sous Linux, car Docker sur Mac n'exécute que des conteneurs Linux et
> que Windows Server est sous licence. Les événements Windows du tableau 15ter (4720, 4728, 4769…) ne peuvent donc
> pas être reproduits à l'identique. Je les remplace par leurs équivalents Linux, et je le signale explicitement. »

**Hébergement local au lieu de SecNumCloud.**
> « Le SIEM de production est hébergé sur une offre qualifiée SecNumCloud 3.2. Ici, c'est exactement le même
> logiciel, Wazuh, déployé en local. Seul l'hébergement diffère, pas la solution. »

---

## 5. Démonstrations de supervision disponibles dès maintenant

Ces démonstrations ne nécessitent aucun scénario d'attaque. Elles prouvent que **le SOC et la supervision
fonctionnent de bout en bout**.

### 5.1 Les deux sites remontent au SIEM

- **Commande** : `make verify` (section 2 : les deux agents doivent être `Active`).
- **Où regarder (Wazuh)** : menu ☰ → *Agents management* → *Summary*. On voit `SRV-PARIS-DC01` et
  `SRV-LYON-FS01` à l'état *Active*.
- **Capture** : la liste des agents avec les deux noms des sites.

### 5.2 Surveillance d'intégrité en temps réel (équivalent EDR)

- **Commande** :
  ```bash
  docker exec srv-lyon-fs01 sh -c 'echo "modification de test" >> /srv/partage/Direction/CR_codir.txt'
  ```
- **Où regarder (Wazuh)** : ☰ → *Endpoint security* → *File Integrity Monitoring* → onglet *Events*, agent
  `SRV-LYON-FS01`. Ou bien ☰ → *Threat intelligence* → *Threat Hunting*, filtre `rule.id:550`.
- **Capture** : l'événement « Integrity checksum changed » sur `/srv/partage/Direction/CR_codir.txt`, avec
  l'ancien et le nouveau hash.

### 5.3 Supervision technique des deux sites (Zabbix)

- **Où regarder (Zabbix)** : *Monitoring* → *Hosts*. `SRV-PARIS-DC01` et `SRV-LYON-FS01` ont l'icône **ZBX
  verte**, dans les groupes *Solaris/Paris - Siege* et *Solaris/Lyon - Site regional*. Cliquez sur *Graphs*
  ou *Latest data* pour le CPU, la mémoire, le disque et le réseau.
- **Capture** : la liste des hôtes, puis un graphe CPU ou mémoire d'un serveur.

### 5.4 Panne d'un site : détection croisée Zabbix + Wazuh

- **Commande** (simule la perte du serveur de Lyon) :
  ```bash
  docker stop srv-lyon-fs01
  # attendre environ 2 minutes 30, faire les deux captures, puis :
  docker start srv-lyon-fs01
  ```
- **Où regarder (Zabbix)** : *Monitoring* → *Problems*, problème « Linux: Zabbix agent is not available »
  sur `SRV-LYON-FS01`, au bout d'environ **2 min 10**. Le problème se résout seul environ 2 minutes après
  `docker start`.
- **Où regarder (Wazuh)** : ☰ → *Agents management* → *Summary*. `SRV-LYON-FS01` passe à *Disconnected*
  au bout d'environ **1 min 50**.
- Durées mesurées sur le lab. Les délais de détection ont été raccourcis pour la démo : 1 minute au lieu de
  10 minutes côté Wazuh (`agents_disconnection_time`), et 1 minute au lieu de 3 côté Zabbix (macro
  `{$AGENT.TIMEOUT}`).
- **Message pour le jury** : la supervision technique (lot H) et la supervision de sécurité (section 13) restent
  **deux outils distincts qui partagent des flux**, comme le prévoit le rapport.

### 5.5 Supervision du SOC lui-même (SRV-SIEM)

- **Commande** :
  ```bash
  docker stop wazuh.dashboard   # environ 1 minute plus tard, faire la capture, puis :
  docker start wazuh.dashboard
  ```
- **Où regarder (Zabbix)** : *Monitoring* → *Problems*, « SIEM Wazuh : console d'analyse indisponible »
  sur `SRV-SIEM (Wazuh)`.

### 5.6 Tableaux de bord Grafana

- **Où regarder** : http://localhost:3000 → *Dashboards* → **MiniSOC Solaris – Supervision des serveurs**
  (préconstruit) : deux panneaux *Utilisation CPU* et *Mémoire disponible* pour SRV-PARIS-DC01 et SRV-LYON-FS01.
  La source **Zabbix Solaris** est préconfigurée (*Connections* → *Data sources*) ; *Explore* reste disponible pour
  des requêtes ad hoc.

---

## 6. Les quatre scénarios de l'Annexe C.5 : détection en place

La partie **détection** des quatre scénarios est déployée dans le SIEM, l'IPS et les agents, et chaque scénario
est **déclenchable automatiquement** par une commande `make`, rejouable autant de fois que voulu. Pour chaque
scénario, ce tableau indique la commande de déclenchement, ce qui alerte et où le regarder.

Dans Wazuh, le point d'entrée commun est ☰ → *Threat intelligence* → *Threat Hunting* → onglet *Events*,
avec le filtre indiqué. La vue ☰ → *Threat intelligence* → *MITRE ATT&CK* montre les techniques couvertes.

| Scénario (Annexe C.5) | Déclenchement | Technique | Règles qui alertent | Filtre |
|---|---|---|---|---|
| a. Rançongiciel | `make scenario-ransomware` | T1486 | 100120 (modification massive de fichiers, ≥ 20 en 60 s), 100121 (extension de rançongiciel) | `rule.groups:solaris_ransomware` |
| b. Téléchargement de malware (EICAR) | `make scenario-malware` | T1105 / T1204.002 | 100110 (hash connu sur l'hôte, puis suppression automatique), 100111 (menace supprimée), 100201 (signature EICAR vue par l'IPS) | `rule.groups:solaris_malware` |
| c. Exfiltration de données | `make scenario-exfil` | T1048 | 100210 (flux sortant vers destination non référencée), 100220 (DLP), **100240 (corrélation IDS/IPS + DLP)** | `rule.groups:solaris_exfil` |
| d. Compromission de compte (adaptation Linux) | `make scenario-bruteforce` | T1110 | règles Wazuh natives sshd 5760 (échecs), **5763** (force brute, avec blocage automatique 3 min par `firewall-drop`), 5715 (succès) ; Suricata 1000002 | `rule.id:5760 or rule.id:5763 or rule.id:5715` |

Pour enchaîner les quatre d'affilée : `make scenario-all`.

### Captures de preuve (écrans + vidéos)

`make capture` rejoue les quatre scénarios et, pour chacun, enregistre **une capture d'écran** et **une vidéo**
de Wazuh montrant l'état *avant* puis l'alerte qui apparaît après déclenchement ; il capture aussi la carte MITRE
ATT&CK, la supervision Zabbix (hôtes + données récentes) et le dashboard Grafana. Tout est écrit dans
`screenshots/` et `videos/` :

| Fichier | Contenu |
|---|---|
| `screenshots/c5-scenario-a-ransomware.png` + `videos/…-a-ransomware.mp4` | scénario a, alerte rançongiciel dans Wazuh |
| `screenshots/c5-scenario-b-malware.png` + `videos/…-b-malware.mp4` | scénario b, détection EICAR + suppression automatique |
| `screenshots/c5-scenario-c-exfil.png` + `videos/…-c-exfil.mp4` | scénario c, exfiltration + DLP + corrélation |
| `screenshots/c5-scenario-d-bruteforce.png` + `videos/…-d-bruteforce.mp4` | scénario d, force brute SSH + blocage + succès |
| `screenshots/c5-mitre-attck.png` | carte MITRE ATT&CK (tactiques et techniques couvertes, par agent) |
| `screenshots/monitoring-zabbix-hosts.png` | les deux serveurs supervisés par Zabbix (rôle, site, disponibilité) |
| `screenshots/monitoring-zabbix-latest-data.png` | données récentes (CPU, mémoire) des deux serveurs |
| `screenshots/monitoring-grafana-dashboard.png` | dashboard Grafana avec la métrique CPU des deux serveurs |

Pour ne (re)capturer que les vues de supervision, sans rejouer d'attaque : `bash scripts/capture/run-capture.sh static`.

> **Prérequis de capture** (une seule fois) : `cd scripts/capture && npm install && npx playwright install chromium`,
> et `ffmpeg` installé (conversion `.webm` → `.mp4`). Le lab doit être déployé (`make deploy`).

> **Scénario d, à dire au jury** : l'environnement du lab est 100 % Linux (pas de contrôleur de domaine Windows).
> Le scénario de compromission de compte est donc **adapté** en force brute SSH (plusieurs échecs puis un succès).
> Ce n'est **pas** une reproduction des événements Windows 4720/4728 ou 4662/4769 cités au tableau 15ter : c'est
> la même logique de détection (échecs répétés, puis authentification réussie sur un compte), sur la source
> équivalente Linux (`auth.log`).

---

## 7. Fichiers du projet

| Fichier | Rôle |
|---|---|
| `Makefile` | point d'entrée unique |
| `docker-compose.wazuh.yml` | SIEM Wazuh 4.14.11 + réseau `solaris_lan` |
| `docker-compose.soc.yml` | Suricata, SRV-PARIS-DC01, SRV-LYON-FS01 |
| `docker-compose.zabbix.yml` | MySQL, Zabbix server/web 7.0, Grafana |
| `hosts/` | image des serveurs (agents Wazuh et Zabbix, script de réponse active `remove-threat.sh`) |
| `config/wazuh_cluster/wazuh_manager.conf` | configuration du manager (lecture d'eve.json, réponse active, liste de hashs) |
| `config/wazuh_rules/solaris_rules.xml` | règles Solaris : EDR-équivalent, IPS, DLP, corrélation |
| `config/wazuh_lists/solaris-malware-hashes` | base de hashs malveillants (contient le hash du fichier de test EICAR) |
| `soc-config/suricata/rules/solaris.rules` | signatures IPS/DLP Solaris |
| `scripts/zabbix-setup.py` | déclaration des hôtes Zabbix par API |
| `scripts/verify.sh` | contrôle de bon fonctionnement |

### Changements par rapport au MiniSOC-Lab d'origine

- **Supprimés** : Zeek (absent du rapport), DVWA (hors scénarios), ancienne cible `linux-target`, configuration
  Suricata spécifique à `wlan0` (inopérante sous Docker sur Mac), paquets `.deb` amd64 de l'agent 4.7.3.
- **Migré** : Wazuh 4.7.3 (amd64 uniquement) → 4.14.11 (amd64/arm64).
- **Recréé** : Zabbix 7.0 sur MySQL (au lieu de PostgreSQL), avec les noms d'hôtes du rapport.
