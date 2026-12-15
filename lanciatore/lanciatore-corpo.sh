# lanciatore-corpo.sh: il lavoro del lanciatore. Lo carica «lanciatore», che fissa i percorsi
# (CODICE, ELENCO, IO, OP_BIN, JQ, OSASCRIPT, PTY, UID_ATTESO, STATO, TMP_LAVORO). Non si lancia da solo.
#
# Che cosa considera fidato e che cosa no:
#   fidato      il codice e l'elenco dei comandi, se sono di root e non scrivibili da altri;
#   non fidato  tutto quello che sta in una cartella del proprietario: la coda, il .env.op del
#               progetto, l'ambiente del processo. Un agente lo può cambiare.
# Per questo: i percorsi sono fissi, l'ambiente viene svuotato, di una richiesta si accettano
# solo due nomi (progetto e id del comando) da cercare nell'elenco, e i riferimenti op://
# vanno a op nell'ambiente, non in un file che qualcuno potrebbe cambiare dopo l'avviso.
# Non legge e non scrive mai un valore: vede solo nomi e riferimenti.
#
# Docs di 1Password controllati a dicembre 2026:
#   https://www.1password.dev/cli/app-integration-security/   (sessione = tty + ora d'avvio, 10 minuti)
#   https://www.1password.dev/cli/reference/commands/run/     (riferimenti nell'ambiente, copertura dell'uscita)
#   https://www.1password.dev/cli/reference/commands/signout/
#   https://www.1password.dev/cli/secret-reference-syntax/
set -u
umask 077

CASSAFORTE_PREDEFINITA="agenti"
PATH_COMANDI_PREDEFINITO="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
SCADENZA_RICHIESTA=600       # secondi: una richiesta più vecchia non viene mostrata
ATTESA_AVVISO=120            # secondi: poi l'avviso si chiude e vale come rifiuto
ATTESA_AVVIO=180             # secondi: quanto si aspetta Touch ID prima di passare alla richiesta dopo
PAUSA=2                      # secondi tra due letture della coda
MAX_RICHIESTA=2048           # byte
MAX_ENV_OP=65536             # byte
MAX_VARIABILI=100
MAX_PER_GIRO=20              # richieste trattate in una lettura della coda
MAX_AVVISI=6                 # avvisi mostrati in 10 minuti: oltre, le richieste vengono rifiutate
AVVISI_RECENTI=""            # quando sono stati mostrati gli ultimi avvisi (secondi dall'epoca)

RE_RICHIESTA='^[0-9]{8}-[0-9]{6}-[0-9]{1,7}-[0-9]{1,5}\.json$'
RE_PROGETTO='^[a-z0-9][a-z0-9._-]{0,63}$'
RE_COMANDO='^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
RE_VARIABILE='^[A-Za-z_][A-Za-z0-9_]{0,127}$'
RE_FILE_ENV='^\.env\.op[A-Za-z0-9._-]{0,40}$'

# Dentro op run: lascia il segno che il comando sta per partire, chiude l'autorizzazione di
# 1Password per questo terminale (op signout) e passa al comando. I valori sono già stati letti.
PASSAGGIO='echo avviato > "$0" || exit 126; "$1" signout >/dev/null 2>&1; shift; exec "$@"'

adesso() { /bin/date '+%Y-%m-%d %H:%M:%S'; }
diario() { printf '%s %s\n' "$(adesso)" "$*" >> "$STATO/lanciatore.log" 2>/dev/null; }
# Per i testi che arrivano da fuori: solo caratteri innocui, al massimo 60 (o quanti ne dice $2).
pulisci() { printf '%s' "$1" | LC_ALL=C /usr/bin/tr -cd 'A-Za-z0-9 ._@:,()-' | /usr/bin/cut -c1-"${2:-60}"; }

# --- Ambiente: si butta via tutto quello che arriva da launchd e si rimette il minimo. ---
ambiente_pulito() {
  local v
  IFS=$' \t\n'
  for v in $(compgen -e); do
    case "$v" in
      ""|*[!A-Za-z0-9_]*) continue ;;
      # I percorsi fissati da «lanciatore» restano, ma non vanno ai programmi lanciati.
      CODICE|ELENCO|IO|OP_BIN|JQ|OSASCRIPT|PTY|UID_ATTESO|STATO|TMP_LAVORO) export -n "$v"; continue ;;
    esac
    unset "$v" 2>/dev/null
  done
  PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH
  UTENTE=$(/usr/bin/id -un) || return 1
  case "$UTENTE" in ""|*[!A-Za-z0-9._-]*) return 1 ;; esac
  eval "CASA=~$UTENTE"
  [ -d "$CASA" ] || return 1
  HOME=$CASA; USER=$UTENTE; LOGNAME=$UTENTE; LANG=en_US.UTF-8; export HOME USER LOGNAME LANG
  TMP_UTENTE=${TMP_LAVORO:-}
  [ -n "$TMP_UTENTE" ] || TMP_UTENTE=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR 2>/dev/null)
  [ -d "$TMP_UTENTE" ] || TMP_UTENTE=/tmp
  TMPDIR=$TMP_UTENTE; export TMPDIR
}

# --- Proprietà dei file fidati ---
# proprieta_ok <percorso> <file|cartella|antenato>: stampa il difetto e torna 1 se non va.
proprieta_ok() {
  local p=$1 tipo=$2 m u perm s g o
  if [ "$tipo" != "antenato" ] && [ -L "$p" ]; then echo "$p è un collegamento simbolico"; return 1; fi
  case "$tipo" in
    file) [ -f "$p" ] || { echo "$p manca"; return 1; } ;;
    *) [ -d "$p" ] || { echo "$p manca"; return 1; } ;;
  esac
  m=$(/usr/bin/stat -f '%u %p' "$p" 2>/dev/null) || { echo "non riesco a leggere i permessi di $p"; return 1; }
  u=${m%% *}; perm="0000${m##* }"; perm=${perm: -4}
  s=${perm:0:1}; g=${perm:2:1}; o=${perm:3:1}
  if [ "$tipo" = "antenato" ]; then
    if [ "$u" != "0" ] && [ "$u" != "$UID_ATTESO" ]; then echo "$p è dell'utente $u, non di root"; return 1; fi
    # Una cartella con il bit «sticky» (come /tmp) non lascia rinominare i file degli altri.
    if [ $(( s & 1 )) -eq 1 ]; then return 0; fi
  elif [ "$u" != "$UID_ATTESO" ]; then
    echo "$p è dell'utente $u, deve essere dell'utente $UID_ATTESO (root)"; return 1
  fi
  if [ $(( g & 2 )) -ne 0 ] || [ $(( o & 2 )) -ne 0 ]; then
    echo "$p è scrivibile da altri (permessi $perm)"; return 1
  fi
}
antenati_ok() {       # <cartella>: controlla tutte le cartelle sopra, fino a /
  local d
  d=$(cd -P "$1" 2>/dev/null && pwd -P) || { echo "$1 manca"; return 1; }
  while [ "$d" != "/" ]; do
    d=$(/usr/bin/dirname "$d")
    proprieta_ok "$d" antenato || return 1
  done
}
# Stampa il primo difetto e torna 1 se codice o elenco non sono al sicuro.
radice_ok() {
  local cartella_elenco
  cartella_elenco=$(/usr/bin/dirname "$ELENCO")
  proprieta_ok "$CODICE" cartella || return 1
  proprieta_ok "$IO" file || return 1
  proprieta_ok "$CODICE/lanciatore-corpo.sh" file || return 1
  proprieta_ok "$OP_BIN" file || return 1
  proprieta_ok "$cartella_elenco" cartella || return 1
  proprieta_ok "$ELENCO" file || return 1
  antenati_ok "$CODICE" || return 1
  antenati_ok "$cartella_elenco" || return 1
  "$JQ" -e 'type == "object" and (.progetti | type) == "object"' "$ELENCO" >/dev/null 2>&1 \
    || { echo "$ELENCO non è un JSON con l'oggetto \"progetti\""; return 1; }
}

# --- Esiti, registro, log ---
# esito_scrivi <id> <stato> <motivo> [uscita] [pid]: il file che l'agente legge. Mai valori.
esito_scrivi() {
  local id=$1 stato=$2 motivo=$3 uscita=${4:-} pid=${5:-}
  "$JQ" -n --arg id "$id" --arg s "$stato" --arg m "$motivo" --arg u "$uscita" --arg p "$pid" \
      --arg prog "${R_PROGETTO:-}" --arg c "${R_COMANDO:-}" --arg chi "${R_CHI:-}" \
      --arg log "$STATO/log/$id.log" --arg q "$(adesso)" \
      '{id: $id, stato: $s, motivo: $m, progetto: $prog, comando: $c, chi: $chi, aggiornato: $q, log: $log}
       + (if $u == "" then {} else {uscita: ($u | tonumber)} end)
       + (if $p == "" then {} else {pid: ($p | tonumber)} end)' \
    > "$STATO/esiti/.$id.tmp" 2>/dev/null && /bin/mv -f "$STATO/esiti/.$id.tmp" "$STATO/esiti/$id.json"
}
# registro_scrivi <id> <evento> <dettagli>: chi ha chiesto cosa e quando. Una riga per evento.
registro_scrivi() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(adesso)" "$1" "$2" "${R_CHI:-}" "${R_PROGETTO:-}" "${R_COMANDO:-}" "$3" \
    >> "$STATO/registro-avvii.tsv"
}
rifiuta() {           # <id> <motivo>: richiesta respinta prima dell'avviso
  esito_scrivi "$1" rifiutata "$2"
  registro_scrivi "$1" richiesta-rifiutata "$2"
  diario "richiesta $1 rifiutata: $2"
}

# --- Lettura del .env.op: solo nomi, riferimenti e configurazione in chiaro. ---
# Riempie V_NOMI[], V_TIPI[] (r = riferimento, c = in chiaro), V_VALORI[], V_N.
# In caso di errore mette il motivo in ERR (mai un valore) e torna 1.
nome_vietato() {
  case "$1" in
    # Variabili che cambierebbero bash, op (programma in Go) o il posto dove op cerca la sua configurazione.
    OP_*|DYLD_*|LD_*|BASH*|PATH|HOME|ENV|IFS|TMPDIR|USER|LOGNAME|SHELL|PS4|PROMPT_COMMAND|CDPATH|GLOBIGNORE|SHELLOPTS) return 0 ;;
    POSIXLY_CORRECT|XDG_*|SSL_CERT_*|GODEBUG|*_PROXY|*_proxy) return 0 ;;
  esac
  return 1
}
taglia() {
  local s=$1
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}
# rif_valido <riferimento> <cassaforte>: mette il nome della voce in RIF_VOCE.
rif_valido() {
  local r=${1#op://} cass=$2 parti resto p n=0
  RIF_VOCE=""
  case "$1" in op://*) ;; *) ERR="non è un riferimento op://"; return 1 ;; esac
  case "$r" in *"?"*) ERR="i riferimenti con «?» non sono previsti"; return 1 ;; esac
  case "$r" in ""|/*|*/|*//*) ERR="riferimento scritto male"; return 1 ;; esac
  case "$r" in *[!A-Za-z0-9._\ /-]*) ERR="riferimento con caratteri non previsti: usa l'id della voce"; return 1 ;; esac
  resto=$r
  while :; do
    p=${resto%%/*}; n=$((n + 1))
    case "$n" in
      1) [ "$p" = "$cass" ] || { ERR="punta fuori dalla cassaforte «${cass}»"; return 1; } ;;
      2) RIF_VOCE=$p ;;
    esac
    case "$resto" in */*) resto=${resto#*/} ;; *) break ;; esac
  done
  if [ "$n" -lt 3 ] || [ "$n" -gt 4 ]; then ERR="riferimento scritto male (servono cassaforte, voce e campo)"; return 1; fi
}
env_op_leggi() {
  local file=$1 cass=$2 riga nome valore n=0 i c fuori resto chiuso lung
  V_NOMI=(); V_TIPI=(); V_VALORI=(); V_VOCI=(); V_N=0; ERR=""
  while IFS= read -r riga || [ -n "$riga" ]; do
    n=$((n + 1))
    riga=${riga%$'\r'}
    riga=$(taglia "$riga")
    case "$riga" in ""|"#"*) continue ;; esac
    case "$riga" in "export "*|"export	"*) riga=$(taglia "${riga#export}") ;; esac
    case "$riga" in *=*) ;; *) ERR="riga $n: non è NOME=valore"; return 1 ;; esac
    nome=$(taglia "${riga%%=*}")
    valore=$(taglia "${riga#*=}")
    [[ $nome =~ $RE_VARIABILE ]] || { ERR="riga $n: nome di variabile non valido"; return 1; }
    if nome_vietato "$nome"; then ERR="riga $n: la variabile $nome non si può impostare da .env.op"; return 1; fi
    i=0
    while [ "$i" -lt "$V_N" ]; do
      [ "${V_NOMI[$i]}" != "$nome" ] || { ERR="riga $n: $nome compare due volte"; return 1; }
      i=$((i + 1))
    done
    case "$valore" in
      \"*)
        fuori=""; chiuso=0; i=1; lung=${#valore}
        while [ "$i" -lt "$lung" ]; do
          c=${valore:$i:1}
          case "$c" in
            "\\")
              i=$((i + 1)); c=${valore:$i:1}
              case "$c" in
                "\\"|'"'|'$') fuori="$fuori$c" ;;
                *) ERR="riga $n ($nome): sequenza con \\ non prevista, usa gli apici singoli"; return 1 ;;
              esac ;;
            '"') chiuso=1; i=$((i + 1)); break ;;
            '$') ERR="riga $n ($nome): un \$ tra virgolette verrebbe espanso, usa gli apici singoli"; return 1 ;;
            *) fuori="$fuori$c" ;;
          esac
          i=$((i + 1))
        done
        [ "$chiuso" -eq 1 ] || { ERR="riga $n ($nome): virgolette non chiuse"; return 1; }
        resto=$(taglia "${valore:$i}")
        case "$resto" in ""|"#"*) ;; *) ERR="riga $n ($nome): testo dopo le virgolette"; return 1 ;; esac
        valore=$fuori ;;
      \'*)
        resto=${valore#\'}
        case "$resto" in *\'*) ;; *) ERR="riga $n ($nome): apici non chiusi"; return 1 ;; esac
        fuori=${resto%%\'*}
        resto=$(taglia "${resto#*\'}")
        case "$resto" in ""|"#"*) ;; *) ERR="riga $n ($nome): testo dopo gli apici"; return 1 ;; esac
        valore=$fuori ;;
      "#"*) valore="" ;;
      *)
        valore=${valore%%[[:space:]]#*}
        valore=$(taglia "$valore")
        case "$valore" in
          *[!A-Za-z0-9_./:@%+,=?\&-]*) ERR="riga $n ($nome): valore con spazi o caratteri speciali, mettilo tra apici singoli"; return 1 ;;
        esac ;;
    esac
    case "$valore" in
      op://*)
        if ! rif_valido "$valore" "$cass"; then ERR="riga $n ($nome): $ERR"; return 1; fi
        V_TIPI[$V_N]=r; V_VOCI[$V_N]=$RIF_VOCE ;;
      *op://*) ERR="riga $n ($nome): un riferimento op:// deve essere tutto il valore"; return 1 ;;
      *) V_TIPI[$V_N]=c; V_VOCI[$V_N]="" ;;
    esac
    V_NOMI[$V_N]=$nome; V_VALORI[$V_N]=$valore; V_N=$((V_N + 1))
    [ "$V_N" -le "$MAX_VARIABILI" ] || { ERR="troppe variabili (più di $MAX_VARIABILI)"; return 1; }
  done < "$file"
}
sembra_id() {         # un id di 1Password: 26 lettere minuscole o cifre
  case "$1" in ""|*[!a-z0-9]*) return 1 ;; esac
  [ "${#1}" -eq 26 ]
}

# --- L'avviso: il solo punto in cui il proprietario vede comando, cartella e nomi delle voci. ---
# Torna 0 solo se viene premuto «Avvia». Chiuso, scaduto o fallito vale come rifiuto.
avviso() {
  local r
  r=$("$OSASCRIPT" \
    -e 'on run argv' \
    -e 'try' -e 'activate' -e 'end try' \
    -e 'set r to display dialog (item 1 of argv) with title "kit-segreti: avvio con chiavi di 1Password" buttons {"Rifiuta", "Avvia"} default button "Rifiuta" cancel button "Rifiuta" with icon caution giving up after '"$ATTESA_AVVISO" \
    -e 'if gave up of r then return "scaduto"' \
    -e 'return button returned of r' \
    -e 'end run' "$1" 2>/dev/null)
  [ "$r" = "Avvia" ]
}
avviso_semplice() {   # un messaggio con il solo «OK» (per dire che il lanciatore non parte)
  "$OSASCRIPT" -e 'on run argv' -e 'try' -e 'activate' -e 'end try' \
    -e 'display dialog (item 1 of argv) with title "kit-segreti" buttons {"OK"} default button "OK" with icon stop giving up after 60' \
    -e 'end run' "$1" >/dev/null 2>&1
}

# Freno: una raffica di richieste non deve diventare una raffica di avvisi da cliccare.
# Torna 1 se negli ultimi 10 minuti ne sono già stati mostrati MAX_AVVISI.
avviso_permesso() {
  local ora t tenuti="" n=0
  ora=$(/bin/date +%s)
  for t in $AVVISI_RECENTI; do
    if [ $(( ora - t )) -lt 600 ]; then tenuti="$tenuti $t"; n=$((n + 1)); fi
  done
  AVVISI_RECENTI=$tenuti
  [ "$n" -lt "$MAX_AVVISI" ] || return 1
  AVVISI_RECENTI="$AVVISI_RECENTI $ora"
}

# --- Una richiesta ---
tratta() {
  local f=$1 base id eta contenuto cartella file_env cass controllo percorso riga i k
  local argv=() n_argv=0 voci=() n_voci=0 chiaro="" testo righe_voci avviso_voce consentite mostrato lavoro
  base=${f##*/}
  if ! [[ $base =~ $RE_RICHIESTA ]] || [ -L "$f" ] || [ ! -f "$f" ]; then
    # Nome strano, cartella, collegamento: fuori dalla coda, senza leggerlo.
    k="$STATO/scartate/$(/bin/date +%Y%m%d-%H%M%S)-$$-$RANDOM"
    /bin/mv -f -- "$f" "$k" 2>/dev/null || /bin/rm -f -- "$f" 2>/dev/null
    diario "scartato dalla coda un file con nome non previsto: «$(pulisci "$base")»"
    return 0
  fi
  id=${base%.json}
  R_PROGETTO=""; R_COMANDO=""; R_CHI=""
  if [ -e "$STATO/esiti/$id.json" ]; then
    /bin/rm -f -- "$f"; diario "richiesta $id già trattata: ignorata"; return 0
  fi
  eta=$(( $(/bin/date +%s) - $(/usr/bin/stat -f %m "$f" 2>/dev/null || echo 0) ))
  if [ "$(/usr/bin/stat -f %z "$f" 2>/dev/null || echo 999999)" -gt "$MAX_RICHIESTA" ]; then
    /bin/rm -f -- "$f"; rifiuta "$id" "richiesta troppo grande"; return 0
  fi
  contenuto=$(/usr/bin/head -c "$MAX_RICHIESTA" "$f" 2>/dev/null)
  /bin/rm -f -- "$f"
  R_CHI=$(printf '%s' "$contenuto" | "$JQ" -r 'if type == "object" and (.chi | type) == "string" then .chi else "" end' 2>/dev/null)
  R_CHI=$(pulisci "$R_CHI"); [ -n "$R_CHI" ] || R_CHI="non dichiarato"
  R_PROGETTO=$(printf '%s' "$contenuto" | "$JQ" -r 'if type == "object" and (.progetto | type) == "string" then .progetto else "" end' 2>/dev/null)
  R_COMANDO=$(printf '%s' "$contenuto" | "$JQ" -r 'if type == "object" and (.comando | type) == "string" then .comando else "" end' 2>/dev/null)
  contenuto=""
  if ! [[ $R_PROGETTO =~ $RE_PROGETTO ]]; then R_PROGETTO=""; R_COMANDO=""; rifiuta "$id" "richiesta non valida: nome di progetto mancante o con caratteri non previsti"; return 0; fi
  if ! [[ $R_COMANDO =~ $RE_COMANDO ]]; then R_COMANDO=""; rifiuta "$id" "richiesta non valida: id del comando mancante o con caratteri non previsti"; return 0; fi
  if [ "$eta" -gt "$SCADENZA_RICHIESTA" ]; then rifiuta "$id" "richiesta scaduta (più vecchia di $SCADENZA_RICHIESTA secondi)"; return 0; fi

  # L'elenco si rilegge a ogni richiesta, e ogni volta si ricontrolla di chi è.
  if ! riga=$(radice_ok); then
    rifiuta "$id" "il lanciatore non si fida dei suoi file: $riga"; return 0
  fi
  if ! "$JQ" -e --arg p "$R_PROGETTO" '.progetti[$p] | type == "object"' "$ELENCO" >/dev/null 2>&1; then
    rifiuta "$id" "il progetto «${R_PROGETTO}» non è nell'elenco dei comandi"; return 0
  fi
  if ! "$JQ" -e --arg p "$R_PROGETTO" --arg c "$R_COMANDO" '.progetti[$p].comandi[$c] | type == "object"' "$ELENCO" >/dev/null 2>&1; then
    rifiuta "$id" "il comando «${R_COMANDO}» non è nell'elenco del progetto «${R_PROGETTO}»"; return 0
  fi
  if ! "$JQ" -e --arg p "$R_PROGETTO" --arg c "$R_COMANDO" '
        def testo_pulito: type == "string" and length > 0 and (test("[\\n\\r]") | not);
        .progetti[$p] as $x | $x.comandi[$c] as $y
        | ($x.cartella | testo_pulito) and ($x.cartella | startswith("/"))
        and ($y.argv | type) == "array" and ($y.argv | length) > 0 and all($y.argv[]; testo_pulito)
        and (($x.voci // []) | type) == "array" and all(($x.voci // [])[]; testo_pulito)
        and (($x.env_op // ".env.op") | testo_pulito) and (($x.path // "/usr/bin") | testo_pulito)
        and ((.cassaforte // "agenti") | testo_pulito)' "$ELENCO" >/dev/null 2>&1; then
    rifiuta "$id" "l'elenco dei comandi è scritto male per «${R_PROGETTO}» / «${R_COMANDO}»: lo sistema il proprietario"; return 0
  fi
  cartella=$("$JQ" -r --arg p "$R_PROGETTO" '.progetti[$p].cartella' "$ELENCO")
  file_env=$("$JQ" -r --arg p "$R_PROGETTO" '.progetti[$p].env_op // ".env.op"' "$ELENCO")
  percorso=$("$JQ" -r --arg p "$R_PROGETTO" --arg d "$PATH_COMANDI_PREDEFINITO" '.progetti[$p].path // $d' "$ELENCO")
  cass=$("$JQ" -r --arg d "$CASSAFORTE_PREDEFINITA" '.cassaforte // $d' "$ELENCO")
  controllo=$("$JQ" -r 'if .controllo_voci == false then 0 else 1 end' "$ELENCO")
  consentite=$("$JQ" -r --arg p "$R_PROGETTO" 'if (.progetti[$p].voci | type) == "array" then "si" else "no" end' "$ELENCO")
  while IFS= read -r riga; do argv[$n_argv]=$riga; n_argv=$((n_argv + 1)); done \
    < <("$JQ" -r --arg p "$R_PROGETTO" --arg c "$R_COMANDO" '.progetti[$p].comandi[$c].argv[]' "$ELENCO")
  [[ $file_env =~ $RE_FILE_ENV ]] || { rifiuta "$id" "l'elenco indica un file di riferimenti non previsto (deve chiamarsi .env.op...)"; return 0; }
  [ -d "$cartella" ] || { rifiuta "$id" "la cartella del progetto non c'è: $cartella"; return 0; }
  if [ -L "$cartella/$file_env" ] || [ ! -f "$cartella/$file_env" ]; then
    rifiuta "$id" "nella cartella del progetto manca $file_env (o è un collegamento simbolico)"; return 0
  fi
  if [ "$(/usr/bin/stat -f %z "$cartella/$file_env" 2>/dev/null || echo 9999999)" -gt "$MAX_ENV_OP" ]; then
    rifiuta "$id" "$file_env è troppo grande"; return 0
  fi

  # I riferimenti si leggono una volta sola, qui: quello che il proprietario vede nell'avviso è
  # quello che va a op, anche se dopo il file cambia.
  if ! env_op_leggi "$cartella/$file_env" "$cass"; then
    rifiuta "$id" "$file_env non va bene: $ERR"; return 0
  fi
  righe_voci=""
  i=0
  while [ "$i" -lt "$V_N" ]; do
    if [ "${V_TIPI[$i]}" = "r" ]; then
      k=${V_VOCI[$i]}
      if [ "$consentite" = "si" ] && ! "$JQ" -e --arg p "$R_PROGETTO" --arg v "$k" \
           '($v | ascii_downcase) as $w | any(.progetti[$p].voci[]; ascii_downcase == $w)' "$ELENCO" >/dev/null 2>&1; then
        rifiuta "$id" "la voce «${k}» (variabile ${V_NOMI[$i]}) non è tra quelle che l'elenco permette al progetto «${R_PROGETTO}»"; return 0
      fi
      voci[$n_voci]=$k; n_voci=$((n_voci + 1))
      if sembra_id "$k"; then avviso_voce="   [indicata per id: il nome si vede nel log dopo Touch ID]"
      else
        case "$(printf '%s' "$k" | /usr/bin/tr '[:upper:]' '[:lower:]')" in
          "$R_PROGETTO"-*) avviso_voce="" ;;
          *) avviso_voce="   [ATTENZIONE: non comincia con «$R_PROGETTO-»]" ;;
        esac
      fi
      righe_voci="$righe_voci  • $k  →  ${V_NOMI[$i]}$avviso_voce"$'\n'
    else
      chiaro="$chiaro ${V_NOMI[$i]}"
    fi
    i=$((i + 1))
  done
  if [ "$n_voci" -eq 0 ]; then
    rifiuta "$id" "$file_env non ha riferimenti op://: per questo comando il lanciatore non serve"; return 0
  fi

  mostrato=$(printf '%q ' "${argv[@]}")
  testo="Un agente chiede di avviare un comando con chiavi di 1Password.

Progetto:  $R_PROGETTO
Comando:   ${mostrato% }   (id: $R_COMANDO)
Cartella:  $cartella
Chi lo chiede:  $R_CHI   (lo dichiara chi chiede: non è verificato)
Richiesta: $id

Voci della cassaforte «${cass}» che verranno aperte (voce → variabile):
$righe_voci"
  [ -z "$chiaro" ] || testo="$testo
Variabili in chiaro da $file_env:$chiaro
"
  testo="$testo
Se premi «Avvia», 1Password chiede Touch ID. L'avviso di Touch ID non dice quali voci: valgono quelle scritte qui.
Se questo avvio non te lo aspetti, premi «Rifiuta» e rifiuta anche Touch ID."

  if ! avviso_permesso; then
    rifiuta "$id" "troppe richieste: già $MAX_AVVISI avvisi negli ultimi 10 minuti. Aspetta, e chiedi al proprietario prima di riprovare"; return 0
  fi
  esito_scrivi "$id" in-attesa "avviso mostrato al proprietario"
  diario "richiesta $id: avviso per $R_PROGETTO / $R_COMANDO (chi: $R_CHI; voci:$(printf ' %s' "${voci[@]}"))"
  if ! avviso "$testo"; then
    esito_scrivi "$id" rifiutata "il proprietario non ha confermato l'avviso (rifiutato, chiuso o scaduto dopo $ATTESA_AVVISO secondi)"
    registro_scrivi "$id" avviso-rifiutato "voci:$(printf ' %s' "${voci[@]}")"
    diario "richiesta $id: avviso non confermato"
    return 0
  fi
  registro_scrivi "$id" avviso-confermato "voci:$(printf ' %s' "${voci[@]}")"

  # Ambiente del comando: il minimo, più le variabili del .env.op. I riferimenti li risolve
  # op run, che li cerca nell'ambiente: nessun file da rileggere.
  local amb=() n_amb=0
  for riga in "HOME=$CASA" "USER=$UTENTE" "LOGNAME=$UTENTE" "PATH=$percorso" "LANG=en_US.UTF-8" "TMPDIR=$TMP_UTENTE" "SHELL=/bin/bash" "TERM=dumb"; do
    amb[$n_amb]=$riga; n_amb=$((n_amb + 1))
  done
  i=0
  while [ "$i" -lt "$V_N" ]; do
    amb[$n_amb]="${V_NOMI[$i]}=${V_VALORI[$i]}"; n_amb=$((n_amb + 1))
    i=$((i + 1))
  done

  lavoro=$(/usr/bin/mktemp -d "$TMP_UTENTE/kit-lanciatore.XXXXXX") || { rifiuta "$id" "mktemp fallito"; return 0; }
  {
    echo "# kit-segreti, richiesta $id del $(adesso)"
    echo "# progetto: $R_PROGETTO   comando: ${mostrato% } (id: $R_COMANDO)"
    echo "# cartella: $cartella   chi: $R_CHI (dichiarato)"
    echo "# voci:$(printf ' %s' "${voci[@]}")"
    echo "# Da qui in giù: controlli del lanciatore e uscita del comando, con la copertura di op run."
  } > "$STATO/log/$id.log"
  esito_scrivi "$id" in-avvio "confermato: 1Password chiede Touch ID"

  # In secondo piano: un comando può restare acceso per ore (un server di sviluppo).
  (
    # Un terminale finto nuovo per ogni avvio: l'autorizzazione di 1Password è legata al
    # terminale, quindi non si eredita da un avvio all'altro.
    "$PTY" -q -a -F "$STATO/log/$id.log" /usr/bin/env -i "${amb[@]}" \
      /bin/bash -p "$IO" --avvio "$lavoro" "$cass" "$controllo" "$cartella" "$n_voci" "${voci[@]}" "${argv[@]}" \
      </dev/null >/dev/null 2>&1 &
    figlio=$!
    visto=0
    while kill -0 "$figlio" 2>/dev/null; do
      if [ "$visto" -eq 0 ] && [ -s "$lavoro/avviato" ]; then
        visto=1
        esito_scrivi "$id" avviato "il comando è partito" "" "$figlio"
        registro_scrivi "$id" avviato "pid $figlio"
      fi
      /bin/sleep 1
    done
    wait "$figlio"; codice=$?
    fine=$(/usr/bin/head -n 1 "$lavoro/fine" 2>/dev/null)
    case "$fine" in
      "uscita "*)
        codice=${fine#uscita }
        case "$codice" in ""|*[!0-9]*) codice=1 ;; esac
        esito_scrivi "$id" finito "il comando è finito con codice $codice" "$codice"
        registro_scrivi "$id" finito "uscita $codice" ;;
      "errore "*)
        motivo=$(pulisci "${fine#errore }" 160)
        if /usr/bin/grep -q -i 'more than one item' "$STATO/log/$id.log" 2>/dev/null; then
          motivo="$motivo; op dice che un nome corrisponde a più voci (more than one item): tienine una sola o usa l'id"
          echo "kit-segreti: op ha trovato più voci con lo stesso nome. Tienine una sola in «${cass}», oppure metti l'id nel riferimento." >> "$STATO/log/$id.log"
        fi
        esito_scrivi "$id" errore "$motivo"
        registro_scrivi "$id" errore "$motivo" ;;
      *)
        esito_scrivi "$id" errore "avvio interrotto prima della fine (codice $codice)"
        registro_scrivi "$id" errore "avvio interrotto (codice $codice)" ;;
    esac
    echo fatto > "$lavoro/chiuso"
    /bin/sleep 3
    /bin/rm -rf "$lavoro"
  ) &

  # Prima di mostrare un altro avviso si aspetta che questo avvio abbia passato Touch ID:
  # così un avviso di Touch ID corrisponde sempre all'ultimo avviso confermato.
  i=0
  while [ "$i" -lt "$ATTESA_AVVIO" ]; do
    if [ -s "$lavoro/avviato" ] || [ -e "$lavoro/fine" ] || [ ! -d "$lavoro" ]; then break; fi
    /bin/sleep 1; i=$((i + 1))
  done
}

# --- Dentro il terminale finto: controllo delle voci, op run, op signout. ---
# --avvio <cartella di lavoro> <cassaforte> <controllo 0|1> <cartella> <n voci> <voce>... <comando>...
avvio() {
  local lavoro=$1 cass=$2 controllo=$3 cartella=$4 n=$5 voci=() i=0 v elenco trovate problemi=0 titolo e
  shift 5
  while [ "$i" -lt "$n" ]; do voci[$i]=$1; shift; i=$((i + 1)); done
  fine() { printf '%s\n' "$1" > "$lavoro/fine"; }
  cd "$cartella" 2>/dev/null || { echo "kit-segreti: non riesco a entrare in $cartella"; fine "errore cartella del progetto non accessibile"; exit 1; }

  if [ "$controllo" = "1" ] && [ "$n" -gt 0 ]; then
    # Una sola autorizzazione (Touch ID) per tutto l'avvio: l'elenco delle voci la chiede,
    # op run qui sotto la riusa perché gira nello stesso terminale.
    if ! elenco=$("$OP_BIN" item list --vault "$cass" --format json 2> "$lavoro/op.err"); then
      echo "kit-segreti: 1Password non ha dato l'elenco delle voci di «${cass}» (Touch ID rifiutato, app bloccata o cassaforte assente)."
      /usr/bin/sed 's/^/  op: /' "$lavoro/op.err"
      "$OP_BIN" signout >/dev/null 2>&1
      fine "errore 1Password non ha autorizzato (Touch ID rifiutato, app bloccata o cassaforte assente)"
      exit 1
    fi
    for v in "${voci[@]}"; do
      trovate=$(printf '%s' "$elenco" | "$JQ" -r --arg v "$v" \
        '($v | ascii_downcase) as $w | [.[] | select(.id == $v or ((.title // "") | ascii_downcase) == $w)] | length' 2>/dev/null)
      case "$trovate" in
        1)
          if sembra_id "$v"; then
            titolo=$(printf '%s' "$elenco" | "$JQ" -r --arg v "$v" '[.[] | select(.id == $v) | .title][0] // ""' 2>/dev/null)
            echo "kit-segreti: la voce $v si chiama «${titolo}»."
          fi ;;
        0) echo "kit-segreti: in «${cass}» non c'è nessuna voce «${v}»."; problemi=$((problemi + 1)) ;;
        ""|*[!0-9]*) echo "kit-segreti: non riesco a leggere l'elenco delle voci dato da op."; problemi=$((problemi + 1)) ;;
        *) echo "kit-segreti: in «${cass}» ci sono $trovate voci che si chiamano «${v}»: op non saprebbe quale aprire (more than one item). Tienine una sola, oppure metti l'id nel riferimento."
           problemi=$((problemi + 1)) ;;
      esac
    done
    elenco=""
    if [ "$problemi" -gt 0 ]; then
      "$OP_BIN" signout >/dev/null 2>&1
      fine "errore voci: $problemi nomi non trovano una voce sola (dettagli nel log)"
      exit 1
    fi
    echo "kit-segreti: $n voci controllate, ogni nome trova una voce sola. Avvio."
  fi

  # Senza --no-masking: op run copre nell'uscita i valori che ha messo nell'ambiente.
  "$OP_BIN" run -- /bin/bash -p -c "$PASSAGGIO" "$lavoro/avviato" "$OP_BIN" "$@"
  e=$?
  # Di nuovo, per il caso in cui op run sia fallito prima del comando.
  "$OP_BIN" signout >/dev/null 2>&1
  if [ -s "$lavoro/avviato" ]; then
    fine "uscita $e"
  else
    echo "kit-segreti: op run è fallito prima di lanciare il comando (codice $e). Il messaggio di op è qui sopra."
    fine "errore op run non ha lanciato il comando (il messaggio di op sta nel log)"
  fi
  exit "$e"
}

principale() {
  local difetto una_volta=0 f n
  case "$-" in
    *p*) ;;
    *) echo "lanciatore: va avviato con «/bin/bash -p» (senza, bash leggerebbe BASH_ENV)." >&2; exit 78 ;;
  esac
  if [ "${1:-}" = "--avvio" ]; then
    # Qui l'ambiente è già quello costruito dal lanciatore: non va svuotato.
    shift; [ $# -ge 6 ] || exit 2
    avvio "$@"
    exit $?
  fi
  [ "${1:-}" = "--una-volta" ] && una_volta=1
  ambiente_pulito || { echo "lanciatore: non riesco a capire utente e cartella home." >&2; exit 78; }
  [ -n "$STATO" ] || STATO="$CASA/.config/kit-segreti/lanciatore"
  /bin/mkdir -p "$STATO/coda" "$STATO/esiti" "$STATO/log" "$STATO/scartate" 2>/dev/null \
    || { echo "lanciatore: non riesco a creare $STATO" >&2; exit 78; }
  /bin/chmod 700 "$STATO" "$STATO/coda" "$STATO/esiti" "$STATO/log" "$STATO/scartate" 2>/dev/null

  if ! difetto=$(radice_ok); then
    # Non parte: meglio fermo che con un elenco che un agente ha potuto cambiare.
    diario "NON PARTO: $difetto"
    echo "lanciatore: non parto: $difetto" >&2
    printf '%s\n' "$difetto" > "$STATO/non-parte"
    /bin/rm -f "$STATO/vivo"
    [ "$una_volta" -eq 1 ] || avviso_semplice "Il lanciatore di kit-segreti non parte: $difetto.

Rilancia installa-lanciatore.sh dal tuo terminale."
    exit 0          # con 0 launchd non lo rilancia in continuazione (KeepAlive solo dopo un errore)
  fi
  /bin/rm -f "$STATO/non-parte"
  diario "lanciatore avviato (pid $$, elenco $ELENCO)"

  while :; do
    : > "$STATO/vivo"
    n=0
    for f in "$STATO/coda"/*; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      tratta "$f"
      n=$((n + 1))
      [ "$n" -lt "$MAX_PER_GIRO" ] || break
    done
    if [ "$una_volta" -eq 1 ]; then wait; break; fi
    /bin/sleep "$PAUSA"
  done
}
