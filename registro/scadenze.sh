#!/bin/bash
# scadenze.sh [--registro FILE]
# Legge il registro (senza valori) e stampa le voci scadute o che scadono
# entro 1, 7 e 14 giorni, con il link per ruotarle.
# Registro: --registro, poi $KIT_SEGRETI_REGISTRO, poi ~/.config/kit-segreti/registro.json
# Per le prove: KIT_OGGI=YYYY-MM-DD finge la data di oggi.
set -u

REGISTRO=${KIT_SEGRETI_REGISTRO:-$HOME/.config/kit-segreti/registro.json}
while [ $# -gt 0 ]; do
  case "$1" in
    --registro)
      [ $# -ge 2 ] || { echo "Errore: --registro vuole un file" >&2; exit 2; }
      REGISTRO=$2; shift 2 ;;
    -h|--help) echo "Uso: $0 [--registro FILE]"; exit 0 ;;
    *) echo "Errore: argomento non previsto: $1" >&2; exit 2 ;;
  esac
done

if ! command -v jq >/dev/null 2>&1; then
  echo "Errore: serve jq (su macOS recente è in /usr/bin/jq)." >&2
  exit 2
fi
if [ ! -f "$REGISTRO" ]; then
  echo "Errore: registro non trovato: $REGISTRO" >&2
  echo "Crealo partendo da registro/registro.example.json (mai valori dentro)." >&2
  exit 2
fi
if ! jq -e '(.voci | type) == "array"' "$REGISTRO" >/dev/null 2>&1; then
  echo "Errore: $REGISTRO non è un JSON valido con una lista \"voci\"." >&2
  exit 2
fi

OGGI=${KIT_OGGI:-$(date +%Y-%m-%d)}
case "$OGGI" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
  *) echo "Errore: data di oggi non valida: $OGGI" >&2; exit 2 ;;
esac

jq -r --arg oggi "$OGGI" '
  def epoca: try (strptime("%Y-%m-%d") | mktime) catch null;
  def pulito: tostring | gsub("[\\n\\r\\t]"; " ");
  def ammessi: ["nome","progetto","vault","voce","campi","scadenza","link_rotazione","tetto_spesa","note"];
  def riga:
    "  - \(.nome // "(senza nome)" | pulito)"
    + " | progetto: \(.progetto // "?" | pulito)"
    + " | 1Password: \(.vault // "?" | pulito)/\(.voce // "?" | pulito)"
    + " | tetto: \(.tetto_spesa // "non indicato" | pulito)"
    + "\n    scadenza: \(.scadenza // "?" | pulito) (\(.frase))"
    + "\n    ruota: \(.link_rotazione // "link mancante" | pulito)";
  def frase:
    if .giorni < -1 then "scaduta da \(-.giorni) giorni"
    elif .giorni == -1 then "scaduta ieri"
    elif .giorni == 0 then "scade oggi"
    elif .giorni == 1 then "scade domani"
    else "tra \(.giorni) giorni" end;
  def gruppo($titolo; $voci):
    if ($voci | length) > 0 then $titolo, ($voci[] | riga), "" else empty end;

  ($oggi | epoca) as $t0
  | [ .voci[]
      | . as $v
      | (if (.scadenza | type) == "string" and (.scadenza | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
         then (.scadenza | epoca) else null end) as $e
      | . + { giorni: (if $e == null then null else (($e - $t0) / 86400 | floor) end) }
      | . + { frase: (if .giorni == null then "" else frase end) }
    ] as $tutte
  | ($tutte | map(select(.giorni != null)) | sort_by(.giorni)) as $ok
  | "Scadenze dei segreti al \($oggi) (\($tutte | length) voci nel registro)", "",
    gruppo("SCADUTE"; $ok | map(select(.giorni < 0))),
    gruppo("ENTRO 1 GIORNO"; $ok | map(select(.giorni >= 0 and .giorni <= 1))),
    gruppo("ENTRO 7 GIORNI"; $ok | map(select(.giorni >= 2 and .giorni <= 7))),
    gruppo("ENTRO 14 GIORNI"; $ok | map(select(.giorni >= 8 and .giorni <= 14))),
    (if ($ok | map(select(.giorni <= 14)) | length) == 0
     then "Nessuna voce scade entro 14 giorni.", "" else empty end),
    ( ($tutte | map(select(.giorni == null))) as $rotte
      | if ($rotte | length) > 0
        then "SENZA SCADENZA VALIDA (serve YYYY-MM-DD)",
             ($rotte[] | "  - \(.nome // "(senza nome)" | pulito)"), ""
        else empty end ),
    ( [ $tutte[] | . as $v | (keys - ammessi - ["giorni","frase"])[]
        | "  - \($v.nome // "(senza nome)" | pulito): campo \"\(. | pulito)\"" ] as $strani
      | if ($strani | length) > 0
        then "ATTENZIONE: campi non previsti (il registro non deve contenere valori)", $strani[], ""
        else empty end )
' "$REGISTRO"
