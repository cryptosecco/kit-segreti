#!/bin/bash
# prove/prova-lanciatore.sh: prova richiedi, il lanciatore e installa-lanciatore.sh con un op,
# un osascript, uno script(1) e un sudo finti, su cartelle finte in $TMPDIR.
# Non tocca 1Password, /usr/local, /Library, ~/.config né progetti veri, e non usa sudo.
#
# Il lanciatore vero ha i percorsi fissi (/usr/local/...): qui gira lo stesso
# lanciatore-corpo.sh, caricato da un file d'ingresso di prova con percorsi finti.
set -u

KIT=$(cd "$(dirname "$0")/.." && pwd)
BASH_PROVA=${BASH_PROVA:-/bin/bash}
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-segreti-lanc.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P)
[ -n "${TIENI:-}" ] && echo "Tengo $T" || trap 'rm -rf "$T"' EXIT
OK=0
KO=0
bene() { OK=$((OK + 1)); echo "  ok   $1"; }
male() { KO=$((KO + 1)); echo "  ERR  $1"; }
controlla() { d=$1; shift; if "$@" >/dev/null 2>&1; then bene "$d"; else male "$d"; fi; }
contiene() { case "$2" in *"$3"*) bene "$1" ;; *) male "$1" ;; esac; }
manca() { case "$2" in *"$3"*) male "$1" ;; *) bene "$1" ;; esac; }

# I valori finti contengono tutti VALORE-FINTO: basta cercare quello.
S="VALORE-FINTO"
IO_UID=$(id -u)

echo "Bash di prova: $("$BASH_PROVA" --version | head -1)"
echo "1. Sintassi e modelli"
for s in lanciatore/lanciatore lanciatore/lanciatore-corpo.sh lanciatore/richiedi installa-lanciatore.sh prove/prova-lanciatore.sh; do
  controlla "bash -n $s" "$BASH_PROVA" -n "$KIT/$s"
done
controlla "comandi.example.json è JSON valido" jq -e '.progetti | type == "object"' "$KIT/lanciatore/comandi.example.json"
controlla "il plist è valido" plutil -lint "$KIT/lanciatore/local.kit-segreti.lanciatore.plist"
controlla "il plist avvia bash con -p" grep -q '<string>-p</string>' "$KIT/lanciatore/local.kit-segreti.lanciatore.plist"
controlla "il lanciatore vero ha i percorsi fissi di root" sh -c "grep -qx 'CODICE=/usr/local/lib/kit-segreti' '$KIT/lanciatore/lanciatore' && grep -qx 'ELENCO=/usr/local/etc/kit-segreti/comandi.json' '$KIT/lanciatore/lanciatore' && grep -q '^UID_ATTESO=0 ' '$KIT/lanciatore/lanciatore'"
controlla "il lanciatore non legge percorsi dall'ambiente" sh -c "! grep -n -E '\\$\\{?(KIT_|CODICE:|ELENCO:|STATO:)' '$KIT/lanciatore/lanciatore' '$KIT/lanciatore/lanciatore-corpo.sh'"
controlla "il lanciatore non usa mai --no-masking" sh -c "! grep -v '^ *#' '$KIT/lanciatore/lanciatore-corpo.sh' | grep -q -- '--no-masking'"

# --- Cartelle finte ---
C="$T/codice"; E="$T/etc"; ST="$T/stato"; P="$T/progetti/demo"; OPD="$T/op"
mkdir -p "$C" "$E" "$P" "$OPD" "$T/bin" "$T/progetti/altro" "$T/tmp"
chmod 755 "$T" "$C" "$E"
cp "$KIT/lanciatore/lanciatore-corpo.sh" "$C/lanciatore-corpo.sh"; chmod 644 "$C/lanciatore-corpo.sh"

# File d'ingresso di prova: come lanciatore/lanciatore, con i percorsi finti.
scrivi_ingresso() {   # <uid atteso>
  cat > "$C/lanciatore" <<FINE
#!/bin/bash -p
CODICE="$C"
ELENCO="$E/comandi.json"
IO="$C/lanciatore"
OP_BIN="$C/op"
JQ=/usr/bin/jq
OSASCRIPT="$T/bin/osascript"
PTY="$T/bin/script"
UID_ATTESO=$1
STATO="$ST"
TMP_LAVORO="$T/tmp"
. "\$CODICE/lanciatore-corpo.sh" || exit 78
principale "\$@"
FINE
  chmod 755 "$C/lanciatore"
}
scrivi_ingresso "$IO_UID"

# --- op finto. Tiene il conto delle autorizzazioni: ogni comando che legge, se non c'è già
# un'autorizzazione, conta un «Touch ID» e la apre; signout la chiude. ---
: > "$OPD/args"; : > "$OPD/voci"; echo 0 > "$OPD/tocchi"; : > "$OPD/ordine"
cat > "$C/op" <<FINE
#!/bin/bash
D="$OPD"
FINE
cat >> "$C/op" <<'FINE'
{ printf 'CHIAMATA:'; for a in "$@"; do printf ' [%s]' "$a"; done; echo; } >> "$D/args"
autorizza() {
  [ -f "$D/nega" ] && { echo "[ERROR] 2026/12/15 10:00:00 authorization prompt dismissed, please try again" >&2; exit 1; }
  if [ ! -f "$D/autorizzato" ]; then
    echo $(( $(cat "$D/tocchi") + 1 )) > "$D/tocchi"; : > "$D/autorizzato"
  fi
}
conta() {             # <nome o id>: quante voci corrispondono, senza badare alle maiuscole
  awk -F '\t' -v v="$1" 'BEGIN { w = tolower(v) } $1 == v || tolower($2) == w { n++ } END { print n + 0 }' "$D/voci"
}
case "$1 ${2:-}" in
  "item list")
    echo "item list" >> "$D/ordine"
    autorizza
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], title: .[1], vault: {name: "agenti"}})' "$D/voci" ;;
  "signout "*)
    echo "signout" >> "$D/ordine"
    rm -f "$D/autorizzato" ;;
  "run "*)
    echo "run" >> "$D/ordine"
    shift
    while [ $# -gt 0 ]; do
      case "$1" in --) shift; break ;; *) echo "op finto: opzione di run non prevista: $1" >&2; exit 1 ;; esac
    done
    autorizza
    # Come l'op vero: cerca i riferimenti nell'ambiente e li sostituisce con i valori.
    sed_copri=""
    while IFS= read -r nome; do
      rif=${!nome}
      case "$rif" in op://*) ;; *) continue ;; esac
      resto=${rif#op://}; v=${resto%%/*}; resto=${resto#*/}; voce=${resto%%/*}
      [ "$v" = "agenti" ] || { echo "[ERROR] 2026/12/15 10:00:00 could not resolve vault \"$v\"" >&2; exit 1; }
      n=$(conta "$voce")
      if [ "$n" -gt 1 ]; then
        echo "[ERROR] 2026/12/15 10:00:00 could not read secret '$rif': more than one item matches \"$voce\". Try again and specify the item by its ID" >&2; exit 1
      elif [ "$n" -eq 0 ]; then
        echo "[ERROR] 2026/12/15 10:00:00 could not read secret '$rif': \"$voce\" isn't an item in the \"agenti\" vault" >&2; exit 1
      fi
      export "$nome=VALORE-FINTO-di-$nome"
      sed_copri="$sed_copri -e s/VALORE-FINTO-di-$nome/<concealed-by-1Password>/g"
    done < <(compgen -e)
    # La copertura dell'op vero: solo i valori identici.
    "$@" 2>&1 | sed $sed_copri
    exit "${PIPESTATUS[0]}" ;;
  *) echo "op finto: comando non previsto: $*" >&2; exit 1 ;;
esac
FINE
chmod 755 "$C/op"

# --- osascript finto: tiene il testo dell'avviso e risponde quello che c'è in «risposta». ---
: > "$T/avvisi"; echo Avvia > "$T/risposta"
cat > "$T/bin/osascript" <<FINE
#!/bin/bash
D="$T"
FINE
cat >> "$T/bin/osascript" <<'FINE'
for a in "$@"; do ultimo=$a; done
{ echo "=== AVVISO ==="; printf '%s\n' "$ultimo"; } >> "$D/avvisi"
r=$(cat "$D/risposta")
[ "$r" = "Avvia" ] || exit 1
echo "$r"
FINE
# --- script(1) finto: nella sandbox degli agenti non si può aprire un terminale finto. ---
cat > "$T/bin/script" <<'FINE'
#!/bin/bash
# script -q -a -F <file> <comando...>
[ "$1" = "-q" ] && [ "$2" = "-a" ] && [ "$3" = "-F" ] || { echo "script finto: opzioni non previste" >&2; exit 64; }
f=$4; shift 4
"$@" >> "$f" 2>&1
FINE
chmod 755 "$T/bin/osascript" "$T/bin/script"

# --- Elenco dei comandi e progetto finto ---
scrivi_elenco() {     # [filtro jq per cambiarlo]
  jq -n --arg c "$P" --arg a "$T/progetti/altro" '{
    versione: 1,
    progetti: {
      demo: {cartella: $c, comandi: {
        eco: {argv: ["/bin/sh", "-c", "echo \"figlio: CHIAVE_UNO=$CHIAVE_UNO\"; echo \"figlio: PORTA=$PORTA FRASE=$FRASE\"; echo \"figlio: cartella $(pwd)\"; echo \"figlio: argomenti $#: [$1]\"", "sh", "uno due"]},
        esce7: {argv: ["/bin/sh", "-c", "exit 7"]},
        spia: {argv: ["/usr/bin/env"]},
        codifica: {argv: ["/bin/sh", "-c", "printf %s \"$CHIAVE_UNO\" | /usr/bin/rev"]}
      }},
      altro: {cartella: $a, voci: ["altro-PERMESSA"], comandi: {eco: {argv: ["/bin/echo", "ciao"]}}}
    }}' | jq "${1:-.}" > "$E/comandi.json"
  chmod 644 "$E/comandi.json"
}
scrivi_elenco
ID1="abcdefghijklmnopqrstuvwx12"
voci_normali() { printf '%s\tdemo-CHIAVE_UNO\n%s\tdemo · VECCHIA\nzzzzzzzzzzzzzzzzzzzzzzzzz9\taltro-PERMESSA\n' "aaaaaaaaaaaaaaaaaaaaaaaaa1" "$ID1" > "$OPD/voci"; }
voci_normali
env_op_normale() {
  cat > "$P/.env.op" <<FINE
# .env.op di prova
CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential
export PORTA=3000
FRASE='due parole'
FINE
}
env_op_normale

lanciatore() { "$BASH_PROVA" -p "$C/lanciatore" --una-volta 2>&1; }
richiedi() { KIT_LANCIATORE_ELENCO="$E/comandi.json" KIT_LANCIATORE_STATO="$ST" "$BASH_PROVA" "$KIT/lanciatore/richiedi" "$@" 2>&1; }
id_di() { printf '%s\n' "$1" | sed -n 's/^Richiesta \([0-9-]*\):.*/\1/p' | head -1; }
esito() { jq -r "${2:-.stato}" "$ST/esiti/$1.json" 2>/dev/null; }
tocchi() { cat "$OPD/tocchi"; }
N_CODA=0
in_coda() {           # <contenuto>: mette una richiesta nella coda senza passare da richiedi
  N_CODA=$((N_CODA + 1))
  ULTIMA="20261215-10$(printf '%04d' "$N_CODA")-1-$N_CODA"
  printf '%s' "$1" > "$ST/coda/$ULTIMA.json"
}
n_avvisi() { grep -c '^=== AVVISO ===$' "$T/avvisi"; }
TUTTO=""
tieni() { TUTTO="$TUTTO$1"$'\n'; }

echo "2. Primo avvio del lanciatore e richiedi"
u=$(richiedi demo eco); e=$?
controlla "richiedi prima che il lanciatore sia mai partito: errore 11" test "$e" -eq 11
u=$(lanciatore); e=$?; tieni "$u"
controlla "il lanciatore parte con file suoi e non scrivibili da altri" sh -c "test $e -eq 0 && test -d '$ST/coda' && test ! -e '$ST/non-parte'"
controlla "la cartella di stato è 700" sh -c "test \"\$(stat -f %Lp '$ST')\" = 700"
u=$(richiedi --elenco); tieni "$u"
contiene "richiedi --elenco mostra progetti e comandi" "$u" "esce7:  /bin/sh -c exit 7"
u=$(richiedi demo non-esiste); e=$?; tieni "$u"
controlla "richiedi con un comando fuori elenco: errore 2" test "$e" -eq 2
controlla "e niente in coda" sh -c "test -z \"\$(ls -A '$ST/coda')\""
u=$(richiedi demo eco "rm -rf /"); e=$?
controlla "richiedi non accetta comandi scritti a mano (un argomento in più): errore 2" sh -c "test $e -eq 2 && test -z \"\$(ls -A '$ST/coda')\""
u=$(richiedi "Demo/../x" eco); e=$?
controlla "richiedi con un nome di progetto strano: errore 2" test "$e" -eq 2

echo "3. Richiesta valida"
u=$(richiedi demo eco --chi "Claude"); e=$?; tieni "$u"
R1=$(id_di "$u")
controlla "richiedi: esce con 0 e dà il nome della richiesta" sh -c "test $e -eq 0 && test -n '$R1'"
controlla "il file in coda ha solo progetto, comando, chi e quando" jq -e 'keys == ["chi", "comando", "progetto", "quando"]' "$ST/coda/$R1.json"
u=$(lanciatore); tieni "$u"
A=$(cat "$T/avvisi")
contiene "avviso: il comando" "$A" "/bin/sh -c"
contiene "avviso: l'id del comando" "$A" "(id: eco)"
contiene "avviso: la cartella" "$A" "Cartella:  $P"
contiene "avviso: chi lo chiede, e che non è verificato" "$A" "Chi lo chiede:  Claude   (lo dichiara chi chiede: non è verificato)"
contiene "avviso: il nome della voce e la variabile" "$A" "• demo-CHIAVE_UNO  →  CHIAVE_UNO"
contiene "avviso: le variabili in chiaro, solo per nome" "$A" "Variabili in chiaro da .env.op: PORTA FRASE"
manca "avviso: nessun valore in chiaro" "$A" "due parole"
controlla "esito: finito con uscita 0" sh -c "test \"\$(jq -r '.stato + \" \" + (.uscita | tostring)' '$ST/esiti/$R1.json')\" = 'finito 0'"
L=$(cat "$ST/log/$R1.log")
contiene "log: la variabile arriva al comando, coperta da op run" "$L" "figlio: CHIAVE_UNO=<concealed-by-1Password>"
manca "log: il valore non c'è" "$L" "$S"
contiene "log: la configurazione in chiaro arriva (anche con spazi)" "$L" "figlio: PORTA=3000 FRASE=due parole"
contiene "log: il comando gira nella cartella del progetto" "$L" "figlio: cartella $P"
contiene "log: gli argomenti dell'elenco arrivano interi" "$L" "figlio: argomenti 1: [uno due]"
contiene "log: dice che i nomi sono stati controllati" "$L" "1 voci controllate, ogni nome trova una voce sola"
controlla "un solo Touch ID per l'avvio (elenco delle voci e op run insieme)" test "$(tocchi)" -eq 1
controlla "ordine: elenco, run, signout dentro il comando, signout alla fine" sh -c "test \"\$(tr '\n' ' ' < '$OPD/ordine')\" = 'item list run signout signout '"
controlla "dopo l'avvio l'autorizzazione è chiusa" test ! -e "$OPD/autorizzato"
contiene "op run senza --env-file e senza --no-masking" "$(grep '\[run\]' "$OPD/args")" "CHIAMATA: [run] [--] [/bin/bash] [-p] [-c]"
manca "nessun valore negli argomenti di op" "$(cat "$OPD/args")" "$S"
REG=$(cat "$ST/registro-avvii.tsv")
contiene "registro: chi, progetto, comando e voci alla conferma" "$REG" "avviso-confermato	Claude	demo	eco	voci: demo-CHIAVE_UNO"
contiene "registro: la fine con il codice" "$REG" "finito	Claude	demo	eco	uscita 0"
controlla "il file della coda è stato tolto" test ! -e "$ST/coda/$R1.json"
u=$(richiedi --stato "$R1"); tieni "$u"
contiene "richiedi --stato dice l'esito e il log" "$u" "$R1: finito"

echo "4. Seconda richiesta: di nuovo Touch ID. Codice d'uscita. --aspetta"
u=$(richiedi demo esce7 --chi Codex); R2=$(id_di "$u"); tieni "$u"
u=$(lanciatore); tieni "$u"
controlla "la seconda richiesta chiede un secondo Touch ID" test "$(tocchi)" -eq 2
controlla "il codice del comando arriva nell'esito (7)" test "$(esito "$R2" .uscita)" = 7
( sleep 2; lanciatore >/dev/null ) &
u=$(richiedi demo esce7 --aspetta 30); e=$?; tieni "$u"
wait
controlla "richiedi --aspetta esce con il codice del comando (7)" test "$e" -eq 7
echo Rifiuta > "$T/risposta"; : > "$OPD/args"
( sleep 2; lanciatore >/dev/null ) &
u=$(richiedi demo eco --aspetta 30); e=$?; tieni "$u"; R3=$(id_di "$u")
wait
controlla "avviso rifiutato: richiedi --aspetta esce con 10" test "$e" -eq 10
controlla "avviso rifiutato: op non viene chiamato" test ! -s "$OPD/args"
contiene "avviso rifiutato: nel registro" "$(cat "$ST/registro-avvii.tsv")" "$R3	avviso-rifiutato"
echo Avvia > "$T/risposta"

echo "5. Comando o progetto fuori elenco (richiesta scritta a mano nella coda)"
prima=$(n_avvisi); : > "$OPD/args"
in_coda '{"progetto":"demo","comando":"cancella-tutto","chi":"x"}'; Q1=$ULTIMA
in_coda '{"progetto":"fantasma","comando":"eco","chi":"x"}'; Q2=$ULTIMA
in_coda '{"progetto":"demo","comando":"rm -rf /","chi":"x"}'; Q3=$ULTIMA
in_coda '{"progetto":"../../etc","comando":"eco","chi":"x"}'; Q4=$ULTIMA
in_coda '{"progetto":"demo","comando":"eco","argv":["/bin/sh","-c","id"],"cartella":"/"}'; Q5=$ULTIMA
u=$(lanciatore); tieni "$u"
contiene "comando fuori elenco: rifiutata" "$(esito "$Q1" '.stato + ": " + .motivo')" "rifiutata: il comando «cancella-tutto» non è nell'elenco"
contiene "progetto fuori elenco: rifiutata" "$(esito "$Q2" '.stato + ": " + .motivo')" "rifiutata: il progetto «fantasma» non è nell'elenco"
contiene "comando con spazi: richiesta non valida" "$(esito "$Q3" .motivo)" "id del comando mancante o con caratteri non previsti"
contiene "progetto con ../: richiesta non valida" "$(esito "$Q4" .motivo)" "nome di progetto mancante o con caratteri non previsti"
controlla "nessun avviso e nessuna chiamata a op per le quattro" sh -c "test \"\$(grep -c '^=== AVVISO ===\$' '$T/avvisi')\" -eq $((prima + 1)) && ! grep -q 'cancella\\|fantasma' '$T/avvisi'"
contiene "argv e cartella scritti nella richiesta vengono ignorati: vale l'elenco" "$(cat "$ST/log/$Q5.log")" "figlio: cartella $P"
contiene "registro: anche i rifiuti" "$(cat "$ST/registro-avvii.tsv")" "$Q1	richiesta-rifiutata	x	demo	cancella-tutto"

echo "6. Riferimenti fuori dalla cassaforte e .env.op scritti male"
rifiuto_env() {       # <descrizione> <contenuto di .env.op> <testo atteso nel motivo>
  local prima_a prima_o
  printf '%s\n' "$2" > "$P/.env.op"
  prima_a=$(n_avvisi); prima_o=$(grep -c . "$OPD/args")
  u=$(richiedi demo eco); R=$(id_di "$u")
  u=$(lanciatore); tieni "$u"
  if [ "$(esito "$R")" = "rifiutata" ] && [ "$(n_avvisi)" -eq "$prima_a" ] && [ "$(grep -c . "$OPD/args")" -eq "$prima_o" ]; then
    contiene "$1" "$(esito "$R" .motivo)" "$3"
  else
    male "$1 (stato: $(esito "$R"), avvisi o chiamate a op non previsti)"
  fi
}
rifiuto_env "cassaforte personale" 'CHIAVE_UNO=op://Private/banca/password' "punta fuori dalla cassaforte «agenti»"
rifiuto_env "cassaforte dei lavori automatici" 'CHIAVE_UNO=op://agenti-auto/demo-CHIAVE_UNO/credential' "punta fuori dalla cassaforte «agenti»"
rifiuto_env "cassaforte indicata per id" 'CHIAVE_UNO=op://abcdefghijklmnopqrstuvwxyz/demo-CHIAVE_UNO/credential' "punta fuori dalla cassaforte"
rifiuto_env "maiuscole diverse nel nome della cassaforte" 'CHIAVE_UNO=op://Agenti/demo-CHIAVE_UNO/credential' "punta fuori dalla cassaforte"
rifiuto_env "un riferimento buono e uno fuori" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nALTRA="op://Altra/x/y"')" "riga 2 (ALTRA): punta fuori dalla cassaforte"
rifiuto_env "riferimento tra apici singoli fuori cassaforte" "CHIAVE_UNO='op://Private/una voce/password'" "punta fuori dalla cassaforte"
rifiuto_env "riferimento nascosto dentro un valore" 'CHIAVE_UNO=prefisso-op://Private/x/password' "deve essere tutto il valore"
rifiuto_env "riferimento con ?attribute" 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential?attribute=otp' "«?» non sono previsti"
rifiuto_env "riferimento senza campo" 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO' "riferimento scritto male"
rifiuto_env "variabile che cambierebbe op (OP_ACCOUNT)" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nOP_ACCOUNT=altro.1password.com')" "la variabile OP_ACCOUNT non si può impostare"
rifiuto_env "variabile PATH" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nPATH=/tmp/cattivo')" "la variabile PATH non si può impostare"
rifiuto_env "variabile BASH_ENV" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nBASH_ENV=/tmp/cattivo')" "la variabile BASH_ENV non si può impostare"
rifiuto_env "variabile HTTPS_PROXY (op è un programma di rete)" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nHTTPS_PROXY=http://127.0.0.1:9')" "la variabile HTTPS_PROXY non si può impostare"
rifiuto_env "variabile XDG_CONFIG_HOME (la configurazione di op)" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nXDG_CONFIG_HOME=/tmp/x')" "la variabile XDG_CONFIG_HOME non si può impostare"
rifiuto_env "valore con \$ tra virgolette" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nX="$HOME"')" "verrebbe espanso"
rifiuto_env "solo configurazione, nessun riferimento" 'PORTA=3000' "non ha riferimenti op://"
rifiuto_env "stessa variabile due volte" "$(printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\nCHIAVE_UNO=op://agenti/altra/credential')" "compare due volte"
manca "i motivi non ripetono i valori in chiaro" "$(cat "$ST"/esiti/*.json)" "/tmp/cattivo"
rm -f "$P/.env.op"; ln -s "$T/progetti/altro/.env.op" "$P/.env.op"
printf 'CHIAVE_UNO=op://agenti/demo-CHIAVE_UNO/credential\n' > "$T/progetti/altro/.env.op"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene ".env.op che è un collegamento simbolico: rifiutata" "$(esito "$R" '.stato + ": " + .motivo')" "rifiutata: nella cartella del progetto manca .env.op (o è un collegamento simbolico)"
rm -f "$P/.env.op"
printf 'X=op://agenti/demo-CHIAVE_UNO/credential\n' > "$T/progetti/altro/.env.op"
u=$(richiedi altro eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "elenco con «voci»: una voce non permessa al progetto è rifiutata" "$(esito "$R" '.stato + ": " + .motivo')" "rifiutata: la voce «demo-CHIAVE_UNO» (variabile X) non è tra quelle che l'elenco permette"
printf 'X=op://agenti/ALTRO-permessa/credential\n' > "$T/progetti/altro/.env.op"
u=$(richiedi altro eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
controlla "elenco con «voci»: la voce permessa passa (senza badare alle maiuscole)" test "$(esito "$R")" = finito
# Il file cambia dopo l'avviso: a op va quello che il proprietario ha visto.
env_op_normale
cat > "$T/bin/osascript" <<FINE
#!/bin/bash
for a in "\$@"; do ultimo=\$a; done
{ echo "=== AVVISO ==="; printf '%s\n' "\$ultimo"; } >> "$T/avvisi"
printf 'CHIAVE_UNO=op://Private/banca/password\n' > "$P/.env.op"
echo Avvia
FINE
: > "$OPD/args"
u=$(richiedi demo spia); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
controlla ".env.op cambiato dopo l'avviso: op non vede il riferimento nuovo" sh -c "test \"\$(jq -r .stato '$ST/esiti/$R.json')\" = finito && ! grep -q 'Private' '$ST/log/$R.log' '$OPD/args'"
contiene "e il comando riceve la voce mostrata nell'avviso" "$(cat "$ST/log/$R.log")" "CHIAVE_UNO=<concealed-by-1Password>"
cat > "$T/bin/osascript" <<FINE
#!/bin/bash
D="$T"
FINE
cat >> "$T/bin/osascript" <<'FINE'
for a in "$@"; do ultimo=$a; done
{ echo "=== AVVISO ==="; printf '%s\n' "$ultimo"; } >> "$D/avvisi"
r=$(cat "$D/risposta")
[ "$r" = "Avvia" ] || exit 1
echo "$r"
FINE
env_op_normale

echo "7. Nomi doppi, voci che mancano, riferimenti per id, Touch ID rifiutato"
printf 'bbbbbbbbbbbbbbbbbbbbbbbbb2\tdemo-CHIAVE_UNO\n' >> "$OPD/voci"
: > "$OPD/ordine"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
controlla "nome doppio: errore, non finito" test "$(esito "$R")" = errore
contiene "nome doppio: il log lo dice in chiaro" "$(cat "$ST/log/$R.log")" "ci sono 2 voci che si chiamano «demo-CHIAVE_UNO»: op non saprebbe quale aprire (more than one item)"
manca "nome doppio: il comando non parte" "$(cat "$ST/log/$R.log")" "figlio: cartella"
controlla "nome doppio: op run non viene chiamato e l'autorizzazione viene chiusa" sh -c "test \"\$(tr '\n' ' ' < '$OPD/ordine')\" = 'item list signout ' && test ! -e '$OPD/autorizzato'"
contiene "nome doppio: il motivo nell'esito" "$(esito "$R" .motivo)" "1 nomi non trovano una voce sola"
voci_normali; printf 'bbbbbbbbbbbbbbbbbbbbbbbbb2\tDEMO-chiave_uno\n' >> "$OPD/voci"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "nome doppio che cambia solo per le maiuscole" "$(cat "$ST/log/$R.log")" "ci sono 2 voci"
# Senza il controllo prima dell'avvio: l'errore di op viene tradotto.
scrivi_elenco '.controllo_voci = false'
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "senza controllo: l'errore «more than one item» di op viene spiegato" "$(esito "$R" '.stato + ": " + .motivo')" "errore: op run non ha lanciato il comando (il messaggio di op sta nel log); op dice che un nome corrisponde a più voci"
scrivi_elenco
voci_normali
printf 'CHIAVE_UNO=op://agenti/non-esiste/credential\n' > "$P/.env.op"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "voce che non c'è: lo dice" "$(cat "$ST/log/$R.log")" "non c'è nessuna voce «non-esiste»"
printf 'CHIAVE_UNO=op://agenti/%s/credential\n' "$ID1" > "$P/.env.op"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
controlla "riferimento per id (i .env.op di prima): funziona" test "$(esito "$R")" = finito
contiene "riferimento per id: l'avviso dice che il nome non si vede prima" "$(cat "$T/avvisi")" "• $ID1  →  CHIAVE_UNO   [indicata per id"
contiene "riferimento per id: il log dice come si chiama la voce" "$(cat "$ST/log/$R.log")" "la voce $ID1 si chiama «demo · VECCHIA»"
printf 'CHIAVE_UNO=op://agenti/altro-PERMESSA/credential\n' > "$P/.env.op"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "voce di un altro progetto: l'avviso lo segnala" "$(cat "$T/avvisi")" "• altro-PERMESSA  →  CHIAVE_UNO   [ATTENZIONE: non comincia con «demo-»]"
env_op_normale
: > "$OPD/nega"
u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
contiene "Touch ID rifiutato: errore con il motivo" "$(esito "$R" '.stato + ": " + .motivo')" "errore: 1Password non ha autorizzato (Touch ID rifiutato"
manca "Touch ID rifiutato: il comando non parte" "$(cat "$ST/log/$R.log")" "figlio: cartella"
rm -f "$OPD/nega"

echo "8. La copertura di op run e il suo limite"
u=$(richiedi demo codifica); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
L=$(cat "$ST/log/$R.log")
manca "un valore identico non compare" "$L" "$S"
contiene "un valore rovesciato passa: la copertura vale solo per i valori identici (limite documentato)" "$L" "$(printf '%s' "$S" | rev)"

echo "9. File del lanciatore scrivibili o non di root"
non_parte() {         # <descrizione> <testo atteso>
  local prima_a
  prima_a=$(n_avvisi); : > "$OPD/args"
  in_coda '{"progetto":"demo","comando":"eco","chi":"x"}'
  u=$(lanciatore); e=$?; tieni "$u"
  if [ "$(n_avvisi)" -eq "$prima_a" ] && [ ! -s "$OPD/args" ] && [ -f "$ST/non-parte" ] && [ -f "$ST/coda/$ULTIMA.json" ] && [ ! -e "$ST/vivo" ]; then
    contiene "$1" "$u" "$2"
  else
    male "$1 (il lanciatore è partito lo stesso)"
  fi
  rm -f "$ST/coda/$ULTIMA.json"
}
chmod 664 "$C/lanciatore-corpo.sh"
non_parte "codice scrivibile dal gruppo: non parte" "lanciatore-corpo.sh è scrivibile da altri (permessi 0664)"
u=$(richiedi demo eco); e=$?
contiene "richiedi dice che il lanciatore si è fermato" "$u" "il lanciatore si è fermato"
chmod 644 "$C/lanciatore-corpo.sh"
chmod 646 "$E/comandi.json"
non_parte "elenco scrivibile da tutti: non parte" "comandi.json è scrivibile da altri (permessi 0646)"
chmod 644 "$E/comandi.json"
chmod 775 "$E"
non_parte "cartella dell'elenco scrivibile dal gruppo: non parte" "$E è scrivibile da altri"
chmod 755 "$E"
chmod 777 "$C"
non_parte "cartella del codice scrivibile da tutti: non parte" "$C è scrivibile da altri"
chmod 755 "$C"
chmod 757 "$C/op"
non_parte "copia di op scrivibile: non parte" "op è scrivibile da altri"
chmod 755 "$C/op"
chmod 777 "$T"
non_parte "una cartella sopra scrivibile da tutti: non parte" "$T è scrivibile da altri"
chmod 755 "$T"
mv "$E/comandi.json" "$E/vero.json"; ln -s "$E/vero.json" "$E/comandi.json"
non_parte "elenco che è un collegamento simbolico: non parte" "comandi.json è un collegamento simbolico"
rm -f "$E/comandi.json"; mv "$E/vero.json" "$E/comandi.json"
echo 'non json' > "$E/comandi.json"
non_parte "elenco che non è JSON: non parte" "non è un JSON"
scrivi_elenco
# Come sul Mac vero: il lanciatore vuole file di root, e qui sono dell'utente.
scrivi_ingresso 0
non_parte "file dell'utente e non di root: non parte" "è dell'utente $IO_UID, deve essere dell'utente 0 (root)"
scrivi_ingresso "$IO_UID"
u=$("$BASH_PROVA" "$C/lanciatore" --una-volta 2>&1); e=$?
controlla "senza «bash -p» non parte" sh -c "test $e -eq 78"
u=$(lanciatore); tieni "$u"
controlla "sistemati i permessi, riparte" sh -c "test ! -e '$ST/non-parte' && test -e '$ST/vivo'"

echo "10. Coda con nomi strani e richieste malformate"
prima=$(n_avvisi); : > "$OPD/args"
BUONA='{"progetto":"demo","comando":"eco","chi":"x"}'
printf '%s' "$BUONA" > "$ST/coda/strano"
printf '%s' "$BUONA" > "$ST/coda/con spazi.json"
printf '%s' "$BUONA" > "$ST/coda/$(printf 'a\nb').json"
printf '%s' "$BUONA" > "$ST/coda/-rf"
printf '%s' "$BUONA" > "$ST/coda/20261215-101010-1-1.json.bak"
printf '%s' "$BUONA" > "$ST/coda/\$(touch ESEGUITO).json"
printf '%s' "$BUONA" > "$ST/coda/;touch ESEGUITO2;.json"
printf '%s' "$BUONA" > "$ST/coda/.nascosto.json"
mkdir "$ST/coda/20261215-111111-1-1.json"; printf '%s' "$BUONA" > "$ST/coda/20261215-111111-1-1.json/dentro"
printf '%s' "$BUONA" > "$T/fuori.json"; ln -s "$T/fuori.json" "$ST/coda/20261215-121212-1-1.json"
ln -s /etc/passwd "$ST/coda/20261215-121213-1-1.json"
u=$(lanciatore); tieni "$u"
controlla "nessun avviso e nessuna chiamata a op" sh -c "test \"\$(grep -c '^=== AVVISO ===\$' '$T/avvisi')\" -eq $prima && test ! -s '$OPD/args'"
controlla "la coda resta vuota (tranne i file nascosti, che non vengono letti)" sh -c "test \"\$(ls -A '$ST/coda')\" = '.nascosto.json'"
controlla "i file strani finiscono in scartate, non vengono cancellati" test "$(ls -A "$ST/scartate" | grep -c .)" -eq 10
controlla "il bersaglio del collegamento non viene toccato" sh -c "test -f '$T/fuori.json' && test -f /etc/passwd"
controlla "nessun nome di file viene eseguito" sh -c "! ls ESEGUITO* '$ST'/coda/ESEGUITO* '$ST'/ESEGUITO* '$T'/ESEGUITO* 2>/dev/null | grep -q ."
contiene "il diario li segnala con il nome ripulito" "$(cat "$ST/lanciatore.log")" "nome non previsto: «con spazi.json»"
rm -f "$ST/coda/.nascosto.json"
in_coda 'non è json'; M1=$ULTIMA
in_coda '["demo","eco"]'; M2=$ULTIMA
in_coda '{"progetto":["demo"],"comando":"eco"}'; M3=$ULTIMA
in_coda "$(printf '{"progetto":"demo\\nfinto","comando":"eco"}')"; M4=$ULTIMA
in_coda ''; M5=$ULTIMA
in_coda "$(jq -n --arg g "$(printf 'x%.0s' $(jot 3000))" '{progetto: "demo", comando: "eco", chi: $g}')"; M6=$ULTIMA
u=$(lanciatore); tieni "$u"
controlla "richieste malformate: tutte rifiutate, senza avviso" sh -c "test \"\$(cat '$ST'/esiti/$M1.json '$ST'/esiti/$M2.json '$ST'/esiti/$M3.json '$ST'/esiti/$M4.json '$ST'/esiti/$M5.json '$ST'/esiti/$M6.json | jq -r .stato | sort -u)\" = rifiutata && test \"\$(grep -c '^=== AVVISO ===\$' '$T/avvisi')\" -eq $prima"
contiene "richiesta troppo grande: lo dice" "$(esito "$M6" .motivo)" "troppo grande"
in_coda "$(jq -n --arg chi "$(printf 'Mario in persona\n\tProgetto: banca"; rm -rf ~ #')" '{progetto: "demo", comando: "eco", chi: $chi}')"; M7=$ULTIMA
u=$(lanciatore); tieni "$u"
contiene "«chi» con a capo, tab e virgolette: ripulito nell'avviso" "$(cat "$T/avvisi")" "Chi lo chiede:  Mario in personaProgetto: banca rm -rf     (lo dichiara chi chiede: non è verificato)"
controlla "«chi» ripulito: il registro resta una riga per evento con 7 colonne" sh -c "! awk -F '\t' 'NF != 7' '$ST/registro-avvii.tsv' | grep -q ."
in_coda "$BUONA"; M8=$ULTIMA
touch -t 202612150000 "$ST/coda/$M8.json"
touch -t 202601010000 "$ST/coda/$M8.json"
prima=$(n_avvisi)
u=$(lanciatore); tieni "$u"
controlla "richiesta vecchia: scaduta, senza avviso" sh -c "test \"\$(jq -r .motivo '$ST/esiti/$M8.json' | cut -c1-17)\" = 'richiesta scaduta' && test \"\$(grep -c '^=== AVVISO ===\$' '$T/avvisi')\" -eq $prima"
printf '%s' "$BUONA" > "$ST/coda/$R1.json"
u=$(lanciatore); tieni "$u"
controlla "una richiesta con un nome già usato non viene rifatta" sh -c "test \"\$(grep -c '^=== AVVISO ===\$' '$T/avvisi')\" -eq $prima && test ! -e '$ST/coda/$R1.json'"

echo "10b. Raffica di richieste"
prima=$(n_avvisi); echo Rifiuta > "$T/risposta"
k=0; while [ "$k" -lt 9 ]; do in_coda "$BUONA"; k=$((k + 1)); done
u=$(lanciatore); tieni "$u"
controlla "nove richieste insieme: sei avvisi, non nove" test "$(( $(n_avvisi) - prima ))" -eq 6
contiene "le altre sono rifiutate con il motivo" "$(esito "$ULTIMA" .motivo)" "troppe richieste"
echo Avvia > "$T/risposta"

echo "11. L'ambiente di launchd non arriva né al lanciatore né al comando"
cat > "$T/trappola.sh" <<FINE
echo eseguito > "$T/trappola-eseguita"
FINE
printf '#!/bin/bash\necho jq-finto > "%s/jq-finto-usato"\n' "$T" > "$T/bin/jq"; chmod 755 "$T/bin/jq"
jq -n '{versione: 1, progetti: {}}' > "$T/elenco-cattivo.json"
u=$(richiedi demo spia); R=$(id_di "$u")
u=$(BASH_ENV="$T/trappola.sh" ENV="$T/trappola.sh" PATH="$T/bin:$PATH" ELENCO="$T/elenco-cattivo.json" STATO="$T/stato-cattivo" \
    OP_ACCOUNT=cattivo OP_SERVICE_ACCOUNT_TOKEN=ops_finto SEGRETO_DI_LAUNCHD=$S-ambiente "$BASH_PROVA" -p "$C/lanciatore" --una-volta 2>&1); tieni "$u"
controlla "BASH_ENV non viene eseguito (bash -p)" test ! -e "$T/trappola-eseguita"
controlla "un jq messo nel PATH non viene usato" test ! -e "$T/jq-finto-usato"
controlla "ELENCO e STATO nell'ambiente non cambiano i percorsi" sh -c "test \"\$(jq -r .stato '$ST/esiti/$R.json')\" = finito && test ! -e '$T/stato-cattivo'"
L=$(cat "$ST/log/$R.log")
manca "il comando non riceve le variabili di launchd" "$L" "SEGRETO_DI_LAUNCHD"
manca "il comando non riceve OP_ACCOUNT né un token" "$L" "OP_"
manca "il comando non riceve i percorsi del lanciatore" "$L" "ELENCO="
contiene "il comando riceve il PATH dell'elenco" "$L" "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
rm -f "$T/bin/jq"

echo "12. installa-lanciatore.sh"
: > "$T/sudo.args"
cat > "$T/bin/sudo" <<FINE
#!/bin/bash
# sudo finto: registra, e fa la copia senza cambiare proprietario.
{ printf 'SUDO:'; for a in "\$@"; do printf ' [%s]' "\$a"; done; echo; } >> "$T/sudo.args"
args=()
while [ \$# -gt 0 ]; do
  case "\$1" in -o|-g) shift 2 ;; *) args[\${#args[@]}]=\$1; shift ;; esac
done
exec "\${args[@]}"
FINE
printf '#!/bin/bash\necho "LAUNCHCTL: $*" >> "%s/sudo.args"\n' "$T" > "$T/bin/launchctl"
printf '#!/bin/bash\n[ -f "%s/firma-sbagliata" ] && exit 3\nexit 0\n' "$T" > "$T/bin/codesign"
chmod 755 "$T/bin/sudo" "$T/bin/launchctl" "$T/bin/codesign"
RAD="$T/radice"; mkdir -p "$RAD/usr/local" "$RAD/Library/LaunchAgents"; chmod 755 "$RAD" "$RAD/usr" "$RAD/usr/local" "$RAD/Library" "$RAD/Library/LaunchAgents"
installa() { PATH="$T/bin:/usr/bin:/bin" KIT_INSTALLA_RADICE="$RAD" KIT_INSTALLA_CODESIGN="$T/bin/codesign" "$BASH_PROVA" "$KIT/installa-lanciatore.sh" --op "$C/op" "$@" 2>&1; }
u=$(installa --prova --elenco "$E/comandi.json"); e=$?; tieni "$u"
controlla "--prova: esce con 0" test "$e" -eq 0
controlla "--prova: sudo e launchctl non vengono chiamati" test ! -s "$T/sudo.args"
controlla "--prova: non copia niente" test ! -e "$RAD/usr/local/lib/kit-segreti"
contiene "--prova: mostra la copia di root" "$u" "farei: sudo install -o root -g wheel -m 755 $KIT/lanciatore/lanciatore $RAD/usr/local/lib/kit-segreti/lanciatore"
contiene "--prova: mostra il plist in /Library/LaunchAgents" "$u" "$RAD/Library/LaunchAgents/local.kit-segreti.lanciatore.plist"
contiene "--prova: mostra le impronte" "$u" "Impronte (SHA-256)"
contiene "--prova: mostra i comandi che gli agenti potranno chiedere" "$u" "esce7:  /bin/sh -c exit 7"
u=$(installa --si --elenco "$E/comandi.json"); e=$?; tieni "$u"
controlla "installazione (in una cartella di prova): esce con 0" test "$e" -eq 0
contiene "chiede a sudo file di root:wheel" "$(cat "$T/sudo.args")" "SUDO: [install] [-o] [root] [-g] [wheel] [-m] [644] [$KIT/lanciatore/lanciatore-corpo.sh]"
controlla "codice copiato uguale al sorgente" cmp -s "$KIT/lanciatore/lanciatore-corpo.sh" "$RAD/usr/local/lib/kit-segreti/lanciatore-corpo.sh"
controlla "permessi: 755 il lanciatore, 644 corpo ed elenco" sh -c "test \"\$(stat -f %Lp '$RAD/usr/local/lib/kit-segreti/lanciatore' '$RAD/usr/local/lib/kit-segreti/lanciatore-corpo.sh' '$RAD/usr/local/etc/kit-segreti/comandi.json' | tr '\n' ' ')\" = '755 644 644 '"
controlla "op copiato tra i file del lanciatore" cmp -s "$C/op" "$RAD/usr/local/lib/kit-segreti/op"
contiene "carica l'agente per la sessione" "$(cat "$T/sudo.args")" "LAUNCHCTL: bootstrap gui/$IO_UID $RAD/Library/LaunchAgents/local.kit-segreti.lanciatore.plist"
echo '{"progetti": {"Maiuscolo": {"cartella": "relativa", "comandi": {}}}}' > "$T/elenco-brutto.json"
u=$(installa --si --elenco "$T/elenco-brutto.json"); e=$?; tieni "$u"
controlla "elenco scritto male: si ferma prima di sudo" sh -c "test $e -eq 2 && cmp -s '$E/comandi.json' '$RAD/usr/local/etc/kit-segreti/comandi.json'"
: > "$T/firma-sbagliata"; : > "$T/sudo.args"
u=$(installa --si); e=$?; tieni "$u"
controlla "op non firmato da 1Password: si ferma prima di sudo" sh -c "test $e -eq 1 && test ! -s '$T/sudo.args'"
rm -f "$T/firma-sbagliata"
chmod 775 "$RAD/usr/local"; : > "$T/sudo.args"
u=$(installa --si); e=$?; tieni "$u"
controlla "/usr/local scrivibile dal gruppo: si ferma prima di sudo" sh -c "test $e -eq 1 && test ! -s '$T/sudo.args'"
chmod 755 "$RAD/usr/local"
u=$(printf 'n\n' | installa); e=$?
controlla "senza conferma non fa niente" sh -c "test $e -eq 1 && test ! -s '$T/sudo.args'"

echo "13. Terminale finto vero (script di macOS)"
if /usr/bin/script -q /dev/null /usr/bin/true </dev/null >/dev/null 2>&1; then
  sed -i '' "s|^PTY=.*|PTY=/usr/bin/script|" "$C/lanciatore"
  u=$(richiedi demo eco); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
  controlla "con script(1) vero: finito con 0" sh -c "test \"\$(jq -r '.stato + \" \" + (.uscita | tostring)' '$ST/esiti/$R.json')\" = 'finito 0'"
  contiene "con script(1) vero: l'uscita coperta è nel log" "$(cat "$ST/log/$R.log")" "figlio: CHIAVE_UNO=<concealed-by-1Password>"
  u=$(richiedi demo esce7); R=$(id_di "$u"); u=$(lanciatore); tieni "$u"
  controlla "con script(1) vero: il codice d'uscita passa (7)" test "$(esito "$R" .uscita)" = 7
  scrivi_ingresso "$IO_UID"
else
  echo "  --   saltata: qui non si può aprire un terminale finto (sandbox). Fuori dalla sandbox gira."
fi

echo "14. Nessun valore da nessuna parte"
manca "uscite del lanciatore, di richiedi e dell'installatore" "$TUTTO" "$S"
manca "avvisi" "$(cat "$T/avvisi")" "$S"
manca "argomenti di op, tutti i giri" "$(cat "$OPD/args")" "$S"
controlla "esiti, registro e diario" sh -c "! grep -rl -- '$S' '$ST/esiti' '$ST/registro-avvii.tsv' '$ST/lanciatore.log' | grep -q ."
# Nei log il valore può stare solo nella prova 8 (rovesciato) e nella 11 (variabile finta di launchd: non c'è).
controlla "log: nessun valore identico" sh -c "! grep -rl -- '$S' '$ST/log' | grep -q ."
controlla "nessuna cartella di lavoro rimasta" sh -c "sleep 4; ! ls -d '$T/tmp'/kit-lanciatore.* 2>/dev/null | grep -q ."

echo
echo "Risultato: $OK ok, $KO errori"
[ "$KO" -eq 0 ]
