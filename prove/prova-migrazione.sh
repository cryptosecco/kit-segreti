#!/bin/bash
# prove/prova-migrazione.sh: prova importa-env.sh, importa-portachiavi.sh e verifica.sh
# con un op finto e un security finto nel PATH, su cartelle finte in $TMPDIR.
# Non tocca 1Password, il Portachiavi vero, ~/.config né progetti veri.
set -u

KIT=$(cd "$(dirname "$0")/.." && pwd)
BASH_PROVA=${BASH_PROVA:-/bin/bash}
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-segreti-migra.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
OK=0
KO=0
bene() { OK=$((OK + 1)); echo "  ok   $1"; }
male() { KO=$((KO + 1)); echo "  ERR  $1"; }
controlla() { d=$1; shift; if "$@" >/dev/null 2>&1; then bene "$d"; else male "$d"; fi; }
contiene() { case "$2" in *"$3"*) bene "$1" ;; *) male "$1" ;; esac; }
manca() { case "$2" in *"$3"*) male "$1" ;; *) bene "$1" ;; esac; }

# Valori finti: tutti contengono SEGRETO-FINTO, così basta cercare quello.
S="SEGRETO-FINTO"
V1="$S-uno-abc123"
V2="$S due con spazi \$HOME \`id\` \"x\" 'y' #no"
V3="$S-tre=con=uguali"
V4="$S-portachiavi"

echo "Bash di prova: $("$BASH_PROVA" --version | head -1)"
echo "1. Sintassi"
for s in importa-env.sh importa-portachiavi.sh verifica.sh confronta-env.sh lib/op-comune.sh prove/prova-migrazione.sh; do
  controlla "bash -n $s" "$BASH_PROVA" -n "$KIT/$s"
done

# --- op finto: registra argomenti e stdin, tiene le voci in un file. ---
FALSO="$T/bin"
mkdir -p "$FALSO" "$T/op"
: > "$T/op/args"; : > "$T/op/stdin"; : > "$T/op/voci"; echo 0 > "$T/op/conta"
cat > "$FALSO/op" <<FINE
#!/bin/bash
D="$T/op"
FINE
cat >> "$FALSO/op" <<'FINE'
{ printf 'CHIAMATA:'; for a in "$@"; do printf ' [%s]' "$a"; done; echo; } >> "$D/args"
vault=""; prec=""
for a in "$@"; do [ "$prec" = "--vault" ] && vault=$a; prec=$a; done
case "$vault" in
  ""|agenti|"Altro Vault") ;;
  *) echo "[ERROR] 2026/12/06 15:00:00 \"$vault\" isn't a vault in this account. Specify the vault with its ID or name." >&2; exit 1 ;;
esac
case "$1 $2" in
  "item template")
    case "$4" in
      "API Credential") echo '{"title":"","category":"API_CREDENTIAL","fields":[{"id":"notesPlain","type":"STRING","purpose":"NOTES","label":"notesPlain","value":""},{"id":"username","type":"STRING","label":"username","value":""},{"id":"credential","type":"CONCEALED","label":"credential","value":""}]}' ;;
      "Password") echo '{"title":"","category":"PASSWORD","fields":[{"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"password","value":""}]}' ;;
      *) echo "categoria sconosciuta" >&2; exit 1 ;;
    esac ;;
  "item list")
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], title: .[1], vault: {name: "agenti"}})' "$D/voci" ;;
  "item create")
    ultimo=""; for a in "$@"; do ultimo=$a; done
    [ "$ultimo" = "-" ] || { echo "manca il trattino finale" >&2; exit 1; }
    corpo=$(cat)
    printf '%s\n---\n' "$corpo" >> "$D/stdin"
    if [ -f "$D/rompi" ]; then echo "errore finto: $corpo" >&2; exit 1; fi
    n=$(( $(cat "$D/conta") + 1 )); echo "$n" > "$D/conta"
    id=$(printf 'abcdefghij%016d' "$n")
    titolo=$(printf '%s' "$corpo" | jq -r .title)
    printf '%s\t%s\n' "$id" "$titolo" >> "$D/voci"
    # L'uscita vera di op può contenere il valore: quella finta lo contiene apposta.
    printf '%s' "$corpo" | jq --arg i "$id" '. + {id: $i}' ;;
  "run "*)
    file=""; shift
    while [ $# -gt 0 ]; do
      case "$1" in --env-file=*) file=${1#--env-file=}; shift ;; --) shift; break ;; *) shift ;; esac
    done
    while IFS= read -r r; do
      case "$r" in ""|"#"*) continue ;; esac
      nome=${r%%=*}
      case "$r" in
        *=op://*) if grep -qx "$nome" "$D/vuote" 2>/dev/null; then export "$nome="; else export "$nome=VALORE-RISOLTO-FINTO"; fi ;;
        *) eval "export $r" ;;      # righe in chiaro: apici e virgolette come in un file .env
      esac
    done < "$file"
    exec "$@" ;;
  *) echo "op finto: comando non previsto" >&2; exit 1 ;;
esac
FINE
cat > "$FALSO/security" <<FINE
#!/bin/bash
{ printf 'CHIAMATA:'; for a in "\$@"; do printf ' [%s]' "\$a"; done; echo; } >> "$T/security.args"
[ "\$1" = "find-generic-password" ] || exit 1
[ "\$3" = "progetto-demo-chiave" ] || { echo "The specified item could not be found in the keychain." >&2; exit 44; }
printf '%s\n' "$V4"
FINE
chmod +x "$FALSO/op" "$FALSO/security"
PATH_PROVA="$FALSO:/usr/bin:/bin"
R="$T/config/kit-segreti/registro.json"
lancia() { PATH="$PATH_PROVA" KIT_SEGRETI_REGISTRO="$R" "$BASH_PROVA" "$@" 2>&1; }

P="$T/Progetto Finto"
mkdir -p "$P"
cat > "$P/.env" <<FINE
# commento con COMMENTATA=$S-commento
CHIAVE_UNO=$V1
export CHIAVE_DUE='$S due con spazi \$HOME \`id\` "x" '
CHIAVE_TRE="$V3"   # commento in coda
VUOTA=
PORTA=3000
  CON_SPAZI = $S-quattro   # coda $S-coda
GIA_RIFERIMENTO=op://agenti/qualcosa/campo
ROTTA="$S-senza-chiusura
riga senza uguale
9NOME=$S-nome-sbagliato
FINE
cat >> "$P/.env" <<'FINE'
BASE_URL=https://api.finto.invalid/v1
MESSAGGIO="ciao mondo $HOME #non-commento"
APICE="l'ora costa $5 in c:\dir"
CFG_VUOTA=
FINE
SALTA="PORTA,BASE_URL,MESSAGGIO,APICE,CFG_VUOTA"
V2_ATTESO="$S due con spazi \$HOME \`id\` \"x\" "
chmod 644 "$P/.env"
somma_env=$(cksum < "$P/.env")

echo "2. importa-env.sh --prova"
u=$(lancia "$KIT/importa-env.sh" --prova --salta "$SALTA" "$P/.env" demo)
controlla "--prova: op non viene chiamato" test ! -s "$T/op/args"
controlla "--prova: non scrive .env.op" test ! -e "$P/.env.op"
controlla "--prova: non crea il registro" test ! -e "$R"
manca "--prova: nessun valore nell'uscita" "$u" "$S"
contiene "--prova: dice il titolo" "$u" "«demo · CHIAVE_UNO»"
contiene "--prova: dice che PORTA è un non segreto" "$u" "PORTA: non segreto (--salta)"
contiene "--prova: conta le variabili in chiaro" "$u" "Variabili in chiaro in .env.op: 5"
contiene "--prova: dice che VUOTA è vuota" "$u" "VUOTA: vuota, saltata"
contiene "--prova: segnala il valore su più righe" "$u" "ROTTA (riga"
contiene "--prova: conta le voci" "$u" "Voci da creare (al massimo): 4"

echo "3. importa-env.sh"
u1=$(lancia "$KIT/importa-env.sh" --salta "$SALTA" "$P/.env" demo); e1=$?
controlla "esce con 0" test "$e1" -eq 0
manca "nessun valore nell'uscita (nemmeno dall'uscita di op)" "$u1" "$S"
manca "nessun valore negli argomenti di op" "$(cat "$T/op/args")" "$S"
controlla "op item create chiamato 4 volte" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = 4
controlla "create: vault, titolo, tag e trattino finale" grep -qF '[item] [create] [--vault] [agenti] [--title] [demo · CHIAVE_UNO] [--tags] [demo,kit-segreti] [--format] [json] [-]' "$T/op/args"
controlla "il modello è chiesto a op una volta" test "$(grep -c '\[template\]' "$T/op/args")" = 1
valori_stdin=$(jq -r 'select(type == "object") | .fields[] | select(.id == "credential") | .value' < <(grep -v '^---$' "$T/op/stdin") )
controlla "il valore semplice arriva a op su stdin" sh -c 'printf "%s\n" "$1" | grep -qxF "$2"' _ "$valori_stdin" "$V1"
controlla "il valore con spazi, \$ e apici arriva intatto e non espanso" sh -c 'printf "%s\n" "$1" | grep -qxF "$2"' _ "$valori_stdin" "$V2_ATTESO"
controlla "il valore tra virgolette perde le virgolette e il commento" sh -c 'printf "%s\n" "$1" | grep -qxF "$2"' _ "$valori_stdin" "$V3"
controlla "il valore senza virgolette perde il commento in coda" sh -c 'printf "%s\n" "$1" | grep -qxF "$2"' _ "$valori_stdin" "$S-quattro"
manca "il commento in coda non arriva a op" "$(cat "$T/op/stdin")" "$S-coda"
manca "la riga commentata non arriva a op" "$(cat "$T/op/stdin")" "$S-commento"
manca "le variabili di --salta non arrivano a op" "$(cat "$T/op/stdin")" "3000"
manca "le variabili di --salta non arrivano a op (URL)" "$(cat "$T/op/stdin")" "api.finto.invalid"
controlla "il .env non è stato toccato" test "$(cksum < "$P/.env")" = "$somma_env"
controlla ".env.op esiste" test -f "$P/.env.op"
manca ".env.op non contiene valori" "$(cat "$P/.env.op")" "$S"
controlla ".env.op: riferimento con l'id della voce" grep -qxE 'CHIAVE_UNO=op://agenti/[a-z0-9]{26}/credential' "$P/.env.op"
controlla ".env.op: oltre ai commenti, solo riferimenti op:// e le 5 variabili di --salta" sh -c "! grep -v -E '^[[:space:]]*(#|\$)' '$P/.env.op' | grep -v -E '^[A-Za-z_][A-Za-z0-9_]*=op://agenti/[a-z0-9]{26}/credential\$' | grep -v -E '^(PORTA|BASE_URL|MESSAGGIO|APICE|CFG_VUOTA)='"
controlla ".env.op: PORTA in chiaro" grep -qx 'PORTA=3000' "$P/.env.op"
controlla ".env.op: BASE_URL in chiaro" grep -qx 'BASE_URL=https://api.finto.invalid/v1' "$P/.env.op"
controlla ".env.op: variabile vuota in chiaro" grep -qx 'CFG_VUOTA=' "$P/.env.op"
controlla ".env.op: il commento «non segreti» c'è una volta sola" test "$(grep -c '^# Non segreti' "$P/.env.op")" = 1
controlla ".env.op: le variabili in chiaro stanno sotto quel commento" sh -c "sed -n '/^# Non segreti/,\$p' '$P/.env.op' | grep -c = | grep -qx 5"
controlla ".env.op: sopra quel commento solo riferimenti" sh -c "! sed '/^# Non segreti/,\$d' '$P/.env.op' | grep -v '^#' | grep = | grep -qv '=op://'"
chiaro=$(cd "$P" && PATH="$PATH_PROVA" op run --env-file=.env.op -- /bin/bash -c 'printf "%s|" "$PORTA" "$BASE_URL" "$MESSAGGIO" "$APICE" "${CFG_VUOTA-assente}"')
controlla "op run dà al programma i valori in chiaro, intatti" test "$chiaro" = '3000|https://api.finto.invalid/v1|ciao mondo $HOME #non-commento|l'"'"'ora costa $5 in c:\dir||'
contiene "dice che sono in chiaro" "$u1" "PORTA: non segreto (--salta), in chiaro in .env.op: aggiunta"
manca "i valori in chiaro non vanno a schermo" "$u1" "api.finto.invalid"
contiene "avvisa che .env.op si può committare" "$u1" "controlla che nessuna sia un segreto"
controlla "registro: nessuna voce per le variabili in chiaro" jq -e 'all(.voci[]; (.nome | test("porta$|base-url|messaggio|apice|cfg-vuota")) | not)' "$R"
controlla ".env.op: 4 variabili" test "$(grep -c '=op://' "$P/.env.op")" = 4
manca ".env.op: niente VUOTA, ROTTA" "$(cat "$P/.env.op")" "ROTTA="
controlla ".env.op: niente VUOTA (vuota e non in --salta)" sh -c "! grep -q '^VUOTA=' '$P/.env.op'"
controlla "registro creato con permessi 600" test "$(stat -f %Lp "$R")" = 600
controlla "registro: 4 voci, senza quelle d'esempio" test "$(jq '.voci | length' "$R")" = 4
controlla "registro: scadenza e link vuoti" jq -e 'all(.voci[]; .scadenza == "" and .link_rotazione == "" and .vault == "agenti")' "$R"
controlla "registro: nome, voce e campo" jq -e 'any(.voci[]; .nome == "demo-chiave-uno" and .voce == "demo · CHIAVE_UNO" and .campi == ["credential"] and .progetto == "demo")' "$R"
manca "registro senza valori" "$(cat "$R")" "$S"
contiene "stampa il comando di verifica" "$u1" "verifica.sh"
contiene "stampa il comando per il Cestino" "$u1" "~/.Trash/demo.env."
contiene "dice che il .env è ancora lì" "$u1" "ancora al suo posto"
controlla "la cartella temporanea è stata cancellata" sh -c "! ls -d '${TMPDIR:-/tmp}'/kit-segreti.?????? 2>/dev/null | grep -q ."
s=$(PATH="/usr/bin:/bin" KIT_OGGI=2026-12-06 "$BASH_PROVA" "$KIT/registro/scadenze.sh" --registro "$R" 2>&1)
contiene "scadenze.sh segnala le voci senza scadenza" "$s" "- demo-chiave-uno"
r=$(PATH="/usr/bin:/bin" "$BASH_PROVA" "$KIT/ruota.sh" --registro "$R" --non-aprire demo-chiave-uno 2>&1)
contiene "ruota.sh legge la voce importata" "$r" "demo · CHIAVE_UNO"

echo "4. Secondo giro: niente doppioni"
somma_op=$(cksum < "$P/.env.op"); somma_reg=$(cksum < "$R")
u2=$(lancia "$KIT/importa-env.sh" --salta "$SALTA" "$P/.env" demo)
controlla "nessun altro op item create" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = 4
contiene "dice che la voce c'è già" "$u2" "c'è già"
controlla ".env.op non cambia" test "$(cksum < "$P/.env.op")" = "$somma_op"
controlla "il registro non cambia" test "$(cksum < "$R")" = "$somma_reg"
manca "nessun valore nell'uscita" "$u2" "$S"
printf 'xxxxxxxxxxxxxxxxxxxxxxxxxx\tdemo · CHIAVE_UNO\n' >> "$T/op/voci"
u3=$(lancia "$KIT/importa-env.sh" --salta "$SALTA" "$P/.env" demo); e3=$?
controlla "due voci con lo stesso titolo: errore" test "$e3" -ne 0
contiene "due voci con lo stesso titolo: lo dice" "$u3" "ci sono 2 voci"
sed -i '' '$d' "$T/op/voci"

echo "5. Errori di op e casi limite"
P2="$T/p2"; mkdir -p "$P2"
printf 'ALTRA=%s\n' "$V1" > "$P2/.env"
touch "$T/op/rompi"
u4=$(lancia "$KIT/importa-env.sh" "$P2/.env" demo); e4=$?
rm -f "$T/op/rompi"
controlla "op fallisce: esce con errore" test "$e4" -ne 0
manca "op fallisce: il suo messaggio con il valore non viene mostrato" "$u4" "$S"
contiene "op fallisce: dice che il messaggio è nascosto" "$u4" "nascosto"
controlla "op fallisce: nessun riferimento scritto" sh -c "! grep -q ALTRA= '$P2/.env.op' 2>/dev/null"
u5=$(lancia "$KIT/importa-env.sh" --categoria password "$P2/.env" "altro.progetto"); e5=$?
controlla "--categoria password: esce con 0" test "$e5" -eq 0
controlla "--categoria password: campo password nel riferimento" grep -qxE 'ALTRA=op://agenti/[a-z0-9]{26}/password' "$P2/.env.op"
controlla "--categoria password: modello Password" grep -qF '[item] [template] [get] [Password]' "$T/op/args"
manca "--categoria password: nessun valore nell'uscita" "$u5" "$S"
controlla "progetto con la virgola: rifiutato" sh -c "! PATH='$PATH_PROVA' KIT_SEGRETI_REGISTRO='$R' '$BASH_PROVA' '$KIT/importa-env.sh' '$P2/.env' 'a,b'"
controlla "file che non esiste: errore" sh -c "! PATH='$PATH_PROVA' KIT_SEGRETI_REGISTRO='$R' '$BASH_PROVA' '$KIT/importa-env.sh' '$T/no/.env' demo"
controlla ".env.op come ingresso: rifiutato" sh -c "! PATH='$PATH_PROVA' KIT_SEGRETI_REGISTRO='$R' '$BASH_PROVA' '$KIT/importa-env.sh' '$P/.env.op' demo"
manca "ancora nessun valore negli argomenti di op" "$(cat "$T/op/args")" "$S"

echo "5b. Vault che non c'è, --vault, solo variabili in chiaro"
P3="$T/p3"; mkdir -p "$P3"
printf 'CHIAVE=%s\nLIVELLO=debug\n' "$V1" > "$P3/.env"
n_create=$(grep -c '\[item\] \[create\]' "$T/op/args")
v1=$(PATH="$PATH_PROVA" KIT_SEGRETI_REGISTRO="$R" KIT_SEGRETI_VAULT="Non Esiste" "$BASH_PROVA" "$KIT/importa-env.sh" --salta LIVELLO "$P3/.env" demo3 2>&1); ev1=$?
controlla "vault che non c'è: esce con errore" test "$ev1" -ne 0
contiene "vault che non c'è: riporta il messaggio di op" "$v1" "isn't a vault in this account"
contiene "vault che non c'è: suggerisce op vault list" "$v1" "op vault list"
contiene "vault che non c'è: suggerisce --vault" "$v1" "--vault NOME"
contiene "vault che non c'è: suggerisce la variabile" "$v1" "KIT_SEGRETI_VAULT=NOME"
controlla "vault che non c'è: nessuna voce creata" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = "$n_create"
controlla "vault che non c'è: .env.op non scritto" test ! -e "$P3/.env.op"
controlla "vault che non c'è: il modello non viene nemmeno chiesto" sh -c "! tail -n 1 '$T/op/args' | grep -q template"
v2=$(lancia "$KIT/importa-env.sh" --vault "Altro Vault" --salta LIVELLO "$P3/.env" demo3); ev2=$?
controlla "--vault: esce con 0" test "$ev2" -eq 0
controlla "--vault: op riceve il vault scelto" grep -qF '[item] [create] [--vault] [Altro Vault] [--title] [demo3 · CHIAVE]' "$T/op/args"
controlla "--vault: il riferimento usa il vault scelto" grep -qxE 'CHIAVE=op://Altro Vault/[a-z0-9]{26}/credential' "$P3/.env.op"
controlla "--vault: il registro dice il vault scelto" jq -e 'any(.voci[]; .nome == "demo3-chiave" and .vault == "Altro Vault")' "$R"
controlla "--vault con caratteri strani: rifiutato" sh -c "! PATH='$PATH_PROVA' KIT_SEGRETI_REGISTRO='$R' '$BASH_PROVA' '$KIT/importa-env.sh' --vault 'a/b' '$P3/.env' demo3"
manca "--vault: nessun valore nell'uscita" "$v1$v2" "$S"
P4="$T/p4"; mkdir -p "$P4"
printf 'LIVELLO=debug\n' > "$P4/.env"
n_op=$(grep -c . "$T/op/args")
v3=$(lancia "$KIT/importa-env.sh" --salta LIVELLO "$P4/.env" demo4); ev3=$?
controlla "solo variabili in chiaro: esce con 0 senza chiamare op" test "$ev3" -eq 0 -a "$(grep -c . "$T/op/args")" = "$n_op"
controlla "solo variabili in chiaro: .env.op scritto" grep -qx 'LIVELLO=debug' "$P4/.env.op"
k9=$(lancia "$KIT/importa-portachiavi.sh" --vault "Non Esiste" progetto-demo-chiave demo); ek9=$?
controlla "portachiavi, vault che non c'è: errore prima di leggere il Portachiavi" test "$ek9" -ne 0 -a ! -s "$T/security.args"
contiene "portachiavi, vault che non c'è: suggerisce op vault list" "$k9" "op vault list"

echo "6. importa-portachiavi.sh"
: > "$T/security.args"
n_prima=$(grep -c . "$T/op/args")
k0=$(lancia "$KIT/importa-portachiavi.sh" --prova progetto-demo-chiave demo)
controlla "--prova: non legge il Portachiavi" test ! -s "$T/security.args"
controlla "--prova: non chiama op" test "$(grep -c . "$T/op/args")" = "$n_prima"
contiene "--prova: nome ricavato dall'etichetta" "$k0" "«demo · PROGETTO_DEMO_CHIAVE»"
k1=$(lancia "$KIT/importa-portachiavi.sh" --env-op "$P/.env.op" progetto-demo-chiave demo ESEMPIO_KEY); ek1=$?
controlla "esce con 0" test "$ek1" -eq 0
manca "nessun valore nell'uscita" "$k1" "$S"
manca "nessun valore negli argomenti di op" "$(cat "$T/op/args")" "$S"
controlla "security chiamato con -l etichetta -w" grep -qF '[find-generic-password] [-l] [progetto-demo-chiave] [-w]' "$T/security.args"
controlla "il valore del Portachiavi arriva a op su stdin" grep -qF "\"value\": \"$V4\"" "$T/op/stdin"
controlla "titolo della voce" grep -qF '[--title] [demo · ESEMPIO_KEY]' "$T/op/args"
controlla "riferimento aggiunto a .env.op" grep -qxE 'ESEMPIO_KEY=op://agenti/[a-z0-9]{26}/credential' "$P/.env.op"
controlla "voce nel registro" jq -e 'any(.voci[]; .nome == "demo-esempio-key")' "$R"
contiene "stampa il comando per cancellare dal Portachiavi" "$k1" "security delete-generic-password -l progetto-demo-chiave"
controlla "non cancella niente dal Portachiavi" sh -c "! grep -q delete '$T/security.args'"
n_create=$(grep -c '\[item\] \[create\]' "$T/op/args")
k2=$(lancia "$KIT/importa-portachiavi.sh" progetto-demo-chiave demo ESEMPIO_KEY)
controlla "secondo giro: nessun doppione" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = "$n_create"
contiene "senza --env-op stampa la riga da aggiungere" "$k2" "ESEMPIO_KEY=op://agenti/"
k3=$(lancia "$KIT/importa-portachiavi.sh" etichetta-che-non-esiste demo); ek3=$?
controlla "etichetta che non esiste: errore" test "$ek3" -ne 0
contiene "etichetta che non esiste: lo dice" "$k3" "non trovo"

echo "7. verifica.sh"
w1=$(lancia "$KIT/verifica.sh" "$P"); ew1=$?
controlla "tutte valorizzate: esce con 0" test "$ew1" -eq 0
contiene "stampa NOME: ok" "$w1" "CHIAVE_UNO: ok"
contiene "anche la variabile del Portachiavi" "$w1" "ESEMPIO_KEY: ok"
contiene "le variabili in chiaro contano come ok" "$w1" "PORTA: ok (non segreto, in chiaro)"
contiene "la variabile in chiaro vuota conta come ok" "$w1" "CFG_VUOTA: ok (non segreto, vuota nel file)"
manca "non stampa i valori in chiaro" "$w1" "api.finto.invalid"
manca "nessuna mancante" "$w1" "mancante"
manca "non stampa il valore risolto" "$w1" "VALORE-RISOLTO-FINTO"
controlla "op run chiamato con --env-file=.env.op" grep -qF '[run] [--env-file=.env.op] [--]' "$T/op/args"
echo CHIAVE_DUE > "$T/op/vuote"
w2=$(lancia "$KIT/verifica.sh" "$P"); ew2=$?
controlla "una mancante: esce con errore" test "$ew2" -ne 0
contiene "stampa NOME: mancante" "$w2" "CHIAVE_DUE: mancante"
contiene "le altre restano ok" "$w2" "CHIAVE_TRE: ok"
manca "non stampa il valore risolto" "$w2" "VALORE-RISOLTO-FINTO"
controlla "cartella senza .env.op: errore" sh -c "! PATH='$PATH_PROVA' '$BASH_PROVA' '$KIT/verifica.sh' '$T'"

echo "7b. confronta-env.sh: due copie di un .env, solo nomi ed esito"
CA="$T/conf-a"; CB="$T/conf-b"
mkdir -p "$CA" "$CB"
: > "$T/op/args.prima-confronto"; cp "$T/op/args" "$T/op/args.prima-confronto"
cat > "$CA/.env" <<FINE
STESSA="$S-stessa" # commento
CAMBIA=$S-vecchia
VUOTA_A=
VUOTE=
SOLO_QUI=$S-solo-a
FINE
cat > "$CB/.env" <<FINE
export STESSA=$S-stessa
CAMBIA=$S-nuova
VUOTA_A=$S-piena
VUOTE=
SOLO_LA=$S-solo-b
FINE
c1=$(lancia "$KIT/confronta-env.sh" "$CA/.env" "$CB/.env"); ec1=$?
controlla "valori diversi: esce con 3" test "$ec1" -eq 3
contiene "stesso valore con virgolette, commento ed export: uguale" "$c1" "STESSA: uguale"
contiene "valore cambiato: diverso" "$c1" "CAMBIA: diverso"
contiene "vuota da una parte sola: diverso" "$c1" "VUOTA_A: diverso (vuota in A)"
contiene "vuota in tutti e due" "$c1" "VUOTE: vuota in tutti e due"
contiene "solo in A" "$c1" "SOLO_QUI: solo in A"
contiene "solo in B" "$c1" "SOLO_LA: solo in B"
contiene "riga dei totali" "$c1" "Uguali: 2. Diverse: 2. Solo in A: 1. Solo in B: 1."
manca "non stampa nessun valore" "$c1" "$S"
c2=$(lancia "$KIT/confronta-env.sh" "$CA/.env" "$CA/.env"); ec2=$?
controlla "file uguali: esce con 0" test "$ec2" -eq 0
controlla "op non viene chiamato" cmp -s "$T/op/args" "$T/op/args.prima-confronto"
controlla "non scrive .env.op" sh -c "! test -e '$CA/.env.op' && ! test -e '$CB/.env.op'"
controlla "file che manca: errore" sh -c "! '$BASH_PROVA' '$KIT/confronta-env.sh' '$CA/.env' '$T/non-esiste'"

echo "7c. importa-env.sh --nomi-fissi: voci nuove «<progetto>-<NOME>», riferimento per nome"
PF="$T/fisso"; mkdir -p "$PF"
printf 'NUOVA=%s-fisso-nuova\nVECCHIA=%s-fisso-vecchia\nPORTA=3000\n' "$S" "$S" > "$PF/.env"
IDV="vvvvvvvvvvvvvvvvvvvvvvvvv1"
printf '%s\tfisso · VECCHIA\n' "$IDV" >> "$T/op/voci"
n_prima=$(grep -c '\[item\] \[create\]' "$T/op/args")
uf=$(lancia "$KIT/importa-env.sh" --prova --nomi-fissi --salta PORTA "$PF/.env" fisso)
contiene "--prova: dice il titolo nuovo" "$uf" "«fisso-NUOVA»"
contiene "--prova: dice il riferimento per nome" "$uf" "NUOVA=op://agenti/fisso-NUOVA/credential"
controlla "--prova: non crea niente" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = "$n_prima"
uf=$(lancia "$KIT/importa-env.sh" --nomi-fissi --salta PORTA "$PF/.env" fisso); ef=$?
controlla "esce con 0" test "$ef" -eq 0
controlla "la voce nuova ha il titolo fisso" grep -qF '[--title] [fisso-NUOVA] [--tags] [fisso,kit-segreti]' "$T/op/args"
controlla "riferimento per nome, senza id" grep -qxF 'NUOVA=op://agenti/fisso-NUOVA/credential' "$PF/.env.op"
controlla "la voce di prima non viene duplicata (una sola creazione)" test "$(grep -c '\[item\] \[create\]' "$T/op/args")" = "$((n_prima + 1))"
controlla "la voce di prima resta com'è, con il riferimento per id" grep -qxF "VECCHIA=op://agenti/$IDV/credential" "$PF/.env.op"
controlla "l'intestazione di .env.op spiega il formato" grep -qF '<progetto>-<NOME>' "$PF/.env.op"
controlla "registro: voce nuova con il titolo fisso, voce di prima con il suo" jq -e 'any(.voci[]; .nome == "fisso-nuova" and .voce == "fisso-NUOVA") and any(.voci[]; .nome == "fisso-vecchia" and .voce == "fisso · VECCHIA")' "$R"
manca "nessun valore nell'uscita" "$uf" "$S"
somma_f=$(cksum < "$PF/.env.op")
uf=$(lancia "$KIT/importa-env.sh" --nomi-fissi --salta PORTA "$PF/.env" fisso)
controlla "rilancio: nessuna voce in più e .env.op uguale" sh -c "test \"\$(grep -c '\[item\] \[create\]' '$T/op/args')\" = $((n_prima + 1)) && test \"\$(cksum < '$PF/.env.op')\" = '$somma_f'"
printf 'wwwwwwwwwwwwwwwwwwwwwwwww2\tFISSO-nuova\n' >> "$T/op/voci"
uf=$(lancia "$KIT/importa-env.sh" --nomi-fissi --salta PORTA "$PF/.env" fisso); ef=$?
controlla "due titoli che cambiano solo per le maiuscole: errore" test "$ef" -ne 0
contiene "e lo dice" "$uf" "ci sono 2 voci «fisso-NUOVA»"
sed -i '' '$d' "$T/op/voci"
uf=$(lancia "$KIT/importa-env.sh" --nomi-fissi "$PF/.env" "Con Spazi"); ef=$?
controlla "progetto con maiuscole o spazi: errore prima di chiamare op" test "$ef" -eq 2
uf=$(lancia "$KIT/verifica.sh" "$PF")
contiene "verifica.sh accetta i riferimenti per nome" "$uf" "NUOVA: ok"
# Senza l'opzione niente cambia: lo provano i punti 2-5, che usano ancora «demo · NOME».

echo "8. Nessun valore da nessuna parte"
manca "argomenti di op, tutti i giri" "$(cat "$T/op/args")" "$S"
manca "argomenti di security" "$(cat "$T/security.args")" "$S"
controlla "nessun file con un valore fuori dai .env e dal registro di stdin dell'op finto" sh -c "! grep -rl -- '$S' '$T' | grep -v -e '/\\.env\$' -e '/op/stdin\$' -e '/bin/security\$' | grep -q ."

echo
echo "Risultato: $OK ok, $KO errori"
[ "$KO" -eq 0 ]
