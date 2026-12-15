# lib/op-comune.sh: funzioni comuni a importa-env.sh e importa-portachiavi.sh.
# Si carica con «. lib/op-comune.sh», non si lancia da solo.
#
# Regola: un valore non passa mai dagli argomenti di un comando (li vede ps) e non
# viene mai stampato. Va a op solo su stdin, dentro un modello JSON, come dicono i
# docs di op 2.x (controllati a dicembre 2026):
#   https://www.1password.dev/cli/item-create/
#   https://www.1password.dev/cli/reference/management-commands/item/
#   https://www.1password.dev/cli/secret-reference-syntax/
# «Command arguments ... can be visible to other processes on your machine. If you're
#  assigning sensitive values, use an item JSON template instead.»
# Forma usata:  <modello JSON> | op item create --vault agenti --title T --tags a,b --format json -

VAULT=${KIT_SEGRETI_VAULT:-agenti}
REGISTRO=${KIT_SEGRETI_REGISTRO:-$HOME/.config/kit-segreti/registro.json}
CATEGORIA="api"          # api | password
PROVA=0
TMP_KIT=""

errore() { echo "Errore: $*" >&2; }

# Nome della categoria per op e id del campo che riceve il valore.
categoria_imposta() {
  case "$1" in
    api|API|apicredential|"API Credential") CATEGORIA="api" ;;
    password|Password) CATEGORIA="password" ;;
    *) errore "categoria non prevista: $1 (api oppure password)"; return 1 ;;
  esac
}
categoria_nome() { if [ "$CATEGORIA" = "api" ]; then echo "API Credential"; else echo "Password"; fi; }
categoria_campo() { if [ "$CATEGORIA" = "api" ]; then echo "credential"; else echo "password"; fi; }

# Il progetto finisce nel titolo e in un tag: niente virgole (separano i tag) né caratteri strani.
progetto_valido() {
  case "$1" in
    ""|*[!A-Za-z0-9._\ -]*) errore "nome di progetto non valido: usa lettere, cifre, punto, trattino, spazio"; return 1 ;;
  esac
}
nome_valido() {
  case "$1" in
    ""|[0-9]*|*[!A-Za-z0-9_]*) return 1 ;;
  esac
}
titolo_di() { printf '%s · %s' "$1" "$2"; }          # <progetto> · <NOME>

# Formato fisso dei nomi: titolo «<progetto>-<NOME>», progetto in minuscolo.
# Ha solo lettere, cifre, - _ . e quindi si può scrivere in un riferimento senza cercare l'id:
#   op://agenti/<progetto>-<NOME>/credential
# Lo usa importa-env.sh con --nomi-fissi; le voci «<progetto> · <NOME>» di prima restano valide.
NOMI_FISSI=0
progetto_fisso_valido() {
  case "$1" in
    ""|*[!a-z0-9._-]*) errore "con --nomi-fissi il progetto ha solo minuscole, cifre, punto, trattino e _ (niente spazi)"; return 1 ;;
  esac
}
titolo_fisso() { printf '%s-%s' "$1" "$2"; }          # <progetto>-<NOME>

serve() {
  command -v "$1" >/dev/null 2>&1 || { errore "serve $1${2:+ ($2)}"; return 1; }
}

# Cartella temporanea privata, cancellata all'uscita. Non ci finisce mai un valore.
tmp_prepara() {
  umask 077
  TMP_KIT=$(mktemp -d "${TMPDIR:-/tmp}/kit-segreti.XXXXXX") || { errore "mktemp fallito"; return 1; }
  chmod 700 "$TMP_KIT"
  trap 'rm -rf "$TMP_KIT"' EXIT
  trap 'rm -rf "$TMP_KIT"; exit 130' INT TERM HUP
}

vault_valido() {
  case "$1" in
    ""|*[!A-Za-z0-9._\ -]*) errore "nome del vault non valido: usa lettere, cifre, punto, trattino, spazio"; return 1 ;;
  esac
}

# Spiega cosa fare quando op non trova il vault.
vault_aiuto() {
  {
    echo "  Il vault \"$VAULT\" non c'è in questo account di 1Password (o l'app è bloccata)."
    echo "  I vault che op vede:            op vault list"
    echo "  Per usarne un altro:            --vault NOME   (oppure KIT_SEGRETI_VAULT=NOME davanti al comando)"
    echo "  Per creare quello che manca:    op vault create \"$VAULT\"   (o dall'app: Nuovo vault)"
    echo "  Con più account:                op account list, poi OP_ACCOUNT=<indirizzo> davanti al comando"
    echo "  Non ho creato nessuna voce e non ho scritto niente."
  } >&2
}

# Scarica l'elenco delle voci del vault e il modello della categoria (due chiamate a op).
# L'elenco viene prima: se il vault non c'è ci si ferma subito.
op_prepara() {
  serve op "1Password CLI 2.x" || return 1
  serve jq "su macOS recente è in /usr/bin/jq" || return 1
  [ -n "$TMP_KIT" ] || tmp_prepara || return 1
  if ! op item list --vault "$VAULT" --format json > "$TMP_KIT/voci.json" 2> "$TMP_KIT/err"; then
    errore "op item list --vault \"$VAULT\" è fallito:"; sed 's/^/  /' "$TMP_KIT/err" >&2
    if grep -q -i -e "isn't a vault" -e "vault.*not found" -e "no vault" "$TMP_KIT/err"; then vault_aiuto; fi
    return 1
  fi
  [ -s "$TMP_KIT/voci.json" ] || echo '[]' > "$TMP_KIT/voci.json"
  if ! jq -e 'type == "array"' "$TMP_KIT/voci.json" >/dev/null 2>&1; then
    errore "op item list non ha dato una lista JSON."; return 1
  fi
  if ! op item template get "$(categoria_nome)" --format json > "$TMP_KIT/modello.json" 2> "$TMP_KIT/err"; then
    errore "op item template get \"$(categoria_nome)\" è fallito:"; sed 's/^/  /' "$TMP_KIT/err" >&2; return 1
  fi
  if ! jq -e --arg c "$(categoria_campo)" '[.fields[]? | select(.id == $c)] | length == 1' "$TMP_KIT/modello.json" >/dev/null 2>&1; then
    errore "nel modello \"$(categoria_nome)\" di op non trovo il campo \"$(categoria_campo)\". Riprova con --categoria password."
    return 1
  fi
}

# op_cerca <titolo>: stampa gli id delle voci del vault con quel titolo, uno per riga.
op_cerca() {
  jq -r --arg t "$1" '.[] | select(.title == $t) | .id' "$TMP_KIT/voci.json"
}
# Come op_cerca, ma senza badare a maiuscole e minuscole: i riferimenti op:// non le
# distinguono, quindi due titoli che cambiano solo per quelle sono un nome doppio.
op_cerca_nome() {
  jq -r --arg t "$1" '($t | ascii_downcase) as $w | .[] | select((.title // "" | ascii_downcase) == $w) | .id' "$TMP_KIT/voci.json"
}

id_valido() {
  case "$1" in
    ""|*[!a-z0-9]*) return 1 ;;
  esac
  [ "${#1}" -eq 26 ]
}

# op_crea <titolo> <progetto>: crea la voce con il valore di $VALORE e mette l'id in $ID_CREATO.
# Il valore va da printf (interno di bash, non compare in ps) a jq su stdin, e da jq a op
# su stdin. L'uscita di op non viene mai mostrata: se ne legge solo l'id.
op_crea() {
  ID_CREATO=""
  local titolo=$1 progetto=$2 esito
  ID_CREATO=$(
    set -o pipefail
    printf '%s' "$VALORE" \
      | jq -Rs --slurpfile m "$TMP_KIT/modello.json" --arg t "$titolo" --arg c "$(categoria_campo)" \
          '. as $v | $m[0] | .title = $t | (.fields[] | select(.id == $c)).value = $v' \
      | op item create --vault "$VAULT" --title "$titolo" --tags "$progetto,kit-segreti" --format json - 2> "$TMP_KIT/err" \
      | jq -r '.id // empty' 2>/dev/null
  )
  esito=$?
  if [ "$esito" -ne 0 ] || ! id_valido "$ID_CREATO"; then
    ID_CREATO=""
    errore "op item create è fallito per «${titolo}»."
    # Il messaggio di op si mostra solo se non contiene il valore.
    if [ -s "$TMP_KIT/err" ]; then
      local testo
      testo=$(cat "$TMP_KIT/err")
      case "$testo" in
        *"$VALORE"*) echo "  (messaggio di op nascosto: conteneva il valore)" >&2 ;;
        *) printf '%s\n' "$testo" | sed 's/^/  /' >&2 ;;
      esac
    fi
    return 1
  fi
  # La voce nuova entra nell'elenco locale, così un doppione nello stesso giro si vede.
  jq --arg i "$ID_CREATO" --arg t "$titolo" '. + [{id: $i, title: $t}]' "$TMP_KIT/voci.json" > "$TMP_KIT/voci.nuovo" \
    && mv "$TMP_KIT/voci.nuovo" "$TMP_KIT/voci.json"
}

# Riferimento per .env.op. Il titolo contiene « · », che i riferimenti op:// non accettano
# («must be referred to by its unique identifier (ID) instead of its name»): si usa l'id.
riferimento() { printf 'op://%s/%s/%s' "$VAULT" "$1" "$(categoria_campo)"; }

# env_op_aggiungi <file .env.op> <NOME> <id> <titolo>: aggiunge la riga se il nome non c'è già.
# Stampa "aggiunta" o "presente".
env_op_intestazione() {
  [ -e "$1" ] && return 0
  {
    echo "# .env.op: riferimenti op:// per i segreti, mai un loro valore. Si può committare."
    echo "# In chiaro c'è solo la configurazione che non è un segreto."
    echo "# Uso, in un terminale dove non gira nessun agente:"
    echo "#   op run --env-file=.env.op -- <comando del progetto>"
    if [ "$NOMI_FISSI" -eq 1 ]; then
      echo "# I riferimenti usano il nome della voce: op://$VAULT/<progetto>-<NOME>/$(categoria_campo)"
    else
      echo "# Il riferimento usa l'id della voce: il titolo contiene « · », che op:// non accetta."
    fi
  } > "$1" || return 1
  chmod 644 "$1"
}
env_op_ha() {        # <file> <NOME>: vero se il nome è già nel file
  grep -q -E "^[[:space:]]*(export[[:space:]]+)?$2[[:space:]]*=" "$1"
}

env_op_aggiungi() {
  local file=$1 nome=$2 id=$3 titolo=$4
  env_op_intestazione "$file" || return 1
  if env_op_ha "$file" "$nome"; then
    echo presente; return 0
  fi
  {
    echo
    echo "# $titolo"
    echo "$nome=$(riferimento "$id")"
  } >> "$file" || return 1
  echo aggiunta
}

# Scrive un valore NON segreto nella forma che op run legge da un file .env: così com'è se
# è semplice, tra apici singoli (niente sostituzioni) o tra virgolette con \ davanti a \ " $.
valore_per_env() {
  local v=$1
  case "$v" in
    "") ;;
    *[!A-Za-z0-9_./:@%+,=-]*)
      case "$v" in
        *"'"*)
          v=${v//\\/\\\\}; v=${v//\"/\\\"}; v=${v//\$/\\\$}
          printf '"%s"' "$v" ;;
        *) printf "'%s'" "$v" ;;
      esac ;;
    *) printf '%s' "$v" ;;
  esac
}

MARCA_CHIARO="# Non segreti: configurazione in chiaro (variabili passate con --salta)"

# env_op_chiaro <file .env.op> <NOME> <valore>: aggiunge NOME=valore in chiaro sotto il
# commento «non segreti», se il nome non c'è già. Stampa "aggiunta" o "presente".
env_op_chiaro() {
  local file=$1 nome=$2 valore=$3
  env_op_intestazione "$file" || return 1
  if env_op_ha "$file" "$nome"; then
    echo presente; return 0
  fi
  # Il commento si scrive una volta: non serve se l'ultima riga è già nel blocco in chiaro.
  local ultima
  ultima=$(tail -n 1 "$file")
  {
    case "$ultima" in
      "$MARCA_CHIARO") ;;
      "#"*|""|*op://*) echo; echo "$MARCA_CHIARO" ;;
      *=*) grep -qxF "$MARCA_CHIARO" "$file" || { echo; echo "$MARCA_CHIARO"; } ;;
      *) echo; echo "$MARCA_CHIARO" ;;
    esac
    printf '%s=%s\n' "$nome" "$(valore_per_env "$valore")"
  } >> "$file" || return 1
  echo aggiunta
}

# Crea il registro se manca: la struttura dell'esempio, senza le voci d'esempio.
registro_prepara() {
  local esempio=$1 dir
  dir=$(dirname "$REGISTRO")
  if [ ! -f "$REGISTRO" ]; then
    [ -d "$dir" ] || { mkdir -p "$dir" && chmod 700 "$dir"; } || { errore "non riesco a creare $dir"; return 1; }
    jq '.voci = []' "$esempio" > "$REGISTRO" || { errore "non riesco a creare $REGISTRO"; return 1; }
    echo "  + creato il registro: $REGISTRO"
  fi
  chmod 600 "$REGISTRO"
  jq -e '(.voci | type) == "array"' "$REGISTRO" >/dev/null 2>&1 \
    || { errore "$REGISTRO non è un JSON valido con una lista \"voci\"."; return 1; }
}

registro_nome() {     # <progetto> <NOME> -> progetto-nome, minuscolo
  printf '%s-%s' "$1" "$2" | tr '[:upper:]' '[:lower:]' | tr ' _' '--'
}

# registro_aggiungi <progetto> <NOME> <titolo> <nota>: una voce senza valore, scadenza e link vuoti.
# Stampa "aggiunta" o "presente".
registro_aggiungi() {
  local progetto=$1 nome titolo=$3 nota=$4 nuovo
  nome=$(registro_nome "$1" "$2")
  if jq -e --arg n "$nome" 'any(.voci[]; .nome == $n)' "$REGISTRO" >/dev/null 2>&1; then
    echo presente; return 0
  fi
  nuovo="$REGISTRO.nuovo.$$"
  ( umask 077
    jq --arg n "$nome" --arg p "$progetto" --arg v "$VAULT" --arg t "$titolo" --arg c "$(categoria_campo)" --arg nota "$nota" \
      '.voci += [{nome: $n, progetto: $p, vault: $v, voce: $t, campi: [$c], scadenza: "", link_rotazione: "", tetto_spesa: "", note: $nota}]' \
      "$REGISTRO" > "$nuovo" ) && mv "$nuovo" "$REGISTRO" && chmod 600 "$REGISTRO" \
    || { rm -f "$nuovo"; errore "non riesco ad aggiornare $REGISTRO"; return 1; }
  echo aggiunta
}

# env_leggi <file .env>: legge il file riga per riga, senza mai eseguirlo, e riempie
# NOMI[], VALORI[], N e NOTE_LETTURA. Toglie virgolette e commento in coda; un nome
# ripetuto vale l'ultima volta. La usano importa-env.sh e confronta-env.sh.
env_leggi() {
  NOMI=()
  VALORI=()
  N=0
  NOTE_LETTURA=""
  nota() { NOTE_LETTURA="$NOTE_LETTURA  - $1"$'\n'; }

  taglia() {           # toglie spazi e tab in testa e in coda
    local s=$1
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
  }

  RE_DQ='^"([^"]*)"[[:space:]]*(#.*)?$'
  RE_SQ="^'([^']*)'[[:space:]]*(#.*)?\$"
  riga_n=0
  while IFS= read -r riga || [ -n "$riga" ]; do
    riga_n=$((riga_n + 1))
    riga=${riga%$'\r'}
    riga=$(taglia "$riga")
    case "$riga" in ""|"#"*) continue ;; esac
    case "$riga" in "export "*|"export	"*) riga=$(taglia "${riga#export}") ;; esac
    case "$riga" in
      *=*) ;;
      *) nota "riga $riga_n: non è NOME=valore, saltata"; continue ;;
    esac
    nome=$(taglia "${riga%%=*}")
    valore=$(taglia "${riga#*=}")
    if ! nome_valido "$nome"; then nota "riga $riga_n: nome di variabile non valido, saltata"; continue; fi
    case "$valore" in
      \"*)
        if [[ $valore =~ $RE_DQ ]]; then valore=${BASH_REMATCH[1]}
        else nota "$nome (riga $riga_n): virgolette non chiuse o valore su più righe, saltata: mettila a mano"; continue; fi ;;
      \'*)
        if [[ $valore =~ $RE_SQ ]]; then valore=${BASH_REMATCH[1]}
        else nota "$nome (riga $riga_n): apici non chiusi o valore su più righe, saltata: mettila a mano"; continue; fi ;;
      "#"*) valore="" ;;
      *)
        valore=${valore%%[[:space:]]#*}          # commento in coda: dal primo « #»
        valore=$(taglia "$valore") ;;
    esac
    # Stesso nome due volte: vale l'ultima riga, come fanno i lettori di .env.
    i=0; trovato=-1
    while [ "$i" -lt "$N" ]; do
      if [ "${NOMI[$i]}" = "$nome" ]; then trovato=$i; fi
      i=$((i + 1))
    done
    if [ "$trovato" -ge 0 ]; then
      VALORI[$trovato]=$valore
      nota "$nome: compare più volte, vale l'ultima (riga $riga_n)"
    else
      NOMI[$N]=$nome; VALORI[$N]=$valore; N=$((N + 1))
    fi
  done < "$1"
}
