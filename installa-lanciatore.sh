#!/bin/bash
# installa-lanciatore.sh [--prova] [--si] [--elenco FILE] [--op PERCORSO] [--senza-avvio]
# installa-lanciatore.sh --togli [--prova] [--si]
#
# Copia il lanciatore dove un agente non lo può cambiare:
#   /usr/local/lib/kit-segreti/        lanciatore, lanciatore-corpo.sh, richiedi, op (copia)
#   /usr/local/etc/kit-segreti/comandi.json     l'elenco dei comandi che si possono chiedere
#   /Library/LaunchAgents/local.kit-segreti.lanciatore.plist
# Tutto di root:wheel, non scrivibile da altri. Poi lo avvia per questa sessione.
#
# LO LANCIA IL PROPRIETARIO, nel suo terminale, in una finestra dove non gira nessun agente: chiede
# la password di sudo. Un agente non lo lancia mai (con --prova sì: non tocca niente).
# Prima di dare la password guarda le impronte che stampa: sono dei file di QUESTA cartella,
# che un agente può cambiare. Dopo la copia lo script le ricontrolla sui file installati.
#
# --elenco FILE   installa FILE come elenco dei comandi (serve anche per cambiarlo dopo)
# --op PERCORSO   l'op da copiare (se manca: quello di Homebrew o di /usr/local/bin)
# --senza-avvio   copia i file ma non carica l'agente di launchd
# --si            non chiede conferma prima di usare sudo
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
SORGENTE="$KIT/lanciatore"
RADICE=${KIT_INSTALLA_RADICE:-}                # solo per le prove: installa sotto un'altra cartella
DEST_CODICE="$RADICE/usr/local/lib/kit-segreti"
DEST_ETC="$RADICE/usr/local/etc/kit-segreti"
DEST_ELENCO="$DEST_ETC/comandi.json"
ETICHETTA="local.kit-segreti.lanciatore"
DEST_PLIST="$RADICE/Library/LaunchAgents/$ETICHETTA.plist"
# Chi ha firmato op: 1Password (AgileBits), Team ID 2BUA8C4S2C. Si legge con «codesign -dv».
REQUISITO_OP='identifier "com.1password.op" and anchor apple generic and certificate leaf[subject.OU] = "2BUA8C4S2C"'
PROPRIETARIO=0
CODESIGN=/usr/bin/codesign
if [ -n "$RADICE" ]; then
  # Solo nelle prove: i file restano dell'utente e codesign può essere finto.
  PROPRIETARIO=$(id -u)
  CODESIGN=${KIT_INSTALLA_CODESIGN:-/usr/bin/codesign}
fi

errore() { echo "Errore: $*" >&2; }
PROVA=0; SI=0; TOGLI=0; AVVIA=1; ELENCO_NUOVO=""; OP_SORGENTE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prova) PROVA=1; shift ;;
    --si) SI=1; shift ;;
    --togli) TOGLI=1; shift ;;
    --senza-avvio) AVVIA=0; shift ;;
    --elenco) [ $# -ge 2 ] || { errore "--elenco vuole un file"; exit 2; }; ELENCO_NUOVO=$2; shift 2 ;;
    --op) [ $# -ge 2 ] || { errore "--op vuole un percorso"; exit 2; }; OP_SORGENTE=$2; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) errore "argomento non previsto: $1"; exit 2 ;;
  esac
done

impronta() { /usr/bin/shasum -a 256 "$1" 2>/dev/null | cut -d ' ' -f 1; }
# fai <comando...>: con --prova lo stampa soltanto.
fai() {
  if [ "$PROVA" -eq 1 ]; then printf '  farei:'; printf ' %q' "$@"; echo; return 0; fi
  "$@"
}
conferma() {
  [ "$SI" -eq 1 ] && return 0
  [ "$PROVA" -eq 1 ] && return 0
  printf '%s [s/N] ' "$1"
  read -r risposta || return 1
  case "$risposta" in s|S|si|SI|sì) return 0 ;; esac
  return 1
}
# Una cartella di sistema deve essere di root e non scrivibile da altri: se no chi la può
# scrivere può sostituire quello che c'è dentro, qualunque siano i permessi dei file.
cartella_sicura() {
  local m u perm
  [ -d "$1" ] || return 0
  m=$(/usr/bin/stat -f '%u %p' "$1") || return 1
  u=${m%% *}; perm="0000${m##* }"; perm=${perm: -4}
  if [ "$u" != "$PROPRIETARIO" ] && [ "$u" != "0" ]; then errore "$1 non è di root (utente $u)"; return 1; fi
  if [ $(( ${perm:2:1} & 2 )) -ne 0 ] || [ $(( ${perm:3:1} & 2 )) -ne 0 ]; then
    errore "$1 è scrivibile da altri (permessi $perm): sistemala con «sudo chmod go-w $1»"; return 1
  fi
}

[ -n "$RADICE" ] && echo "PROVA IN UN'ALTRA CARTELLA: installo sotto $RADICE"
[ "$PROVA" -eq 1 ] && echo "PROVA: non uso sudo e non scrivo niente."

if [ "$TOGLI" -eq 1 ]; then
  echo "Tolgo il lanciatore."
  conferma "Tolgo agente di launchd, codice ed elenco dei comandi?" || { echo "Lasciato com'è."; exit 1; }
  fai launchctl bootout "gui/$(id -u)/$ETICHETTA" 2>/dev/null
  fai sudo rm -f "$DEST_PLIST"
  fai sudo rm -rf "$DEST_CODICE"
  fai sudo rm -rf "$DEST_ETC"
  echo "Coda, esiti e log restano in ~/.config/kit-segreti/lanciatore."
  exit 0
fi

# --- Controlli prima di chiedere la password ---
for f in lanciatore lanciatore-corpo.sh richiedi "$ETICHETTA.plist" comandi.example.json; do
  [ -f "$SORGENTE/$f" ] || { errore "manca $SORGENTE/$f"; exit 1; }
done
for f in lanciatore lanciatore-corpo.sh richiedi; do
  /bin/bash -n "$SORGENTE/$f" || { errore "$f ha un errore di sintassi"; exit 1; }
done
/usr/bin/plutil -lint "$SORGENTE/$ETICHETTA.plist" >/dev/null || { errore "il plist non è valido"; exit 1; }
if [ -n "$ELENCO_NUOVO" ]; then
  [ -f "$ELENCO_NUOVO" ] || { errore "elenco non trovato: $ELENCO_NUOVO"; exit 2; }
  /usr/bin/jq -e '
      def nome: test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$");
      def testo: type == "string" and length > 0 and (test("[\\n\\r]") | not);
      type == "object" and (.progetti | type) == "object"
      and all(.progetti | to_entries[];
            (.key | test("^[a-z0-9][a-z0-9._-]{0,63}$"))
            and (.value.cartella | testo) and (.value.cartella | startswith("/"))
            and (.value.comandi | type) == "object"
            and all(.value.comandi | to_entries[];
                  (.key | nome) and (.value.argv | type) == "array" and (.value.argv | length) > 0
                  and all(.value.argv[]; testo)))' "$ELENCO_NUOVO" >/dev/null 2>&1 \
    || { errore "$ELENCO_NUOVO non ha la forma di lanciatore/comandi.example.json (progetti in minuscolo, cartella assoluta, argv come lista)"; exit 2; }
fi

# op: si copia tra i file di root, perché quello di Homebrew è dell'utente e un agente lo
# potrebbe sostituire. Prima si controlla che sia firmato da 1Password.
if [ -z "$OP_SORGENTE" ]; then
  for c in /opt/homebrew/bin/op /usr/local/bin/op; do
    [ -x "$c" ] && { OP_SORGENTE=$c; break; }
  done
fi
[ -n "$OP_SORGENTE" ] && [ -f "$OP_SORGENTE" ] || { errore "non trovo op (1Password CLI): indicalo con --op PERCORSO"; exit 1; }
while [ -L "$OP_SORGENTE" ]; do
  L=$(readlink "$OP_SORGENTE")
  case "$L" in /*) OP_SORGENTE=$L ;; *) OP_SORGENTE="$(dirname "$OP_SORGENTE")/$L" ;; esac
done
FIRMA="firmato da 1Password"
if ! "$CODESIGN" --verify --strict -R="$REQUISITO_OP" "$OP_SORGENTE" 2>/dev/null; then
  FIRMA="FIRMA NON VERIFICATA"
  errore "$OP_SORGENTE non risulta firmato da 1Password (Team ID 2BUA8C4S2C). Non lo copio."
  echo "  Controlla con: codesign -dv --verbose=2 $OP_SORGENTE" >&2
  echo "  (dentro la sandbox di un agente codesign fallisce sempre: questo script va lanciato dal tuo terminale)" >&2
  [ "$PROVA" -eq 1 ] || exit 1
  echo "  PROVA: vado avanti lo stesso, per mostrare i passi." >&2
fi
for d in "$RADICE/usr/local" "$RADICE/usr/local/lib" "$RADICE/usr/local/etc" "$RADICE/Library/LaunchAgents"; do
  cartella_sicura "$d" || exit 1
done

echo "Sorgente: $SORGENTE"
if git -C "$KIT" rev-parse --git-dir >/dev/null 2>&1; then
  echo "Commit:   $(git -C "$KIT" rev-parse --short HEAD 2>/dev/null) ($(git -C "$KIT" rev-parse --abbrev-ref HEAD 2>/dev/null))"
  if ! git -C "$KIT" diff --quiet HEAD -- lanciatore installa-lanciatore.sh 2>/dev/null \
     || [ -n "$(git -C "$KIT" ls-files --others --exclude-standard -- lanciatore 2>/dev/null)" ]; then
    echo "ATTENZIONE: in lanciatore/ ci sono modifiche che non sono in nessun commit. Guardale con «git status» e «git diff» prima di continuare."
  fi
fi
echo "Impronte (SHA-256) dei file che verranno copiati:"
I_LANCIATORE=$(impronta "$SORGENTE/lanciatore")
I_CORPO=$(impronta "$SORGENTE/lanciatore-corpo.sh")
I_RICHIEDI=$(impronta "$SORGENTE/richiedi")
I_PLIST=$(impronta "$SORGENTE/$ETICHETTA.plist")
I_OP=$(impronta "$OP_SORGENTE")
echo "  $I_LANCIATORE  lanciatore"
echo "  $I_CORPO  lanciatore-corpo.sh"
echo "  $I_RICHIEDI  richiedi"
echo "  $I_PLIST  $ETICHETTA.plist"
echo "  $I_OP  op  (da $OP_SORGENTE, $FIRMA)"
I_ELENCO=""
if [ -n "$ELENCO_NUOVO" ]; then
  I_ELENCO=$(impronta "$ELENCO_NUOVO")
  echo "  $I_ELENCO  comandi.json  (da $ELENCO_NUOVO)"
  echo "Comandi che gli agenti potranno chiedere:"
  /usr/bin/jq -r '.progetti | to_entries[] | "  \(.key)  (\(.value.cartella))", (.value.comandi | to_entries[] | "      \(.key):  \(.value.argv | join(" "))")' "$ELENCO_NUOVO"
elif [ -f "$DEST_ELENCO" ]; then
  echo "  L'elenco dei comandi che c'è già ($DEST_ELENCO) resta com'è."
else
  echo "  Nessun elenco: ne metto uno vuoto. Poi: $0 --elenco <tuo file> (modello: lanciatore/comandi.example.json)"
fi
echo
conferma "Copio questi file con sudo (root:wheel) e avvio il lanciatore?" || { echo "Non ho fatto niente."; exit 1; }

# --- Copia ---
fai sudo install -d -o root -g wheel -m 755 "$DEST_CODICE" "$DEST_ETC" || exit 1
fai sudo install -o root -g wheel -m 755 "$SORGENTE/lanciatore" "$DEST_CODICE/lanciatore" || exit 1
fai sudo install -o root -g wheel -m 644 "$SORGENTE/lanciatore-corpo.sh" "$DEST_CODICE/lanciatore-corpo.sh" || exit 1
fai sudo install -o root -g wheel -m 755 "$SORGENTE/richiedi" "$DEST_CODICE/richiedi" || exit 1
fai sudo install -o root -g wheel -m 755 "$OP_SORGENTE" "$DEST_CODICE/op" || exit 1
if [ -n "$ELENCO_NUOVO" ]; then
  fai sudo install -o root -g wheel -m 644 "$ELENCO_NUOVO" "$DEST_ELENCO" || exit 1
elif [ ! -f "$DEST_ELENCO" ]; then
  VUOTO=$(mktemp "${TMPDIR:-/tmp}/kit-elenco.XXXXXX") || exit 1
  echo '{"versione": 1, "cassaforte": "agenti", "progetti": {}}' > "$VUOTO"
  I_ELENCO=$(impronta "$VUOTO")
  fai sudo install -o root -g wheel -m 644 "$VUOTO" "$DEST_ELENCO"; e=$?
  rm -f "$VUOTO"
  [ "$e" -eq 0 ] || exit 1
fi
fai sudo install -o root -g wheel -m 644 "$SORGENTE/$ETICHETTA.plist" "$DEST_PLIST" || exit 1

if [ "$PROVA" -eq 1 ]; then
  [ "$AVVIA" -eq 1 ] && { fai launchctl bootout "gui/$(id -u)/$ETICHETTA"; fai launchctl bootstrap "gui/$(id -u)" "$DEST_PLIST"; }
  echo "PROVA finita: niente è stato copiato."
  exit 0
fi

# --- Controllo di quello che è stato copiato: impronte, proprietario, permessi, firma di op ---
DIFETTI=0
verifica_file() {     # <file installato> <impronta attesa> <permessi attesi>
  local m
  if [ -n "$2" ] && [ "$(impronta "$1")" != "$2" ]; then
    errore "$1 non è il file di cui ho mostrato l'impronta: qualcuno l'ha cambiato durante la copia."; DIFETTI=$((DIFETTI + 1))
  fi
  m=$(/usr/bin/stat -f '%u %Lp' "$1" 2>/dev/null)
  [ "$m" = "$PROPRIETARIO $3" ] || { errore "$1: proprietario e permessi sono «${m}», attesi «$PROPRIETARIO $3»"; DIFETTI=$((DIFETTI + 1)); }
}
verifica_file "$DEST_CODICE/lanciatore" "$I_LANCIATORE" 755
verifica_file "$DEST_CODICE/lanciatore-corpo.sh" "$I_CORPO" 644
verifica_file "$DEST_CODICE/richiedi" "$I_RICHIEDI" 755
verifica_file "$DEST_CODICE/op" "$I_OP" 755
verifica_file "$DEST_ELENCO" "$I_ELENCO" 644
verifica_file "$DEST_PLIST" "$I_PLIST" 644
verifica_file "$DEST_CODICE" "" 755
verifica_file "$DEST_ETC" "" 755
"$CODESIGN" --verify --strict -R="$REQUISITO_OP" "$DEST_CODICE/op" 2>/dev/null \
  || { errore "la copia di op in $DEST_CODICE non risulta firmata da 1Password"; DIFETTI=$((DIFETTI + 1)); }
if [ "$DIFETTI" -gt 0 ]; then
  errore "$DIFETTI controlli falliti: NON avvio il lanciatore. Per togliere tutto: $0 --togli"
  exit 1
fi
echo "Copiato e ricontrollato: impronte uguali, tutto di root, op firmato da 1Password."

if [ "$AVVIA" -eq 1 ]; then
  launchctl bootout "gui/$(id -u)/$ETICHETTA" 2>/dev/null
  if launchctl bootstrap "gui/$(id -u)" "$DEST_PLIST"; then
    echo "Lanciatore avviato (parte da solo a ogni accesso)."
  else
    errore "launchctl bootstrap è fallito: esci e rientra nella sessione, oppure riprova."
  fi
fi
echo
echo "Adesso:"
echo "  - elenco dei comandi:   $0 --elenco <file>   (modello: lanciatore/comandi.example.json)"
echo "  - prova dal vivo:       LEGGIMI.md, «Prova dal vivo del lanciatore»"
echo "  - diario del lanciatore: ~/.config/kit-segreti/lanciatore/lanciatore.log"
echo "  - dopo un aggiornamento di op (brew upgrade) rilancia questo script: la copia di root non si aggiorna da sola."
