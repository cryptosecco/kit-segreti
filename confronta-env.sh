#!/bin/bash
# confronta-env.sh <file .env A> <file .env B>
# Dice, per ogni variabile che ha lo stesso nome nei due file, se il valore è uguale o
# diverso. Serve prima di importare due copie dello stesso progetto: se il valore è uguale
# basta una voce in 1Password, se è diverso servono due progetti distinti.
# Stampa solo nomi e «uguale», «diverso», «vuota»: mai un valore e nemmeno una sua impronta.
# Il confronto avviene in memoria. Non chiama op e non scrive niente.
# Esce con 0 se nessuna variabile comune è diversa, con 3 se almeno una lo è.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
. "$KIT/lib/op-comune.sh"

if [ $# -ne 2 ]; then echo "Uso: $0 <file .env A> <file .env B>" >&2; exit 2; fi
for f in "$1" "$2"; do
  [ -f "$f" ] || { errore "file non trovato: $f"; exit 2; }
  [ -r "$f" ] || { errore "file non leggibile: $f"; exit 2; }
done

env_leggi "$1"
NOMI_A=(${NOMI[@]+"${NOMI[@]}"}); VALORI_A=(${VALORI[@]+"${VALORI[@]}"}); N_A=$N
env_leggi "$2"

echo "A: $1 ($N_A variabili)"
echo "B: $2 ($N variabili)"
UGUALI=0; DIVERSE=0; SOLO_A=0; SOLO_B=0
i=0
while [ "$i" -lt "$N_A" ]; do
  n=${NOMI_A[$i]}
  j=0; trovato=-1
  while [ "$j" -lt "$N" ]; do
    if [ "${NOMI[$j]}" = "$n" ]; then trovato=$j; fi
    j=$((j + 1))
  done
  if [ "$trovato" -lt 0 ]; then
    echo "  $n: solo in A"; SOLO_A=$((SOLO_A + 1))
  elif [ -z "${VALORI_A[$i]}" ] && [ -z "${VALORI[$trovato]}" ]; then
    echo "  $n: vuota in tutti e due"; UGUALI=$((UGUALI + 1))
  elif [ "${VALORI_A[$i]}" = "${VALORI[$trovato]}" ]; then
    echo "  $n: uguale"; UGUALI=$((UGUALI + 1))
  elif [ -z "${VALORI_A[$i]}" ]; then
    echo "  $n: diverso (vuota in A)"; DIVERSE=$((DIVERSE + 1))
  elif [ -z "${VALORI[$trovato]}" ]; then
    echo "  $n: diverso (vuota in B)"; DIVERSE=$((DIVERSE + 1))
  else
    echo "  $n: diverso"; DIVERSE=$((DIVERSE + 1))
  fi
  i=$((i + 1))
done
j=0
while [ "$j" -lt "$N" ]; do
  n=${NOMI[$j]}
  i=0; trovato=-1
  while [ "$i" -lt "$N_A" ]; do
    if [ "${NOMI_A[$i]}" = "$n" ]; then trovato=$i; fi
    i=$((i + 1))
  done
  if [ "$trovato" -lt 0 ]; then echo "  $n: solo in B"; SOLO_B=$((SOLO_B + 1)); fi
  j=$((j + 1))
done
unset VALORI VALORI_A
echo "Uguali: $UGUALI. Diverse: $DIVERSE. Solo in A: $SOLO_A. Solo in B: $SOLO_B."
[ "$DIVERSE" -eq 0 ] || exit 3
