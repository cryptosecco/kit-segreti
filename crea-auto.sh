#!/bin/bash
# crea-auto.sh [--prova] [--rinnova] [--incolla] [--giorni N] [--nome NOME] [--registro FILE]
# Prepara i lavori automatici (quelli che partono da soli, senza Touch ID):
#   1. crea il vault «agenti-auto» se manca;
#   2. crea un account di servizio in sola lettura su quel vault, che scade dopo 90 giorni:
#        op service-account create kit-segreti-auto --expires-in 90d --vault agenti-auto:read_items --raw
#   3. salva il token nel Portachiavi (servizio op-agenti-auto) senza stamparlo;
#   4. scrive nel registro la scadenza e il link per rinnovarlo.
# --rinnova   il token c'è già: crea un account di servizio nuovo (nome con la data di oggi) e
#             sostituisce la voce del Portachiavi. Quello vecchio si cancella poi da 1Password.com.
# --incolla   non crea l'account di servizio: chiede il token (senza mostrarlo) e lo salva.
#             Serve se l'account di servizio è stato creato o ruotato da 1Password.com.
# Lo lancia il proprietario, in un terminale dove non gira nessun agente.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
. "$KIT/lib/op-comune.sh"
. "$KIT/lib/auto-comune.sh"

USO="Uso: $0 [--prova] [--rinnova] [--incolla] [--giorni N] [--nome NOME] [--registro FILE]"
RINNOVA=0
INCOLLA=0
GIORNI=90
NOME_SA=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prova) PROVA=1; shift ;;
    --rinnova) RINNOVA=1; shift ;;
    --incolla) INCOLLA=1; shift ;;
    --giorni)
      [ $# -ge 2 ] || { errore "--giorni vuole un numero"; exit 2; }
      GIORNI=$2; shift 2 ;;
    --nome)
      [ $# -ge 2 ] || { errore "--nome vuole il nome dell'account di servizio"; exit 2; }
      NOME_SA=$2; shift 2 ;;
    --registro)
      [ $# -ge 2 ] || { errore "--registro vuole un file"; exit 2; }
      REGISTRO=$2; shift 2 ;;
    -h|--help) echo "$USO"; exit 0 ;;
    *) errore "argomento non previsto: $1"; echo "$USO" >&2; exit 2 ;;
  esac
done
case "$GIORNI" in
  ""|*[!0-9]*|0*) errore "--giorni vuole un numero intero maggiore di zero"; exit 2 ;;
esac
VAULT=$VAULT_AUTO
vault_valido "$VAULT_AUTO" || exit 2
OGGI=${KIT_OGGI:-$(date +%Y-%m-%d)}
if [ -z "$NOME_SA" ]; then
  if [ "$RINNOVA" -eq 1 ]; then NOME_SA="$NOME_AUTO-$(printf '%s' "$OGGI" | tr -d '-')"; else NOME_SA=$NOME_AUTO; fi
fi
case "$NOME_SA" in
  ""|*[!A-Za-z0-9._-]*) errore "nome dell'account di servizio non valido: usa lettere, cifre, punto, trattino"; exit 2 ;;
esac

echo "Vault:               $VAULT_AUTO (solo le chiavi dei lavori automatici)"
if [ "$INCOLLA" -eq 1 ]; then
  echo "Account di servizio: non lo creo, il token lo incolli tu"
else
  echo "Account di servizio: $NOME_SA, sola lettura su $VAULT_AUTO, scade dopo $GIORNI giorni"
fi
echo "Portachiavi:         servizio $SERVIZIO_AUTO, account $ACCOUNT_AUTO"
echo "Registro:            $NOME_AUTO in $REGISTRO"

if [ "$PROVA" -eq 1 ]; then
  echo "PROVA: non chiamo op, non tocco il Portachiavi e non scrivo niente."
  echo "  guarderei i vault:   op vault list --format json"
  echo "  se manca, creerei:   op vault create $VAULT_AUTO"
  if [ "$INCOLLA" -eq 1 ]; then
    echo "  chiederei il token senza mostrarlo (creato o ruotato da 1Password.com)"
  else
    echo "  creerei:             op service-account create $NOME_SA --expires-in ${GIORNI}d --vault $VAULT_AUTO:read_items --raw"
  fi
  echo "  salverei il token nel Portachiavi passando da stdin di «security -i» (mai tra gli argomenti)"
  echo "  registro:            scadenza tra $GIORNI giorni, link $LINK_RINNOVO"
  exit 0
fi

serve op "1Password CLI 2.18 o più recente" || exit 2
serve jq "su macOS recente è in /usr/bin/jq" || exit 2
serve security "è di macOS" || exit 2
# Questo script lavora con il tuo account (app sbloccata), non con un account di servizio.
unset OP_SERVICE_ACCOUNT_TOKEN OP_CONNECT_HOST OP_CONNECT_TOKEN
tmp_prepara || exit 1

if portachiavi_ha "$SERVIZIO_AUTO" && [ "$RINNOVA" -eq 0 ] && [ "$INCOLLA" -eq 0 ]; then
  errore "nel Portachiavi c'è già la voce $SERVIZIO_AUTO: non creo un secondo account di servizio."
  {
    echo "  Per vedere com'è messa:      $KIT/op-auto --stato"
    echo "  Per rinnovarla (ogni 90 gg): $0 --rinnova"
  } >&2
  exit 1
fi

SCADENZA=$(jq -rn --arg o "$OGGI" --argjson g "$GIORNI" '$o | strptime("%Y-%m-%d") | mktime + $g * 86400 | strftime("%Y-%m-%d")' 2>/dev/null)
case "$SCADENZA" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
  *) errore "non riesco a calcolare la scadenza da $OGGI"; exit 1 ;;
esac

# 1. Il vault.
if ! op vault list --format json > "$TMP_KIT/vault.json" 2> "$TMP_KIT/err"; then
  errore "op vault list è fallito (app bloccata, o integrazione con la CLI spenta?):"
  sed 's/^/  /' "$TMP_KIT/err" >&2
  exit 1
fi
if jq -e --arg v "$VAULT_AUTO" 'any(.[]?; .name == $v)' "$TMP_KIT/vault.json" >/dev/null 2>&1; then
  echo "  il vault $VAULT_AUTO c'è già"
else
  if ! op vault create "$VAULT_AUTO" --description "Chiavi dei lavori automatici (kit-segreti). Letto da un account di servizio in sola lettura." > /dev/null 2> "$TMP_KIT/err"; then
    errore "op vault create $VAULT_AUTO è fallito:"; sed 's/^/  /' "$TMP_KIT/err" >&2
    exit 1
  fi
  echo "  + creato il vault $VAULT_AUTO"
fi

# 2. Prova del Portachiavi con un valore finto, prima del passo che non si può rifare:
#    il token si vede una volta sola, quindi il salvataggio deve funzionare al primo colpo.
SEGRETO="ops_prova-kit-segreti-$(jq -rn '[range(0; 90)] | map("0123456789") | join("")')"
if ! portachiavi_scrivi "$SERVIZIO_AUTO-prova" "$TMP_KIT/sec-prova"; then
  SEGRETO=""
  portachiavi_togli "$SERVIZIO_AUTO-prova"
  errore "la prova di scrittura nel Portachiavi è fallita: non ho creato nessun account di servizio."
  echo "  Portachiavi bloccato? Aprilo con: security unlock-keychain" >&2
  exit 1
fi
SEGRETO=""
portachiavi_togli "$SERVIZIO_AUTO-prova"
echo "  il Portachiavi accetta la scrittura (prova con un valore finto, poi cancellato)"

# 3. Il token. Finisce in una variabile di questo script: mai a schermo, mai in un file,
#    mai tra gli argomenti di un comando.
if [ "$INCOLLA" -eq 1 ]; then
  printf 'Incolla il token dell'"'"'account di servizio (non viene mostrato) e premi Invio: ' >&2
  IFS= read -rs SEGRETO || SEGRETO=""
  echo >&2
  if ! token_valido "$SEGRETO"; then
    SEGRETO=""
    errore "quello incollato non ha la forma di un token (comincia con ops_). Non ho salvato niente."
    exit 1
  fi
else
  if ! SEGRETO=$(op service-account create "$NOME_SA" --expires-in "${GIORNI}d" --vault "$VAULT_AUTO:read_items" --raw 2> "$TMP_KIT/err"); then
    SEGRETO=""
    errore "op service-account create è fallito:"
    if grep -q 'ops_' "$TMP_KIT/err"; then echo "  (messaggio di op nascosto: conteneva un token)" >&2
    else sed 's/^/  /' "$TMP_KIT/err" >&2; fi
    {
      echo "  Se op dice che non hai i permessi o che il piano non lo prevede:"
      echo "    1. crealo dal sito: $LINK_CREA_WEB"
      echo "       (nome $NOME_SA, solo il vault $VAULT_AUTO, solo lettura, scadenza $GIORNI giorni)"
      echo "    2. copia il token e lancia:  $0 --incolla"
      echo "  Se dice che il nome esiste già:  $0 --rinnova"
    } >&2
    exit 1
  fi
  if ! token_valido "$SEGRETO"; then
    SEGRETO=""
    errore "op non ha restituito un token (ops_...). Se l'account di servizio «$NOME_SA» è stato creato,"
    echo "  cancellalo da $LINK_RINNOVO: il suo token non è stato salvato." >&2
    exit 1
  fi
  echo "  + creato l'account di servizio $NOME_SA"
fi

# 4. Nel Portachiavi.
if ! portachiavi_scrivi "$SERVIZIO_AUTO" "$TMP_KIT/sec-vero"; then
  SEGRETO=""
  errore "non sono riuscito a salvare il token nel Portachiavi (o a rileggerlo uguale)."
  {
    echo "  Il token è perso: si vede una volta sola."
    [ "$INCOLLA" -eq 1 ] || echo "  Cancella l'account di servizio «$NOME_SA» da $LINK_RINNOVO e rilancia."
  } >&2
  exit 1
fi
SEGRETO=""
echo "  + token salvato nel Portachiavi e riletto uguale (servizio $SERVIZIO_AUTO)"

# 5. Nel registro: dove sta, quando scade, dove si rinnova. Mai il valore.
registro_prepara "$KIT/registro/registro.example.json" || exit 1
NOTA="Token dell'account di servizio $NOME_SA (sola lettura su $VAULT_AUTO), salvato il $OGGI. Sta nel Portachiavi, non in un vault. Rinnovo: ./crea-auto.sh --rinnova, poi cancella l'account di servizio vecchio dal link."
[ "$INCOLLA" -eq 0 ] || NOTA="Token di un account di servizio creato o ruotato dal sito (sola lettura su $VAULT_AUTO), incollato il $OGGI: la scadenza qui è $GIORNI giorni da oggi, controlla quella vera sul sito. Sta nel Portachiavi, non in un vault. Rinnovo: ./crea-auto.sh --rinnova."
NUOVO="$REGISTRO.nuovo.$$"
( umask 077
  jq --arg n "$NOME_AUTO" --arg v "Portachiavi" --arg s "$SERVIZIO_AUTO" --arg d "$SCADENZA" --arg l "$LINK_RINNOVO" --arg nota "$NOTA" \
    '.voci = ([.voci[] | select(.nome != $n)] + [{nome: $n, progetto: "lavori-automatici", vault: $v, voce: $s, campi: ["password"], scadenza: $d, link_rotazione: $l, tetto_spesa: "", note: $nota}])' \
    "$REGISTRO" > "$NUOVO" ) && mv "$NUOVO" "$REGISTRO" && chmod 600 "$REGISTRO" \
  || { rm -f "$NUOVO"; errore "non riesco ad aggiornare $REGISTRO (il token è salvato: scrivi a mano la scadenza $SCADENZA)"; exit 1; }
echo "  registro: $NOME_AUTO, scadenza $SCADENZA ($REGISTRO)"

echo
echo "Fatto. Adesso:"
echo "  1. Sposta nel vault $VAULT_AUTO solo le voci dei lavori automatici:  $KIT/sposta-in-auto.sh --prova \"<titolo voce>\""
echo "  2. Nei lavori automatici usa:  $KIT/op-auto --env-file <file .env.op> -- <comando>"
echo "  3. Controlla:                  $KIT/op-auto --stato"
if [ "$RINNOVA" -eq 1 ]; then
  echo "  4. Cancella l'account di servizio vecchio da $LINK_RINNOVO (Service accounts): il suo token non serve più."
fi
echo "Il token scade il $SCADENZA: ./registro/scadenze.sh lo segnala da 14 giorni prima."
