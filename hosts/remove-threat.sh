#!/bin/bash
# ==========================================================================
#  Reponse active Wazuh "remove-threat" (equivalent remediation EDR, lot D)
#  Declenchee par la regle 100110 (hash connu comme malveillant).
#  Supprime le fichier signale, uniquement s'il se trouve sous /srv, /home
#  ou /root (repertoires surveilles), et journalise le resultat dans
#  active-responses.log, lu par l'agent et remonte au SIEM (regles 100111/100112).
# ==========================================================================
LOG_FILE="/var/ossec/logs/active-responses.log"

read -r INPUT_JSON
COMMAND=$(echo "$INPUT_JSON" | jq -r '.command')
FILENAME=$(echo "$INPUT_JSON" | jq -r '.parameters.alert.syscheck.path')

[ "$COMMAND" = "add" ] || exit 0

case "$FILENAME" in
  /srv/*|/home/*|/root/*) ;;
  *) echo "$(date '+%Y/%m/%d %H:%M:%S') $0: $INPUT_JSON Error removing threat (chemin hors perimetre)" >> "$LOG_FILE"; exit 0 ;;
esac

if rm -f -- "$FILENAME"; then
  echo "$(date '+%Y/%m/%d %H:%M:%S') $0: $INPUT_JSON Successfully removed threat" >> "$LOG_FILE"
else
  echo "$(date '+%Y/%m/%d %H:%M:%S') $0: $INPUT_JSON Error removing threat" >> "$LOG_FILE"
fi
exit 0
