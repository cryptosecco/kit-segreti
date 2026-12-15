#!/bin/bash
# applica.sh <cartella-progetto>
# Applica il kit a un progetto: blocco nel .gitignore, .env.op.example, hook pre-commit.
# Non sovrascrive niente di esistente. Si può rilanciare quante volte si vuole.
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
SEGNO='# >>> kit-segreti'

if [ $# -ne 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  echo "Uso: $0 <cartella-progetto>" >&2
  exit 2
fi
if [ ! -d "$1" ]; then
  echo "Errore: la cartella non esiste: $1" >&2
  exit 2
fi
PROGETTO=$(cd "$1" && pwd)

echo "kit-segreti su: $PROGETTO"

# 1. Blocco nel .gitignore
GI="$PROGETTO/.gitignore"
if [ -f "$GI" ] && grep -qF "$SEGNO" "$GI"; then
  echo "  = .gitignore: il blocco c'è già"
else
  if [ -f "$GI" ] && [ -s "$GI" ]; then
    # Se l'ultima riga non finisce con un a capo, lo aggiungo prima del blocco.
    if [ -n "$(tail -c 1 "$GI")" ]; then
      echo >> "$GI"
    fi
    echo >> "$GI"
    cat "$KIT/modelli/gitignore" >> "$GI"
    echo "  + .gitignore: blocco aggiunto in fondo"
  else
    cat "$KIT/modelli/gitignore" >> "$GI"
    echo "  + .gitignore: creato con il blocco"
  fi
fi

# 2. Modello dei riferimenti op://
OP="$PROGETTO/.env.op.example"
if [ -e "$OP" ]; then
  echo "  = .env.op.example: esiste già, non lo tocco"
else
  cp "$KIT/modelli/.env.op.example" "$OP"
  echo "  + .env.op.example: copiato"
fi

# 3. Hook pre-commit
if git -C "$PROGETTO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  HOOKS=$(git -C "$PROGETTO" rev-parse --git-path hooks)
  case "$HOOKS" in
    /*) ;;
    *) HOOKS="$PROGETTO/$HOOKS" ;;
  esac
  HOOK="$HOOKS/pre-commit"
  if [ -e "$HOOK" ]; then
    if cmp -s "$KIT/hook/pre-commit" "$HOOK"; then
      echo "  = hook pre-commit: c'è già ed è quello del kit"
    else
      echo "  ! hook pre-commit: ne esiste un altro, non lo tocco ($HOOK)"
      echo "    Per usare anche quello del kit, aggiungi in fondo al tuo: \"$KIT/hook/pre-commit\" || exit 1"
    fi
  else
    mkdir -p "$HOOKS"
    cp "$KIT/hook/pre-commit" "$HOOK"
    chmod +x "$HOOK"
    echo "  + hook pre-commit: copiato in $HOOK"
  fi
  if ! command -v gitleaks >/dev/null 2>&1; then
    echo "  ! gitleaks non è installato: l'hook fermerà ogni commit finché non c'è (vedi «gitleaks» in LEGGIMI.md)"
  fi

  # Avviso: file .env già tracciati da git (solo i nomi).
  TRACCIATI=$(git -C "$PROGETTO" ls-files | grep -E '(^|/)\.env($|\.)' | grep -v -E '(^|/)\.env\.(example|op|op\.example)$')
  if [ -n "$TRACCIATI" ]; then
    echo "  ! questi file sono già tracciati da git, il .gitignore non li toglie:"
    echo "$TRACCIATI" | sed 's/^/      /'
    echo "    Toglili con: git rm --cached <file>. Le chiavi che contengono vanno revocate e rifatte."
  fi
else
  echo "  ! non è un repository git: hook non installato (rilancia dopo git init)"
fi

echo "Restano a mano: .env.op con i nomi veri, e le impostazioni di Claude Code (modelli/claude-settings.json, vedi LEGGIMI.md)."
