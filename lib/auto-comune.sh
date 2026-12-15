# lib/auto-comune.sh: nomi e funzioni comuni a crea-auto.sh, op-auto e sposta-in-auto.sh.
# Si carica con «. lib/auto-comune.sh», non si lancia da solo.
#
# I lavori automatici leggono da un vault a parte (agenti-auto) con un account di servizio
# in sola lettura. Il suo token è l'unico segreto che resta nel Portachiavi.
# Docs controllati a dicembre 2026:
#   https://www.1password.dev/service-accounts/
#   https://www.1password.dev/service-accounts/use-with-1password-cli
#   https://www.1password.dev/service-accounts/manage-service-accounts
#   https://www.1password.dev/service-accounts/rate-limits

VAULT_AUTO=${KIT_SEGRETI_VAULT_AUTO:-agenti-auto}
SERVIZIO_AUTO="op-agenti-auto"          # servizio (ed etichetta) della voce nel Portachiavi
ACCOUNT_AUTO="kit-segreti-auto"         # account della voce nel Portachiavi
NOME_AUTO="kit-segreti-auto"            # nome nel registro e nome dell'account di servizio
LINK_RINNOVO="https://start.1password.com/developer-tools"
LINK_CREA_WEB="https://start.1password.com/developer-tools/infrastructure-secrets/serviceaccount/"

command -v errore >/dev/null 2>&1 || errore() { echo "Errore: $*" >&2; }

# Un token di account di servizio comincia con «ops_» e ha solo lettere, cifre e - _ . = + /
# (niente spazi né virgolette: così la riga per «security -i» non si può rompere).
token_valido() {
  case "$1" in
    ops_*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *[!A-Za-z0-9_.=+/-]*) return 1 ;;
  esac
  [ "${#1}" -ge 20 ]
}

portachiavi_ha() {       # <servizio>: vero se la voce c'è. Non legge la password.
  security find-generic-password -s "$1" -a "$ACCOUNT_AUTO" >/dev/null 2>&1
}

# portachiavi_scrivi <servizio> <file per i messaggi di security>: salva $SEGRETO nel Portachiavi.
# «security add-generic-password -w VALORE» metterebbe il valore tra gli argomenti, che gli
# altri programmi vedono con ps. Qui security parte in modo interattivo (-i) e legge il
# comando da stdin: il valore passa da printf (interno di bash) a una pipe e non compare
# negli argomenti di nessun processo. Poi la voce viene riletta e confrontata.
portachiavi_scrivi() {
  local servizio=$1 messaggi=$2 riletto
  token_valido "$SEGRETO" || { errore "il valore non ha la forma di un token (ops_...): non lo salvo."; return 1; }
  printf 'add-generic-password -U -s %s -a %s -l %s -w %s\n' "$servizio" "$ACCOUNT_AUTO" "$servizio" "$SEGRETO" \
    | security -i > "$messaggi" 2>&1
  riletto=$(security find-generic-password -s "$servizio" -a "$ACCOUNT_AUTO" -w 2>/dev/null)
  if [ "$riletto" != "$SEGRETO" ]; then
    riletto=""
    return 1
  fi
  riletto=""
}

portachiavi_togli() {    # <servizio>
  security delete-generic-password -s "$1" -a "$ACCOUNT_AUTO" >/dev/null 2>&1
}

# giorni_alla <YYYY-MM-DD> [oggi]: stampa i giorni che mancano (negativo se è passata).
giorni_alla() {
  local oggi=${2:-${KIT_OGGI:-$(date +%Y-%m-%d)}}
  jq -rn --arg d "$1" --arg o "$oggi" '
    def epoca: strptime("%Y-%m-%d") | mktime;
    (($d | epoca) - ($o | epoca)) / 86400 | floor' 2>/dev/null
}

# scadenza_auto <registro>: stampa la scadenza scritta nel registro per il token, o niente.
scadenza_auto() {
  [ -f "$1" ] || return 0
  jq -r --arg n "$NOME_AUTO" '[.voci[]? | select(.nome == $n) | .scadenza // ""][0] // ""' "$1" 2>/dev/null
}
