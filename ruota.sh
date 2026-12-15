#!/bin/bash
# ruota.sh [--registro FILE] [--non-aprire] <nome>
# Guida la rotazione di una chiave: apre la pagina del fornitore e spiega come
# salvare il nuovo valore in 1Password. Non legge e non stampa mai un valore.
set -u

REGISTRO=${KIT_SEGRETI_REGISTRO:-$HOME/.config/kit-segreti/registro.json}
APRI=1
NOME=""
while [ $# -gt 0 ]; do
  case "$1" in
    --registro)
      [ $# -ge 2 ] || { echo "Errore: --registro vuole un file" >&2; exit 2; }
      REGISTRO=$2; shift 2 ;;
    --non-aprire) APRI=0; shift ;;
    -h|--help) echo "Uso: $0 [--registro FILE] [--non-aprire] <nome>"; exit 0 ;;
    -*) echo "Errore: opzione non prevista: $1" >&2; exit 2 ;;
    *)
      [ -z "$NOME" ] || { echo "Errore: un solo nome alla volta" >&2; exit 2; }
      NOME=$1; shift ;;
  esac
done
if [ -z "$NOME" ]; then
  echo "Uso: $0 [--registro FILE] [--non-aprire] <nome>" >&2
  exit 2
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "Errore: serve jq (su macOS recente è in /usr/bin/jq)." >&2
  exit 2
fi
if [ ! -f "$REGISTRO" ]; then
  echo "Errore: registro non trovato: $REGISTRO" >&2
  exit 2
fi
if ! jq -e '(.voci | type) == "array"' "$REGISTRO" >/dev/null 2>&1; then
  echo "Errore: $REGISTRO non è un JSON valido con una lista \"voci\"." >&2
  exit 2
fi

QUANTE=$(jq -r --arg n "$NOME" '[.voci[] | select(.nome == $n)] | length' "$REGISTRO")
if [ "$QUANTE" != "1" ]; then
  if [ "$QUANTE" = "0" ]; then
    echo "Errore: nel registro non c'è una voce con nome \"$NOME\". Nomi presenti:" >&2
  else
    echo "Errore: nel registro ci sono $QUANTE voci con nome \"$NOME\": il nome deve essere unico. Nomi presenti:" >&2
  fi
  jq -r '.voci[] | "  - \(.nome // "(senza nome)" | tostring)"' "$REGISTRO" >&2
  exit 1
fi

# Legge un campo della voce come testo su una riga sola.
campo() {
  jq -r --arg n "$NOME" --arg c "$1" \
    '.voci[] | select(.nome == $n) | (.[$c] // "") | tostring | gsub("[\\n\\r\\t]"; " ")' "$REGISTRO"
}
PROGETTO=$(campo progetto)
VAULT=$(campo vault)
VOCE=$(campo voce)
SCADENZA=$(campo scadenza)
LINK=$(campo link_rotazione)
TETTO=$(campo tetto_spesa)
CAMPI=$(jq -r --arg n "$NOME" \
  '.voci[] | select(.nome == $n) | (.campi // []) | if type == "array" then .[] else empty end | tostring | gsub("[\\n\\r\\t]"; " ")' "$REGISTRO")
[ -n "$CAMPI" ] || CAMPI="<campo>"

echo "Rotazione di: $NOME"
echo "  progetto:  ${PROGETTO:-?}"
echo "  1Password: vault \"${VAULT:-?}\", voce \"${VOCE:-?}\""
echo "  scadenza:  ${SCADENZA:-non indicata}"
echo "  tetto:     ${TETTO:-non indicato}"
echo

echo "1. Crea la chiave nuova dal fornitore (tetto di spesa: ${TETTO:-il più basso possibile})."
LINK_OK=0
case "$LINK" in
  https://*)
    case "$LINK" in
      *[\ \'\"\`\$\\]*) ;;
      *) LINK_OK=1 ;;
    esac ;;
esac
if [ "$LINK_OK" -eq 1 ]; then
  echo "   Pagina: $LINK"
  if [ "$APRI" -eq 1 ] && open "$LINK" >/dev/null 2>&1; then
    echo "   L'ho aperta nel browser."
  else
    echo "   Non l'ho aperta (comando open bloccato o saltato). Lanciala tu:"
    echo "     open '$LINK'"
  fi
else
  echo "   Nel registro manca un link https valido (campo link_rotazione): apri tu la console del fornitore."
fi
echo

Q_VAULT=$(printf '%q' "${VAULT:-agenti}")
Q_VOCE=$(printf '%q' "${VOCE:-voce}")
echo "2. Salva il valore nuovo in 1Password. L'agente non deve vederlo: fallo tu."
echo "   Modo consigliato: app 1Password, vault \"${VAULT:-agenti}\", voce \"${VOCE:-?}\", Modifica, incolla, Salva."
echo "   Aggiorna lì anche la data di scadenza."
echo
echo "   Da terminale, in una finestra TUA dove non gira nessun agente (mai nella sua shell):"
echo "$CAMPI" | while IFS= read -r c; do
  [ -n "$c" ] || continue
  case "$c" in
    *[\"\`\$\\]*) c="<campo>" ;;
  esac
  echo "     read -rs NUOVO     # incolla e premi Invio: non compare a schermo né nella cronologia"
  echo "     op item edit $Q_VOCE --vault $Q_VAULT \"$c[password]=\$NUOVO\" >/dev/null; unset NUOVO"
done
echo "   Limite: per un istante il valore è tra gli argomenti del comando, visibili agli altri"
echo "   programmi del tuo utente. Per questo l'app è il modo consigliato."
echo "   Non incollare mai il valore in una chat con un agente e non scriverlo in un file."
echo

echo "3. Prova che funziona, sempre dal tuo terminale:"
echo "     op run --env-file=.env.op -- <comando del progetto>"
echo
echo "4. Revoca la chiave vecchia dal fornitore. Finché non è revocata, la rotazione non è finita."
echo
echo "5. Aggiorna la scadenza nel registro (solo la data, mai il valore):"
echo "     $REGISTRO"
echo "   voce \"$NOME\", campo \"scadenza\" (YYYY-MM-DD)."
