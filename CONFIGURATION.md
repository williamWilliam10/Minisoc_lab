# MiniSOC-Lab Solaris : documentation technique complète

> Ce document décrit **toute la configuration du lab, de A à Z** : ce qui a été fait, où, comment et pourquoi.
> [DEMO.md](DEMO.md) est le guide de soutenance (correspondance avec le rapport, phrases pour l'oral, démos).
> Ce document-ci sert à répondre aux questions techniques du jury.

## Sommaire

1. [Vue d'ensemble et flux](#1-vue-densemble-et-flux)
2. [Réseau](#2-réseau)
3. [SIEM Wazuh](#3-siem-wazuh)
4. [Serveurs SRV-PARIS-DC01 et SRV-LYON-FS01](#4-serveurs-srv-paris-dc01-et-srv-lyon-fs01)
5. [Sonde IDS/IPS Suricata](#5-sonde-idsips-suricata)
6. [Supervision Zabbix](#6-supervision-zabbix)
7. [Grafana](#7-grafana)
8. [Makefile et scripts](#8-makefile-et-scripts)
9. [Problèmes rencontrés et corrections](#9-problèmes-rencontrés-et-corrections)
10. [Tests réalisés et résultats](#10-tests-réalisés-et-résultats)
11. [Limites connues du lab](#11-limites-connues-du-lab)
12. [Questions probables du jury](#12-questions-probables-du-jury)
13. [Captures de preuve automatisées](#13-captures-de-preuve-automatisées)

---

## 1. Vue d'ensemble et flux

Le lab compte **10 conteneurs**, répartis dans trois fichiers docker-compose et lancés ensemble par le Makefile sous
un seul projet Docker nommé `minisoc` :

| Fichier | Conteneurs |
|---|---|
| `docker-compose.wazuh.yml` | `wazuh.manager`, `wazuh.indexer`, `wazuh.dashboard` (et définition du réseau commun) |
| `docker-compose.soc.yml` | `suricata`, `srv-paris-dc01`, `srv-lyon-fs01` |
| `docker-compose.zabbix.yml` | `mysql-server`, `zabbix-server`, `zabbix-web`, `grafana` |

Comme les trois fichiers sont passés ensemble à `docker compose -p minisoc -f … -f … -f …`, Docker les fusionne
en une seule application : réseau, volumes et noms DNS sont partagés.

### Qui parle à qui

| Source | Destination | Port | Contenu |
|---|---|---|---|
| Agents Wazuh (2 serveurs) | wazuh.manager | 1515/tcp | enrôlement (obtention de la clé de l'agent) |
| Agents Wazuh | wazuh.manager | 1514/tcp | journaux, événements FIM, inventaire (chiffré) |
| wazuh.manager | agents | via 1514 | ordres de réponse active, configuration |
| Suricata | wazuh.manager | volume partagé `suricata-logs` | fichier `eve.json` |
| wazuh.manager (Filebeat) | wazuh.indexer | 9200/tcp (TLS) | alertes à indexer |
| wazuh.dashboard | wazuh.indexer / manager | 9200 / 55000 (TLS) | consultation des alertes / API |
| zabbix-server | agents Zabbix (2 serveurs) | 10050/tcp | collecte passive des métriques |
| zabbix-server | wazuh.manager, indexer, dashboard | 1514, 55000, 9200, 5601 | tests de disponibilité (« simple checks ») |
| zabbix-server, zabbix-web | mysql-server | 3306/tcp | base de données Zabbix |
| grafana | zabbix-web | 8080/tcp | API Zabbix |
| wazuh.manager | Slack (Internet) | 443/tcp | alertes de niveau ≥ 10 (si activé) |

### Ports publiés sur le Mac

| Port | Service |
|---|---|
| 443 | console Wazuh (dashboard, port interne 5601) |
| 1514, 1515 | manager Wazuh (pour enrôler une machine externe) |
| 514/udp | réception syslog Wazuh (non utilisée dans la démo) |
| 55000 | API Wazuh |
| 9200 | indexeur Wazuh |
| 8080 | console Zabbix |
| 10051 | serveur Zabbix (agents actifs externes) |
| 3000 | Grafana |

---

## 2. Réseau

Défini une seule fois, dans `docker-compose.wazuh.yml` (fichier toujours chargé en premier) :

```yaml
networks:
  default:
    name: solaris_lan
    driver: bridge
    driver_opts:
      com.docker.network.bridge.name: br-solaris
    ipam:
      config:
        - subnet: 10.200.0.0/16
          ip_range: 10.200.250.0/24
          gateway: 10.200.0.1
```

- **`name: solaris_lan`** : nom fixe, pour pouvoir y attacher des conteneurs ponctuels (le script Zabbix,
  `make verify`).
- **`bridge.name: br-solaris`** : nom fixe de l'interface réseau dans la VM Docker. Suricata écoute cette
  interface ; sans nom fixe, Docker génère un nom aléatoire (`br-3f2a…`).
- **`ip_range: 10.200.250.0/24`** : les conteneurs sans adresse fixe (conteneurs ponctuels) reçoivent une
  adresse dans cette plage, pour ne jamais entrer en collision avec les adresses fixes.
- **Adresses fixes** : le troisième octet reprend les numéros de VLAN du plan d'adressage du rapport (Annexe B.1,
  Tableau 23).

| Plage | Équivalent rapport | Conteneurs |
|---|---|---|
| 10.200.30.0/24 | VLAN 30 Serveurs | SRV-PARIS-DC01 `.10`, SRV-LYON-FS01 `.20` |
| 10.200.40.0/24 | VLAN 40 DMZ | (vide) : destinations « référencées » pour l'IPS |
| 10.200.50.0/24 | VLAN 50 Sécurité/SOC | wazuh.manager `.10`, indexer `.11`, dashboard `.12`, mysql `.20`, zabbix-server `.21`, zabbix-web `.22`, grafana `.23` |
| 10.200.250.0/24 | — | adresses dynamiques |

**Simplification assumée** : c'est un seul réseau plat (un seul pont), sans routage ni filtrage entre « VLAN ».
La segmentation du lot A et les règles de pare-feu de l'Annexe B.2 ne sont pas reproduites.

---

## 3. SIEM Wazuh

### 3.1 Version : passage de 4.7.3 à 4.14.11

Les images Docker Wazuh 4.7.3 du projet d'origine n'existent **qu'en amd64**. J'ai vérifié sur Docker Hub : toutes
les versions jusqu'à 4.14.2 sont amd64 uniquement, et la 4.14.3 est la première multi-architecture (amd64 + arm64).
Le lab utilise **4.14.11**, la plus récente de la branche 4.x stable, pour fonctionner sur Mac Intel comme sur Mac
Apple Silicon.

Les fichiers `config/wazuh_indexer/wazuh.indexer.yml`, `config/wazuh_dashboard/*` et la base de
`config/wazuh_cluster/wazuh_manager.conf` sont repris **tels quels** du dépôt officiel `wazuh-docker`, tag
`v4.14.11`, configuration `single-node`. `internal_users.yml` et `certs.yml` étaient déjà identiques.

### 3.2 Certificats TLS

Les trois composants Wazuh communiquent en TLS. Les certificats sont générés au premier `make deploy` par l'image
officielle `wazuh/wazuh-certs-generator:0.0.5` (multi-architecture), à partir de `config/certs.yml`, qui
déclare les noms `wazuh.indexer`, `wazuh.manager` et `wazuh.dashboard`.

**Adaptation Mac** : le générateur fait des `chown`, que les partages de fichiers macOS (Colima, Docker Desktop)
refusent. `make certs` génère donc les certificats dans un volume Docker temporaire (`minisoc_certs_tmp`), les
extrait par `tar` vers `config/wazuh_indexer_ssl_certs/`, applique `chmod 644`, puis supprime le volume. Ce dossier
est exclu de git (`.gitignore`).

> `chmod 644` rend les clés privées lisibles par tous les utilisateurs du Mac. C'est acceptable pour un lab, pas
> en production.

### 3.3 Modifications de la configuration du manager (`config/wazuh_cluster/wazuh_manager.conf`)

Base : le fichier officiel 4.14.11. Il active par défaut la collecte des journaux, l'inventaire (syscollector),
la détection de rootkits (rootcheck), l'évaluation de conformité (SCA), la détection de vulnérabilités et la
surveillance d'intégrité (FIM).

Six ajouts Solaris :

| # | Bloc | Rôle |
|---|---|---|
| 1 | `<list>etc/lists/solaris-malware-hashes</list>` dans `<ruleset>` | déclare la base de hashs malveillants utilisée par la règle 100110 |
| 2 | `<force>` dans `<auth>` (`disconnected_time enabled="no"`, `after_registration_time 0`) | un serveur recréé (`docker compose up`) peut se réenrôler **immédiatement** sous le même nom ; sinon, Wazuh refuse un nom déjà utilisé pendant 1 heure |
| 3 | `<command>remove-threat</command>` + `<active-response>` sur la règle **100110** | exécute `remove-threat.sh` sur l'agent concerné (`location local`) dès qu'un fichier malveillant est détecté |
| 4 | `<active-response>` `firewall-drop` sur la règle **5763** (`timeout 180`) | bloque pendant 3 minutes, par iptables sur le serveur attaqué, l'IP source d'une attaque par force brute SSH |
| 5 | `<localfile>` `json` sur `/var/log/suricata/eve.json` | le manager lit directement les événements Suricata, via le volume partagé `suricata-logs` monté en lecture seule. C'est l'équivalent de la remontée syslog d'un FortiGate vers le SIEM |
| 6 | `<agents_disconnection_time>1m</agents_disconnection_time>` (10m par défaut) | un serveur arrêté passe à *Disconnected* en ~2 minutes au lieu de 10, pour la démo de panne |

### 3.4 Comment la configuration arrive dans le manager

`docker-compose.wazuh.yml` monte trois fichiers du dépôt dans `/wazuh-config-mount/` :

```
config/wazuh_cluster/wazuh_manager.conf       -> /wazuh-config-mount/etc/ossec.conf
config/wazuh_rules/solaris_rules.xml          -> /wazuh-config-mount/etc/rules/solaris_rules.xml
config/wazuh_lists/solaris-malware-hashes     -> /wazuh-config-mount/etc/lists/solaris-malware-hashes
```

À la **création** du conteneur, le script d'initialisation de l'image copie `/wazuh-config-mount/*` dans
`/var/ossec/`. **Attention** : il ne le refait pas lors d'un simple redémarrage, car `/var/ossec/etc` est un volume
persistant. Après toute modification de ces fichiers, il faut lancer :

```bash
make reload-wazuh
```

Cette commande recopie les fichiers, **valide** la configuration (`wazuh-analysisd -t`) et redémarre les services
Wazuh. En cas d'erreur de syntaxe, le message s'affiche et les services ne sont pas redémarrés.

### 3.5 Règles de détection Solaris (`config/wazuh_rules/solaris_rules.xml`)

Plage d'identifiants réservée aux règles locales : 100100 à 100299. Les descriptions sont sans accents, par
prudence vis-à-vis du moteur de règles.

**Équivalent EDR (lot D)**, à partir des événements FIM des agents :

| ID | Niveau | Logique | MITRE |
|---|---|---|---|
| 100110 | 13 | enfant des règles 554 (fichier ajouté) et 550 (fichier modifié) : le **MD5** du fichier figure dans `solaris-malware-hashes`. Déclenche la réponse active `remove-threat` | T1204.002 |
| 100111 | 12 | enfant de 657 (journal de réponse active) contenant « Successfully removed threat » : la menace a été supprimée | — |
| 100112 | 12 | idem avec « Error removing threat » : échec de la suppression | — |
| 100120 | 12 | **comportementale** : au moins 20 événements FIM (groupe `syscheck_file`) en moins de 60 s sur le même hôte (`same_location`). Signature d'un chiffrement de masse | T1486 |
| 100121 | 12 | enfant de 554 : fichier créé avec une extension typique de rançongiciel (`.encrypted`, `.locked`, `.crypt`, `.enc`, `.ransom`) | T1486 |

**IDS/IPS (lot E) et DLP (§9.4)**, à partir des alertes Suricata (règle native Wazuh 86601 « Suricata: Alert ») :

| ID | Niveau | Logique | MITRE |
|---|---|---|---|
| 100200 | 8 | enfant de 86601 : la signature Suricata commence par `SOLARIS`. Parent des règles suivantes | — |
| 100201 | 12 | signature 9200001 : malware EICAR vu dans un flux | T1105 |
| 100210 | 9 | signatures 9200010/11/12 : flux sortant vers une destination non référencée. Groupe `solaris_exfil` | T1048 |
| 100220 | 12 | signatures 9200020/21 : DLP (« confidentiel » ou numéro de sécurité sociale en sortie). Groupes `solaris_dlp`, `solaris_exfil` | T1048 |
| 100240 | 14 | **corrélation** : 2 alertes du groupe `solaris_exfil` en moins de 5 minutes, **même IP source** (`same_field src_ip`) et **signatures différentes** (`different_field alert.signature_id`), donc un flux sortant non référencé ET une donnée sensible | T1048 |

Fonctionnement de la corrélation 100240 : lorsqu'un serveur envoie un fichier « confidentiel » par FTP vers une
destination non référencée, Suricata lève deux signatures (9200010 et 9200020). Wazuh produit d'abord l'alerte
100210 (niveau 9). À l'arrivée de la seconde, la règle de corrélation prend le dessus et produit l'alerte 100240
(niveau 14). C'est le cas d'usage « corrélation des alertes IDS/IPS avec les flux sortants vers des destinations
non référencées » du tableau 15ter.

**Règles natives Wazuh utilisées sans modification** (scénario de compromission de compte) : 5710 (connexion SSH
avec un utilisateur inexistant), 5760 (échec d'authentification SSH), 5763 (force brute SSH, plusieurs échecs
rapprochés), 5715 (authentification SSH réussie), 550/553/554 (FIM), 510 (rootcheck).

### 3.6 Base de hashs (`config/wazuh_lists/solaris-malware-hashes`)

Format liste CDB Wazuh `clé:valeur`. Elle contient une seule entrée :
`44d88612fea8a8f36de82e1278abb02f:EICAR-Test-File`, le MD5 officiel du fichier de test EICAR. On peut y ajouter
d'autres hashs (une ligne chacun), puis lancer `make reload-wazuh`. En production, ce rôle est tenu par le
renseignement sur les menaces de l'EDR.

### 3.7 Remontée Slack (Annexe C.5)

`make slack` ajoute dans l'`ossec.conf` du manager, à chaud, le bloc d'intégration native Wazuh suivant :

```xml
<integration>
  <name>slack</name>
  <hook_url>SLACK_WEBHOOK_URL du .env</hook_url>
  <level>SLACK_ALERT_LEVEL du .env (10 par défaut)</level>
  <alert_format>json</alert_format>
</integration>
```

Le webhook n'est jamais écrit dans le dépôt : il reste dans `.env`, exclu de git. `make deploy`, `make start` et
`make reload-wazuh` relancent automatiquement `make slack` si la variable est renseignée.
**Non testé dans ce lab**, faute de webhook Slack.

---

## 4. Serveurs SRV-PARIS-DC01 et SRV-LYON-FS01

Les deux serveurs utilisent **la même image** `minisoc/solaris-host`, construite depuis `hosts/`. Seuls changent
le nom d'hôte, l'adresse IP et les variables `SITE` et `ROLE`.

### 4.1 Image (`hosts/Dockerfile`)

- Base `ubuntu:22.04` (multi-architecture).
- Paquets : `openssh-server`, `rsyslog` (journaux), `iptables` (réponse active), `jq` (lecture du JSON dans
  `remove-threat.sh`), `zabbix-agent` (paquet Ubuntu, version **5.0.17**), outils réseau.
- **Agent Wazuh 4.14.11** installé depuis le dépôt APT officiel `packages.wazuh.com/4.x`, avec vérification de la
  clé GPG. La version de l'agent est identique à celle du manager (un agent ne doit pas être plus récent que son
  manager).
- `hosts/agent-solaris.conf` est ajouté à la fin de `/var/ossec/etc/ossec.conf` (voir 4.2).
- `hosts/remove-threat.sh` est copié dans `/var/ossec/active-response/bin/` (propriétaire `root:wazuh`, droits 750).
- Arborescence métier créée : `/srv/partage/{Direction,Tracabilite,RH}`, `/srv/sysvol`.

### 4.2 Configuration de l'agent Wazuh (`hosts/agent-solaris.conf`)

```xml
<syscheck>
  <directories realtime="yes" check_all="yes">/srv</directories>
  <directories realtime="yes" check_all="yes">/home,/root</directories>
  <ignore type="sregex">\.bash_history$|\.viminfo$|\.lesshst$</ignore>
</syscheck>
<localfile> syslog /var/log/auth.log </localfile>
<localfile> syslog /var/log/syslog </localfile>
```

- **`realtime="yes"`** : FIM en temps réel (inotify). Une création ou modification de fichier est signalée en
  1 à 2 secondes, au lieu d'attendre le scan périodique de 12 heures. C'est ce qui rend le comportement proche
  d'un EDR.
- **`check_all="yes"`** : hashs MD5/SHA1/SHA256, taille, propriétaire, droits, date. Le MD5 sert à la règle 100110.
- **`auth.log`** : source des événements SSH (scénario de compromission de compte).
- Restent actifs par défaut sur l'agent : rootcheck (rootkits), SCA (conformité CIS), syscollector (inventaire
  matériel, paquets, ports, processus), et la lecture de `active-responses.log`.

### 4.3 Démarrage (`hosts/entrypoint.sh`)

Dans l'ordre :

1. Création, au premier démarrage seulement, de données fictives : `LISEZMOI.txt`, 30 « bordereaux de suivi de
   déchets » dans `Tracabilite/`, un compte rendu de codir.
2. Démarrage de `rsyslogd` (le module `imklog` est désactivé, car il n'a pas accès au noyau dans un conteneur).
3. Démarrage de `sshd`.
4. Agent Zabbix : écriture de `Server=` et `ServerActive=zabbix-server` et de `Hostname=` (nom du conteneur) dans
   `zabbix_agentd.conf`, puis lancement.
5. Agent Wazuh : écriture de l'adresse du manager (`wazuh.manager`), ajout de `<agent_name>` (nom d'hôte) dans
   `<enrollment>`, puis `wazuh-control start`. L'agent s'enrôle seul auprès du manager (port 1515) :
   l'enrôlement sans mot de passe est le réglage par défaut de wazuh-docker.
6. Le conteneur reste vivant en affichant `ossec.log` (`docker logs srv-lyon-fs01` montre donc l'activité de
   l'agent).

Paramètres Compose de ces conteneurs :
- **`hostname: SRV-PARIS-DC01` / `SRV-LYON-FS01`** : ce nom devient le nom de l'agent dans Wazuh et de l'hôte
  dans Zabbix.
- **`init: true`** : un mini-processus init (tini) récupère les processus zombies laissés par les démons.
- **`cap_add: NET_ADMIN`** : nécessaire pour que la réponse active `firewall-drop` puisse ajouter une règle
  iptables.
- **`build: ./hosts` sur les deux services**, avec le même nom d'image : la seconde construction utilise le cache.
  Sans `build` sur SRV-LYON-FS01, Compose essayait de télécharger l'image sur Docker Hub.

### 4.4 Réponse active `remove-threat.sh`

1. Lit sur l'entrée standard le message JSON envoyé par l'agent Wazuh (protocole des réponses actives depuis
   Wazuh 4.2).
2. Extrait `command` et `parameters.alert.syscheck.path` (le fichier signalé), avec `jq`.
3. **Garde-fou** : supprime uniquement si le chemin est sous `/srv/`, `/home/` ou `/root/` (les répertoires
   surveillés). Tout autre chemin est refusé et journalisé.
4. `rm -f` sur le fichier, puis écriture dans `/var/ossec/logs/active-responses.log` d'une ligne contenant
   « Successfully removed threat » ou « Error removing threat » suivie du JSON reçu.
5. L'agent lit ce journal et le renvoie au SIEM, ce qui déclenche les règles 100111/100112. La description de
   l'alerte reprend le chemin, grâce au JSON présent dans la ligne.

---

## 5. Sonde IDS/IPS Suricata

### 5.1 Conteneur

```yaml
image: jasonish/suricata:7.0          # image communautaire de référence, amd64/arm64
network_mode: host                    # partage le réseau de la VM Docker pour voir br-solaris
cap_add: [NET_ADMIN, NET_RAW, SYS_NICE]
command: -i br-solaris
         -s /opt/solaris-rules/solaris.rules
         --set vars.address-groups.HOME_NET=[10.200.30.0/24,10.200.50.0/24]
         --set vars.address-groups.EXTERNAL_NET=!$HOME_NET
         --set vars.address-groups.REFERENCED_NET=[10.200.40.0/24]
         --set default-packet-size=65535
```

- **`network_mode: host`** : sous Docker Desktop ou Colima, l'« hôte » est la VM Linux qui fait tourner Docker,
  pas macOS. Le pont `br-solaris` y est visible, ce qui permet à Suricata de voir **tous les paquets** échangés
  sur le réseau du lab, comme une sonde sur un port miroir.
- **`-s`** : ajoute les signatures Solaris **en plus** des signatures de la configuration par défaut de l'image
  (`/var/lib/suricata/rules/suricata.rules`, remplies par `suricata-update`).
- **Variables** :
  - `HOME_NET` : réseaux internes Solaris (serveurs et SOC) ;
  - `REFERENCED_NET` : destinations externes autorisées (DMZ / partenaires validés) ;
  - **destination non référencée** = toute adresse hors de `HOME_NET` et hors de `REFERENCED_NET`, soit
    `![$HOME_NET,$REFERENCED_NET]` dans les signatures.
- **`default-packet-size=65535`** : voir le problème n° 6 en section 9.
- La configuration générale (`suricata.yaml`) est celle **par défaut de l'image** : sortie `eve.json` avec les
  alertes, HTTP, DNS, TLS, fichiers et flux. L'ancien `suricata.yaml` du projet, réduit à 35 lignes et lié à
  `wlan0`, a été supprimé.
- Les signatures Solaris sont montées en lecture seule dans `/opt/solaris-rules` : voir le problème n° 4.

### 5.2 Signatures

**Emerging Threats Open** (environ 53 000 signatures), téléchargées par `make suricata-update`
(`suricata-update`), puis Suricata est redémarré. C'est l'équivalent du flux de signatures FortiGuard. Les
signatures sont stockées dans le volume `suricata-lib` et survivent aux redémarrages.

**Signatures Solaris** (`soc-config/suricata/rules/solaris.rules`) :

| SID | Message | Logique |
|---|---|---|
| 1000001 | Scan de ports SYN | plus de 20 SYN en 3 s depuis la même source vers HOME_NET (reprise du projet d'origine) |
| 1000002 | Tentatives répétées de connexion SSH | plus de 5 SYN vers le port 22 en 60 s depuis la même source (reprise) |
| 9200001 | Signature de malware EICAR | la chaîne `EICAR-STANDARD-ANTIVIRUS-TEST-FILE` dans un flux TCP vers HOME_NET |
| 9200010 | Dépôt FTP sortant vers destination non référencée | commande `STOR` vers le port 21 d'une destination non référencée |
| 9200011 | Envoi HTTP PUT/POST sortant vers destination non référencée | méthode HTTP PUT ou POST |
| 9200012 | Volume sortant important vers destination non référencée | plus de 100 Ko envoyés sur un port autre que 21/80/443 (au plus 1 alerte par source et par 5 min) |
| 9200020 | DLP : fichier marqué CONFIDENTIEL | mot « confidentiel » (sans tenir compte de la casse) dans un flux sortant non référencé : nom de fichier FTP/HTTP ou contenu |
| 9200021 | DLP : numéro de sécurité sociale (NIR) | expression régulière sur 15 chiffres au format NIR (sexe 1/2, année, mois 01-12, département dont 2A/2B, commune, ordre, clé, espaces facultatifs) |

Les signatures DLP sont limitées à 1 alerte par source et par minute (`threshold type limit`) pour éviter
d'inonder le SIEM.

Les deux signatures DVWA (SQLi, XSS) du projet d'origine ont été retirées, comme DVWA.

### 5.3 Mode de fonctionnement : IDS, pas IPS en coupure

Suricata **observe** une copie du trafic du pont : il alerte mais **ne bloque pas** (mode IDS). Le rapport
prévoit un IPS « en coupure », en blocage actif. Dans le lab, le blocage est assuré par la **réponse active
Wazuh** (`firewall-drop`), pas par Suricata. Le plan de déploiement du rapport (lot E) prévoit d'ailleurs une phase
« détection seule » au mois 5, avant le blocage au mois 6.

---

## 6. Supervision Zabbix

### 6.1 Conteneurs (`docker-compose.zabbix.yml`)

| Conteneur | Image | Réglages notables |
|---|---|---|
| `mysql-server` | `mysql:8.0` | `utf8mb4` / `utf8mb4_bin` (exigé par Zabbix), `log-bin-trust-function-creators=1` (nécessaire à l'import du schéma Zabbix), données dans le volume `zabbix-mysql-data` |
| `zabbix-server` | `zabbix/zabbix-server-mysql:ubuntu-7.0-latest` (7.0.32 LTS) | crée et initialise la base au premier démarrage |
| `zabbix-web` | `zabbix/zabbix-web-nginx-mysql:ubuntu-7.0-latest` | interface web sur 8080, fuseau `Europe/Paris`, nom affiché « MiniSOC Solaris » |

Les identifiants de base viennent du `.env` (`MYSQL_*`), avec des valeurs par défaut identiques à celles de
`.env.example`. Le projet d'origine utilisait PostgreSQL : la maquette décrite (« mysql-server ») a été recréée
avec MySQL.

### 6.2 Agents

L'agent Zabbix tourne **dans** chaque serveur (voir 4.3). Il mesure donc les ressources vues par ce serveur et
porte exactement le même nom d'hôte que l'agent Wazuh. Version de l'agent : 5.0.17 (paquet Ubuntu 22.04). Le
serveur Zabbix 7.0 supporte officiellement les agents plus anciens.

### 6.3 Configuration automatique (`scripts/zabbix-setup.py`, `make zabbix-setup`)

Le script Python, sans dépendance externe, s'exécute dans un conteneur `python:3.12-alpine` attaché à
`solaris_lan` (rien à installer sur le Mac). Il utilise l'**API JSON-RPC** de Zabbix 7.0 (authentification
`Bearer`) et peut être relancé sans risque : il crée ce qui manque et met à jour le reste.

1. Attend que l'API réponde (jusqu'à 5 minutes), puis se connecte avec `Admin` / `zabbix`.
2. Crée les groupes d'hôtes `Solaris/Paris - Siege`, `Solaris/Lyon - Site regional` et `Solaris/SOC`.
3. Crée ou met à jour **SRV-PARIS-DC01** (10.200.30.10) et **SRV-LYON-FS01** (10.200.30.20) :
   - interface agent sur l'IP fixe, port 10050 ;
   - modèle officiel **« Linux by Zabbix agent »** : CPU, mémoire, disques, réseau, processus, disponibilité de
     l'agent, avec les triggers associés ;
   - étiquettes `site` et `role`, description ;
   - macro d'hôte **`{$AGENT.TIMEOUT}=1m`** (3m par défaut), pour signaler un agent injoignable plus vite pendant
     la démo.
4. Crée **SRV-SIEM (Wazuh)**, nom repris du Tableau 25 du rapport, avec 4 « simple checks »
   `net.tcp.service[tcp,IP,port]` toutes les 30 s (1 = joignable, 0 = indisponible), chacun associé à un trigger
   `max(...,#2)=0` (deux échecs consécutifs) :

   | Contrôle | Trigger | Sévérité |
   |---|---|---|
   | manager 1514 (réception des agents) | SIEM Wazuh : réception des journaux des agents indisponible | Haute |
   | manager 55000 (API) | SIEM Wazuh : API du manager indisponible | Moyenne |
   | indexer 9200 | SIEM Wazuh : indexeur des alertes indisponible | Haute |
   | dashboard 5601 | SIEM Wazuh : console d'analyse indisponible | Moyenne |

5. **Supprime l'hôte par défaut « Zabbix server »** : il attend un agent local qui n'existe pas dans ce lab et
   afficherait une fausse alerte permanente.

`make verify` relance ce script avec l'option `--check` : disponibilité des agents, état des 4 contrôles de
SRV-SIEM et liste des problèmes ouverts.

---

## 7. Grafana

- Image `grafana/grafana:11.4.0`. Le plugin **`alexanderzobnin-zabbix-app` est épinglé en version `5.2.1`**
  dans `GF_INSTALL_PLUGINS` (accès Internet nécessaire au démarrage). La version la plus récente (6.x) exige
  Grafana ≥ 11.6 : sous Grafana 11.4 son module frontend ne se charge pas (404 sur `@grafana/runtime/unstable`)
  et la datasource apparaît « introuvable » alors même que le backend répond. La 5.2.1 (compatible Grafana
  ≥ 10.4.8) est la dernière version qui fonctionne avec 11.4 — voir le journal, problème 12.
- Provisionnement automatique (`config/grafana/provisioning/`) :
  - `plugins/zabbix.yml` : active l'application Zabbix ;
  - `datasources/zabbix.yml` : crée la source **« Zabbix Solaris »** (uid `zabbix_solaris`,
    `http://zabbix-web:8080/api_jsonrpc.php`, compte `Admin`). Le mot de passe est injecté par la variable
    d'environnement `ZABBIX_PASSWORD` et n'est pas écrit dans le fichier.
  - `dashboards/dashboards.yml` + `dashboards/solaris-supervision.json` : **tableau de bord préconstruit**
    « MiniSOC Solaris – Supervision des serveurs » (uid `solaris-supervision`), deux panneaux séries
    temporelles : *Utilisation CPU* et *Mémoire disponible* pour SRV-PARIS-DC01 et SRV-LYON-FS01 (filtres par
    expression régulière `/Solaris.*/` sur le groupe et `/SRV-.*/` sur l'hôte).

> Si le plugin a déjà été installé en 6.x dans le volume `grafana-data`, changer la variable ne le rétrograde
> pas : supprimer le dossier du plugin du volume puis recréer le conteneur —
> `docker exec grafana rm -rf /var/lib/grafana/plugins/alexanderzobnin-zabbix-app` puis
> `docker compose … up -d --force-recreate grafana`.

---

## 8. Makefile et scripts

| Cible | Ce qu'elle fait |
|---|---|
| `make deploy` | enchaîne `check`, `env`, `certs`, `up`, `wait-wazuh`, `zabbix-setup` et `suricata-update`, plus `slack` si configuré, puis affiche les accès |
| `make check` | `scripts/check-prerequisites.sh` : Docker démarré, Compose v2, mémoire allouée à Docker ≥ 7 Go, `vm.max_map_count` ≥ 262144 (corrigé automatiquement sinon), ports libres ou déjà utilisés par le lab |
| `make env` | copie `.env.example` vers `.env` si absent |
| `make certs` | génère les certificats TLS (voir 3.2) s'ils n'existent pas |
| `make up` | `docker compose … up -d --build` |
| `make wait-wazuh` | attend jusqu'à 7 min 30 que le moteur d'analyse Wazuh tourne et que la console réponde |
| `make reload-wazuh` | applique une modification de `config/` au manager (voir 3.4) |
| `make zabbix-setup` | configure Zabbix (voir 6.3) |
| `make suricata-update` | télécharge ET Open puis redémarre Suricata ; si Internet est absent, seules les signatures Solaris restent actives |
| `make slack` | active la remontée Slack (voir 3.7) |
| `make verify` | `scripts/verify.sh` : état des 10 conteneurs, agents Wazuh actifs, règles Solaris chargées et moteur actif, eve.json alimenté et nombre de signatures, supervision Zabbix |
| `make status` / `make logs` | état et journaux de tous les conteneurs |
| `make stop` / `make start` / `make restart` | arrêt et relance, **en conservant les données** |
| `make clean` | `down -v --remove-orphans` (supprime conteneurs **et volumes** : alertes, base Zabbix, enrôlements) et supprime les certificats |

Le Makefile charge `.env` (`-include .env` + `export`) : les mots de passe et le webhook Slack sont lus depuis ce
fichier.

`scripts/install-agent.sh` (projet d'origine, mis à jour en 4.14.11) permet d'enrôler une vraie machine
Debian/Ubuntu externe dans le SIEM du lab.

---

## 9. Problèmes rencontrés et corrections

Ce journal permet de répondre à « qu'est-ce qui vous a posé problème ? ».

| # | Problème | Cause | Correction |
|---|---|---|---|
| 1 | Images Wazuh non disponibles en arm64 | Wazuh ≤ 4.14.2 n'est publié qu'en amd64 | migration vers 4.14.11 (multi-architecture) avec la configuration officielle correspondante |
| 2 | Échec de la génération des certificats (`chown … permission denied`) | les partages de fichiers macOS refusent les `chown` du générateur | génération dans un volume Docker puis extraction par `tar` (3.2) |
| 3 | « pull access denied for minisoc/solaris-host » | SRV-LYON-FS01 référençait l'image locale sans `build` : Compose la cherchait sur Docker Hub | `build: ./hosts` sur les deux serveurs |
| 4 | Suricata redémarrait en boucle | le script de démarrage de l'image fait un `chown -R /etc/suricata`, impossible sur un montage en lecture seule | signatures montées dans `/opt/solaris-rules` |
| 5 | Manager Wazuh sans moteur d'analyse (`Syntax error … rule 100210`) | le moteur d'expressions régulières par défaut de Wazuh (OS_Regex) ne gère pas les groupes `(10\|11\|12)` | `type="pcre2"` sur ces champs |
| 6 | Centaines d'alertes « SURICATA truncated packet » | la VM agrège les paquets (GRO) au-delà de la taille de capture par défaut de Suricata | `--set default-packet-size=65535` : 0 alerte de ce type depuis |
| 7 | Descriptions d'alertes avec un nom d'hôte vide | la variable `$(agent.name)` n'est pas remplie dans la description des règles | variable retirée (l'hôte est affiché dans une colonne à part du dashboard) |
| 8 | Modification de `wazuh_manager.conf` sans effet | l'image ne recopie la configuration qu'à la création du conteneur | ajout de `make reload-wazuh` (3.4) |
| 9 | Panne d'un serveur signalée par Wazuh au bout de plus de 10 min | délais par défaut (10 min côté Wazuh, 3 min côté Zabbix) | délais ramenés à 1 min (3.3 n° 6, 6.3) |
| 10 | Alerte permanente « Zabbix agent is not available » | l'hôte par défaut « Zabbix server » n'a pas d'agent | hôte supprimé par le script |
| 11 | `make check` signalait les ports 1514/1515 occupés | ces ports, déjà publiés par le lab, s'affichent comme une plage `1514-1515` que le test ne reconnaissait pas | détection via `docker ps --filter publish=PORT` |
| 12 | Dashboard Grafana « No data », datasource Zabbix « introuvable » côté frontend alors que le backend répond | le plugin 6.12.0 (dernière version) charge `@grafana/runtime/unstable`, absent de Grafana 11.4 (le plugin 6.x exige ≥ 11.6) | plugin épinglé en `5.2.1` (compatible ≥ 10.4.8) ; plugin 6.x retiré du volume puis Grafana recréé (section 7) |
| 13 | Vue Zabbix *Latest data* vide (« Filter is not set »), filtre ignoré via l'URL | cette vue impose un groupe/hôte renseigné dans le filtre, non pilotable de façon fiable par paramètres d'URL | le script de capture remplit le multiselect *Hosts* dans l'interface (idempotent) puis applique le filtre |

---

## 10. Tests réalisés et résultats

Tous ces tests ont été faits sur le lab déployé (Mac Intel, Colima 4 CPU / 10 Go, 2 décembre 2026).

| Test | Méthode | Résultat |
|---|---|---|
| Déploiement complet | `make deploy` | succès, 10 conteneurs démarrés |
| Contrôle global | `make verify` | tout `[OK]`, 0 problème Zabbix |
| Enrôlement des agents | `agent_control -l` | SRV-PARIS-DC01 et SRV-LYON-FS01 *Active* |
| Signatures Suricata | journal Suricata | 53 662 signatures chargées, 0 en échec |
| Chaîne Suricata → Wazuh → indexeur | alertes Suricata retrouvées dans `alerts.json` et dans l'index `wazuh-alerts-4.x-*` | OK |
| Règles IPS/DLP/corrélation | `wazuh-logtest` avec des événements eve.json simulés | 100201 (niv. 12), 100210 (niv. 9), 100220 (niv. 12), **100240 (niv. 14)** déclenchées |
| FIM temps réel | modification de `/srv/partage/Direction/CR_codir.txt` sur Lyon | règle 550 en 1 à 2 s |
| Détection de malware et remédiation | dépôt du fichier de test EICAR dans `/srv/partage` sur Lyon | 100110 (niv. 13), puis **fichier supprimé automatiquement** et 100111 (niv. 12), en 1 s |
| Panne d'un site | `docker stop srv-lyon-fs01` | Wazuh *Disconnected* en ~1 min 50, problème Zabbix en ~2 min 10, retour à la normale ~2 min après `docker start` |
| SRV-SIEM | simple checks | 4/4 ports joignables |
| Grafana | test de la source de données | « Zabbix API version 7.0.32 », statut OK |
| Console Wazuh | `https://localhost/app/login` | HTTP 200 |

**Non testés à ce stade** :
- les règles 100120/100121 (rançongiciel) en conditions réelles ;
- le blocage `firewall-drop` (5763) ;
- l'intégration Slack ;
- les quatre scénarios de bout en bout : leurs scripts restent à écrire.

---

## 11. Limites connues du lab

- **IDS et non IPS en coupure** (5.3). Le blocage passe par la réponse active Wazuh.
- **Flux chiffrés invisibles pour Suricata** : un téléchargement en HTTPS (par exemple depuis eicar.org)
  n'est pas inspecté. Le FortiGate de production ferait de l'inspection TLS. Le fichier reste détecté **sur le
  serveur** par l'équivalent EDR (hash).
- **Serveurs Linux** : pas d'Active Directory, donc pas d'événements Windows 4720/4728/4662/4769.
- **Réseau plat** : pas de segmentation réelle entre zones (section 2).
- **Volume d'eve.json** : Suricata journalise aussi tous les flux du lab, y compris le trafic interne du SIEM.
  Le fichier a atteint environ 50 Mo en 30 minutes. Un `make clean` le remet à zéro. Pour une longue session,
  surveillez l'espace disque de la VM Docker.
- **Mots de passe** : valeurs de démonstration, en clair dans `.env.example`. Le mot de passe `admin` de
  l'indexeur est aussi stocké sous forme de hash dans `internal_users.yml` : changer seulement `.env` ne suffit
  pas.
- **Clés TLS en 644** (3.2).
- **Grafana** : plugin Zabbix figé en 5.2.1 (contrainte de compatibilité avec Grafana 11.4, voir 7 et problème 12) ;
  une montée de version de Grafana imposerait de réévaluer la version du plugin.
- **Dépendance à Internet** au premier déploiement (images, paquets, ET Open, plugin Grafana).

---

## 12. Questions probables du jury

**« Pourquoi Wazuh et pas Sentinel ? »**
Tableau 15bis : souveraineté des données (hébergement possible en France, SecNumCloud), aucun coût de licence,
réversibilité de l'open source. Le lab montre que la solution retenue fonctionne réellement.

**« Comment Suricata remonte-t-il dans Wazuh ? »**
Suricata écrit ses événements au format JSON dans `eve.json`. Ce fichier est partagé (volume Docker) avec le
manager, qui le lit comme une source de journaux (`<localfile>` json). Wazuh possède déjà les décodeurs et règles
Suricata (86600 et suivantes), et les règles Solaris s'y ajoutent.

**« Comment savez-vous qu'un fichier est malveillant ? »**
Le FIM en temps réel calcule le MD5 de chaque nouveau fichier. La règle 100110 compare ce MD5 à une liste de
hashs connus (liste CDB). En cas de correspondance, la réponse active supprime le fichier et le SIEM le trace
(100111).

**« Et un rançongiciel inconnu, sans hash connu ? »**
Détection comportementale par la règle 100120 : plus de 20 fichiers modifiés en 60 s sur le même serveur. Elle
s'ajoute à la règle 100121 (extensions suspectes). C'est le principe de la « détection comportementale du
chiffrement de masse » citée pour le lot D.

**« Votre DLP, concrètement ? »**
Deux signatures sur le trafic sortant vers une destination non référencée : le mot « confidentiel » et le format
d'un numéro de sécurité sociale. Le SIEM corrèle ensuite cette alerte avec l'alerte de flux sortant de la même
source : règle 100240, niveau 14.

**« Pourquoi Zabbix en plus de Wazuh ? »**
Ils ne répondent pas à la même question. Zabbix indique si un service fonctionne (disponibilité, performance,
capacité, lot H) ; Wazuh indique si on est attaqué (section 13). Le rapport les garde distincts, tout en partageant
des flux. Zabbix surveille même le SIEM (SRV-SIEM).

**« Combien de temps pour détecter une panne ? »**
Environ 2 minutes dans le lab, avec des délais réglés à 1 minute. En production, ces seuils seraient ajustés à la
matrice de criticité et à l'astreinte.

**« Est-ce que ça tourne sur n'importe quel poste ? »**
Oui, partout où Docker est disponible avec 8 Go de RAM alloués : toutes les images sont amd64/arm64, sur Mac
Intel, Mac Apple Silicon ou Linux.

---

## 13. Captures de preuve automatisées

`scripts/capture/` produit les preuves attendues par le jury, dans `screenshots/` et `videos/`, via un navigateur
Chromium piloté par **Playwright** (installé dans `scripts/capture/node_modules`).

- `capture-wazuh.mjs` : se connecte à Wazuh, ouvre la vue *Discover* filtrée par la requête KQL du scénario,
  **enregistre une vidéo**, déclenche le scénario (`WZ_TRIGGER`), rafraîchit jusqu'à voir de nouvelles alertes,
  puis prend la capture. Piloté par variables d'environnement (`WZ_QUERY`, `WZ_OUT`, `WZ_VIDEO`, `WZ_TRIGGER`,
  `WZ_TITLE`).
- `capture-static.mjs` : captures sans attaque — carte MITRE ATT&CK de Wazuh, vues Zabbix *Hosts* et *Latest data*,
  dashboard Grafana (`TARGET` = `mitre` | `zabbix-hosts` | `zabbix-latest` | `grafana`).
- `run-capture.sh` : orchestrateur (`make capture`). `… scenarios` ne joue que les 4 scénarios, `… static` que les
  vues de supervision. Les vidéos brutes `.webm` sont converties en `.mp4` (H.264) avec **ffmpeg**, en gardant les
  dernières 35 s (le moment « avant → alerte »). Sans ffmpeg, seul le `.webm` est conservé.

Fichiers produits : voir le tableau « Captures de preuve » de `DEMO.md` (section 6).
