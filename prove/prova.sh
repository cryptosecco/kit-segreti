#!/bin/bash
# prove/prova.sh: prova tutto il kit su cartelle finte in $TMPDIR.
# Non tocca progetti veri, il Portachiavi vero, ~/.config né 1Password.
set -u

KIT=$(cd "$(dirname "$0")/.." && pwd)
BASH_PROVA=${BASH_PROVA:-/bin/bash}
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-segreti-prova.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
FINTO="FINTO-VALORE-123"
OK=0
KO=0

bene() { OK=$((OK + 1)); echo "  ok   $1"; }
male() { KO=$((KO + 1)); echo "  ERR  $1"; }
# controlla "descrizione" comando...  -> ok se il comando riesce
controlla() { d=$1; shift; if "$@" >/dev/null 2>&1; then bene "$d"; else male "$d"; fi; }
# contiene "descrizione" "testo" "cosa cercare"
contiene() { case "$2" in *"$3"*) bene "$1" ;; *) male "$1" ;; esac; }
manca() { case "$2" in *"$3"*) male "$1" ;; *) bene "$1" ;; esac; }

echo "Bash di prova: $("$BASH_PROVA" --version | head -1)"

echo "1. Sintassi e JSON"
for s in applica.sh ruota.sh inventario.sh importa-env.sh importa-portachiavi.sh verifica.sh lib/op-comune.sh registro/scadenze.sh hook/pre-commit prove/prova.sh prove/prova-migrazione.sh; do
  controlla "bash -n $s" "$BASH_PROVA" -n "$KIT/$s"
done
controlla "claude-settings.json è JSON valido" jq -e . "$KIT/modelli/claude-settings.json"
controlla "registro.example.json è JSON valido" jq -e . "$KIT/registro/registro.example.json"
controlla ".env.op.example ha solo riferimenti op://" sh -c "! grep -v -E '^[[:space:]]*(#|\$)' '$KIT/modelli/.env.op.example' | grep -v -E '^[A-Za-z_][A-Za-z0-9_]*=op://agenti/'"

echo "2. applica.sh"
P="$T/progetto"
mkdir -p "$P"
git -C "$P" init -q
git -C "$P" config user.email prova@example.invalid
git -C "$P" config user.name Prova
printf 'node_modules' > "$P/.gitignore"          # senza a capo finale
printf 'ESEMPIO_KEY_SECRET=%s\n' "$FINTO" > "$P/.env"
u1=$("$BASH_PROVA" "$KIT/applica.sh" "$P" 2>&1)
contiene "primo giro: aggiunge il blocco" "$u1" "+ .gitignore"
contiene "primo giro: copia .env.op.example" "$u1" "+ .env.op.example"
contiene "primo giro: copia l'hook" "$u1" "+ hook pre-commit"
controlla "la riga che c'era è intatta" grep -qx 'node_modules' "$P/.gitignore"
controlla ".env è ignorato" git -C "$P" check-ignore -q .env
controlla ".env.local è ignorato" git -C "$P" check-ignore -q .env.local
controlla "chiave.pem è ignorato" git -C "$P" check-ignore -q chiave.pem
controlla ".env.example NON è ignorato" sh -c "! git -C '$P' check-ignore -q .env.example"
controlla ".env.op NON è ignorato" sh -c "! git -C '$P' check-ignore -q .env.op"
controlla ".env.op.example NON è ignorato" sh -c "! git -C '$P' check-ignore -q .env.op.example"
controlla "l'hook è eseguibile" test -x "$P/.git/hooks/pre-commit"
somma1=$(cat "$P/.gitignore" "$P/.env.op.example" "$P/.git/hooks/pre-commit" | cksum)
u2=$("$BASH_PROVA" "$KIT/applica.sh" "$P" 2>&1)
somma2=$(cat "$P/.gitignore" "$P/.env.op.example" "$P/.git/hooks/pre-commit" | cksum)
controlla "secondo giro: nessun file cambia (idempotente)" test "$somma1" = "$somma2"
manca "secondo giro: non aggiunge niente" "$u2" "  + "
controlla "il blocco c'è una volta sola" test "$(grep -c '>>> kit-segreti' "$P/.gitignore")" = 1
manca "applica.sh non stampa valori" "$u1$u2" "$FINTO"

P2="$T/progetto2"
mkdir -p "$P2"
git -C "$P2" init -q
echo "MIO=1" > "$P2/.env.op.example"
printf '#!/bin/sh\nexit 0\n' > "$P2/.git/hooks/pre-commit"
u3=$("$BASH_PROVA" "$KIT/applica.sh" "$P2" 2>&1)
controlla "non sovrascrive .env.op.example" grep -qx 'MIO=1' "$P2/.env.op.example"
controlla "non sovrascrive un hook che c'è già" sh -c "! grep -q kit-segreti '$P2/.git/hooks/pre-commit'"
contiene "avvisa dell'hook che c'è già" "$u3" "ne esiste un altro"

P3="$T/senza-git"
mkdir -p "$P3"
u4=$("$BASH_PROVA" "$KIT/applica.sh" "$P3" 2>&1)
contiene "senza git: lo dice e non installa l'hook" "$u4" "non è un repository git"
controlla "senza git: il .gitignore viene creato" grep -q '>>> kit-segreti' "$P3/.gitignore"
controlla "cartella che non esiste: errore" sh -c "! '$BASH_PROVA' '$KIT/applica.sh' '$T/non-esiste'"

echo "3. hook pre-commit"
# PATH senza gitleaks vero: solo gli strumenti di sistema.
PATH_BASE="/usr/bin:/bin"
echo "ciao" > "$P/a.txt"
git -C "$P" add a.txt .gitignore .env.op.example
u5=$(cd "$P" && PATH="$PATH_BASE" git commit -q -m prova 2>&1)
e5=$?
controlla "senza gitleaks il commit si ferma" test "$e5" -ne 0
contiene "senza gitleaks: dice come installarlo" "$u5" "brew install gitleaks"
contiene "senza gitleaks: ricorda di controllare che cosa si installa" "$u5" "controlla che cosa installi"

# gitleaks finto: registra gli argomenti ed esce con il codice scritto in un file.
FALSO="$T/bin"
mkdir -p "$FALSO"
cat > "$FALSO/gitleaks" <<FINE
#!/bin/sh
echo "\$*" >> "$T/gitleaks.args"
case "\$*" in *--help*) exit 0 ;; esac
exit \$(cat "$T/gitleaks.esito")
FINE
chmod +x "$FALSO/gitleaks"
echo 0 > "$T/gitleaks.esito"
controlla "con gitleaks pulito il commit passa" sh -c "cd '$P' && PATH='$FALSO:$PATH_BASE' git commit -q -m prova"
controlla "gitleaks è chiamato con --staged e --redact" grep -q -e '--staged --redact' "$T/gitleaks.args"
echo 1 > "$T/gitleaks.esito"
echo "altro" > "$P/b.txt"
git -C "$P" add b.txt
controlla "se gitleaks trova qualcosa il commit si ferma" sh -c "cd '$P' && ! PATH='$FALSO:$PATH_BASE' git commit -q -m prova2"
echo 0 > "$T/gitleaks.esito"
git -C "$P" add -f .env
u6=$(cd "$P" && PATH="$FALSO:$PATH_BASE" git commit -q -m prova3 2>&1)
e6=$?
controlla "un .env forzato in staging ferma il commit" test "$e6" -ne 0
contiene "dice quale file è vietato" "$u6" "file vietato in staging: .env"
manca "l'hook non stampa valori" "$u5$u6" "$FINTO"
git -C "$P" reset -q

echo "4. scadenze.sh"
R="$T/registro.json"
cat > "$R" <<'FINE'
{ "versione": 1, "voci": [
  { "nome": "scaduta", "progetto": "p", "vault": "agenti", "voce": "v1", "scadenza": "2026-12-01", "link_rotazione": "https://esempio.invalid/1", "tetto_spesa": "5 USD" },
  { "nome": "oggi", "progetto": "p", "vault": "agenti", "voce": "v2", "scadenza": "2026-12-10", "link_rotazione": "https://esempio.invalid/2", "tetto_spesa": "5 USD" },
  { "nome": "domani", "progetto": "p", "vault": "agenti", "voce": "v3", "scadenza": "2026-12-11", "link_rotazione": "https://esempio.invalid/3" },
  { "nome": "sette", "progetto": "p", "vault": "agenti", "voce": "v4", "scadenza": "2026-12-17", "link_rotazione": "https://esempio.invalid/4" },
  { "nome": "quattordici", "progetto": "p", "vault": "agenti", "voce": "v5", "scadenza": "2026-12-24", "link_rotazione": "https://esempio.invalid/5" },
  { "nome": "quindici", "progetto": "p", "vault": "agenti", "voce": "v6", "scadenza": "2026-12-25", "link_rotazione": "https://esempio.invalid/6" },
  { "nome": "rotta", "progetto": "p", "vault": "agenti", "voce": "v7", "scadenza": "presto" },
  { "nome": "con-valore", "progetto": "p", "vault": "agenti", "voce": "v8", "scadenza": "2027-06-01", "valore": "FINTO-VALORE-123" }
] }
FINE
for JQ_DIR in /usr/bin /opt/homebrew/bin; do
  [ -x "$JQ_DIR/jq" ] || continue
  s=$(PATH="$JQ_DIR:/usr/bin:/bin" KIT_OGGI=2026-12-10 "$BASH_PROVA" "$KIT/registro/scadenze.sh" --registro "$R" 2>&1)
  v="jq di $JQ_DIR"
  sezione() { printf '%s\n' "$s" | awk -v t="$1" '$0==t{f=1;next} /^[A-Z]/{f=0} f'; }
  contiene "$v: scaduta tra le SCADUTE" "$(sezione SCADUTE)" "- scaduta |"
  contiene "$v: scaduta da 9 giorni" "$s" "scaduta da 9 giorni"
  contiene "$v: oggi entro 1 giorno" "$(sezione 'ENTRO 1 GIORNO')" "- oggi |"
  contiene "$v: domani entro 1 giorno" "$(sezione 'ENTRO 1 GIORNO')" "- domani |"
  contiene "$v: sette entro 7 giorni" "$(sezione 'ENTRO 7 GIORNI')" "- sette |"
  contiene "$v: quattordici entro 14 giorni" "$(sezione 'ENTRO 14 GIORNI')" "- quattordici |"
  manca "$v: quindici non compare tra le scadenze" "$s" "- quindici |"
  contiene "$v: stampa il link" "$s" "ruota: https://esempio.invalid/4"
  contiene "$v: segnala la data non valida" "$(sezione 'SENZA SCADENZA VALIDA (serve YYYY-MM-DD)')" "- rotta"
  contiene "$v: segnala il campo non previsto" "$s" 'con-valore: campo "valore"'
  manca "$v: non stampa il valore finito per sbaglio nel registro" "$s" "$FINTO"
done
s2=$(KIT_OGGI=2026-01-01 "$BASH_PROVA" "$KIT/registro/scadenze.sh" --registro "$KIT/registro/registro.example.json" 2>&1)
contiene "registro d'esempio, niente in scadenza" "$s2" "Nessuna voce scade entro 14 giorni."
controlla "registro che non esiste: errore" sh -c "! '$BASH_PROVA' '$KIT/registro/scadenze.sh' --registro '$T/no.json'"
echo "non json" > "$T/rotto.json"
controlla "registro rotto: errore" sh -c "! '$BASH_PROVA' '$KIT/registro/scadenze.sh' --registro '$T/rotto.json'"

echo "5. ruota.sh"
r1=$("$BASH_PROVA" "$KIT/ruota.sh" --registro "$R" --non-aprire sette 2>&1)
contiene "stampa il comando open" "$r1" "open 'https://esempio.invalid/4'"
contiene "spiega op item edit" "$r1" "op item edit v4 --vault agenti"
contiene "ricorda di revocare la vecchia" "$r1" "Revoca la chiave vecchia"
r2=$("$BASH_PROVA" "$KIT/ruota.sh" --registro "$R" --non-aprire con-valore 2>&1)
manca "non stampa mai un valore, nemmeno se è nel registro" "$r2" "$FINTO"
controlla "nome che non c'è: errore" sh -c "! '$BASH_PROVA' '$KIT/ruota.sh' --registro '$R' --non-aprire boh"
cat > "$T/cattivo.json" <<'FINE'
{ "voci": [ { "nome": "x", "vault": "agenti", "voce": "v", "link_rotazione": "file:///etc/passwd" },
            { "nome": "y", "vault": "agenti", "voce": "v", "link_rotazione": "https://a.invalid/'; touch PWN; '" } ] }
FINE
r3=$("$BASH_PROVA" "$KIT/ruota.sh" --registro "$T/cattivo.json" x 2>&1)
contiene "link non https: non lo apre" "$r3" "manca un link https valido"
r4=$("$BASH_PROVA" "$KIT/ruota.sh" --registro "$T/cattivo.json" y 2>&1)
contiene "link con apici: non lo apre" "$r4" "manca un link https valido"

echo "6. inventario.sh"
I="$T/inv"
mkdir -p "$I/progetti/app/sub" "$I/progetti/app/node_modules/x" "$I/progetti/con spazio" "$I/config/gh" "$I/config/strumento"
git -C "$I/progetti/app" init -q
cat > "$I/progetti/app/.env" <<FINE
# commento con SEGRETO_NEL_COMMENTO=$FINTO
ESEMPIO_KEY_SECRET=$FINTO
export OPENAI_API_KEY="$FINTO"
  VUOTA=
DB_URL = postgres://utente:$FINTO@host/db
FINE
echo ".env" > "$I/progetti/app/.gitignore"
printf 'ESEMPIO_KEY_SECRET=op://agenti/esempio/key-secret\n' > "$I/progetti/app/.env.op"
printf 'TRACCIATA=%s\n' "$FINTO" > "$I/progetti/app/sub/.env.production"
git -C "$I/progetti/app" add -f sub/.env.production
printf 'NASCOSTA=%s\n' "$FINTO" > "$I/progetti/app/node_modules/x/.env"
printf 'CON_SPAZIO=%s\n' "$FINTO" > "$I/progetti/con spazio/.env.local"
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\n%s\n-----END OPENSSH PRIVATE KEY-----\n' "$FINTO" > "$I/config/strumento/dati.txt"
printf 'oauth_token: %s\n' "$FINTO" > "$I/config/gh/hosts.yml"
printf '%s\n' "$FINTO" > "$I/config/strumento/api_token"
echo "colore=blu" > "$I/config/strumento/impostazioni.conf"
cat > "$I/dump.txt" <<FINE
keychain: "/Users/finto/Library/Keychains/login.keychain-db"
version: 512
class: "genp"
attributes:
    0x00000007 <blob>="progetto-demo-esempio"
    0x00000008 <blob>=<NULL>
    "acct"<blob>="account-finto"
    "svce"<blob>="servizio-finto"
keychain: "/Users/finto/Library/Keychains/login.keychain-db"
version: 512
class: "genp"
attributes:
    0x00000007 <blob>="com.apple.cosa.di.sistema"
    "acct"<blob>="x"
keychain: "/Users/finto/Library/Keychains/login.keychain-db"
version: 512
class: "inet"
attributes:
    0x00000007 <blob>="sito.esempio.invalid"
    "acct"<blob>="utente-web"
keychain: "/Users/finto/Library/Keychains/login.keychain-db"
version: 512
class: "genp"
attributes:
    0x00000007 <blob>=0x43686961766520C3A8  "Chiave \303\250"
    "acct"<blob>="y"
data:
"$FINTO"
FINE
v=$("$BASH_PROVA" "$KIT/inventario.sh" --config "$I/config" --dump-portachiavi "$I/dump.txt" "$I/progetti" "$I/non-esiste" 2>&1)
manca "NESSUN valore nell'uscita" "$v" "$FINTO"
manca "nessun pezzo di valore (utente del DB)" "$v" "utente:"
contiene "nome con valore" "$v" "ESEMPIO_KEY_SECRET  [VALORE]"
contiene "nome con export" "$v" "OPENAI_API_KEY  [VALORE]"
contiene "variabile vuota" "$v" "VUOTA  [vuoto]"
contiene "nome con spazi attorno all'uguale" "$v" "DB_URL  [VALORE]"
manca "le righe di commento sono saltate" "$v" "SEGRETO_NEL_COMMENTO"
contiene "riferimento op://" "$v" "ESEMPIO_KEY_SECRET  [op://]"
contiene "file tracciato da git segnalato" "$v" ".env.production  (-rw"
contiene "stato: tracciato" "$v" "TRACCIATO DA GIT"
contiene "stato: ignorato" "$v" "ignorato da git"
contiene "cartella con spazio nel nome" "$v" "CON_SPAZIO  [VALORE]"
manca "node_modules è saltato" "$v" "NASCOSTA"
contiene "cartella che non esiste: lo dice" "$v" "(non esiste: $I/non-esiste)"
contiene "portachiavi: etichetta di progetto" "$v" "- progetto-demo-esempio"
contiene "portachiavi: etichetta in forma esadecimale" "$v" "- Chiave"
manca "portachiavi: niente voci di sistema" "$v" "com.apple.cosa"
manca "portachiavi: niente account" "$v" "account-finto"
manca "portachiavi: niente password internet" "$v" "sito.esempio.invalid"
contiene "config: file con chiave privata PEM" "$v" "dati.txt  [contiene una chiave privata PEM]"
contiene "config: hosts.yml di gh" "$v" "hosts.yml  [nome]"
contiene "config: file con token nel nome" "$v" "api_token  [nome]"
manca "config: file normale non elencato" "$v" "impostazioni.conf"
v2=$("$BASH_PROVA" "$KIT/inventario.sh" --config "$I/config" --senza-portachiavi "$I/progetti" 2>&1)
contiene "--senza-portachiavi salta il Portachiavi" "$v2" "(saltato)"

echo "7. Migrazione (prove/prova-migrazione.sh, con op e security finti)"
m=$(BASH_PROVA="$BASH_PROVA" "$BASH_PROVA" "$KIT/prove/prova-migrazione.sh" 2>&1)
em=$?
controlla "prova-migrazione.sh: $(printf '%s\n' "$m" | tail -1)" test "$em" -eq 0
[ "$em" -eq 0 ] || printf '%s\n' "$m" | grep 'ERR'

echo "8. Lavori automatici (prove/prova-auto.sh, con op e security finti)"
m=$(BASH_PROVA="$BASH_PROVA" "$BASH_PROVA" "$KIT/prove/prova-auto.sh" 2>&1)
em=$?
controlla "prova-auto.sh: $(printf '%s\n' "$m" | tail -1)" test "$em" -eq 0
[ "$em" -eq 0 ] || printf '%s\n' "$m" | grep 'ERR'

echo "9. Lanciatore (prove/prova-lanciatore.sh, con op, osascript, script e sudo finti)"
m=$(BASH_PROVA="$BASH_PROVA" "$BASH_PROVA" "$KIT/prove/prova-lanciatore.sh" 2>&1)
em=$?
controlla "prova-lanciatore.sh: $(printf '%s\n' "$m" | tail -1)" test "$em" -eq 0
[ "$em" -eq 0 ] || printf '%s\n' "$m" | grep 'ERR'

echo
echo "Risultato: $OK ok, $KO errori"
[ "$KO" -eq 0 ]
