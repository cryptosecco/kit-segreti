#!/bin/bash
# inventario.sh [opzioni] [cartella ...]
# Elenca SOLO I NOMI, mai i valori, di:
#   1. variabili nei file .env* sotto le cartelle dei progetti
#   2. voci del Portachiavi (solo l'etichetta, senza -d: nessun segreto letto)
#   3. file in ~/.config che sembrano chiavi (solo il percorso)
# Senza cartelle usa: ~/Projects, ~/Code, ~/Developer.
# Opzioni:
#   --config DIR             cartella da guardare al posto di ~/.config
#   --dump-portachiavi FILE  legge un dump già salvato invece di chiamare `security`
#   --senza-portachiavi      salta il Portachiavi
set -u

CONFIG_DIR="$HOME/.config"
DUMP_FILE=""
PORTACHIAVI=1
while [ $# -gt 0 ]; do
  case "$1" in
    --config)
      [ $# -ge 2 ] || { echo "Errore: --config vuole una cartella" >&2; exit 2; }
      CONFIG_DIR=$2; shift 2 ;;
    --dump-portachiavi)
      [ $# -ge 2 ] || { echo "Errore: --dump-portachiavi vuole un file" >&2; exit 2; }
      DUMP_FILE=$2; shift 2 ;;
    --senza-portachiavi) PORTACHIAVI=0; shift ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --) shift; break ;;
    -*) echo "Errore: opzione non prevista: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done
if [ $# -eq 0 ]; then
  set -- "$HOME/Projects" "$HOME/Code" "$HOME/Developer"
fi

echo "Inventario dei segreti: solo nomi, nessun valore"
echo "Data: $(date +%Y-%m-%d)"
echo

# ---------- 1. File .env* ----------
echo "== 1. File .env* e nomi delle variabili =="
echo "   Legenda: [VALORE] c'è un valore in chiaro; [op://] riferimento a 1Password; [vuoto]"
N_FILE=0
N_PIENI=0
for radice in "$@"; do
  if [ ! -d "$radice" ]; then
    echo "   (non esiste: $radice)"
    continue
  fi
  echo "   Cartella: $radice"
  while IFS= read -r -d '' f; do
    N_FILE=$((N_FILE + 1))
    dir=$(dirname "$f")
    base=$(basename "$f")
    permessi=$(ls -ld "$f" 2>/dev/null | awk '{print $1}')
    git_stato="fuori da git"
    if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      if git -C "$dir" ls-files --error-unmatch -- "$base" >/dev/null 2>&1; then
        git_stato="TRACCIATO DA GIT"
      elif git -C "$dir" check-ignore -q -- "$base" 2>/dev/null; then
        git_stato="ignorato da git"
      else
        git_stato="NON ignorato da git"
      fi
    fi
    echo "   $f  ($permessi, $git_stato)"
    # awk stampa solo il nome della variabile e il tipo di contenuto, mai il valore.
    nomi=$(LC_ALL=C awk '
      {
        riga = $0
        sub(/^[ \t]+/, "", riga)
        if (riga == "" || riga ~ /^#/) next
        sub(/^export[ \t]+/, "", riga)
        if (match(riga, /^[A-Za-z_][A-Za-z0-9_]*[ \t]*=/)) {
          nome = substr(riga, 1, RLENGTH)
          sub(/[ \t]*=$/, "", nome)
          val = substr(riga, RLENGTH + 1)
          sub(/^[ \t]+/, "", val)
          sub(/[ \t\r]+$/, "", val)
          sub(/^["\047]/, "", val)
          sub(/["\047]$/, "", val)
          if (val == "" || val ~ /^#/) tipo = "vuoto"
          else if (val ~ /^op:\/\//) tipo = "op://"
          else tipo = "VALORE"
          printf "       %s  [%s]\n", nome, tipo
        }
      }' "$f" 2>/dev/null)
    if [ -n "$nomi" ]; then
      echo "$nomi"
      case "$nomi" in
        *"[VALORE]"*) N_PIENI=$((N_PIENI + 1)) ;;
      esac
    else
      echo "       (nessuna variabile riconosciuta)"
    fi
  done < <(find "$radice" \
      \( -name node_modules -o -name .git -o -name .venv -o -name venv -o -name .next -o -name vendor -o -name Pods \) -prune \
      -o -type f -name '.env*' -print0 2>/dev/null)
done
echo "   Totale: $N_FILE file, $N_PIENI con almeno un valore in chiaro."
echo

# ---------- 2. Portachiavi ----------
echo "== 2. Portachiavi: etichette delle password generiche =="
if [ "$PORTACHIAVI" -eq 0 ]; then
  echo "   (saltato)"
else
  echo "   Solo l'etichetta. Sono escluse quelle di sistema (com.apple.*)."
  if [ -n "$DUMP_FILE" ]; then
    if [ -f "$DUMP_FILE" ]; then
      DUMP=$(cat "$DUMP_FILE")
    else
      echo "   (file di dump non trovato: $DUMP_FILE)"
      DUMP=""
    fi
  elif command -v security >/dev/null 2>&1; then
    # Senza -d: `security` non decifra e non stampa i dati delle voci.
    DUMP=$(security dump-keychain 2>/dev/null)
  else
    echo "   (comando security non trovato)"
    DUMP=""
  fi
  etichette=$(printf '%s\n' "$DUMP" | LC_ALL=C awk '
    /^class:/ { genp = ($0 ~ /"genp"/) ? 1 : 0; next }
    genp && /^[ \t]*0x00000007 <blob>=/ {
      riga = $0
      sub(/^[ \t]*0x00000007 <blob>=/, "", riga)
      if (riga ~ /^<NULL>/) next
      # Forma esadecimale: 0x4D79...  "testo"
      if (riga ~ /^0x/) sub(/^0x[0-9A-Fa-f]+[ \t]*/, "", riga)
      sub(/^"/, "", riga)
      sub(/"$/, "", riga)
      if (riga != "" && riga !~ /^com\.apple\./) print riga
    }' | sort -u)
  if [ -n "$etichette" ]; then
    echo "$etichette" | sed 's/^/   - /'
    echo "   Totale: $(echo "$etichette" | wc -l | tr -d ' ') etichette."
  else
    echo "   (nessuna etichetta trovata)"
  fi
fi
echo

# ---------- 3. ~/.config ----------
echo "== 3. File in $CONFIG_DIR che sembrano chiavi =="
if [ ! -d "$CONFIG_DIR" ]; then
  echo "   (non esiste: $CONFIG_DIR)"
else
  trovati=$(
    {
      find "$CONFIG_DIR" -maxdepth 6 \( -name node_modules -o -name .git \) -prune -o -type f \( \
          -iname '*.pem' -o -iname '*.key' -o -iname '*.p12' -o -iname '*.pfx' -o -iname '*.p8' \
          -o -iname '*.jks' -o -iname '*.keystore' -o -iname '*token*' -o -iname '*secret*' \
          -o -iname '*credential*' -o -iname '*apikey*' -o -iname '*api_key*' -o -iname '*api-key*' \
          -o -iname 'id_rsa*' -o -iname 'id_ed25519*' -o -iname 'auth.json' -o -iname 'hosts.yml' \
          -o -iname '.netrc' -o -iname '.env*' -o -iname '*.env' \
        \) -print 2>/dev/null | sed 's/$/  [nome]/'
      # grep -l stampa solo il percorso del file, mai il contenuto. File sotto 1 MB.
      find "$CONFIG_DIR" -maxdepth 6 \( -name node_modules -o -name .git \) -prune -o -type f -size -2048 \
        -exec grep -l -E -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' {} + 2>/dev/null | sed 's/$/  [contiene una chiave privata PEM]/'
    } | sort -u
  )
  if [ -n "$trovati" ]; then
    echo "$trovati" | sed 's/^/   /'
    echo "   Totale: $(echo "$trovati" | wc -l | tr -d ' ') righe."
  else
    echo "   (niente)"
  fi
fi
echo
echo "Fine. Nessun valore è stato stampato."
