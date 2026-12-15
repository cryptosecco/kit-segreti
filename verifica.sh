#!/bin/bash
# verifica.sh <cartella-progetto>
# Lancia «op run --env-file=.env.op -- ...» nella cartella e controlla solo che ogni
# variabile del .env.op arrivi valorizzata. Stampa «NOME: ok» o «NOME: mancante»,
# mai un valore. Le variabili in chiaro (configurazione non segreta) contano come ok,
# anche quando nel file sono vuote di proposito. Lo lancia il proprietario, in un terminale dove non gira nessun agente.
set -u

if [ $# -ne 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  echo "Uso: $0 <cartella-progetto>" >&2
  [ $# -eq 1 ] && exit 0
  exit 2
fi
CARTELLA=$1
[ -d "$CARTELLA" ] || { echo "Errore: cartella non trovata: $CARTELLA" >&2; exit 2; }
[ -f "$CARTELLA/.env.op" ] || { echo "Errore: in $CARTELLA non c'è .env.op" >&2; exit 2; }
command -v op >/dev/null 2>&1 || { echo "Errore: serve op (1Password CLI 2.x)." >&2; exit 2; }

# Solo i nomi e il tipo (r = riferimento op://, c = in chiaro, v = in chiaro e vuota):
# di quello che sta a destra dell'uguale non si stampa mai niente.
NOMI=()
N=0
while IFS= read -r riga || [ -n "$riga" ]; do
  riga="${riga#"${riga%%[![:space:]]*}"}"
  case "$riga" in ""|"#"*) continue ;; esac
  case "$riga" in "export "*) riga=${riga#export }; riga="${riga#"${riga%%[![:space:]]*}"}" ;; esac
  case "$riga" in *=*) ;; *) continue ;; esac
  nome=${riga%%=*}
  nome="${nome%"${nome##*[![:space:]]}"}"
  case "$nome" in ""|[0-9]*|*[!A-Za-z0-9_]*) continue ;; esac
  resto=${riga#*=}
  resto="${resto#"${resto%%[![:space:]]*}"}"
  case "$resto" in
    *op://*) tipo=r ;;
    ""|"#"*|'""'*|"''"*) tipo=v ;;
    *) tipo=c ;;
  esac
  NOMI[$N]="$nome:$tipo"; N=$((N + 1))
done < "$CARTELLA/.env.op"
if [ "$N" -eq 0 ]; then
  echo "Errore: in $CARTELLA/.env.op non c'è nessuna variabile." >&2
  exit 2
fi

echo "Verifica di $CARTELLA/.env.op ($N variabili)"
# Il controllo gira dentro op run: riceve solo i nomi e guarda se sono valorizzati.
CONTROLLO='
m=0
for a in "$@"; do
  n=${a%:*}; t=${a##*:}
  v=${!n-}
  case "$t" in
    v) echo "$n: ok (non segreto, vuota nel file)"; continue ;;
    c) if [ -n "$v" ]; then echo "$n: ok (non segreto, in chiaro)"; else echo "$n: mancante"; m=1; fi; continue ;;
  esac
  case "$v" in
    "") echo "$n: mancante"; m=1 ;;
    op://*) echo "$n: mancante (riferimento non risolto)"; m=1 ;;
    *) echo "$n: ok" ;;
  esac
done
[ "$m" -eq 0 ] || exit 3
'
( cd "$CARTELLA" && op run --env-file=.env.op -- /bin/bash -c "$CONTROLLO" verifica "${NOMI[@]}" )
ESITO=$?
case "$ESITO" in
  0) echo "Tutte valorizzate." ;;
  3) echo "Qualcosa manca: controlla le voci nel vault e i riferimenti in .env.op." >&2 ;;
  *) echo "op run è fallito (codice $ESITO): di solito un riferimento di .env.op non si risolve, o l'app è bloccata." >&2 ;;
esac
exit "$ESITO"
