#!/bin/bash
# sposta-in-auto.sh [--prova] [--env-op FILE]... [--cerca CARTELLA]... [--registro FILE] <titolo voce> [<titolo voce>...]
# Sposta voci dal vault «agenti» al vault «agenti-auto» (quello che l'account di servizio
# dei lavori automatici può leggere) e aggiorna i riferimenti op:// nei file .env.op.
#
# Lo spostamento cambia l'id della voce: op item move crea una copia nel vault di arrivo e
# cancella l'originale («As a result, the item gets a new ID»,
# https://www.1password.dev/cli/reference/management-commands/item/, controllato a dicembre 2026).
# I riferimenti del kit sono per id, quindi vanno riscritti:
#   op://agenti/<id vecchio>/campo  ->  op://agenti-auto/<id nuovo>/campo
# L'id nuovo si legge dall'elenco del vault di arrivo, cercando il titolo.
#
# I .env.op da aggiornare: quelli dati con --env-op, altrimenti tutti quelli sotto le
# cartelle di --cerca (senza: ~/Projects, ~/Code, ~/Developer).
# La coppia id vecchio / id nuovo viene scritta in spostamenti.tsv accanto al registro,
# così un giro interrotto si può rilanciare. Non legge e non stampa mai un valore.
# Lo lancia il proprietario, in un terminale dove non gira nessun agente.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
. "$KIT/lib/op-comune.sh"
. "$KIT/lib/auto-comune.sh"

USO="Uso: $0 [--prova] [--env-op FILE]... [--cerca CARTELLA]... [--registro FILE] <titolo voce> [<titolo voce>...]"
TITOLI=()
NT=0
FILE_DATI=()
NF=0
RADICI=()
NR=0
while [ $# -gt 0 ]; do
  case "$1" in
    --prova) PROVA=1; shift ;;
    --env-op)
      [ $# -ge 2 ] || { errore "--env-op vuole un file .env.op"; exit 2; }
      FILE_DATI[$NF]=$2; NF=$((NF + 1)); shift 2 ;;
    --cerca)
      [ $# -ge 2 ] || { errore "--cerca vuole una cartella"; exit 2; }
      RADICI[$NR]=$2; NR=$((NR + 1)); shift 2 ;;
    --registro)
      [ $# -ge 2 ] || { errore "--registro vuole un file"; exit 2; }
      REGISTRO=$2; shift 2 ;;
    -h|--help) echo "$USO"; exit 0 ;;
    --) shift; while [ $# -gt 0 ]; do TITOLI[$NT]=$1; NT=$((NT + 1)); shift; done ;;
    -*) errore "opzione non prevista: $1"; exit 2 ;;
    *) TITOLI[$NT]=$1; NT=$((NT + 1)); shift ;;
  esac
done
if [ "$NT" -eq 0 ]; then echo "$USO" >&2; exit 2; fi
vault_valido "$VAULT" || exit 2
vault_valido "$VAULT_AUTO" || exit 2
if [ "$VAULT" = "$VAULT_AUTO" ]; then errore "vault di partenza e di arrivo sono lo stesso: $VAULT"; exit 2; fi
i=0
while [ "$i" -lt "$NT" ]; do
  case "${TITOLI[$i]}" in
    ""|*$'\t'*|*$'\n'*) errore "titolo non valido (vuoto, o con tab o a capo)"; exit 2 ;;
  esac
  i=$((i + 1))
done
i=0
while [ "$i" -lt "$NF" ]; do
  [ -f "${FILE_DATI[$i]}" ] || { errore "file non trovato: ${FILE_DATI[$i]}"; exit 2; }
  i=$((i + 1))
done
GIORNALE="$(dirname "$REGISTRO")/spostamenti.tsv"

# Elenco dei .env.op che nominano il vault di partenza: uno per riga in $1.
elenca_file() {
  local uscita=$1 j=0 r
  : > "$uscita"
  if [ "$NF" -gt 0 ]; then
    while [ "$j" -lt "$NF" ]; do printf '%s\n' "${FILE_DATI[$j]}" >> "$uscita"; j=$((j + 1)); done
    return 0
  fi
  if [ "$NR" -eq 0 ]; then
    RADICI=("$HOME/Projects" "$HOME/Code" "$HOME/Developer"); NR=3
  fi
  while [ "$j" -lt "$NR" ]; do
    r=${RADICI[$j]}; j=$((j + 1))
    [ -d "$r" ] || continue
    find "$r" \( -name node_modules -o -name .git \) -prune -o -type f -name .env.op -print 2>/dev/null \
      | while IFS= read -r f; do
          if grep -q -F "op://$VAULT/" "$f" 2>/dev/null; then printf '%s\n' "$f"; fi
        done >> "$uscita"
  done
}

# riscrivi <file> <da> <a>: sostituisce il testo <da> con <a> e stampa quante righe ha cambiato.
riscrivi() {
  local file=$1 da=$2 a=$3 n=0 riga nuovo="$TMP_KIT/riscritto"
  while IFS= read -r riga || [ -n "$riga" ]; do
    case "$riga" in
      *"$da"*) riga=${riga//"$da"/$a}; n=$((n + 1)) ;;
    esac
    printf '%s\n' "$riga"
  done < "$file" > "$nuovo" || return 1
  if [ "$n" -gt 0 ]; then
    cat "$nuovo" > "$file" || return 1       # cat e non mv: restano permessi e proprietario
  fi
  echo "$n"
}

echo "Da:  vault $VAULT"
echo "A:   vault $VAULT_AUTO"

if [ "$PROVA" -eq 1 ]; then
  T_PROVA=$(mktemp "${TMPDIR:-/tmp}/kit-segreti-sposta.XXXXXX") || exit 1
  trap 'rm -f "$T_PROVA"' EXIT
  elenca_file "$T_PROVA"
  echo "PROVA: non chiamo op e non scrivo niente."
  i=0
  while [ "$i" -lt "$NT" ]; do
    echo "  sposterei «${TITOLI[$i]}»:  op item move <id> --current-vault $VAULT --destination-vault $VAULT_AUTO"
    i=$((i + 1))
  done
  echo "  L'id della voce cambia: riscriverei op://$VAULT/<id vecchio>/... in op://$VAULT_AUTO/<id nuovo>/..."
  if [ -s "$T_PROVA" ]; then
    echo "  File .env.op con riferimenti a $VAULT, che controllerei:"
    sed 's/^/    /' "$T_PROVA"
  else
    echo "  Nessun file .env.op con riferimenti a $VAULT nelle cartelle guardate."
  fi
  echo "  registro:  le voci spostate passerebbero al vault $VAULT_AUTO in $REGISTRO"
  exit 0
fi

serve op "1Password CLI 2.x" || exit 2
serve jq "su macOS recente è in /usr/bin/jq" || exit 2
# Lo spostamento lo fa il tuo account (app sbloccata): l'account di servizio è in sola lettura.
unset OP_SERVICE_ACCOUNT_TOKEN OP_CONNECT_HOST OP_CONNECT_TOKEN
tmp_prepara || exit 1

elenco() {      # <vault> <file>
  if ! op item list --vault "$1" --format json > "$2" 2> "$TMP_KIT/err"; then
    errore "op item list --vault \"$1\" è fallito:"; sed 's/^/  /' "$TMP_KIT/err" >&2
    if grep -q -i -e "isn't a vault" -e "vault.*not found" -e "no vault" "$TMP_KIT/err"; then
      echo "  Il vault \"$1\" non c'è. Quello dei lavori automatici lo crea: $KIT/crea-auto.sh" >&2
    fi
    return 1
  fi
  [ -s "$2" ] || echo '[]' > "$2"
  jq -e 'type == "array"' "$2" >/dev/null 2>&1 || { errore "op item list non ha dato una lista JSON."; return 1; }
}
ids_di() { jq -r --arg t "$2" '.[] | select(.title == $t) | .id' "$1"; }      # <file elenco> <titolo>
quanti() { printf '%s' "$1" | grep -c .; }

elenco "$VAULT" "$TMP_KIT/da.json" || exit 1
elenco "$VAULT_AUTO" "$TMP_KIT/a.json" || exit 1
elenca_file "$TMP_KIT/file"

# Prima si controlla tutto, poi si sposta: se un titolo non torna non si tocca niente.
VECCHI=()       # id nel vault di partenza; vuoto se la voce è già stata spostata
i=0
while [ "$i" -lt "$NT" ]; do
  t=${TITOLI[$i]}
  qui=$(ids_di "$TMP_KIT/da.json" "$t"); nqui=$(quanti "$qui")
  la=$(ids_di "$TMP_KIT/a.json" "$t"); nla=$(quanti "$la")
  if [ "$nqui" -gt 1 ]; then errore "nel vault $VAULT ci sono $nqui voci «${t}»: tienine una sola e rilancia."; exit 1; fi
  if [ "$nla" -gt 1 ]; then errore "nel vault $VAULT_AUTO ci sono $nla voci «${t}»: tienine una sola e rilancia."; exit 1; fi
  if [ "$nqui" -eq 1 ] && [ "$nla" -eq 1 ]; then
    errore "«${t}» c'è in tutti e due i vault: non so quale tenere. Sistemalo dall'app e rilancia."; exit 1
  fi
  if [ "$nqui" -eq 0 ] && [ "$nla" -eq 0 ]; then
    errore "«${t}» non c'è né in $VAULT né in $VAULT_AUTO. I titoli si vedono con: op item list --vault $VAULT"; exit 1
  fi
  if [ "$nqui" -eq 1 ]; then
    id_valido "$qui" || { errore "id non valido per «${t}»."; exit 1; }
    VECCHI[$i]=$qui
  else
    VECCHI[$i]=""
  fi
  i=$((i + 1))
done

# Lo spostamento. L'uscita di op non viene mostrata.
SPOSTATE=0
i=0
while [ "$i" -lt "$NT" ]; do
  t=${TITOLI[$i]}; v=${VECCHI[$i]}
  if [ -n "$v" ]; then
    if ! op item move "$v" --current-vault "$VAULT" --destination-vault "$VAULT_AUTO" > /dev/null 2> "$TMP_KIT/err"; then
      errore "op item move è fallito per «${t}»:"; sed 's/^/  /' "$TMP_KIT/err" >&2
      echo "  Le voci già spostate in questo giro restano spostate: rilancia lo stesso comando per finire." >&2
      exit 1
    fi
    SPOSTATE=$((SPOSTATE + 1))
    echo "  spostata «${t}»"
  else
    echo "  «${t}» è già in $VAULT_AUTO: sistemo solo i riferimenti"
  fi
  i=$((i + 1))
done

# Gli id nuovi: dall'elenco del vault di arrivo, per titolo.
if [ "$SPOSTATE" -gt 0 ]; then
  elenco "$VAULT_AUTO" "$TMP_KIT/a.json" || exit 1
fi
OGGI=$(date +%Y-%m-%d)
CAMBIATI=""
ESITO=0
i=0
while [ "$i" -lt "$NT" ]; do
  t=${TITOLI[$i]}; v=${VECCHI[$i]}
  n=$(ids_di "$TMP_KIT/a.json" "$t")
  if [ "$(quanti "$n")" -ne 1 ] || ! id_valido "$n"; then
    errore "dopo lo spostamento non trovo una sola voce «${t}» in $VAULT_AUTO: i riferimenti di questa voce non li tocco."
    ESITO=1; i=$((i + 1)); continue
  fi
  if [ -n "$v" ]; then
    # Prima il giornale, poi i file: se ci si ferma a metà la coppia di id non è persa.
    [ -d "$(dirname "$GIORNALE")" ] || { mkdir -p "$(dirname "$GIORNALE")" && chmod 700 "$(dirname "$GIORNALE")"; }
    ( umask 077; printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$OGGI" "$VAULT" "$v" "$VAULT_AUTO" "$n" "$t" >> "$GIORNALE" ) \
      || { errore "non riesco a scrivere $GIORNALE"; ESITO=1; }
  elif [ -f "$GIORNALE" ]; then
    # Voce spostata in un giro precedente: l'id vecchio è nel giornale.
    v=$(awk -F '\t' -v a="$n" -v t="$t" '$5 == a && $6 == t { id = $3 } END { print id }' "$GIORNALE")
    id_valido "$v" || v=""
  fi
  # Cosa cercare nei file: il riferimento per id vecchio e, se il titolo si può scrivere
  # in un riferimento, anche quello per titolo.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    tot=0
    if [ -n "$v" ]; then
      c=$(riscrivi "$f" "op://$VAULT/$v/" "op://$VAULT_AUTO/$n/") || { errore "non riesco a scrivere $f"; ESITO=1; continue; }
      tot=$((tot + c))
    fi
    case "$t" in
      *[!A-Za-z0-9._\ -]*) ;;
      *)
        c=$(riscrivi "$f" "op://$VAULT/$t/" "op://$VAULT_AUTO/$n/") || { errore "non riesco a scrivere $f"; ESITO=1; continue; }
        tot=$((tot + c)) ;;
    esac
    if [ "$tot" -gt 0 ]; then
      echo "  $f: $tot righe aggiornate per «${t}»"
      case "$CAMBIATI" in *"$f"$'\n'*) ;; *) CAMBIATI="$CAMBIATI$f"$'\n' ;; esac
    fi
  done < "$TMP_KIT/file"
  if [ -z "$v" ]; then
    echo "  «${t}»: non conosco l'id vecchio (manca in $GIORNALE): ho potuto aggiornare solo i riferimenti per titolo." >&2
  fi
  # Registro: la voce cambia vault.
  if [ -f "$REGISTRO" ] && jq -e --arg v "$VAULT" --arg t "$t" 'any(.voci[]?; .vault == $v and .voce == $t)' "$REGISTRO" >/dev/null 2>&1; then
    nuovo="$REGISTRO.nuovo.$$"
    ( umask 077
      jq --arg v "$VAULT" --arg a "$VAULT_AUTO" --arg t "$t" \
        '.voci |= map(if .vault == $v and .voce == $t then .vault = $a else . end)' "$REGISTRO" > "$nuovo" ) \
      && mv "$nuovo" "$REGISTRO" && chmod 600 "$REGISTRO" && echo "  registro: «${t}» ora è nel vault $VAULT_AUTO" \
      || { rm -f "$nuovo"; errore "non riesco ad aggiornare $REGISTRO"; ESITO=1; }
  fi
  i=$((i + 1))
done

echo
if [ -n "$CAMBIATI" ]; then
  echo "File .env.op cambiati (se sono in git, vanno committati):"
  printf '%s' "$CAMBIATI" | sed 's/^/  /'
else
  echo "Nessun file .env.op da aggiornare tra quelli guardati."
fi
echo "Adesso:"
echo "  1. Prova un lavoro automatico:  $KIT/op-auto --env-file <file .env.op> -- <comando>"
echo "  2. Gli originali sono in «Eliminati di recente» del vault $VAULT: lasciali scadere o svuotali dall'app."
echo "  3. Un .env.op usato da op-auto deve avere solo riferimenti a $VAULT_AUTO: l'account di servizio non vede $VAULT."
exit "$ESITO"
