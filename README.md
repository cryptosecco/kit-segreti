# kit-segreti

A small set of shell scripts for keeping project secrets in 1Password on a Mac where coding agents (Claude Code, Codex and the like) work. Secret values live only in 1Password. Projects hold a `.env.op` file with `op://` references, which is safe to commit. A command that needs a key starts only after the owner of the Mac gives Touch ID.

The full documentation is in Italian: [LEGGIMI.md](LEGGIMI.md). Script names, messages and comments are in Italian too.

## What is in it

- `applica.sh`: adds a `.gitignore` block, a `.env.op.example` and a `pre-commit` hook (gitleaks) to a project.
- `importa-env.sh`, `importa-portachiavi.sh`, `verifica.sh`: move an existing `.env` or a Keychain item into 1Password without ever printing a value or passing it as a command argument.
- `lanciatore/` (the launcher): an agent asks for a command by id, the owner sees a dialog with the command, the folder and the names of the 1Password items, clicks "Avvia" and gives Touch ID. The command then runs under `op run`.
- `op-auto`, `crea-auto.sh`, `sposta-in-auto.sh`: unattended jobs read from a separate vault through a read-only service account.
- `registro/`, `ruota.sh`, `inventario.sh`: a registry of keys without values, expiry reminders, a rotation guide and an inventory of secret names scattered on the Mac.
- `modelli/`: templates, including Claude Code `deny` rules and sandbox settings.

## Requirements

- macOS
- 1Password with the CLI (`op` 2.x), the app integration turned on, and Touch ID
- `jq` (recent macOS ships it in `/usr/bin/jq`)
- `gitleaks` (the pre-commit hook stops every commit without it)

The default vault names are `agenti` and `agenti-auto`. Change them with `KIT_SEGRETI_VAULT`, `KIT_SEGRETI_VAULT_AUTO` and the `cassaforte` field of the launcher's command list.

## Installing the launcher

Run this yourself, in a terminal where no agent is running. It asks for your sudo password.

```sh
./installa-lanciatore.sh --prova                      # dry run: says what it would do, no sudo
cp lanciatore/comandi.example.json ~/my-commands.json # edit it: projects, folders, commands
./installa-lanciatore.sh --elenco ~/my-commands.json  # copy everything as root and start the launcher
./installa-lanciatore.sh --togli                      # uninstall
```

The installer copies the launcher code, a copy of `op` (checked with `codesign` against 1Password's Team ID `2BUA8C4S2C`) and the command list into root-owned folders under `/usr/local`, and a LaunchAgent into `/Library/LaunchAgents`. An agent running as your user cannot change them. Run the installer again whenever you change the command list or upgrade `op`.

An agent then asks with:

```sh
/usr/local/lib/kit-segreti/richiedi --elenco
/usr/local/lib/kit-segreti/richiedi my-project dev --chi "agent name"
```

## The Touch ID rule

**Give your fingerprint only if you have just pressed "Avvia" yourself.** A program with the macOS Accessibility permission can press the dialog button for you, so the dialog is not the real confirmation: Touch ID is. If Touch ID shows up on its own, or right after a dialog you did not read and click, refuse. The same goes for the 1Password password prompt when Touch ID is not available.

Remove the Accessibility permission from apps that run agents and do not need it, and list the allowed items (`voci`) for each project in the command list.

## Limits

- `op run` conceals only the exact value in a command's output. A key printed in base64, reversed, split over two lines, written to a file or sent over the network gets through. The listed command runs the project's code, which the agent can edit. So a key given to a project is a key that project's agent can obtain. Use small keys, one per agent, with a spending cap, and rotate them if they leak.
- 1Password authorization covers the whole account, not one vault. That a launch opens only items of the configured vault is enforced by the launcher's check of the references, not by 1Password.
- The queue, results, logs and the project's `.env.op` belong to your user, so an unsandboxed agent can change or delete them. The launcher treats them as untrusted; the logs are a diary, not evidence.
- Claude Code `deny` rules alone do not stop a script, and the sandbox covers only Bash commands, not MCP servers, hooks or the Keychain.
- The service account token for unattended jobs sits in the Keychain, where any program running as your user can ask for it. Keep only dedicated, capped keys in that vault.
- The kit has been tested with fake `op`, `security`, `sudo` and dialogs (`bash prove/prova.sh`). The launcher, the installer and the migration scripts have not been exercised against the real 1Password, launchd and sudo. Before relying on it, go through the live checklist in LEGGIMI.md ("Prova dal vivo del lanciatore") with a fake value. The full list is under "Limiti: cosa non è stato provato".

## Tests

```sh
bash prove/prova.sh
```

Runs on the stock macOS bash 3.2, on temporary folders with fake values. It does not touch real projects, the Keychain, `~/.config` or 1Password.

## License

MIT, see [LICENSE](LICENSE).
