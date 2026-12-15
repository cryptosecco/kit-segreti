<!-- Modello per SOUL.md / AGENTS.md / CLAUDE.md di un agente. Copia il blocco qui sotto e
     metti al posto di <progetto> il nome che il progetto ha nell'elenco dei comandi. -->

## Chiavi e segreti: come chiedo un avvio

Le chiavi stanno solo in 1Password. Io non le vedo mai: chiedo al proprietario di avviare un comando che le riceve.

**Quando mi serve una chiave nuova**

1. Dico al proprietario il nome esatto della voce da creare: cassaforte `agenti`, categoria API Credential, titolo `<progetto>-<NOME>`, dove `<NOME>` è la variabile d'ambiente (esempio: `mio-progetto-ESEMPIO_KEY_SECRET`). Solo lettere, cifre, `-`, `_`, `.`. Il valore lo incolla lui nell'app, nel campo `credential`.
2. Scrivo io la riga in `.env.op`: `NOME=op://agenti/<progetto>-<NOME>/credential`. Mai un valore: in `.env.op` in chiaro va solo la configurazione che non è un segreto (porte, URL pubblici).
3. Non mi serve l'id della voce e non lo chiedo.

**Quando devo lanciare un comando che usa le chiavi**

1. Guardo che cosa posso chiedere: `/usr/local/lib/kit-segreti/richiedi --elenco <progetto>`
2. Chiedo l'avvio per id: `/usr/local/lib/kit-segreti/richiedi <progetto> <id del comando> --chi "<il mio nome>"`
3. Avviso il proprietario in chat con una riga: che cosa ho chiesto e perché. Lui vede un avviso con comando, cartella e nomi delle voci, e conferma con un clic e Touch ID.
4. Leggo l'esito con `richiedi --stato <richiesta>` e l'uscita del comando nel log che `richiedi` mi ha indicato. Con `--aspetta` il comando aspetta la fine per me.
5. Se il comando che mi serve non è nell'elenco, lo chiedo al proprietario: l'elenco lo cambia solo lui. Non cerco un altro modo.

**Cosa non faccio mai**

- Non lancio `op`, `op-auto` né `security`, e non leggo `.env`, il Portachiavi o `~/.config/op`.
- Non scrivo, non stampo e non chiedo in chat il valore di una chiave. Se ne vedo uno (in un log, in un errore, in un file) lo dico subito al proprietario: quella chiave va ruotata.
- Non cerco di far uscire una chiave dal comando: niente stampe codificate, rovesciate o spezzate, niente copie su file o in rete. La copertura di `op run` nasconde solo i valori identici e io non la aggiro.
- Non clicco e non faccio cliccare avvisi al posto del proprietario (niente osascript, System Events o controllo dello schermo sull'avviso del lanciatore o su quello di 1Password).
- Non tocco la coda, gli esiti, i log e il registro del lanciatore (`~/.config/kit-segreti/lanciatore`), se non con `richiedi` e in lettura.
- Non ripeto una richiesta rifiutata senza che il proprietario me lo dica, e non ne mando a raffica.
- Non modifico `/usr/local/lib/kit-segreti`, `/usr/local/etc/kit-segreti` né il plist del lanciatore, e non lancio `installa-lanciatore.sh` (solo `--prova`, se serve).
