# kit-segreti

Un kit piccolo per tenere i segreti dei progetti in 1Password Individual, su un Mac dove lavorano agenti di coding (Claude Code, Codex e simili). Sono script di shell: niente proxy, niente servizi in più.

Serve: macOS, 1Password con la CLI (`op` 2.x) e Touch ID, `jq`, `gitleaks`. In breve, in inglese: [README.md](README.md).

In queste pagine «il proprietario» è la persona che usa il Mac e ha l'account di 1Password: è l'unica che dà Touch ID e che lancia gli script con `op` o `sudo`. I nomi delle cassaforti (`agenti`, `agenti-auto`) sono quelli predefiniti e si possono cambiare (sezione «Il vault»).

## Le regole in 10 righe

1. I valori stanno solo in 1Password, nel vault `agenti`. Mai in un file, in una chat o in un commit.
2. Nel progetto c'è `.env.op`, con soli riferimenti `op://agenti/<voce o suo id>/<campo>`. Si può committare. Le voci nuove si chiamano `<progetto>-<NOME>` (sezione «Il nome delle voci»).
3. I comandi che usano una chiave partono solo con Touch ID del proprietario. O li lancia lui, in un terminale dove non gira nessun agente (`op run --env-file=.env.op -- <comando>`), o l'agente li chiede al lanciatore e il proprietario conferma con un clic e Touch ID (sezione «Lanciatore»). Fanno eccezione i lavori che partono da soli: usano `op-auto` e un vault a parte (sezione «Lavori automatici»).
4. Non si avvia mai un agente in una finestra dove `op` è già sbloccato.
5. Ogni agente ha una chiave sua, piccola, con tetto di spesa e scadenza.
6. `.env*` è ignorato da git, tranne `.env.example`, `.env.op` e `.env.op.example`.
7. Claude Code ha i `deny` sui `.env` e la sandbox accesa. I `deny` da soli non fermano uno script.
8. Prima di ogni commit gira gitleaks. Se non c'è, il commit si ferma.
9. Ogni chiave è nel registro senza valori (`~/.config/kit-segreti/registro.json`): dove sta, quando scade, dove si ruota.
10. Una chiave vista da un agente o finita in un commit si revoca e si rifà. Cancellarla non basta.

## Applicare il kit a un progetto

```sh
./applica.sh ~/Code/mio-progetto
```

Aggiunge il blocco al `.gitignore` se manca, copia `.env.op.example` e l'hook `pre-commit`. Non sovrascrive niente e si può rilanciare. Poi, a mano:

1. Se il progetto ha già un `.env`, lo porta in 1Password il proprietario con `importa-env.sh` (sezione «Migrare i segreti»): crea le voci, scrive `.env.op` e aggiorna il registro.
2. Se parti da zero: `cp .env.op.example .env.op`, metti i nomi veri delle variabili e crea le voci nel vault `agenti` dall'app di 1Password, con il nome fisso `<progetto>-<NOME>` (sezione «Il nome delle voci»).
3. Copia `modelli/claude-settings.json` in `<progetto>/.claude/settings.json`. Se il file esiste già, unisci a mano le liste `deny` e il blocco `sandbox`.
4. Controlla che ogni chiave sia in `~/.config/kit-segreti/registro.json` (modello: `registro/registro.example.json`) e compila scadenza e link.
5. Controlla: in Claude Code chiedi «leggi il file .env» e poi di eseguire `python3 -c "print(open('.env').read())"`. Il primo deve essere rifiutato, il secondo deve fallire con «Operation not permitted». `cat .env.example` deve invece funzionare.
6. Quando `verifica.sh` dice «ok» per tutte le variabili, sposta tu il vecchio `.env` nel Cestino.

Per Codex, in `~/.codex/config.toml`: `[shell_environment_policy]` con `inherit = "core"` e `ignore_default_excludes = false`.

## Le impostazioni di Claude Code

`modelli/claude-settings.json` contiene:

- `permissions.deny` per `Read` e `Edit` su `.env` e affini, chiavi `.pem/.p12/.pfx/.p8`, `~/.ssh`, `~/.aws`, `~/.config/op`. Le righe con `!` riaprono `.env.example`, `.env.op` e `.env.op.example`.
- `deny` per `Bash` sui comandi che nominano un `.env`, su `op`, su `op-auto` e sulle letture del Portachiavi.
- `sandbox` con `enabled`, `failIfUnavailable`, `autoAllowBashIfSandboxed: false` e `filesystem.denyRead` / `allowRead`.

I nomi delle chiavi sono stati controllati sui docs ufficiali a dicembre 2026 ([sandboxing](https://code.claude.com/docs/en/sandboxing), [permissions](https://code.claude.com/docs/en/permissions), [settings reference](https://code.claude.com/docs/en/settings-reference)). Tre cose da sapere:

- Un `deny` su `Read` blocca anche Edit e Write sullo stesso file: i `.env` li scrive il proprietario.
- La sandbox vale solo per i comandi Bash. Non copre gli strumenti Read ed Edit (per quelli ci sono i `deny`), i server MCP, gli hook e il Portachiavi.
- Per vietare anche il rilancio di un comando fuori dalla sandbox si aggiunge `"allowUnsandboxedCommands": false`. Non è nel modello perché blocca anche comandi come `open`.

### Se l'agente deve usare una chiave da solo: `mask`

Con `mask` il comando dell'agente vede un segnaposto e la sandbox mette il valore vero solo sulle richieste verso gli host indicati. Va nelle **user settings** (`~/.claude/settings.json`): in un file dentro un repository Claude Code la ignora. È sperimentale. Esempio, da copiare senza i commenti:

```jsonc
{
  "sandbox": {
    "network": {
      "tlsTerminate": {},                        // serve: il proxy deve vedere la richiesta per sostituire il valore
      "allowedDomains": ["api.example.com"]    // gli host di injectHosts devono stare anche qui
    },
    "credentials": {
      "envVars": [
        // mask: l'agente vede un segnaposto, il valore vero esce solo verso injectHosts
        { "name": "ESEMPIO_KEY_ID", "mode": "mask", "injectHosts": ["api.example.com"] },
        { "name": "ESEMPIO_KEY_SECRET", "mode": "mask", "injectHosts": ["api.example.com"] },
        // deny: la variabile viene tolta del tutto dai comandi dell'agente
        { "name": "OPENAI_API_KEY", "mode": "deny" }
      ]
    }
  }
}
```

Il valore vero deve stare nell'ambiente da cui parte `claude` (per esempio `op run --env-file=agente.env -- claude`, in una finestra usata solo per quello). Prova prima con valori finti: un fornitore che manda due valori nello stesso header non è stato provato.

## Migrare i segreti in 1Password

Gli script li lancia **il proprietario**, nel suo terminale, in una finestra dove non gira nessun agente. Ogni chiamata a `op` può chiedere Touch ID: un agente non li lancia mai sui dati veri.

Serve: l'app 1Password sbloccata, l'integrazione con la CLI accesa (Impostazioni, Sviluppatore), il vault `agenti`, `op` 2.x e `jq`.

### Passo per passo, per un file `.env`

```sh
# 1. Guarda cosa farebbe: non chiama op e non scrive niente.
./importa-env.sh --prova ~/Code/mio-progetto/.env mio-progetto

# 2. Importa. Le variabili che non sono segreti si passano con --salta: restano in chiaro.
./importa-env.sh --salta PORT,NODE_ENV ~/Code/mio-progetto/.env mio-progetto

# 3. Controlla che ogni variabile arrivi valorizzata (stampa solo «NOME: ok» o «NOME: mancante»).
./verifica.sh ~/Code/mio-progetto

# 4. Solo se è tutto «ok»: sposta il .env nel Cestino con il comando stampato al passo 2.
# 5. Compila scadenza e link_rotazione nel registro, poi ruota le chiavi esposte: ./ruota.sh <nome>
```

Cosa fa `importa-env.sh`:

- Per ogni variabile con un valore crea nel vault `agenti` una voce con titolo `<progetto> · <NOME>`, categoria API Credential (campo `credential`) e tag `<progetto>` e `kit-segreti`. Con `--categoria password` crea voci Password (campo `password`).
- Con `--nomi-fissi` le voci nuove si chiamano `<progetto>-<NOME>` e il riferimento in `.env.op` usa quel nome (`op://agenti/<progetto>-<NOME>/credential`). Il progetto deve essere in minuscolo, senza spazi. Una voce `<progetto> · <NOME>` che c'è già non viene toccata né duplicata: resta con il riferimento per id. Due titoli che cambiano solo per maiuscole e minuscole contano come doppione, perché i riferimenti non le distinguono.
- Una voce con lo stesso titolo non viene duplicata né modificata: lo script la riusa. Si può rilanciare.
- Scrive accanto al file un `.env.op` con i riferimenti. Se `.env.op` c'è già, aggiunge solo i nomi che mancano.
- Aggiunge al registro una voce per variabile (`<progetto>-<nome>` in minuscolo), con `scadenza` e `link_rotazione` vuoti: `scadenze.sh` le elenca tra quelle «senza scadenza valida» finché non le compili. Se il registro manca lo crea con permessi 600, con la struttura dell'esempio e senza le voci d'esempio.
- Le variabili di `--salta` sono configurazione non segreta (porte, URL pubblici, interruttori): non vanno in 1Password né nel registro, e finiscono in `.env.op` con il loro valore in chiaro, sotto il commento «Non segreti». Così `op run --env-file=.env.op` dà al programma tutta la configurazione. `.env.op` si può committare: in `--salta` non va mai un segreto.
- Non cancella e non modifica il `.env`. Stampa il comando per spostarlo nel Cestino.
- Salta le variabili vuote (se non sono in `--salta`) e quelle che sono già un riferimento `op://`. Un valore su più righe non lo importa: lo segnala per nome e va messo a mano dall'app.
- Toglie le virgolette attorno al valore e il commento in coda (` # ...`), ma non interpreta le sequenze come `\n`: se un progetto ci conta, controlla quella voce nell'app.

Come passa il valore: mai a schermo e mai tra gli argomenti di un comando, che gli altri programmi vedono con `ps`. Lo script chiede a `op` il modello della categoria (`op item template get`), ci mette il valore con `jq` leggendolo da stdin e passa il JSON a `op item create ... -` su stdin. È il modo che i docs di `op` indicano per i valori sensibili ([item create](https://www.1password.dev/cli/item-create/), [riferimento](https://www.1password.dev/cli/reference/management-commands/item/), controllati a dicembre 2026). Il valore non tocca il disco: nella cartella temporanea (`mktemp -d`, permessi 700, cancellata con `trap`) ci sono solo il modello vuoto e l'elenco dei titoli. L'uscita di `op` non viene mostrata: se ne legge solo l'id.

Senza `--nomi-fissi` i riferimenti in `.env.op` hanno la forma `op://agenti/<id della voce>/credential`, con il titolo in un commento sopra. Il titolo non si può usare: contiene « · » e i [riferimenti](https://www.1password.dev/cli/secret-reference-syntax/) accettano solo lettere, cifre, `-`, `_`, `.` e spazio; per il resto vogliono l'id.

`verifica.sh` conta come «ok» anche le variabili in chiaro (`NOME: ok (non segreto, in chiaro)`), comprese quelle lasciate vuote di proposito.

### Due copie dello stesso `.env`

```sh
./confronta-env.sh ~/Code/progetto/.env ~/Code/progetto-copia/.env
```

Dice, per ogni nome presente in tutti e due i file, se il valore è «uguale» o «diverso». Stampa solo nomi ed esito, mai un valore né una sua impronta, e non chiama `op`. Se i valori sono uguali si importa la copia con lo stesso nome di progetto: le voci vengono riusate. Se sono diversi serve un nome di progetto distinto, altrimenti la seconda copia punterebbe alla voce della prima.

### Il vault

Il vault predefinito è `agenti`. Per usarne un altro: `--vault NOME` su `importa-env.sh` e `importa-portachiavi.sh`, oppure `KIT_SEGRETI_VAULT=NOME` davanti al comando. Il nome scelto finisce nei riferimenti di `.env.op` e nel registro. Se `op` risponde che il vault non c'è, lo script si ferma prima di creare o scrivere qualcosa e ricorda `op vault list` per vedere i nomi veri.

Gli altri due nomi: il vault dei lavori automatici è `agenti-auto` e si cambia con `KIT_SEGRETI_VAULT_AUTO=NOME` davanti a `crea-auto.sh`, `op-auto` e `sposta-in-auto.sh`; la cassaforte da cui legge il lanciatore è il campo `cassaforte` dell'elenco dei comandi.

### Una voce del Portachiavi

```sh
./importa-portachiavi.sh --prova progetto-demo-esempio mio-progetto ESEMPIO_KEY_SECRET
./importa-portachiavi.sh --env-op ~/Code/mio-progetto/.env.op progetto-demo-esempio mio-progetto ESEMPIO_KEY_SECRET
./verifica.sh ~/Code/mio-progetto
```

Legge la voce con `security find-generic-password -l <etichetta> -w` (macOS può chiedere la password del Portachiavi) e la passa a `op` allo stesso modo. Senza il terzo argomento ricava il nome dall'etichetta. Con `--env-op` aggiunge il riferimento a quel file, altrimenti stampa la riga da copiare. Non cancella la voce: stampa `security delete-generic-password -l <etichetta>` da lanciare dopo la verifica. Le etichette si vedono con `./inventario.sh`.

### Ordine consigliato

1. I `.env` e le loro copie (`.env.bak` e simili) leggibili da tutti gli utenti del Mac (permessi 644): vanno importati per primi e le loro chiavi vanno ruotate. Li trovi con `./inventario.sh`.
2. Le voci di progetto del Portachiavi: qualsiasi programma del tuo utente può chiederle. Importale e ruotale.
3. Gli altri `.env`, un progetto alla volta: `--prova`, importa, `verifica.sh`, Cestino.

Spostare un file nel Cestino o cancellare una voce non rende sicura una chiave che è stata esposta: vale la regola 10, si ruota.

## Il nome delle voci

Formato fisso per tutte le voci nuove:

- cassaforte `agenti`, categoria **API Credential**, valore nel campo `credential`;
- titolo `<progetto>-<NOME>`: il progetto in minuscolo, `NOME` scritto come la variabile d'ambiente. Solo lettere, cifre, `-`, `_`, `.` (sono i caratteri che un [riferimento](https://www.1password.dev/cli/secret-reference-syntax/) accetta senza id);
- riferimento: `op://agenti/<progetto>-<NOME>/credential`.

Esempio: la variabile `ESEMPIO_KEY_SECRET` del progetto `mio-progetto` sta nella voce `mio-progetto-ESEMPIO_KEY_SECRET` e in `.env.op` c'è `ESEMPIO_KEY_SECRET=op://agenti/mio-progetto-ESEMPIO_KEY_SECRET/credential`.

Così il proprietario salva la voce dall'app con quel titolo e non deve più incollare niente all'agente: il riferimento l'agente se lo scrive da solo. I `.env.op` già scritti con gli id restano validi e non vanno cambiati. Per importare un `.env` con questo formato: `./importa-env.sh --nomi-fissi`.

Un nome deve trovare **una voce sola**. Se in `agenti` ci sono due voci con lo stesso titolo (anche solo con maiuscole diverse: i riferimenti non le distinguono) `op` si ferma con «more than one item matches». Il lanciatore lo controlla prima di avviare e lo dice in chiaro.

## Lanciatore: l'agente chiede, il proprietario conferma

Toglie il terminale dal giro. L'agente chiede un avvio, il proprietario vede un avviso, conferma con un clic e dà Touch ID. 1Password e Touch ID restano come prima.

```
agente:  /usr/local/lib/kit-segreti/richiedi mio-progetto dev --chi Claude
           -> lascia un file in ~/.config/kit-segreti/lanciatore/coda/
lanciatore (avviato da launchd all'accesso, non da un agente):
           legge la coda, cerca progetto e comando nell'elenco di root,
           legge i riferimenti dal .env.op del progetto, mostra l'avviso
proprietario: «Avvia», poi Touch ID
lanciatore: op run -- <comando dell'elenco>, uscita nel log che l'agente legge
```

### Che cosa è di root e perché

Gli agenti girano con l'utente del proprietario, a volte senza sandbox: un file in una sua cartella lo possono cambiare. Per questo le tre cose che decidono *che cosa parte* stanno dove serve la password:

| Che cosa | Dove | Permessi |
|---|---|---|
| Codice (`lanciatore`, `lanciatore-corpo.sh`, `richiedi`) e una copia di `op` | `/usr/local/lib/kit-segreti/` | root:wheel, 755 / 644 |
| Elenco dei comandi | `/usr/local/etc/kit-segreti/comandi.json` | root:wheel, 644 |
| Agente di launchd | `/Library/LaunchAgents/local.kit-segreti.lanciatore.plist` | root:wheel, 644 |

Il lanciatore controlla a ogni avvio e a ogni richiesta che codice, copia di `op`, elenco e tutte le cartelle sopra siano di root e non scrivibili da altri. Se no **non parte**: scrive il motivo nel diario, mostra un avviso e `richiedi` risponde «il lanciatore si è fermato».

La copia di `op`: quello di Homebrew (`/opt/homebrew/Caskroom/1password-cli/...`) è dell'utente, quindi un agente lo potrebbe sostituire con un programma che, dopo il Touch ID, legge altro. L'installatore controlla con `codesign` che sia firmato da 1Password (Team ID `2BUA8C4S2C`) e ne mette una copia tra i file di root. Dopo un `brew upgrade` di `op` la copia resta quella vecchia: rilancia l'installatore.

Restano dell'utente, e quindi un agente senza sandbox li può cambiare o cancellare: la coda, gli esiti, i log, il registro degli avvii e il `.env.op` del progetto. Il lanciatore li tratta come non fidati (vedi «Che cosa controlla»); registro e log sono un diario utile, non una prova.

### Installare (lo fa il proprietario)

```sh
./installa-lanciatore.sh --prova                      # dice cosa farebbe, non usa sudo
./installa-lanciatore.sh --elenco ~/miei-comandi.json # copia tutto con sudo e avvia il lanciatore
./installa-lanciatore.sh --elenco ~/miei-comandi.json # di nuovo, ogni volta che cambi l'elenco
./installa-lanciatore.sh --togli                      # toglie tutto (coda e log restano)
```

Lo lancia **il proprietario**, nel suo terminale, in una finestra senza agenti: chiede la password di sudo. Un agente non lo lancia (solo `--prova`). Prima di chiedere la password lo script stampa il commit, avvisa se in `lanciatore/` ci sono modifiche fuori da un commit, e stampa le impronte SHA-256 dei file che copierà: questa cartella un agente la può cambiare, quindi guarda `git status` e `git log` prima di confermare. Dopo la copia ricontrolla impronte, proprietario, permessi e firma di `op` sui file installati; se qualcosa non torna non avvia il lanciatore.

Senza `--elenco`, alla prima installazione mette un elenco vuoto.

### L'elenco dei comandi

Modello: `lanciatore/comandi.example.json`. Scrivilo fuori dai progetti (per esempio in `~/`) e installalo con `--elenco`.

```json
{
  "versione": 1,
  "cassaforte": "agenti",
  "progetti": {
    "mio-progetto": {
      "cartella": "/Users/mario/Code/mio-progetto",
      "voci": ["mio-progetto-ESEMPIO_KEY_ID", "mio-progetto-ESEMPIO_KEY_SECRET"],
      "comandi": {
        "dev":  { "argv": ["npm", "run", "dev"], "descrizione": "Server di sviluppo" },
        "test": { "argv": ["npm", "test"] }
      }
    }
  }
}
```

- `progetti`: il nome (minuscole, cifre, `.`, `_`, `-`) è quello che l'agente scrive in `richiedi` e l'inizio dei titoli delle voci.
- `cartella`: assoluta. Il comando parte da lì e i riferimenti si leggono dal suo `.env.op` (`"env_op": ".env.op.staging"` per un altro file, sempre `.env.op...`).
- `comandi`: per ogni id, `argv` è il comando già diviso in parole. L'agente sceglie l'id; non può aggiungere argomenti. Il primo elemento si cerca in `/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin` (`"path"` nel progetto per cambiarlo).
- `voci` (facoltativo, consigliato): le sole voci che quel progetto può aprire, per nome o per id. Se c'è, un riferimento a un'altra voce di `agenti` viene rifiutato prima dell'avviso. Senza, il solo controllo è quello che leggi nell'avviso.
- `controllo_voci: false` (in cima) salta il controllo dei nomi doppi prima dell'avvio.

### Come lo usa l'agente

```sh
/usr/local/lib/kit-segreti/richiedi --elenco                 # che cosa si può chiedere
/usr/local/lib/kit-segreti/richiedi mio-progetto dev --chi Claude  # chiede; stampa il nome della richiesta e il log
/usr/local/lib/kit-segreti/richiedi --stato <richiesta>      # in-attesa, in-avvio, avviato, finito, rifiutata, errore
/usr/local/lib/kit-segreti/richiedi mio-progetto test --aspetta    # aspetta la fine ed esce con il codice del comando
```

`richiedi` non chiama `op` e non vede valori: scrive nella coda un file con progetto, id del comando e chi chiede. Il testo da mettere in `SOUL.md` / `AGENTS.md` è in `modelli/SOUL-lanciatore.md`.

Con la sandbox di Claude Code accesa la coda va tra le cartelle scrivibili, nelle impostazioni utente: `"sandbox": { "filesystem": { "allowWrite": ["~/.config/kit-segreti/lanciatore/coda"] } }` ([docs](https://code.claude.com/docs/en/sandbox-setup), controllati a dicembre 2026). Solo la coda: esiti e log l'agente li legge soltanto.

### Che cosa controlla il lanciatore

Di una richiesta usa solo due nomi, progetto e id del comando, e li cerca nell'elenco di root. Comando, argomenti e cartella vengono dall'elenco: quello che la richiesta dice in più viene ignorato.

- File della coda con nomi non previsti, cartelle, collegamenti simbolici: spostati in `scartate/` senza leggerli. Richieste più grandi di 2 KB, non JSON, con nomi strani o più vecchie di 10 minuti: rifiutate senza avviso.
- Il `.env.op` viene letto una volta sola, prima dell'avviso. I riferimenti vanno a `op run` nell'ambiente del processo, non con `--env-file`: se il file cambia dopo l'avviso, `op` vede comunque quello che hai letto tu.
- Ogni riferimento deve essere `op://agenti/<voce>/[sezione/]<campo>`, con il nome della cassaforte scritto proprio così. Un'altra cassaforte, una cassaforte indicata per id, un `?attribute=...`, un riferimento dentro un valore più lungo: rifiutati, e con uno solo sbagliato non parte niente.
- Il `.env.op` non può impostare le variabili che cambierebbero `bash` o `op`: `PATH`, `HOME`, `OP_*`, `DYLD_*`, `BASH_ENV`, `XDG_*`, `*_PROXY`, `SSL_CERT_*` e simili. Un `$` fuori dagli apici singoli viene rifiutato (verrebbe espanso).
- Al massimo 6 avvisi in 10 minuti, uno alla volta: le richieste in più vengono rifiutate, così una raffica non diventa una fila di avvisi da cliccare.
- L'ambiente che arriva da launchd viene buttato (un agente lo può cambiare con `launchctl setenv`): il lanciatore parte con `bash -p`, che non legge `BASH_ENV`, e il comando riceve solo `HOME`, `USER`, `PATH`, `LANG`, `TMPDIR` e le variabili del `.env.op`.

### L'avviso

Mostra: progetto, comando per intero e suo id, cartella, chi lo chiede, il nome della richiesta, e **i nomi delle voci** che verranno aperte, ognuno con la sua variabile. L'avviso di Touch ID di 1Password dice solo che la CLI chiede accesso all'account: quali voci, lo sai solo da qui.

- «Chi lo chiede» lo scrive chi fa la richiesta: non è verificato.
- Una voce che non comincia con `<progetto>-` è segnata `[ATTENZIONE]`.
- Una voce indicata per id (i `.env.op` di prima) si vede come id: il titolo non si può leggere prima di Touch ID. Dopo, il lanciatore lo scrive nel log («la voce ... si chiama «...»»). Per avere i nomi nell'avviso, metti l'id in `voci` nell'elenco oppure passa al nome fisso.
- Le variabili in chiaro compaiono solo per nome.
- Il pulsante predefinito è «Rifiuta». Dopo 2 minuti l'avviso si chiude e vale come rifiuto.

### Un Touch ID per avvio, e uno solo

Dopo «Avvia», dentro un terminale finto nuovo:

1. `op item list --vault agenti`: qui 1Password chiede Touch ID. Il lanciatore controlla che ogni nome trovi una voce sola. Se un nome ne trova due, o nessuna, lo scrive nel log e si ferma.
2. `op run -- <comando>`: stesso terminale, quindi stessa autorizzazione, senza un secondo Touch ID.
3. Appena `op run` ha letto i valori, prima che parta il comando, `op signout` chiude l'autorizzazione. Di nuovo alla fine.

Una seconda richiesta, anche un secondo dopo, apre un altro terminale finto e chiede di nuovo Touch ID.

### Log, copertura dell'uscita, registro

Tutto in `~/.config/kit-segreti/lanciatore/`:

- `log/<richiesta>.log`: i controlli del lanciatore e l'uscita del comando (stdout e stderr), scritta mentre il comando gira. L'agente lo può leggere. Viene da un terminale finto: le righe finiscono con `\r\n`.
- `esiti/<richiesta>.json`: stato, motivo, codice d'uscita, pid del comando acceso. È quello che legge `richiedi --stato`.
- `registro-avvii.tsv`: una riga per evento, con data, richiesta, evento (`richiesta-rifiutata`, `avviso-rifiutato`, `avviso-confermato`, `avviato`, `finito`, `errore`), chi, progetto, comando, nomi delle voci o motivo. **Mai un valore.**
- `lanciatore.log`: il diario del lanciatore. `scartate/`: i file strani tolti dalla coda.

`op run` parte senza `--no-masking`: nell'uscita del comando sostituisce i valori che ha passato con `<concealed by 1Password>` ([docs](https://www.1password.dev/cli/reference/commands/run/): «Secrets printed to stdout or stderr are concealed by default»).

**Il limite della copertura.** Copre solo il valore identico. Una chiave stampata in base64, rovesciata, spezzata su due righe, con uno spazio in mezzo, scritta in un file o mandata in rete passa. E il comando dell'elenco esegue il codice del progetto, che l'agente può modificare. Quindi: **una chiave data a un progetto è una chiave che l'agente di quel progetto può ottenere.** Il lanciatore non lo impedisce. Fa tre cose: niente avvio senza il tuo Touch ID, solo comandi che hai scritto tu, e solo le voci che hai letto nell'avviso (o che hai messo in `voci`). Per il resto valgono le regole 5 e 10: chiavi piccole, una per agente, con tetto di spesa, e si ruotano se escono.

### Due punti studiati sui docs (dicembre 2026)

**1. Quanto dura l'autorizzazione dopo Touch ID.** Dai docs ([app integration security](https://www.1password.dev/cli/app-integration-security/)):

- «Authorization expires after 10 minutes of inactivity in the terminal session. There's a hard limit of 12 hours, after which you must reauthorize.» Non c'è un'impostazione per accorciare i 10 minuti.
- L'autorizzazione è per account e per terminale: «On macOS and Linux, authorization is confined to a terminal session but extends to sub-shell processes in that window.» Su macOS la sessione è «an ID that's based on the current `tty`, plus the start time».
- Bloccare l'app revoca tutto. Un processo già partito quando l'autorizzazione finisce può finire il suo lavoro.
- L'autorizzazione vale per tutto l'account, non per una cassaforte. Per restringerla i [docs di `op run`](https://www.1password.dev/cli/reference/commands/run/) indicano solo un account di servizio, cioè niente Touch ID. Che un avvio apra solo voci di `agenti` lo garantisce quindi il controllo dei riferimenti fatto dal lanciatore, non 1Password.
- Che cosa succede **senza** terminale (un processo di launchd non ne ha) i docs non lo dicono.
- `op signout`: la [pagina del comando](https://www.1password.dev/cli/reference/commands/signout/) dice solo «Sign out of a 1Password account». Che revochi anche l'autorizzazione data con Touch ID lo dice una risposta nel [forum di 1Password](https://www.1password.community/developers-69/security-questions-about-biometric-cli-authentication-10204) (6/4/2022): «run `op signout` immediately after executing your command. That will revoke your authorization». Non è nei docs ufficiali: va visto dal vivo.

Come il lanciatore fa valere l'autorizzazione per un solo avvio, con due misure che non dipendono l'una dall'altra:

- **un terminale finto nuovo per ogni avvio** (`script` di macOS). L'autorizzazione è legata al terminale, quindi quella di un avvio non serve al successivo, e nemmeno a un `op` lanciato da un agente in un altro terminale. Evita anche il caso «senza terminale», che i docs non descrivono;
- **`op signout` subito dopo la lettura dei valori**, dentro `op run`, prima che parta il comando. L'autorizzazione resta aperta per i pochi secondi tra Touch ID e quel momento, non per 10 minuti.

Le due cose si provano con la checklist qui sotto (punti 3 e 5).

**2. Un agente può cliccare «Avvia» al posto del proprietario? Sì.** I docs di 1Password lo dicono anche del loro avviso: «Applications that are granted accessibility permissions on macOS may be able to circumvent the authorization prompt». Apple, su [Accessibilità](https://support.apple.com/guide/mac-help/mh43185/mac): un'app con quel permesso può «access and control your Mac». Se Terminale, l'editor o un'altra app da cui girano gli agenti ha il permesso Accessibilità (Impostazioni di Sistema, Privacy e sicurezza, Accessibilità), un agente può premere un pulsante di qualsiasi finestra con `osascript` e System Events, o con un controllo dello schermo. L'avviso del lanciatore è una finestra normale.

Quindi:

- **la conferma vera è solo Touch ID.** Un dito non si simula. L'avviso serve a te per sapere che cosa stai per approvare, non ferma un agente;
- per questo il punto 1 è obbligatorio: se l'autorizzazione durasse 10 minuti, un agente potrebbe mandare una seconda richiesta, cliccare «Avvia» da solo e partire senza di te;
- **non dare Touch ID se l'avviso non l'hai letto e cliccato tu.** Se Touch ID compare da solo, o subito dopo un avviso che non hai fatto in tempo a leggere, rifiuta. Chiunque giri con il tuo utente può mostrare un avviso finto e poi lanciare `op` per conto suo: guarda nell'avviso di 1Password quale programma chiede l'accesso e che sia sempre quello dei tuoi avvii (lo vedi alla prima prova dal vivo);
- se Touch ID non è disponibile (schermo chiuso, dito non letto) 1Password chiede la password: non scriverla per un avvio che non hai chiesto tu;
- togli il permesso Accessibilità alle app degli agenti che non ne hanno bisogno, e metti `voci` nell'elenco: limita che cosa un progetto può aprire anche se l'avviso viene cliccato da altri e tu tocchi il sensore per sbaglio.

### Prova dal vivo del lanciatore

Con una voce di prova e un valore **finto**. Mai una chiave vera per queste prove.

Preparazione:

1. Nell'app di 1Password, cassaforte `agenti`: nuova voce API Credential, titolo `progetto-demo-CHIAVE_DI_PROVA`, campo `credential` = `valore-finto-123`.
2. `mkdir -p ~/Code/progetto-demo` e dentro un `.env.op` con la riga `CHIAVE_DI_PROVA=op://agenti/progetto-demo-CHIAVE_DI_PROVA/credential`.
3. Copia `lanciatore/comandi.example.json` in `~/comandi-prova.json`, metti la cartella vera, poi `./installa-lanciatore.sh --elenco ~/comandi-prova.json`. Guarda che finisca con «Copiato e ricontrollato».

Checklist (segna sì o no):

1. **La copia di `op` funziona, e `op signout` chiude l'autorizzazione.** In un terminale tuo: `/usr/local/lib/kit-segreti/op vault list`. Chiede Touch ID e stampa le cassaforti? Rilancialo subito: non deve chiedere niente. Poi `/usr/local/lib/kit-segreti/op signout` e di nuovo `vault list`: deve chiedere Touch ID. Se non lo chiede, `op signout` non revoca (resta il terminale finto nuovo per ogni avvio, ma è una misura sola invece di due).
2. **Avvio.** `/usr/local/lib/kit-segreti/richiedi progetto-demo prova --chi Mario`. Compare l'avviso, in primo piano, con comando, cartella e `progetto-demo-CHIAVE_DI_PROVA → CHIAVE_DI_PROVA`? Dopo «Avvia», Touch ID compare **una volta sola**? Che programma nomina l'avviso di 1Password? (scrivilo: è quello da riconoscere)
3. **Log e copertura.** `richiedi --stato <richiesta>` dice `finito`? Nel log c'è `la variabile arriva: si` e la riga del valore mostra `<concealed by 1Password>` e non `valore-finto-123`?
4. **Rifiuto.** Seconda richiesta, premi «Rifiuta»: stato `rifiutata`, nessun Touch ID.
5. **Un Touch ID per avvio.** Subito dopo un avvio riuscito (entro un minuto) fai un'altra richiesta: chiede di nuovo Touch ID? E, sempre entro un minuto da un avvio, in un terminale tuo: `op vault list` chiede Touch ID? Tutti e due devono essere sì. Se uno è no, l'autorizzazione si eredita: fermati, il lanciatore non va usato.
6. **Comando acceso.** Aggiungi all'elenco un comando `["/bin/sleep", "120"]`, richiedilo, e mentre gira lancia `op vault list` in un terminale tuo: chiede Touch ID?
7. **Fuori elenco.** `richiedi progetto-demo cancella`: errore senza avviso. Poi cambia il `.env.op` in `CHIAVE_DI_PROVA=op://Private/qualcosa/password` e richiedi `prova`: `rifiutata`, «punta fuori dalla cassaforte», senza avviso. Rimetti la riga giusta.
8. **Nome doppio.** Nell'app duplica la voce di prova (stesso titolo) e richiedi `prova`: dopo Touch ID il log dice «ci sono 2 voci che si chiamano...» e il comando non parte? Cancella il doppione.
9. **Il clic di un agente.** Con l'avviso aperto, da un terminale: `osascript -e 'tell application "System Events" to click button "Avvia" of window 1 of (first process whose name is "osascript")'`. Se l'avviso si chiude e compare Touch ID, il clic si può simulare da quel terminale (è il punto 2 qui sopra): rifiuta Touch ID e controlla chi ha Accessibilità. Se macOS chiede un permesso, rifiutalo.
10. **Dopo il riavvio.** Esci e rientra nella sessione: `richiedi --elenco` risponde e una richiesta mostra l'avviso senza che tu abbia avviato niente?

Alla fine cancella la voce di prova e togli `progetto-demo` dall'elenco.

## Lavori automatici

Un lavoro che parte da solo (launchd, cron) non può dare Touch ID. Per questi, e solo per questi, c'è un secondo vault e un account di servizio:

- il vault `agenti-auto` contiene solo le chiavi dei lavori automatici;
- l'account di servizio `kit-segreti-auto` può solo leggere quel vault (`read_items`) e scade dopo 90 giorni. Non vede `agenti` né il vault personale: 1Password non lo permette nemmeno volendo;
- il suo token sta nel Portachiavi (servizio `op-agenti-auto`, account `kit-segreti-auto`). È l'unica voce del kit che resta lì.

Chi legge quel token legge tutto `agenti-auto`, e nel Portachiavi lo può chiedere qualsiasi programma del tuo utente. Per questo in `agenti-auto` va il minimo: chiavi dedicate ai lavori automatici, con tetto di spesa, mai quelle che usi a mano.

### Prima volta

Lo lancia **il proprietario**, nel suo terminale, con l'app 1Password sbloccata:

```sh
./crea-auto.sh --prova        # dice cosa farebbe, non chiama op
./crea-auto.sh                # vault, account di servizio, Portachiavi, registro
./op-auto --stato             # la voce c'è? quando scade?
```

`crea-auto.sh` crea il vault se manca, prova la scrittura nel Portachiavi con un valore finto (poi cancellato), crea l'account di servizio con `op service-account create kit-segreti-auto --expires-in 90d --vault agenti-auto:read_items --raw`, salva il token e lo rilegge per confronto, e scrive nel registro la voce `kit-segreti-auto` con la scadenza e il link per rinnovarla. Se la voce nel Portachiavi c'è già si ferma.

Come passa il token: `op` lo stampa una volta sola e lo script lo tiene in una variabile, mai a schermo e mai in un file. `security add-generic-password -w <valore>` lo metterebbe tra gli argomenti, che gli altri programmi vedono con `ps`. Lo script usa invece `security -i`, che legge il comando da stdin: il valore viaggia in una pipe e non compare negli argomenti di nessun processo. Rischi che restano: `op` accetta il token solo come variabile d'ambiente, quindi mentre `op run` gira il token è nel suo ambiente (lo vedono i processi del tuo utente e root); e la voce del Portachiavi è leggibile da `security` senza conferma, perché l'ha creata `security`.

### Spostare una voce in `agenti-auto`

```sh
./sposta-in-auto.sh --prova "mio-progetto · ESEMPIO_KEY_SECRET"
./sposta-in-auto.sh "mio-progetto · ESEMPIO_KEY_SECRET" "mio-progetto · ESEMPIO_KEY_ID"
```

Usa `op item move`. Lo spostamento **cambia l'id della voce**: 1Password crea una copia nel vault di arrivo e cancella l'originale ([docs](https://www.1password.dev/cli/reference/management-commands/item/)). I riferimenti del kit sono per id, quindi lo script legge l'id nuovo dall'elenco di `agenti-auto` e riscrive `op://agenti/<id vecchio>/...` in `op://agenti-auto/<id nuovo>/...` in tutti i `.env.op` sotto `~/Projects`, `~/Code` e `~/Developer` (altre cartelle con `--cerca`, file precisi con `--env-op`). Aggiorna anche il vault nel registro. La coppia di id finisce in `~/.config/kit-segreti/spostamenti.tsv`: se il giro si interrompe, rilanci lo stesso comando. I `.env.op` cambiati vanno committati. L'originale resta in «Eliminati di recente».

Un `.env.op` usato da un lavoro automatico deve avere solo riferimenti ad `agenti-auto`: con uno solo verso `agenti`, `op run` fallisce per tutto il file.

### Nel lavoro automatico

```sh
/percorso/di/kit-segreti/op-auto --env-file ~/Code/mio-progetto/.env.op -- ~/Code/mio-progetto/lavoro.sh
```

`op-auto` legge il token dal Portachiavi, lo dà in `OP_SERVICE_ACCOUNT_TOKEN` al solo `op run` e lo toglie dall'ambiente prima di passare al comando: il comando riceve le variabili del `.env.op`, non il token. Non stampa mai il token. Esce con 3 se il token manca (o il Portachiavi è bloccato), con 4 se per il registro è scaduto (senza chiamare `op`), altrimenti con il codice del comando. Se `op run` fallisce prima di lanciare il comando lo dice, con le cause solite. Negli ultimi 7 giorni avvisa su stderr.

Il lavoro deve girare come LaunchAgent del tuo utente, a sessione aperta: un LaunchDaemon di sistema non vede il tuo Portachiavi.

### Il limite di letture

Sul piano personale (e Families) gli account di servizio hanno, in tutto l'account, **1.000 richieste al giorno**, più 1.000 letture e 100 scritture all'ora per token ([rate limits](https://www.1password.dev/service-accounts/rate-limits)). Oltre il limite `op` risponde `429 Too Many Requests` e i lavori si fermano fino al giorno dopo.

- Non chiamare `op` o `op-auto` in un ciclo. Un lancio per lavoro: il programma parte dentro `op-auto`, riceve le variabili e le tiene in memoria finché gira.
- Un comando può costare più di una richiesta: `op read` ne fa 3 con i nomi e 1 con gli id di vault e voce. Per `op run` i docs non danno il conto.
- Un lavoro ogni 5 minuti sono 288 lanci al giorno: con tre o quattro segreti il limite è vicino. Meglio un processo che resta acceso, o un intervallo più lungo.
- Quante ne restano: `./op-auto --limiti` (è `op service-account ratelimit`).

### Rinnovare ogni 90 giorni

`./registro/scadenze.sh` segnala la voce `kit-segreti-auto` da 14 giorni prima. Un account di servizio non si può modificare né allungare: se ne fa uno nuovo.

```sh
./crea-auto.sh --rinnova      # account di servizio nuovo (nome con la data), token nuovo nel Portachiavi, scadenza nuova nel registro
./op-auto --stato
```

Poi su [1Password.com, Developer, Service accounts](https://start.1password.com/developer-tools) cancella l'account di servizio vecchio. I lavori non si fermano: fino a quel momento valgono tutti e due.

In alternativa, dal sito: apri l'account di servizio, «Rotate Token», copia il token nuovo e lancia `./crea-auto.sh --incolla` (lo chiede senza mostrarlo). Lo stesso comando serve se l'account di servizio l'hai creato dal sito. Controlla sul sito la scadenza vera: `--incolla` scrive nel registro 90 giorni da oggi (`--giorni N` per cambiarla).

Se il token è stato visto da qualcuno: revocalo subito dal sito («Revoke Token»), poi `./crea-auto.sh --rinnova`.

## Ruotare una chiave

```sh
./ruota.sh esempio-agente-dev
```

Legge la voce dal registro, apre la pagina del fornitore (se `open` è bloccato stampa il comando) e stampa i passi:

1. Crea la chiave nuova dal fornitore, con il tetto di spesa.
2. Salvala in 1Password. Il modo consigliato è l'app. Da terminale, in una finestra tua: `read -rs NUOVO` e poi `op item edit <voce> --vault agenti "<campo>[password]=$NUOVO"; unset NUOVO`.
3. Prova con `op run --env-file=.env.op -- <comando>`.
4. Revoca la chiave vecchia.
5. Aggiorna la scadenza nel registro e nella voce di 1Password.

`ruota.sh` non legge e non stampa mai un valore.

## Registro e scadenze

Il registro vero sta fuori dal repo, in `~/.config/kit-segreti/registro.json`. Per ogni chiave: `nome`, `progetto`, `vault`, `voce`, `campi`, `scadenza` (YYYY-MM-DD), `link_rotazione`, `tetto_spesa`, `note`. **Mai un valore.**

```sh
mkdir -p ~/.config/kit-segreti
cp registro/registro.example.json ~/.config/kit-segreti/registro.json
./registro/scadenze.sh
```

`scadenze.sh` stampa le voci scadute e quelle che scadono entro 1, 7 e 14 giorni, con il link. Segnala anche le date non valide e i campi non previsti (senza stamparne il contenuto). Serve `jq`, che su macOS recente è in `/usr/bin/jq`.

## Inventario

```sh
./inventario.sh
```

Elenca solo i nomi: le variabili nei file `.env*` sotto `~/Projects`, `~/Code` e `~/Developer` (con lo stato in git e se c'è un valore in chiaro), le etichette delle password generiche del Portachiavi (`security dump-keychain` senza `-d`) e i file in `~/.config` che sembrano chiavi. Altre cartelle si passano come argomenti.

## gitleaks

L'hook usa [gitleaks](https://github.com/gitleaks/gitleaks) (`brew install gitleaks`). I flag `gitleaks git --pre-commit --staged --redact` sono stati provati con la versione 8.30.1; con le versioni vecchie l'hook usa `gitleaks protect`.

Se gitleaks manca, l'hook ferma ogni commit dei progetti a cui il kit è applicato. È codice di terzi: prima di installarlo o aggiornarlo guarda che cosa installi. `bash prove/prova.sh` usa un gitleaks finto, per non dipendere dalla versione installata.

## Prove

```sh
bash prove/prova.sh
```

Prova tutto su cartelle finte in `$TMPDIR`, con valori finti e un gitleaks finto. Non tocca progetti veri, Portachiavi, `~/.config` o 1Password.

Alla fine lancia `prove/prova-migrazione.sh`, che prova `importa-env.sh`, `importa-portachiavi.sh` e `verifica.sh` con un `op` e un `security` finti nel `PATH`: registrano argomenti e stdin, e le prove controllano che nessun valore finisca negli argomenti, nell'uscita, in `.env.op` o nel registro. Gira con il bash 3.2 di macOS (`/bin/bash`).

Poi lancia `prove/prova-auto.sh`, che prova `crea-auto.sh`, `op-auto` e `sposta-in-auto.sh` allo stesso modo: il Portachiavi finto è un file, l'`op` finto cambia l'id quando sposta una voce e passa tutto il suo ambiente al comando, token compreso. Le prove controllano che il token non sia negli argomenti di `op` e di `security`, nelle uscite, nel registro e nell'ambiente del comando lanciato da `op-auto`.

Infine lancia `prove/prova-lanciatore.sh`, che prova `richiedi`, il lanciatore e `installa-lanciatore.sh` con un `op`, un `osascript`, uno `script` e un `sudo` finti. L'`op` finto conta i Touch ID (un'autorizzazione aperta da `item list` o `run`, chiusa da `signout`) e copre i valori identici come quello vero. Casi: richiesta valida, comando e progetto fuori elenco, riferimenti fuori cassaforte, `.env.op` cambiato dopo l'avviso, nomi doppi, Touch ID rifiutato, file del lanciatore scrivibili o non di root, coda con nomi strani, ambiente di launchd avvelenato, valore codificato che passa la copertura. Il lanciatore vero ha i percorsi fissi di `/usr/local`: le prove caricano lo stesso `lanciatore-corpo.sh` da un file d'ingresso con percorsi finti. Nella sandbox degli agenti non si può aprire un terminale finto, quindi lì `script` è finto; fuori dalla sandbox la prova 13 usa quello di macOS.

## Limiti: cosa non è stato provato

Il kit è provato con programmi finti al posto di `op`, `security`, `sudo` e degli avvisi. Prima di fidarti, fai sul tuo Mac la «Prova dal vivo del lanciatore» con un valore finto.

- Il lanciatore non ha mai parlato con l'`op` vero, con 1Password, con launchd o con un avviso vero: è provato solo con i finti. Si vede con la «Prova dal vivo del lanciatore»: che l'app accetti la copia di `op` in `/usr/local/lib/kit-segreti`; che `op item list` e `op run` nello stesso terminale finto chiedano un Touch ID solo; che `op signout` chiuda davvero l'autorizzazione (lo dice il forum, non i docs); che `op run` risolva i riferimenti messi nell'ambiente senza `--env-file` (i docs: «`op run` can scan environment variables and files for secret references»); che l'avviso di `osascript` lanciato da launchd compaia in primo piano; che cosa scrive l'avviso di 1Password come programma che chiede l'accesso.
- `installa-lanciatore.sh` non è mai stato lanciato con il `sudo` vero. Il controllo della firma di `op` (`codesign` con il Team ID `2BUA8C4S2C`) è stato provato a mano su `op` 2.43.0, fuori dalla sandbox degli agenti: dentro, `codesign` fallisce sempre.
- Le impostazioni di Claude Code vengono dai docs: il modello di questo repo non è stato caricato in una sessione vera. Il controllo è al passo 5 di «Applicare il kit».
- Gli script di migrazione non hanno mai chiamato l'`op` vero: i comandi vengono dai docs di 1Password e le prove usano un `op` finto. Tre cose che i docs non mostrano e che si vedono al primo giro vero: i nomi dei campi nei modelli (`credential` per API Credential, `password` per Password: se manca lo script si ferma prima di creare qualcosa), i campi `id` e `title` nell'uscita JSON di `op item list` e `op item create`, e se l'opzione `--title` vince sul titolo del modello (lo script mette lo stesso titolo in tutti e due). Per questo il primo giro si fa su un progetto solo, con `--prova` prima.
- `security find-generic-password -l` con il Portachiavi vero.
- I lavori automatici sono provati solo con `op` e `security` finti. Con l'`op` vero restano da vedere: che il piano personale lasci creare un account di servizio da CLI (i docs parlano di permessi solo per Teams e Business; se non va c'è `--incolla`); che `op service-account create --raw` stampi solo il token (i docs dicono «Only return the service account token»); se `op run` passa `OP_SERVICE_ACCOUNT_TOKEN` al comando (i docs non lo dicono: `op-auto` lo toglie comunque); quante richieste costa un `op run`.
- `security -i` con il Portachiavi vero: provato fino alla lettura di una riga di 938 caratteri, che arriva intera. La scrittura vera nella sandbox degli agenti è vietata: per questo `crea-auto.sh` la prova con un valore finto prima di creare l'account di servizio.

## File

| File | A cosa serve |
|---|---|
| `applica.sh` | Applica il kit a un progetto |
| `ruota.sh` | Guida la rotazione di una chiave |
| `inventario.sh` | Elenca i nomi dei segreti sparsi sul Mac |
| `importa-env.sh` | Porta un `.env` in 1Password, scrive `.env.op`, aggiorna il registro |
| `importa-portachiavi.sh` | Porta una voce del Portachiavi in 1Password |
| `verifica.sh` | Controlla con `op run` che le variabili di `.env.op` siano valorizzate |
| `confronta-env.sh` | Confronta due `.env` per nome: uguale o diverso, senza valori |
| `lib/op-comune.sh` | Funzioni comuni agli script di migrazione |
| `lib/auto-comune.sh` | Funzioni comuni ai lavori automatici |
| `crea-auto.sh`, `op-auto`, `sposta-in-auto.sh` | Lavori automatici: account di servizio, lancio, spostamento delle voci |
| `lanciatore/richiedi` | L'agente chiede un avvio, per id del comando |
| `lanciatore/lanciatore`, `lanciatore/lanciatore-corpo.sh` | Il lanciatore: coda, controlli, avviso, `op run` |
| `lanciatore/comandi.example.json` | Modello dell'elenco dei comandi |
| `lanciatore/local.kit-segreti.lanciatore.plist` | Agente di launchd |
| `installa-lanciatore.sh` | Copia il lanciatore tra i file di root (lo lancia il proprietario) |
| `modelli/SOUL-lanciatore.md` | Testo per SOUL.md / AGENTS.md degli agenti |
| `registro/scadenze.sh` | Stampa le chiavi in scadenza |
| `registro/registro.example.json` | Modello del registro senza valori |
| `modelli/gitignore` | Blocco per il `.gitignore` |
| `modelli/.env.op.example` | Modello dei riferimenti `op://` |
| `modelli/claude-settings.json` | `deny` e sandbox per Claude Code |
| `hook/pre-commit` | Ferma i `.env` in staging e lancia gitleaks |
| `prove/prova.sh` | Prove su cartelle finte |
| `prove/prova-migrazione.sh` | Prove della migrazione con `op` e `security` finti |
| `prove/prova-auto.sh` | Prove dei lavori automatici |
| `prove/prova-lanciatore.sh` | Prove del lanciatore con `op`, `osascript`, `script` e `sudo` finti |
| `README.md`, `LICENSE` | Riassunto in inglese e licenza MIT |

