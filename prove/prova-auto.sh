#!/bin/bash
# prove/prova-auto.sh: prova crea-auto.sh, op-auto e sposta-in-auto.sh con un op finto e
# un security finto nel PATH, su cartelle finte in $TMPDIR.
# Non tocca 1Password, il Portachiavi vero, ~/.config né progetti veri.
set -u

KIT=$(cd "$(dirname "$0")/.." && pwd)
BASH_PROVA=${BASH_PROVA:-/bin/bash}
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-segreti-auto.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
OK=0
KO=0
bene() { OK=$((OK + 1)); echo "  ok   $1"; }
male() { KO=$((KO + 1)); echo "  ERR  $1"; }
controlla() { d=$1; shift; if "$@" >/dev/null 2>&1; then bene "$d"; else male "$d"; fi; }
contiene() { case "$2" in *"$3"*) bene "$1" ;; *) male "$1" ;; esac; }
manca() { case "$2" in *"$3"*) male "$1" ;; *) bene "$1" ;; esac; }

# I token finti contengono tutti TOKEN-FINTO: basta cercare quello.
S="TOKEN-FINTO"

echo "Bash di prova: $("$BASH_PROVA" --version | head -1)"
echo "1. Sintassi"
for s in crea-auto.sh op-auto sposta-in-auto.sh lib/auto-comune.sh prove/prova-auto.sh; do
  controlla "bash -n $s" "$BASH_PROVA" -n "$KIT/$s"
done

# --- op finto ---
FALSO="$T/bin"
mkdir -p "$FALSO" "$T/op"
: > "$T/op/args"; : > "$T/op/ambiente"; echo 0 > "$T/op/conta"; echo 0 > "$T/op/conta-sa"
printf 'agenti\n' > "$T/op/vault"
: > "$T/op/voci-agenti"
cat > "$FALSO/op" <<FINE
#!/bin/bash
D="$T/op"
FINE
cat >> "$FALSO/op" <<'FINE'
{ printf 'CHIAMATA:'; for a in "$@"; do printf ' [%s]' "$a"; done; echo; } >> "$D/args"
# Si annota solo SE il token è nell'ambiente di op, non il suo valore.
if [ -n "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]; then echo "$1 $2: token nell'ambiente" >> "$D/ambiente"
else echo "$1 $2: senza token" >> "$D/ambiente"; fi
vault=""; prec=""
for a in "$@"; do [ "$prec" = "--vault" ] && vault=$a; prec=$a; done
file_vault() { echo "$D/voci-$1"; }
ha_vault() { grep -qxF "$1" "$D/vault"; }
nuovo_id() { n=$(( $(cat "$D/conta") + 1 )); echo "$n" > "$D/conta"; printf 'nuovoidabc%016d' "$n"; }
case "$1 $2" in
  "vault list")
    jq -R -s 'split("\n") | map(select(length > 0) | {id: ("vaultid" + .), name: .})' "$D/vault" ;;
  "vault create")
    ha_vault "$3" && { echo "[ERROR] vault esiste" >&2; exit 1; }
    echo "$3" >> "$D/vault"; : > "$(file_vault "$3")"
    echo "{\"id\":\"vaultid$3\",\"name\":\"$3\"}" ;;
  "service-account create")
    if [ -f "$D/no-sa" ]; then echo "[ERROR] 2026/12/06 15:00:00 You do not have permission to create service accounts." >&2; exit 1; fi
    grezzo=0; scade=""; v=""; prec=""
    for a in "$@"; do
      [ "$a" = "--raw" ] && grezzo=1
      [ "$prec" = "--expires-in" ] && scade=$a
      [ "$prec" = "--vault" ] && v=$a
      prec=$a
    done
    [ "$grezzo" -eq 1 ] || { echo "manca --raw" >&2; exit 1; }
    [ -n "$scade" ] || { echo "manca --expires-in" >&2; exit 1; }
    ha_vault "${v%%:*}" || { echo "[ERROR] vault sconosciuto: ${v%%:*}" >&2; exit 1; }
    n=$(( $(cat "$D/conta-sa") + 1 )); echo "$n" > "$D/conta-sa"
    tok="ops_TOKEN-FINTO-$n-$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 10)$(jq -rn '[range(0; 80)] | map("abcdeFGHIJ") | join("")')"
    printf '%s' "$tok" > "$D/sa-token"
    [ -f "$D/sa-sporco" ] && { echo "non è un token"; exit 0; }
    printf '%s\n' "$tok" ;;
  "service-account ratelimit")
    [ "${OP_SERVICE_ACCOUNT_TOKEN:-}" = "$(cat "$D/sa-token" 2>/dev/null)" ] || { echo "[ERROR] (401) Unauthorized" >&2; exit 1; }
    echo "TYPE       ACTION        LIMIT    USED    REMAINING    RESET"
    echo "account    read_write    1000     3       997          23 hours from now" ;;
  "item list")
    ha_vault "$vault" || { echo "[ERROR] 2026/12/06 15:00:00 \"$vault\" isn't a vault in this account. Specify the vault with its ID or name." >&2; exit 1; }
    jq -R -s --arg v "$vault" 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], title: .[1], vault: {name: $v}})' "$(file_vault "$vault")" ;;
  "item move")
    da=""; a=""; prec=""
    for x in "$@"; do
      [ "$prec" = "--current-vault" ] && da=$x
      [ "$prec" = "--destination-vault" ] && a=$x
      prec=$x
    done
    [ -f "$D/rompi-move" ] && { echo "[ERROR] spostamento finto fallito" >&2; exit 1; }
    riga=$(grep "^$3	" "$(file_vault "$da")") || { echo "[ERROR] \"$3\" isn't an item in the \"$da\" vault" >&2; exit 1; }
    grep -v "^$3	" "$(file_vault "$da")" > "$D/tmp"; cat "$D/tmp" > "$(file_vault "$da")"
    id=$(nuovo_id)
    printf '%s\t%s\n' "$id" "${riga#*	}" >> "$(file_vault "$a")"
    # L'uscita vera può contenere campi della voce: quella finta ci mette un segno da cercare.
    echo "{\"id\":\"$id\",\"fields\":[{\"value\":\"USCITA-DI-MOVE-DA-NON-MOSTRARE\"}]}" ;;
  "run "*)
    if [ -f "$D/scaduto" ] || [ "${OP_SERVICE_ACCOUNT_TOKEN:-}" != "$(cat "$D/sa-token" 2>/dev/null)" ]; then
      echo "[ERROR] 2026/12/06 15:00:00 (401) Unauthorized: The service account token has expired or is invalid." >&2; exit 1
    fi
    file=""; shift
    while [ $# -gt 0 ]; do
      case "$1" in --env-file=*) file=${1#--env-file=}; shift ;; --) shift; break ;; *) shift ;; esac
    done
    while IFS= read -r r; do
      case "$r" in ""|"#"*) continue ;; esac
      nome=${r%%=*}
      case "$r" in
        *=op://*)
          rif=${r#*=op://}; v=${rif%%/*}; resto=${rif#*/}; voce=${resto%%/*}
          # L'account di servizio vede solo agenti-auto.
          if [ "$v" != "agenti-auto" ] || ! grep -q "^$voce	" "$D/voci-agenti-auto"; then
            echo "[ERROR] 2026/12/06 15:00:00 could not resolve item \"$voce\" in vault \"$v\"" >&2; exit 1
          fi
          export "$nome=VALORE-RISOLTO-FINTO" ;;
        *) eval "export $r" ;;
      esac
    done < "$file"
    # Come farebbe un op che passa tutto l'ambiente al comando: token compreso.
    exec "$@" ;;
  *) echo "op finto: comando non previsto: $*" >&2; exit 1 ;;
esac
FINE

# --- security finto: il Portachiavi è un file (servizio, account, password). ---
: > "$T/portachiavi"; : > "$T/security.args"; : > "$T/security.stdin"
cat > "$FALSO/security" <<FINE
#!/bin/bash
P="$T/portachiavi"
D="$T"
FINE
cat >> "$FALSO/security" <<'FINE'
{ printf 'CHIAMATA:'; for a in "$@"; do printf ' [%s]' "$a"; done; echo; } >> "$D/security.args"
leggi_opzioni() { s=""; a=""; w=""; vuole_w=0; prec=""
  for x in "$@"; do
    case "$prec" in -s) s=$x ;; -a) a=$x ;; -w) w=$x ;; esac
    [ "$x" = "-w" ] && vuole_w=1
    prec=$x
  done; }
togli() { grep -v "^$s	$a	" "$P" > "$P.tmp"; cat "$P.tmp" > "$P"; rm -f "$P.tmp"; }
case "$1" in
  -i)
    while IFS= read -r riga; do
      printf '%s\n' "$riga" >> "$D/security.stdin"
      set -- $riga
      [ "$1" = "add-generic-password" ] || { echo "comando non previsto"; continue; }
      [ -f "$D/rompi-scrittura" ] && { echo "add-generic-password: returned 100001"; continue; }
      leggi_opzioni "$@"
      [ -f "$D/tronca" ] && w=${w%??????????}
      togli
      printf '%s\t%s\t%s\n' "$s" "$a" "$w" >> "$P"
    done ;;
  find-generic-password)
    [ -f "$D/bloccato" ] && { echo "User interaction is not allowed." >&2; exit 36; }
    leggi_opzioni "$@"
    riga=$(grep "^$s	$a	" "$P") || { echo "The specified item could not be found in the keychain." >&2; exit 44; }
    if [ "$vuole_w" -eq 1 ]; then printf '%s\n' "${riga##*	}"; else echo "keychain: finto"; echo "    \"svce\"<blob>=\"$s\""; fi ;;
  delete-generic-password)
    leggi_opzioni "$@"
    grep -q "^$s	$a	" "$P" || exit 44
    togli ;;
  add-generic-password) echo "il token non deve passare dagli argomenti" >&2; exit 1 ;;
  *) exit 1 ;;
esac
FINE
chmod +x "$FALSO/op" "$FALSO/security"
PATH_PROVA="$FALSO:/usr/bin:/bin"
R="$T/config/kit-segreti/registro.json"
OGGI_PROVA="2026-12-06"
lancia() { PATH="$PATH_PROVA" HOME="$T/casa" KIT_SEGRETI_REGISTRO="$R" KIT_OGGI="$OGGI_PROVA" "$BASH_PROVA" "$@" 2>&1; }
mkdir -p "$T/casa"
voce_pc() { awk -F '\t' -v s="$1" '$1 == s { print $3 }' "$T/portachiavi"; }
TUTTO=""          # tutte le uscite, per il controllo finale
tieni() { TUTTO="$TUTTO$1"$'\n'; }

echo "2. crea-auto.sh --prova"
u=$(lancia "$KIT/crea-auto.sh" --prova); tieni "$u"
controlla "--prova: op non viene chiamato" test ! -s "$T/op/args"
controlla "--prova: security non viene chiamato" test ! -s "$T/security.args"
controlla "--prova: non crea il registro" test ! -e "$R"
contiene "--prova: dice il comando" "$u" "op service-account create kit-segreti-auto --expires-in 90d --vault agenti-auto:read_items --raw"

echo "3. crea-auto.sh: se il Portachiavi non scrive, l'account di servizio non viene creato"
: > "$T/rompi-scrittura"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "esce con errore" test "$e" -ne 0
contiene "lo dice" "$u" "la prova di scrittura nel Portachiavi è fallita"
controlla "op service-account create non è stato chiamato" sh -c "! grep -q 'service-account' '$T/op/args'"
rm -f "$T/rompi-scrittura"
: > "$T/tronca"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "valore riletto diverso (troncato): esce con errore" test "$e" -ne 0
controlla "anche qui nessun account di servizio" sh -c "! grep -q 'service-account' '$T/op/args'"
rm -f "$T/tronca"
controlla "la voce di prova non resta nel Portachiavi" sh -c "! grep -q 'op-agenti-auto-prova' '$T/portachiavi'"

echo "4. crea-auto.sh: se op non può creare l'account di servizio"
: > "$T/op/no-sa"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "esce con errore" test "$e" -ne 0
contiene "mostra il messaggio di op" "$u" "You do not have permission"
contiene "indica la strada dal sito" "$u" "crea-auto.sh --incolla"
controlla "niente nel Portachiavi" test -z "$(voce_pc op-agenti-auto)"
controlla "niente registro" test ! -e "$R"
rm -f "$T/op/no-sa"
: > "$T/op/sa-sporco"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "uscita di op che non è un token: errore, niente nel Portachiavi" sh -c "test $e -ne 0 && ! grep -q '^op-agenti-auto	' '$T/portachiavi'"
rm -f "$T/op/sa-sporco"

echo "5. crea-auto.sh"
: > "$T/op/args"; : > "$T/security.args"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "esce con 0" test "$e" -eq 0
controlla "crea il vault agenti-auto" grep -qxF agenti-auto "$T/op/vault"
contiene "comando di creazione come nei docs" "$(cat "$T/op/args")" "[service-account] [create] [kit-segreti-auto] [--expires-in] [90d] [--vault] [agenti-auto:read_items] [--raw]"
TOK1=$(cat "$T/op/sa-token")
controlla "il token è nel Portachiavi, servizio op-agenti-auto" test "$(voce_pc op-agenti-auto)" = "$TOK1"
controlla "account della voce: kit-segreti-auto" grep -q "^op-agenti-auto	kit-segreti-auto	" "$T/portachiavi"
controlla "nel Portachiavi resta una voce sola" test "$(grep -c . "$T/portachiavi")" -eq 1
manca "il token non è nell'uscita" "$u" "$S"
manca "il token non è negli argomenti di security" "$(cat "$T/security.args")" "$S"
manca "il token non è negli argomenti di op" "$(cat "$T/op/args")" "$S"
contiene "security ha letto il comando da stdin (-i)" "$(cat "$T/security.args")" "CHIAMATA: [-i]"
controlla "op ha lavorato senza token di servizio nell'ambiente" sh -c "! grep -q \"token nell'ambiente\" '$T/op/ambiente'"
controlla "registro: scadenza a 90 giorni (2027-03-06)" sh -c "jq -e '.voci | map(select(.nome == \"kit-segreti-auto\")) | length == 1 and .[0].scadenza == \"2027-03-06\"' '$R'"
controlla "registro: link per rinnovare" sh -c "jq -e '.voci[] | select(.nome == \"kit-segreti-auto\") | .link_rotazione == \"https://start.1password.com/developer-tools\"' '$R'"
controlla "registro: dice che sta nel Portachiavi" sh -c "jq -e '.voci[] | select(.nome == \"kit-segreti-auto\") | .vault == \"Portachiavi\" and .voce == \"op-agenti-auto\"' '$R'"
controlla "registro: permessi 600" sh -c "test \"\$(stat -f %Lp '$R' 2>/dev/null || stat -c %a '$R')\" = 600"
manca "registro: nessun token" "$(cat "$R")" "$S"
s=$(PATH="$PATH_PROVA" "$BASH_PROVA" "$KIT/registro/scadenze.sh" --registro "$R" 2>&1); tieni "$s"
manca "scadenze.sh accetta la voce (nessun campo non previsto)" "$s" "non previst"
s=$(PATH="$PATH_PROVA" KIT_OGGI=2027-03-01 "$BASH_PROVA" "$KIT/registro/scadenze.sh" --registro "$R" 2>&1); tieni "$s"
contiene "scadenze.sh la segnala a 5 giorni dalla scadenza, con il link" "$s" "https://start.1password.com/developer-tools"

echo "6. crea-auto.sh rilanciato, --rinnova, --incolla"
: > "$T/op/args"
u=$(lancia "$KIT/crea-auto.sh"); e=$?; tieni "$u"
controlla "senza --rinnova si ferma" test "$e" -ne 0
contiene "dice come rinnovare" "$u" "--rinnova"
controlla "non crea un secondo account di servizio" sh -c "! grep -q 'service-account' '$T/op/args'"
controlla "il token di prima è ancora lì" test "$(voce_pc op-agenti-auto)" = "$TOK1"
OGGI_PROVA="2027-03-01"
u=$(lancia "$KIT/crea-auto.sh" --rinnova); e=$?; tieni "$u"
TOK2=$(cat "$T/op/sa-token")
controlla "--rinnova: esce con 0" test "$e" -eq 0
contiene "--rinnova: nome con la data" "$(cat "$T/op/args")" "[create] [kit-segreti-auto-20270301] [--expires-in] [90d]"
controlla "--rinnova: il token nuovo ha preso il posto del vecchio" sh -c "test '$(voce_pc op-agenti-auto)' = '$TOK2' && test '$TOK1' != '$TOK2'"
controlla "--rinnova: nel Portachiavi sempre una voce sola" test "$(grep -c . "$T/portachiavi")" -eq 1
controlla "--rinnova: registro con una voce sola e scadenza nuova (2027-05-30)" sh -c "jq -e '.voci | map(select(.nome == \"kit-segreti-auto\")) | length == 1 and .[0].scadenza == \"2027-05-30\"' '$R'"
contiene "--rinnova: ricorda di cancellare quello vecchio" "$u" "Cancella l'account di servizio vecchio"
manca "--rinnova: nessun token nell'uscita" "$u" "$S"
: > "$T/op/args"
TOK3="ops_TOKEN-FINTO-incollato-$(jq -rn '[range(0; 60)] | map("abcdeFGHIJ") | join("")')"
u=$(printf '%s\n' "$TOK3" | lancia "$KIT/crea-auto.sh" --incolla --giorni 30); e=$?; tieni "$u"
controlla "--incolla: esce con 0" test "$e" -eq 0
controlla "--incolla: non crea account di servizio" sh -c "! grep -q 'service-account' '$T/op/args'"
controlla "--incolla: il token incollato è nel Portachiavi" test "$(voce_pc op-agenti-auto)" = "$TOK3"
controlla "--incolla --giorni 30: scadenza 2027-03-31" sh -c "jq -e '.voci[] | select(.nome == \"kit-segreti-auto\") | .scadenza == \"2027-03-31\"' '$R'"
manca "--incolla: nessun token nell'uscita" "$u" "$S"
u=$(printf 'non-un-token-%s\n' "$S" | lancia "$KIT/crea-auto.sh" --incolla); e=$?; tieni "$u"
controlla "--incolla con una cosa che non è un token: errore" test "$e" -ne 0
controlla "e il Portachiavi non cambia" test "$(voce_pc op-agenti-auto)" = "$TOK3"
manca "e non la ripete a schermo" "$u" "$S"
# Si torna al token che l'op finto riconosce.
u=$(printf '%s\n' "$TOK2" | lancia "$KIT/crea-auto.sh" --incolla); tieni "$u"
OGGI_PROVA="2027-03-01"

echo "7. sposta-in-auto.sh"
ID1="aaaaaaaaaaaaaaaaaaaaaaaaa1"; ID2="aaaaaaaaaaaaaaaaaaaaaaaaa2"; ID3="aaaaaaaaaaaaaaaaaaaaaaaaa3"
printf '%s\tdemo · CHIAVE_UNO\n%s\tchiave-semplice\n%s\tdemo · RESTA\n' "$ID1" "$ID2" "$ID3" > "$T/op/voci-agenti"
PA="$T/progetti/Lavoro Uno"; PB="$T/progetti/due"; PC="$T/progetti/node_modules/pacco"
mkdir -p "$PA" "$PB" "$PC"
cat > "$PA/.env.op" <<FINE
# .env.op di prova
# demo · CHIAVE_UNO
CHIAVE_UNO=op://agenti/$ID1/credential
# demo · RESTA
RESTA=op://agenti/$ID3/credential
PORTA=3000
FINE
cat > "$PB/.env.op" <<FINE
SEMPLICE="op://agenti/chiave-semplice/password"
export ANCORA_UNO=op://agenti/$ID1/credential
FINE
printf 'X=op://agenti/%s/credential\n' "$ID1" > "$PC/.env.op"
chmod 640 "$PB/.env.op"
jq --arg t "demo · CHIAVE_UNO" '.voci += [{nome: "demo-chiave-uno", progetto: "demo", vault: "agenti", voce: $t, campi: ["credential"], scadenza: "", link_rotazione: "", tetto_spesa: "", note: ""}]' "$R" > "$R.t" && mv "$R.t" "$R"
: > "$T/op/args"
u=$(lancia "$KIT/sposta-in-auto.sh" --prova --cerca "$T/progetti" "demo · CHIAVE_UNO"); tieni "$u"
controlla "--prova: op non viene chiamato" test ! -s "$T/op/args"
contiene "--prova: elenca i .env.op con riferimenti" "$u" "$PA/.env.op"
manca "--prova: salta node_modules" "$u" "node_modules"
controlla "--prova: i file non cambiano" grep -q "op://agenti/$ID1/credential" "$PA/.env.op"
u=$(lancia "$KIT/sposta-in-auto.sh" --cerca "$T/progetti" "demo · CHIAVE_UNO" "non esiste"); e=$?; tieni "$u"
controlla "un titolo che non c'è: errore e niente spostato" sh -c "test $e -ne 0 && ! grep -q 'item\] \[move' '$T/op/args'"
u=$(lancia "$KIT/sposta-in-auto.sh" --cerca "$T/progetti" "demo · CHIAVE_UNO" "chiave-semplice"); e=$?; tieni "$u"
controlla "esce con 0" test "$e" -eq 0
contiene "op item move come nei docs" "$(cat "$T/op/args")" "[item] [move] [$ID1] [--current-vault] [agenti] [--destination-vault] [agenti-auto]"
N1=$(awk -F '\t' '$2 == "demo · CHIAVE_UNO" { print $1 }' "$T/op/voci-agenti-auto")
N2=$(awk -F '\t' '$2 == "chiave-semplice" { print $1 }' "$T/op/voci-agenti-auto")
controlla "l'id è cambiato (come nell'op vero)" sh -c "test -n '$N1' && test '$N1' != '$ID1'"
controlla "riferimento per id riscritto con vault e id nuovi" grep -qxF "CHIAVE_UNO=op://agenti-auto/$N1/credential" "$PA/.env.op"
controlla "stessa voce in un secondo progetto (con export)" grep -qxF "export ANCORA_UNO=op://agenti-auto/$N1/credential" "$PB/.env.op"
controlla "riferimento per titolo riscritto, virgolette comprese" grep -qxF "SEMPLICE=\"op://agenti-auto/$N2/password\"" "$PB/.env.op"
controlla "la voce non spostata resta com'era" grep -qxF "RESTA=op://agenti/$ID3/credential" "$PA/.env.op"
controlla "le righe in chiaro e i commenti restano" sh -c "grep -qxF 'PORTA=3000' '$PA/.env.op' && grep -qxF '# demo · RESTA' '$PA/.env.op'"
controlla "i permessi del file restano (640)" sh -c "test \"\$(stat -f %Lp '$PB/.env.op' 2>/dev/null || stat -c %a '$PB/.env.op')\" = 640"
controlla "node_modules non viene toccato" grep -qxF "X=op://agenti/$ID1/credential" "$PC/.env.op"
controlla "registro: la voce è passata ad agenti-auto" sh -c "jq -e '.voci[] | select(.nome == \"demo-chiave-uno\") | .vault == \"agenti-auto\"' '$R'"
controlla "giornale con id vecchio e nuovo" grep -q "$ID1	agenti-auto	$N1	demo · CHIAVE_UNO" "$T/config/kit-segreti/spostamenti.tsv"
manca "l'uscita di op item move non viene mostrata" "$u" "USCITA-DI-MOVE"
# Giro interrotto: i file sono rimasti con gli id vecchi, la voce è già di là.
printf 'CHIAVE_UNO=op://agenti/%s/credential\n' "$ID1" > "$PA/.env.op"
: > "$T/op/args"
u=$(lancia "$KIT/sposta-in-auto.sh" --env-op "$PA/.env.op" "demo · CHIAVE_UNO"); e=$?; tieni "$u"
controlla "rilancio: esce con 0 e non sposta di nuovo" sh -c "test $e -eq 0 && ! grep -q 'item\] \[move' '$T/op/args'"
controlla "rilancio: riferimento sistemato grazie al giornale" grep -qxF "CHIAVE_UNO=op://agenti-auto/$N1/credential" "$PA/.env.op"
: > "$T/op/rompi-move"
u=$(lancia "$KIT/sposta-in-auto.sh" --env-op "$PA/.env.op" "demo · RESTA"); e=$?; tieni "$u"
controlla "op item move che fallisce: errore" test "$e" -ne 0
rm -f "$T/op/rompi-move"
u=$(lancia "$KIT/sposta-in-auto.sh" --vault-sbagliato x 2>&1); e=$?
controlla "opzione non prevista: errore" test "$e" -eq 2

echo "8. op-auto"
: > "$T/op/args"; : > "$T/op/ambiente"
FIGLIO="$T/figlio.sh"
cat > "$FIGLIO" <<'FINE'
#!/bin/bash
# Il comando del lavoro automatico: dice cosa vede, mai un valore.
if [ -n "${OP_SERVICE_ACCOUNT_TOKEN+x}" ]; then echo "figlio: OP_SERVICE_ACCOUNT_TOKEN presente"; else echo "figlio: OP_SERVICE_ACCOUNT_TOKEN assente"; fi
if env | grep -q 'TOKEN-FINTO'; then echo "figlio: token nell'ambiente"; else echo "figlio: nessun token nell'ambiente"; fi
[ "${CHIAVE_UNO:-}" = "VALORE-RISOLTO-FINTO" ] && echo "figlio: CHIAVE_UNO risolta"
echo "figlio: argomenti $#: [$1] [$2]"
exit "${ESCI:-0}"
FINE
chmod +x "$FIGLIO"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" "uno due" tre); e=$?; tieni "$u"
controlla "esce con 0" test "$e" -eq 0
contiene "il comando riceve la variabile risolta" "$u" "figlio: CHIAVE_UNO risolta"
contiene "il comando NON riceve OP_SERVICE_ACCOUNT_TOKEN" "$u" "figlio: OP_SERVICE_ACCOUNT_TOKEN assente"
contiene "nessun token nell'ambiente del comando" "$u" "figlio: nessun token nell'ambiente"
contiene "gli argomenti con spazi arrivano interi" "$u" "figlio: argomenti 2: [uno due] [tre]"
contiene "op run ha avuto il token nel suo ambiente" "$(cat "$T/op/ambiente")" "run --env-file=$PA/.env.op: token nell'ambiente"
manca "il token non è negli argomenti di op" "$(cat "$T/op/args")" "$S"
manca "il token non è nell'uscita" "$u" "$S"
u=$(ESCI=7 lancia "$KIT/op-auto" --env-file="$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "il codice d'uscita del comando passa (7)" test "$e" -eq 7
manca "comando fallito: non dà la colpa a op" "$u" "op run è fallito"
u=$(printf 'riga da stdin\n' | lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- /bin/cat); tieni "$u"
contiene "lo stdin arriva al comando" "$u" "riga da stdin"
ln -s "$KIT/op-auto" "$T/collegamento"
u=$(lancia "$T/collegamento" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "funziona anche da un collegamento simbolico" test "$e" -eq 0
u=$(OP_SERVICE_ACCOUNT_TOKEN="ops_$S-ereditato" lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); tieni "$u"
contiene "un token ereditato dall'ambiente non arriva al comando" "$u" "figlio: nessun token nell'ambiente"

printf 'RESTA=op://agenti/%s/credential\n' "$ID3" > "$PB/.env.op"
u=$(lancia "$KIT/op-auto" --env-file "$PB/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "riferimento a una voce rimasta in agenti: errore" test "$e" -ne 0
contiene "spiega che op è fallito prima del comando" "$u" "op run è fallito prima di lanciare il comando"
manca "e il comando non è partito" "$u" "figlio:"
: > "$T/op/scaduto"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "token rifiutato da op (scaduto o revocato): errore" test "$e" -ne 0
contiene "dice come rinnovare" "$u" "crea-auto.sh --rinnova"
contiene "mostra la scadenza del registro" "$u" "scadenza a registro: 2027-05-30"
manca "nessun token nel messaggio" "$u" "$S"
rm -f "$T/op/scaduto"

: > "$T/op/args"
OGGI_PROVA="2027-06-02"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "scaduto secondo il registro: esce con 4" test "$e" -eq 4
contiene "dice la data" "$u" "scaduto il 2027-05-30"
controlla "e non chiama op (nessuna lettura consumata)" test ! -s "$T/op/args"
u=$(lancia "$KIT/op-auto" --stato); e=$?; tieni "$u"
controlla "--stato: scaduto, esce con 4" sh -c "test $e -eq 4 && ! test -s '$T/op/args'"
OGGI_PROVA="2027-05-25"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "a 5 giorni dalla scadenza funziona ancora" test "$e" -eq 0
contiene "ma avvisa" "$u" "il token scade il 2027-05-30 (tra 5 giorni)"
OGGI_PROVA="2027-03-01"
u=$(lancia "$KIT/op-auto" --stato); e=$?; tieni "$u"
controlla "--stato: tutto a posto, esce con 0" test "$e" -eq 0
contiene "--stato: dice la scadenza" "$u" "scade il 2027-05-30 (tra 90 giorni)"
manca "--stato: nessun token" "$u" "$S"
u=$(lancia "$KIT/op-auto" --limiti); e=$?; tieni "$u"
contiene "--limiti: mostra la tabella di op" "$u" "read_write    1000"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op"); e=$?
controlla "senza comando: uso, esce con 2" test "$e" -eq 2
u=$(lancia "$KIT/op-auto" --env-file "$T/non-esiste" -- true); e=$?
controlla "file che manca: esce con 2" test "$e" -eq 2

: > "$T/bloccato"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "Portachiavi bloccato: esce con 3" test "$e" -eq 3
rm -f "$T/bloccato"
: > "$T/op/args"
cp "$T/portachiavi" "$T/portachiavi.tieni"; : > "$T/portachiavi"
u=$(lancia "$KIT/op-auto" --env-file "$PA/.env.op" -- "$FIGLIO" a b); e=$?; tieni "$u"
controlla "token mancante: esce con 3" test "$e" -eq 3
contiene "dice come crearlo" "$u" "crea-auto.sh"
controlla "e non chiama op" test ! -s "$T/op/args"
manca "il comando non è partito" "$u" "figlio:"
u=$(lancia "$KIT/op-auto" --stato); e=$?; tieni "$u"
controlla "--stato senza token: esce con 3" test "$e" -eq 3
cp "$T/portachiavi.tieni" "$T/portachiavi"; rm -f "$T/portachiavi.tieni"

echo "9. Nessun token da nessuna parte"
manca "tutte le uscite degli script" "$TUTTO" "$S"
manca "argomenti di op, tutti i giri" "$(cat "$T/op/args")" "$S"
manca "argomenti di security, tutti i giri" "$(cat "$T/security.args")" "$S"
contiene "il token è passato dallo stdin di security" "$(cat "$T/security.stdin")" "$S"
# Il token può stare solo nel Portachiavi finto, nello stdin registrato e nel file dell'op finto.
controlla "nessun file con un token fuori dal Portachiavi finto" sh -c "! grep -rl -- '$S' '$T' | grep -v -e '/portachiavi\$' -e '/security\\.stdin\$' -e '/op/sa-token\$' -e '/bin/op\$' -e '/figlio\\.sh\$' | grep -q ."
controlla "nessun file temporaneo di op-auto rimasto" sh -c "! ls '${TMPDIR:-/tmp}'/op-auto.* 2>/dev/null | grep -q ."

echo
echo "Risultato: $OK ok, $KO errori"
[ "$KO" -eq 0 ]
