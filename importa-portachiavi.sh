#!/bin/bash
# importa-portachiavi.sh [--prova] [--vault NOME] [--categoria api|password] [--registro FILE] [--env-op FILE] <etichetta> <progetto> [NOME_VARIABILE]
# Porta in 1Password (vault agenti) una password generica del Portachiavi: la legge con
# «security find-generic-password -l <etichetta> -w» e la passa a op su stdin, senza
# stamparla e senza metterla tra gli argomenti. Non cancella la voce dal Portachiavi:
# stampa il comando per farlo dopo la verifica.
# Lo lancia il proprietario, in un terminale dove non gira nessun agente.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
. "$KIT/lib/op-comune.sh"

USO="Uso: $0 [--prova] [--vault NOME] [--categoria api|password] [--registro FILE] [--env-op FILE] <etichetta> <progetto> [NOME_VARIABILE]"
ETICHETTA=""
PROGETTO=""
NOME=""
ENV_OP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prova) PROVA=1; shift ;;
    --vault)
      [ $# -ge 2 ] || { errore "--vault vuole il nome del vault"; exit 2; }
      VAULT=$2; shift 2 ;;
    --categoria)
      [ $# -ge 2 ] || { errore "--categoria vuole api oppure password"; exit 2; }
      categoria_imposta "$2" || exit 2; shift 2 ;;
    --registro)
      [ $# -ge 2 ] || { errore "--registro vuole un file"; exit 2; }
      REGISTRO=$2; shift 2 ;;
    --env-op)
      [ $# -ge 2 ] || { errore "--env-op vuole il file .env.op del progetto"; exit 2; }
      ENV_OP=$2; shift 2 ;;
    -h|--help) echo "$USO"; exit 0 ;;
    -*) errore "opzione non prevista: $1"; exit 2 ;;
    *)
      if [ -z "$ETICHETTA" ]; then ETICHETTA=$1
      elif [ -z "$PROGETTO" ]; then PROGETTO=$1
      elif [ -z "$NOME" ]; then NOME=$1
      else errore "troppi argomenti"; exit 2; fi
      shift ;;
  esac
done
if [ -z "$ETICHETTA" ] || [ -z "$PROGETTO" ]; then echo "$USO" >&2; exit 2; fi
progetto_valido "$PROGETTO" || exit 2
vault_valido "$VAULT" || exit 2
if [ -z "$NOME" ]; then
  # Nome ricavato dall'etichetta: maiuscolo, il resto diventa «_».
  NOME=$(printf '%s' "$ETICHETTA" | LC_ALL=C tr '[:lower:]' '[:upper:]' | LC_ALL=C tr -c 'A-Z0-9' '_')
  case "$NOME" in [0-9]*) NOME="_$NOME" ;; esac
fi
nome_valido "$NOME" || { errore "nome di variabile non valido: $NOME (lettere, cifre e _)"; exit 2; }
if [ -n "$ENV_OP" ]; then
  case "$(basename "$ENV_OP")" in
    .env.op) ;;
    *) errore "--env-op deve indicare un file che si chiama .env.op"; exit 2 ;;
  esac
  [ -d "$(dirname "$ENV_OP")" ] || { errore "cartella non trovata: $(dirname "$ENV_OP")"; exit 2; }
fi

TITOLO=$(titolo_di "$PROGETTO" "$NOME")
echo "Portachiavi: etichetta \"$ETICHETTA\""
echo "1Password:   vault $VAULT, voce «${TITOLO}» ($(categoria_nome), campo $(categoria_campo)), tag $PROGETTO e kit-segreti"

if [ "$PROVA" -eq 1 ]; then
  echo "PROVA: non leggo il Portachiavi, non chiamo op e non scrivo niente."
  echo "  leggerei:  security find-generic-password -l <etichetta> -w   (macOS può chiedere la password del Portachiavi)"
  echo "  creerei la voce «${TITOLO}», se non c'è già"
  echo "  .env.op:   $NOME=op://$VAULT/<id della voce>/$(categoria_campo)${ENV_OP:+   in $ENV_OP}"
  echo "  registro:  $(registro_nome "$PROGETTO" "$NOME") in $REGISTRO"
  echo "  La voce del Portachiavi resta dov'è."
  exit 0
fi

serve security "è di macOS" || exit 2
tmp_prepara || exit 1
op_prepara || exit 1
registro_prepara "$KIT/registro/registro.example.json" || exit 1

TROVATE=$(op_cerca "$TITOLO")
QUANTE=$(printf '%s' "$TROVATE" | grep -c .)
ID=""
if [ "$QUANTE" -gt 1 ]; then
  errore "nel vault ci sono $QUANTE voci «${TITOLO}»: tienine una sola e rilancia."
  exit 1
elif [ "$QUANTE" -eq 1 ]; then
  ID=$TROVATE
  echo "  la voce «${TITOLO}» c'è già: non la tocco, non la duplico e non leggo il Portachiavi"
else
  # Il valore passa dall'uscita di security a una variabile: mai a schermo, mai in un argomento.
  if ! VALORE=$(security find-generic-password -l "$ETICHETTA" -w 2> "$TMP_KIT/err-security"); then
    VALORE=""
    errore "nel Portachiavi non trovo una password generica con etichetta \"$ETICHETTA\" (o l'accesso è stato negato)."
    echo "  Le etichette si vedono con ./inventario.sh" >&2
    exit 1
  fi
  if [ -z "$VALORE" ]; then errore "la voce del Portachiavi è vuota: niente da importare."; exit 1; fi
  if op_crea "$TITOLO" "$PROGETTO"; then
    ID=$ID_CREATO
    echo "  creata la voce «${TITOLO}»"
  else
    VALORE=""
    exit 1
  fi
  VALORE=""
fi
id_valido "$ID" || { errore "id della voce non valido."; exit 1; }

OGGI=$(date +%Y-%m-%d)
R=$(registro_aggiungi "$PROGETTO" "$NOME" "$TITOLO" "Importata il $OGGI dal Portachiavi (etichetta $ETICHETTA). Compila scadenza e link_rotazione. Da ruotare.") || exit 1
echo "  registro: $R ($REGISTRO)"
if [ -n "$ENV_OP" ]; then
  E=$(env_op_aggiungi "$ENV_OP" "$NOME" "$ID" "$TITOLO") || { errore "non riesco a scrivere $ENV_OP"; exit 1; }
  echo "  .env.op:  $E ($ENV_OP)"
else
  echo "  Riga da mettere nel .env.op del progetto:"
  echo "    $NOME=$(riferimento "$ID")"
fi

echo
echo "La voce del Portachiavi è ancora al suo posto. Adesso:"
echo "  1. Verifica che il progetto la legga da 1Password:  $KIT/verifica.sh <cartella-progetto>"
echo "  2. Poi cancellala dal Portachiavi (se più voci hanno questa etichetta, ne toglie una per volta):"
printf '       security delete-generic-password -l %q\n' "$ETICHETTA"
echo "  3. Era leggibile dai programmi del tuo utente: ruotala con  ./ruota.sh $(registro_nome "$PROGETTO" "$NOME")"
