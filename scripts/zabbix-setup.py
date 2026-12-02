#!/usr/bin/env python3
"""
MiniSOC-Lab / Solaris - Configuration automatique de Zabbix (lot H)

Declare, via l'API Zabbix 7.0, les hotes supervises du lab avec les memes noms
que dans le SIEM Wazuh :
  - SRV-PARIS-DC01 (siege, controleur de domaine)  -> template "Linux by Zabbix agent"
  - SRV-LYON-FS01  (site regional, serveur de fichiers) -> idem
  - SRV-SIEM       (plateforme Wazuh, nom du tableau 25 du rapport)
                   -> verifications de disponibilite des ports du SOC + triggers

Idempotent : peut etre relance sans effet de bord.
Lance par `make zabbix-setup` dans un conteneur python attache au reseau du lab.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

URL = os.environ.get("ZABBIX_URL", "http://zabbix-web:8080/api_jsonrpc.php")
USER = os.environ.get("ZABBIX_USER", "Admin")
PASSWORD = os.environ.get("ZABBIX_PASSWORD", "zabbix")

# Delai avant l'alerte "agent indisponible" : 1 min (3 min par defaut) pour la demo
AGENT_MACROS = {"{$AGENT.TIMEOUT}": "1m"}

TOKEN = None
_req_id = 0


def api(method, params):
    global _req_id
    _req_id += 1
    body = json.dumps({"jsonrpc": "2.0", "method": method, "params": params, "id": _req_id}).encode()
    headers = {"Content-Type": "application/json-rpc"}
    if TOKEN and method not in ("apiinfo.version", "user.login"):
        headers["Authorization"] = f"Bearer {TOKEN}"
    req = urllib.request.Request(URL, data=body, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.load(resp)
    if "error" in data:
        raise RuntimeError(f"{method}: {data['error']}")
    return data["result"]


def wait_for_api(timeout=300):
    print(f"Attente de l'API Zabbix ({URL})...")
    start = time.time()
    while time.time() - start < timeout:
        try:
            print("  API Zabbix version", api("apiinfo.version", {}))
            return
        except (urllib.error.URLError, RuntimeError, ConnectionError, TimeoutError, OSError):
            time.sleep(5)
    sys.exit("API Zabbix injoignable : verifiez `make status`.")


def login():
    global TOKEN
    for _ in range(30):
        try:
            TOKEN = api("user.login", {"username": USER, "password": PASSWORD})
            return
        except RuntimeError as exc:
            # base en cours d'initialisation au premier demarrage
            print("  connexion impossible pour l'instant :", exc)
            time.sleep(10)
    sys.exit("Connexion a l'API Zabbix impossible.")


def hostgroup(name):
    found = api("hostgroup.get", {"filter": {"name": [name]}})
    if found:
        return found[0]["groupid"]
    print(f"  + groupe d'hotes {name}")
    return api("hostgroup.create", {"name": name})["groupids"][0]


def template(name):
    found = api("template.get", {"filter": {"host": [name]}})
    if not found:
        sys.exit(f"Template introuvable : {name}")
    return found[0]["templateid"]


def upsert_host(name, visible, ip, groupids, templateids, tags, description, macros=None):
    found = api("host.get", {"filter": {"host": [name]}})
    params = {
        "macros": [{"macro": k, "value": v} for k, v in (macros or {}).items()],
        "groups": [{"groupid": g} for g in groupids],
        "templates": [{"templateid": t} for t in templateids],
        "tags": [{"tag": k, "value": v} for k, v in tags.items()],
        "description": description,
        "name": visible,
        "status": 0,
    }
    if found:
        hostid = found[0]["hostid"]
        api("host.update", {"hostid": hostid, **params})
        print(f"  = hote {name} mis a jour")
        return hostid
    params.update({
        "host": name,
        "interfaces": [{"type": 1, "main": 1, "useip": 1, "ip": ip, "dns": "", "port": "10050"}],
    })
    hostid = api("host.create", params)["hostids"][0]
    print(f"  + hote {name} ({ip})")
    return hostid


def upsert_item(hostid, key, name):
    found = api("item.get", {"hostids": hostid, "filter": {"key_": key}})
    if found:
        return
    iface = api("hostinterface.get", {"hostids": hostid})[0]["interfaceid"]
    api("item.create", {
        "hostid": hostid, "interfaceid": iface, "name": name, "key_": key,
        "type": 3,          # simple check (realise par le serveur Zabbix)
        "value_type": 3,    # entier : 1 = service joignable, 0 = indisponible
        "delay": "30s",
        "tags": [{"tag": "component", "value": "soc"}],
    })
    print(f"    + item {name}")


def upsert_trigger(host, key, description, priority):
    expression = f"max(/{host}/{key},#2)=0"
    found = api("trigger.get", {"filter": {"description": [description]}, "host": host})
    if found:
        return
    api("trigger.create", {"description": description, "expression": expression, "priority": priority})
    print(f"    + trigger {description}")


def check():
    """Affiche la disponibilite des hotes Solaris vue par Zabbix (make verify)."""
    wait_for_api(timeout=30)
    login()
    labels = {"0": "inconnue", "1": "DISPONIBLE", "2": "INDISPONIBLE"}
    for h in api("host.get", {"filter": {"host": ["SRV-PARIS-DC01", "SRV-LYON-FS01"]},
                              "output": ["host"], "selectInterfaces": ["available", "ip"]}):
        iface = h["interfaces"][0]
        print(f"  {h['host']:<16} {iface['ip']:<14} agent Zabbix : {labels.get(iface['available'], '?')}")
    items = api("item.get", {"host": "SRV-SIEM", "output": ["lastvalue"]})
    up = sum(1 for i in items if i["lastvalue"] == "1")
    print(f"  {'SRV-SIEM':<16} {'10.200.50.10':<14} ports du SOC joignables : {up}/{len(items)}")
    triggers = api("trigger.get", {"filter": {"value": 1}, "monitored": True,
                                   "selectHosts": ["host"], "output": ["description"]})
    print(f"  Problemes ouverts dans Zabbix : {len(triggers)}")
    for t in triggers[:10]:
        print(f"    - {t['hosts'][0]['host']} : {t['description']}")

def main():
    if "--check" in sys.argv:
        check()
        return
    wait_for_api()
    login()

    g_paris = hostgroup("Solaris/Paris - Siege")
    g_lyon = hostgroup("Solaris/Lyon - Site regional")
    g_soc = hostgroup("Solaris/SOC")
    t_linux = template("Linux by Zabbix agent")

    upsert_host("SRV-PARIS-DC01", "SRV-PARIS-DC01", "10.200.30.10", [g_paris], [t_linux],
                {"site": "Paris", "role": "controleur-de-domaine"},
                "Siege (Paris) - controleur de domaine. Meme nom que l'agent Wazuh.",
                AGENT_MACROS)
    upsert_host("SRV-LYON-FS01", "SRV-LYON-FS01", "10.200.30.20", [g_lyon], [t_linux],
                {"site": "Lyon", "role": "serveur-de-fichiers"},
                "Site regional (Lyon) - serveur de fichiers. Meme nom que l'agent Wazuh.",
                AGENT_MACROS)

    siem = upsert_host("SRV-SIEM", "SRV-SIEM (Wazuh)", "10.200.50.10", [g_soc], [],
                       {"site": "SOC", "role": "siem"},
                       "Plateforme SIEM Wazuh (tableau 25 du rapport). Supervision de disponibilite.")
    checks = [
        ("net.tcp.service[tcp,10.200.50.10,1514]", "Wazuh manager - reception des agents (1514)",
         "SIEM Wazuh : reception des journaux des agents indisponible", 4),
        ("net.tcp.service[tcp,10.200.50.10,55000]", "Wazuh manager - API (55000)",
         "SIEM Wazuh : API du manager indisponible", 3),
        ("net.tcp.service[tcp,10.200.50.11,9200]", "Wazuh indexer - stockage des alertes (9200)",
         "SIEM Wazuh : indexeur des alertes indisponible", 4),
        ("net.tcp.service[tcp,10.200.50.12,5601]", "Wazuh dashboard - console SOC (5601)",
         "SIEM Wazuh : console d'analyse indisponible", 3),
    ]
    for key, name, trig, prio in checks:
        upsert_item(siem, key, name)
        upsert_trigger("SRV-SIEM", key, trig, prio)

    # L'hote par defaut "Zabbix server" n'a pas d'agent dans ce lab : on le supprime
    # pour que le tableau des problemes ne montre que les hotes Solaris.
    for h in api("host.get", {"filter": {"host": ["Zabbix server"]}}):
        api("host.delete", [h["hostid"]])
        print("  - hote par defaut 'Zabbix server' supprime (pas d'agent dans le lab)")

    print("Configuration Zabbix terminee : http://localhost:8080 (Admin / zabbix)")


if __name__ == "__main__":
    main()
