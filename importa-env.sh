#!/bin/bash
# importa-env.sh [--prova] [--nomi-fissi] [--salta NOME,NOME] [--vault NOME] [--categoria api|password] [--registro FILE] <file .env> <progetto>
# Porta in 1Password (vault agenti) le variabili di un file .env: una voce per variabile,
# titolo «<progetto> · <NOME>», tag <progetto> e kit-segreti. Poi scrive accanto un .env.op
# con i riferimenti op:// e aggiunge le voci al registro (scadenza e link da compilare).
# Con --nomi-fissi le voci nuove si chiamano «<progetto>-<NOME>» e il riferimento usa quel nome
# (op://agenti/<progetto>-<NOME>/credential): un agente lo può scrivere da solo. Le voci
# «<progetto> · <NOME>» che ci sono già non vengono toccate né duplicate: restano per id.
# Le variabili di --salta sono configurazione non segreta: non vanno in 1Password e finiscono
# in .env.op con il loro valore in chiaro, così op run dà al programma tutta la configurazione.
# Non stampa mai un valore, non lo mette mai tra gli argomenti di un comando e non
# cancella il .env. Lo lancia il proprietario, in un terminale dove non gira nessun agente.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
. "$KIT/lib/op-comune.sh"

USO="Uso: $0 [--prova] [--nomi-fissi] [--salta NOME,NOME] [--vault NOME] [--categoria api|password] [--registro FILE] <file .env> <progetto>"
SALTA=""
FILE=""
PROGETTO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prova) PROVA=1; shift ;;
    --nomi-fissi) NOMI_FISSI=1; shift ;;
    --salta)
      [ $# -ge 2 ] || { errore "--salta vuole una lista di nomi separati da virgola"; exit 2; }
      SALTA="$SALTA,$2"; shift 2 ;;
    --vault)
      [ $# -ge 2 ] || { errore "--vault vuole il nome del vault"; exit 2; }
      VAULT=$2; shift 2 ;;
    --categoria)
      [ $# -ge 2 ] || { errore "--categoria vuole api oppure password"; exit 2; }
      categoria_imposta "$2" || exit 2; shift 2 ;;
    --registro)
      [ $# -ge 2 ] || { errore "--registro vuole un file"; exit 2; }
      REGISTRO=$2; shift 2 ;;
    -h|--help) echo "$USO"; exit 0 ;;
    -*) errore "opzione non prevista: $1"; exit 2 ;;
    *)
      if [ -z "$FILE" ]; then FILE=$1
      elif [ -z "$PROGETTO" ]; then PROGETTO=$1
      else errore "troppi argomenti"; exit 2; fi
      shift ;;
  esac
done
if [ -z "$FILE" ] || [ -z "$PROGETTO" ]; then echo "$USO" >&2; exit 2; fi
[ -f "$FILE" ] || { errore "file non trovato: $FILE"; exit 2; }
[ -r "$FILE" ] || { errore "file non leggibile: $FILE"; exit 2; }
progetto_valido "$PROGETTO" || exit 2
if [ "$NOMI_FISSI" -eq 1 ]; then progetto_fisso_valido "$PROGETTO" || exit 2; fi
vault_valido "$VAULT" || exit 2
case "$(basename "$FILE")" in
  .env.op|.env.op.example|.env.example) errore "$(basename "$FILE") non contiene valori da importare"; exit 2 ;;
esac

CARTELLA=$(cd "$(dirname "$FILE")" && pwd)
FILE_ASS="$CARTELLA/$(basename "$FILE")"
ENV_OP="$CARTELLA/.env.op"

saltata() { case ",$SALTA," in *",$1,"*) return 0 ;; esac; return 1; }

# --- Lettura del .env: il file non viene mai eseguito, solo letto riga per riga (lib). ---
env_leggi "$FILE"

echo "File:     $FILE_ASS"
echo "Progetto: $PROGETTO"
echo "Vault:    $VAULT   categoria: $(categoria_nome)   campo: $(categoria_campo)"
[ "$PROVA" -eq 1 ] && echo "PROVA: non chiamo op e non scrivo niente."
if [ -n "$NOTE_LETTURA" ]; then
  echo "Note sulla lettura:"
  printf '%s' "$NOTE_LETTURA"
fi
if [ "$N" -eq 0 ]; then
  echo "Nessuna variabile trovata."
  exit 0
fi

# Che cosa fare di ogni variabile: importa | salta | vuota | riferimento
AZIONI=()
DA_IMPORTARE=0
IN_CHIARO=0
i=0
while [ "$i" -lt "$N" ]; do
  if saltata "${NOMI[$i]}"; then AZIONI[$i]=salta; IN_CHIARO=$((IN_CHIARO + 1))
  elif [ -z "${VALORI[$i]}" ]; then AZIONI[$i]=vuota
  else
    case "${VALORI[$i]}" in
      op://*) AZIONI[$i]=riferimento ;;
      *) AZIONI[$i]=importa; DA_IMPORTARE=$((DA_IMPORTARE + 1)) ;;
    esac
  fi
  i=$((i + 1))
done

if [ "$PROVA" -eq 1 ]; then
  echo
  i=0
  while [ "$i" -lt "$N" ]; do
    n=${NOMI[$i]}
    case "${AZIONI[$i]}" in
      salta) echo "  $n: non segreto (--salta): resta fuori da 1Password, in .env.op andrebbe in chiaro" ;;
      vuota) echo "  $n: vuota, saltata" ;;
      riferimento) echo "  $n: è già un riferimento op://, saltata" ;;
      importa)
        if [ "$NOMI_FISSI" -eq 1 ]; then
          echo "  $n: creerei la voce «$(titolo_fisso "$PROGETTO" "$n")» (tag: $PROGETTO, kit-segreti), se non c'è già (nemmeno come «$(titolo_di "$PROGETTO" "$n")»)"
          echo "      .env.op:  $n=op://$VAULT/$(titolo_fisso "$PROGETTO" "$n")/$(categoria_campo)   (per id se riuso una voce di prima)"
        else
          echo "  $n: creerei la voce «$(titolo_di "$PROGETTO" "$n")» (tag: $PROGETTO, kit-segreti), se non c'è già"
          echo "      .env.op:  $n=op://$VAULT/<id della voce>/$(categoria_campo)"
        fi
        echo "      registro: $(registro_nome "$PROGETTO" "$n")" ;;
    esac
    i=$((i + 1))
  done
  echo
  echo "Scriverei: $ENV_OP"
  echo "Registro:  $REGISTRO"
  echo "Voci da creare (al massimo): $DA_IMPORTARE. Variabili in chiaro in .env.op: $IN_CHIARO. Il file .env resta dov'è."
  exit 0
fi

if [ "$DA_IMPORTARE" -eq 0 ] && [ "$IN_CHIARO" -eq 0 ]; then
  echo "Nessuna variabile da importare o da copiare in .env.op."
  exit 0
fi

if [ "$DA_IMPORTARE" -gt 0 ]; then
  serve jq "su macOS recente è in /usr/bin/jq" || exit 2
  tmp_prepara || exit 1
  op_prepara || exit 1
  registro_prepara "$KIT/registro/registro.example.json" || exit 1
fi

echo
ERRORI=0
OGGI=$(date +%Y-%m-%d)
i=0
while [ "$i" -lt "$N" ]; do
  n=${NOMI[$i]}
  case "${AZIONI[$i]}" in
    salta) ;;          # dopo i segreti, tutte insieme sotto il commento «non segreti»
    vuota) echo "  $n: vuota, saltata" ;;
    riferimento) echo "  $n: è già un riferimento op://, saltata" ;;
    importa)
      titolo=$(titolo_di "$PROGETTO" "$n")
      trovate=$(op_cerca "$titolo")
      quante=$(printf '%s' "$trovate" | grep -c .)
      per_nome=0
      if [ "$NOMI_FISSI" -eq 1 ] && [ "$quante" -eq 0 ]; then
        # Nessuna voce con il titolo di prima: vale il nome fisso, per le nuove e per quelle già fatte così.
        titolo=$(titolo_fisso "$PROGETTO" "$n")
        trovate=$(op_cerca_nome "$titolo")
        quante=$(printf '%s' "$trovate" | grep -c .)
        per_nome=1
      fi
      id=""
      if [ "$quante" -gt 1 ]; then
        echo "  $n: ERRORE, nel vault ci sono $quante voci «${titolo}»: tienine una sola e rilancia"
        ERRORI=$((ERRORI + 1))
      elif [ "$quante" -eq 1 ]; then
        id=$trovate
        echo "  $n: la voce «${titolo}» c'è già, non la tocco e non la duplico"
      else
        VALORE=${VALORI[$i]}
        if op_crea "$titolo" "$PROGETTO"; then
          id=$ID_CREATO
          echo "  $n: creata la voce «${titolo}»"
        else
          ERRORI=$((ERRORI + 1))
        fi
        VALORE=""
      fi
      if [ -n "$id" ]; then
        if id_valido "$id"; then
          # Con il nome fisso il riferimento porta il titolo: env_op_aggiungi lo scrive al posto dell'id.
          [ "$per_nome" -eq 1 ] && id=$titolo
          e=$(env_op_aggiungi "$ENV_OP" "$n" "$id" "$titolo") || { ERRORI=$((ERRORI + 1)); e="ERRORE"; }
          r=$(registro_aggiungi "$PROGETTO" "$n" "$titolo" "Importata il $OGGI da $(basename "$FILE"). Compila scadenza e link_rotazione.") || { ERRORI=$((ERRORI + 1)); r="ERRORE"; }
          echo "      .env.op: $e   registro: $r"
        else
          echo "      ERRORE: id della voce non valido, riferimento non scritto"
          ERRORI=$((ERRORI + 1))
        fi
      fi ;;
  esac
  i=$((i + 1))
done
# Le variabili non segrete: in .env.op con il valore in chiaro, mai a schermo.
i=0
while [ "$i" -lt "$N" ]; do
  if [ "${AZIONI[$i]}" = "salta" ]; then
    n=${NOMI[$i]}
    if e=$(env_op_chiaro "$ENV_OP" "$n" "${VALORI[$i]}"); then
      echo "  $n: non segreto (--salta), in chiaro in .env.op: $e"
    else
      echo "  $n: ERRORE, non riesco a scrivere $ENV_OP"
      ERRORI=$((ERRORI + 1))
    fi
  fi
  i=$((i + 1))
done
unset VALORI VALORE

echo
echo "Riferimenti: $ENV_OP"
[ "$DA_IMPORTARE" -gt 0 ] && echo "Registro:    $REGISTRO (compila scadenza e link_rotazione delle voci nuove)"
[ "$IN_CHIARO" -gt 0 ] && echo "Attenzione:  .env.op si può committare. Le $IN_CHIARO variabili di --salta ci sono in chiaro: controlla che nessuna sia un segreto."
if [ "$ERRORI" -gt 0 ]; then
  echo "Finito con $ERRORI errori: sistema e rilancia, le voci già create non vengono duplicate." >&2
  exit 1
fi
echo
echo "Il file .env è ancora al suo posto. Adesso:"
echo "  1. Verifica:"
printf '       %q %q\n' "$KIT/verifica.sh" "$CARTELLA"
echo "  2. Se tutte le variabili sono «ok», sposta il .env nel Cestino:"
printf '       mv %q ~/.Trash/%q\n' "$FILE_ASS" "$PROGETTO$(basename "$FILE").$(date +%Y%m%d-%H%M%S)"
echo "  3. Le chiavi che un agente ha potuto leggere vanno ruotate: ./ruota.sh <nome nel registro>"
