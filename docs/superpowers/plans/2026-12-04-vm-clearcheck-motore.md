# VM ClearCheck - Motore (piano 1 di 3) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Costruire il motore PowerShell di VM ClearCheck: misure, profilo, piano, applicazione, ripristino e report, usabile da riga di comando con uscita JSON, base per l'app grafica.

**Architecture:** Un modulo PowerShell (`engine/VMClearCheck.psm1`) carica file per area (core + moduli). Le azioni sono dati (`engine/catalog/*.json`) eseguiti da "esecutori" tipizzati con tre operazioni: leggere lo stato, applicare, ripristinare. Ogni applicazione apre una sessione salvata in `%ProgramData%\VM ClearCheck\` da cui si annulla. Il punto d'ingresso `engine/clearcheck.ps1` espone comandi che scrivono JSON su stdout: l'app grafica (piano 2) usera' solo questo contratto.

**Tech Stack:** Windows PowerShell 5.1 (compatibile PowerShell 7), Pester 5, PSScriptAnalyzer, GitHub Actions su windows-2022 / windows-2025.

**Spec:** `docs/superpowers/specs/2026-12-04-vm-clearcheck-design.md` (nel repo `Mivenner/vm-network-check`, branch `claude/sharp-dijkstra-68s1o1`; va copiato in `docs/` del nuovo repo nel Task 1).

Piani successivi: **piano 2** app Tauri (interfaccia, avatar, licenza tecnico Ed25519 verificata in Rust, strumento `nuova-licenza`); **piano 3** pacchetti (installer, portatile, updater, predisposizione firma).

## Global Constraints

- Repo: `Mivenner/vm-clearcheck` (creato vuoto da Mike), branch `main`, identita' git Mike Venneri / mike.venneri@caffeaiello.it. README in italiano, versioni semantiche, prima versione motore `0.1.0`.
- Windows 10 1809+ e 11, x64. Codice compatibile con Windows PowerShell 5.1 e PowerShell 7 (niente `??`, ternario, `-Parallel`, `&&`).
- File `.ps1/.psm1/.psd1`: solo ASCII (PowerShell 5.1 senza BOM rompe gli accenti); gli accenti nei testi utente si scrivono con l'apostrofo (`e'`, `piu'`) come negli strumenti esistenti. I file JSON del catalogo sono UTF-8 e possono avere accenti.
- Testi per l'utente in italiano. Lessico del cliente: niente sigle senza spiegazione.
- Nessun nome di funzione a una o due lettere e nessun nome che coincida con un alias di sistema (`h`, `r`, `gl`...): prefisso `CC` per tutte le funzioni pubbliche (`Get-CCPlan`).
- Mai usare come variabile di ciclo a livello di script un nome uguale a una variabile di stato (PowerShell non distingue maiuscole: e' gia' successo `$r` contro `$R`).
- Dati: `%ProgramData%\VM ClearCheck\` (sottocartelle `sessioni\`, `misure\`, `report\`, `motore\`); sovrascrivibile con la variabile d'ambiente `VMCC_DATA` (usata dai test).
- Nessun invio di dati in rete. Uniche connessioni: le prove del modulo Rete.
- Livelli azione: `sicura` (visibile al cliente, reversibile, non tocca rete/sicurezza/aggiornamenti/dati) e `avanzata` (solo modalita' `tecnico`).
- Mai eliminare servizi; mai toccare: `WinDefend`, `wscsvc`, `mpssvc`, `BFE`, `wuauserv`, `UsoSvc`, `Audiosrv`, `AudioEndpointBuilder`, `Dhcp`, `Dnscache`, `NlaSvc`, `nsi`, `LanmanWorkstation`, `Wcmsvc`, `WlanSvc`, `CryptSvc`, `EventLog`, `RpcSs`, `Schedule`, `Winmgmt`. Il catalogo viene validato contro questo elenco (Task 3).
- Pulizia: non tocca Download, Documenti, Desktop, cache dei browser.
- Codici d'uscita della CLI: 0 ok, 1 avvisi, 2 problemi, 3 errore dello strumento.
- Applicare o ripristinare richiede amministratore: senza, codice 3 e nessuna modifica.

## Review Focus

1. Servizio, app o attivita' del catalogo assente su questa edizione di Windows: l'azione non compare nel piano, nessun errore (test nel Task 3 e Task 4).
2. Ripristino ripetuto o dopo che l'utente ha cambiato di nuovo l'impostazione: il ripristino rimette lo stato salvato, una seconda volta non fa nulla e non fallisce (test nel Task 2).
3. `applica` senza diritti di amministratore: codice 3, messaggio chiaro, nessuna sessione creata (test nel Task 10).
4. Profili utente con spazi o lettere accentate (`C:\Users\Nicolo' Rossi`, `C:\Users\Nicolò`): pulizia e avvio automatico funzionano e il JSON resta valido UTF-8 (test nel Task 5 e Task 7).
5. File in uso o collegamenti (junction) nelle cartelle da pulire: il file bloccato si salta e si conta, la junction non viene seguita fuori dalla cartella (test nel Task 7).

---

## Struttura dei file

```
engine/
  VMClearCheck.psd1          manifest (versione, file esportati)
  VMClearCheck.psm1          carica core/*.ps1 e modules/*.ps1
  clearcheck.ps1             CLI: comandi -> JSON su stdout
  core/Output.ps1            risultati (New-CCResult) e busta JSON della CLI
  core/Store.ps1             cartella dati, sessioni, misure
  core/Executors.ps1         registro degli esecutori + esecutore 'registro'
  core/Catalog.ps1           caricamento/validazione catalogo, domande, profilo, piano
  core/Apply.ps1             Invoke-CCApply / Invoke-CCRestore (sessioni)
  modules/Services.ps1       esecutori 'servizio', 'scheda-energia'
  modules/Startup.ps1        inventario avvio, esecutori 'avvio-run', 'attivita'
  modules/Apps.ps1           inventario programmi, esecutori 'appx', 'disinstalla'
  modules/Cleanup.ps1        bersagli di pulizia, esecutore 'pulizia'
  modules/Measure.ps1        misure, punteggio, consigli PC vecchio, attivita' dopo riavvio
  modules/Network.ps1        motore rete da vm-netcheck-win.ps1, esecutori 'rete'
  report/Report.ps1          report HTML + JSON
  catalog/azioni.json        azioni
  catalog/domande.json       domande del colloquio
  catalog/bloatware.json     app preinstallate inutili, ottimizzatori da evitare
  catalog/avvio-noti.json    voci di avvio note come non necessarie
assets/icona.png, assets/avatar.png
tests/*.Tests.ps1            Pester 5, eseguiti su Windows reale in CI
.github/workflows/motore.yml
```

---

### Task 1: Struttura, contratto JSON della CLI e CI

**Files:**
- Create: `engine/VMClearCheck.psd1`, `engine/VMClearCheck.psm1`, `engine/core/Output.ps1`, `engine/clearcheck.ps1`, `tests/Cli.Tests.ps1`, `.github/workflows/motore.yml`, `README.md`, `assets/icona.png`, `assets/avatar.png`, `docs/specs/2026-12-04-vm-clearcheck-design.md`, `.gitignore`

**Interfaces:**
- Produces:
  - `New-CCResult -Categoria <string> -Titolo <string> -Stato <OK|INFO|WARN|CRIT|NA> -Messaggio <string> [-Dettagli <string>] [-Azione <string>]` -> `[pscustomobject]` con campi `categoria, titolo, stato, messaggio, dettagli, azione`.
  - `Write-CCEnvelope -Comando <string> -Dati <object> [-Errori <string[]>]` -> scrive su stdout JSON `{ "strumento":"VM ClearCheck", "versione":"0.1.0", "comando":..., "ok":bool, "dati":..., "errori":[...] }` (UTF-8, `ConvertTo-Json -Depth 10`).
  - `clearcheck.ps1 -Comando <string> [altri parametri]` con parametri fissati qui: `-Comando`, `-Modalita cliente|tecnico` (default `cliente`), `-Profilo <file json>`, `-Azioni <string[]>`, `-Sessione <string>`, `-Voce <string>`, `-Out <dir>`, `-Completa`, `-Secondi <int>` (campionamento RAM, default 30). Accetta liste separate da virgola come lo script rete. Comando sconosciuto -> codice 3.
  - Comando `versione` -> `dati = { versione, powershell, windows }`.

- [ ] **Step 1: Preparare il repo**
  Clonare `Mivenner/vm-clearcheck` (vuoto). Copiare lo spec in `docs/specs/`. Convertire in PNG le immagini fornite da Mike (in sessione: `/tmp/claude-0/s/472008736453/scratchpad/clearcheck-assets/icona-vm-technology.jpg` e `avatar-mike.jpg`; se non piu' presenti, chiederle di nuovo a Mike): `assets/icona.png` 512x512, `assets/avatar.png` alta 1200 px.

- [ ] **Step 2: Scrivere i test che falliscono** (`tests/Cli.Tests.ps1`)
  - `versione restituisce JSON valido`: esegue `engine/clearcheck.ps1 -Comando versione`, `ConvertFrom-Json` riesce, `ok -eq $true`, `dati.versione -eq '0.1.0'`, `$LASTEXITCODE -eq 0`.
  - `comando sconosciuto esce con 3`: `-Comando boh` -> `$LASTEXITCODE -eq 3`, JSON con `ok -eq $false` e un errore.
  - `New-CCResult rifiuta uno stato non valido`: `{ New-CCResult -Stato 'BOH' ... } | Should -Throw`.
  - `tutti i file del motore sono ASCII`: nessun byte > 0x7F in `engine/**/*.ps*1`.

- [ ] **Step 3: Verificare che falliscano** - `Invoke-Pester tests/Cli.Tests.ps1` -> FAIL (file mancanti).

- [ ] **Step 4: Implementare** manifest, loader (dot-source in ordine `core/*`, poi `modules/*`, poi `report/*`), `Output.ps1`, CLI. La CLI imposta `[Console]::OutputEncoding = UTF8` e in caso di eccezione non gestita scrive la busta con `ok=false` ed esce con 3.

- [ ] **Step 5: CI** `.github/workflows/motore.yml`: su push e workflow_dispatch; job `analisi` (parse di ogni file, ASCII, `Invoke-ScriptAnalyzer -Severity Error`), job `test` matrix `os: [windows-2022, windows-2025]` x `shell: [powershell, pwsh]` che installa Pester 5 (`Install-Module Pester -MinimumVersion 5.5 -Force -SkipPublisherCheck`) ed esegue `Invoke-Pester tests -CI` con `$env:VMCC_DATA` in `$env:RUNNER_TEMP\vmcc`.

- [ ] **Step 6: Verificare** - CI verde su tutte e quattro le combinazioni.

- [ ] **Step 7: Commit** - `git commit -m "motore: struttura, contratto JSON della CLI, CI"`

---

### Task 2: Sessioni, esecutori e ripristino

**Files:**
- Create: `engine/core/Store.ps1`, `engine/core/Executors.ps1`, `engine/core/Apply.ps1`, `tests/Apply.Tests.ps1`

**Interfaces:**
- Consumes: `New-CCResult` (Task 1).
- Produces:
  - `Get-CCDataDir -Sub <string>` -> percorso creato se manca (`$env:VMCC_DATA` oppure `%ProgramData%\VM ClearCheck`).
  - `Register-CCExecutor -Tipo <string> -GetState <scriptblock> -Apply <scriptblock> -Restore <scriptblock> -Reversibile <bool>`; i blocchi ricevono `param($Azione)` (oggetto del catalogo) e `GetState` restituisce un oggetto serializzabile; `Restore` riceve `param($Azione, $Stato)`.
  - `Get-CCExecutor -Tipo <string>`.
  - `Invoke-CCApply -Azioni <object[]> [-Descrizione <string>]` -> sessione `{ id, creata, voci: [{ id_azione, titolo, tipo, reversibile, stato_prima, esito: 'fatto'|'errore'|'saltato', errore, riavvio }] }` salvata in `sessioni\<id>\sessione.json`; `id` = `yyyyMMdd-HHmmss` + 4 caratteri casuali. Un'azione che fallisce non ferma le altre.
  - `Invoke-CCRestore -Sessione <string> [-Voce <string>]` -> elenco esiti; segna le voci ripristinate (`ripristinata: true`) nel file di sessione; voci non reversibili -> esito `non-annullabile`.
  - `Get-CCSessions` -> sessioni ordinate dalla piu' recente.
  - Esecutore `registro`: parametri azione `{ chiave, nome, valore, tipo: 'DWord'|'String' }`; stato = valore attuale o `$null` se assente; ripristino di `$null` = rimozione del valore.

- [ ] **Step 1: Test che falliscono** (`tests/Apply.Tests.ps1`, chiave di prova `HKCU:\Software\VMClearCheckTest`, cancellata in `AfterAll`):
  - `applica e ripristina un valore di registro`: valore iniziale 5 -> applica 1 -> legge 1 -> `Invoke-CCRestore` -> legge 5.
  - `ripristino di un valore che non esisteva lo rimuove`.
  - `secondo ripristino non fa nulla e non fallisce`: seconda chiamata -> esito `gia-ripristinata`, valore invariato.
  - `ripristino dopo una modifica dell'utente rimette lo stato salvato`: applica 1, l'utente scrive 7, ripristino -> 5.
  - `un errore non blocca le altre azioni`: due azioni, la prima con chiave `HKLM:\NonEsiste\...` non scrivibile da esecutore finto che lancia eccezione -> esiti `errore`, `fatto`.
  - `voce non reversibile`: esecutore di prova con `-Reversibile $false` -> ripristino restituisce `non-annullabile`.
  - `ripristino di una sola voce` con `-Voce`.

- [ ] **Step 2: Verificare che falliscano** - `Invoke-Pester tests/Apply.Tests.ps1` -> FAIL.

- [ ] **Step 3: Implementare** `Store.ps1`, `Executors.ps1` (hashtable di script, esecutore `registro`), `Apply.ps1`. Il file di sessione si scrive dopo ogni voce (se il processo muore, il ripristino resta possibile).

- [ ] **Step 4: Verificare** - test verdi.

- [ ] **Step 5: Commit** - `git commit -m "motore: sessioni, esecutori, ripristino"`

---

### Task 3: Catalogo, domande, profilo e piano

**Files:**
- Create: `engine/core/Catalog.ps1`, `engine/catalog/azioni.json`, `engine/catalog/domande.json`, `tests/Catalog.Tests.ps1`

**Interfaces:**
- Consumes: `Get-CCExecutor` (Task 2).
- Produces:
  - Schema azione (in `azioni.json`, array): `{ "id", "modulo": "servizi|avvio|programmi|pulizia|rete|impostazioni", "titolo", "spiegazione", "livello": "sicura|avanzata", "tipo": <esecutore>, "parametri": {...}, "bloccata_da": [etichette], "sintomi": [ "avvio"|"lentezza"|"internet"|"rumore"|"spazio"|"popup" ], "riavvio": bool }`.
  - Schema domanda (`domande.json`): `{ "id", "testo", "aiuto", "tipo": "si-no"|"scelta-multipla", "etichetta_se_si": "stampa", "opzioni": [{ "id", "testo", "sintomo" }], "rileva": "stampanti|bluetooth|dominio|vpn|touch|condivisione|remoto"|null }`. Domande della prima versione: stampa, bluetooth, gioco (`gaming`), aziendale, remoto, condivisione, touch, fastidi (scelta multipla sui sei sintomi).
  - `Get-CCCatalog` -> azioni validate. Validazione (eccezione se fallisce): id unici, `tipo` registrato, `livello` valido, nessun parametro `nome` di servizio nell'elenco protetto dei Global Constraints.
  - `Get-CCQuestions` -> domande con `suggerimento` (true/false/null) da `Get-CCAutoProfile`.
  - `Get-CCAutoProfile` -> `{ stampa, bluetooth, dominio, vpn, touch, condivisione, remoto }` booleani rilevati (stampanti non virtuali installate; adattatore Bluetooth presente; `PartOfDomain`; schede VPN con la regex dello strumento rete; `Win32_PnPEntity` HID touch; condivisioni non amministrative `Get-SmbShare`; RDP abilitato `fDenyTSConnections=0`).
  - Profilo (file JSON passato a `-Profilo`): `{ "etichette": [string], "sintomi": [string] }`.
  - `Get-CCPlan -Profilo <obj> -Modalita cliente|tecnico` -> azioni applicabili: livello consentito dalla modalita', nessuna etichetta del profilo in `bloccata_da`, `GetState` dell'esecutore non `$null`-assente (servizio/app/attivita' esistente) e diverso dallo stato di arrivo; ordinate mettendo prima quelle con un sintomo scelto. Ogni voce: `{ id, modulo, titolo, spiegazione, livello, riavvio, in_evidenza }`.
  - CLI: comandi `domande` e `piano` (con `-Profilo`, `-Modalita`).

- [ ] **Step 1: Test che falliscono** (`tests/Catalog.Tests.ps1`):
  - `il catalogo reale e' valido`: `Get-CCCatalog` non lancia; almeno 15 azioni; ogni azione `sicura` ha esecutore reversibile.
  - `la validazione rifiuta un servizio protetto`: catalogo di prova con servizio `WinDefend` -> `Should -Throw '*protetto*'`.
  - `un'etichetta del profilo blocca l'azione`: catalogo di prova con esecutore finto e azione `bloccata_da: ['stampa']`; profilo `{etichette:['stampa']}` -> l'azione non c'e'; profilo vuoto -> c'e'. `Get-CCCatalog` e `Get-CCPlan` accettano `-Percorso` per caricare un catalogo di prova.
  - `il cliente non vede azioni avanzate`; `il tecnico le vede`.
  - `un'azione su un servizio inesistente non compare nel piano` (Review Focus 1).
  - `il sintomo mette in evidenza`: profilo con sintomo `avvio` -> le azioni con `sintomi` contenente `avvio` hanno `in_evidenza: true` e vengono prima.
  - `domande restituisce 8 domande con suggerimento`.

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare** `Catalog.ps1` e i due JSON (le azioni dei moduli si aggiungono nei Task 4-7; qui almeno quelle di registro: Ottimizzazione recapito `DODownloadMode=1` da `vm-netcheck-win.ps1`, livello `sicura`).
- [ ] **Step 4: Verificare** - test verdi.
- [ ] **Step 5: Commit** - `git commit -m "motore: catalogo, domande, profilo, piano"`

---

### Task 4: Servizi

**Files:**
- Create: `engine/modules/Services.ps1`, `tests/Services.Tests.ps1`
- Modify: `engine/catalog/azioni.json`

**Interfaces:**
- Consumes: `Register-CCExecutor` (Task 2), schema azione (Task 3).
- Produces:
  - Esecutore `servizio`, parametri `{ nome, avvio: 'Manual'|'Disabled' }`. Stato = `{ avvio: 'Auto'|'Manual'|'Disabled', ritardato: bool }` o `$null` se il servizio non esiste. Applica e ripristina con `sc.exe config <nome> start= auto|delayed-auto|demand|disabled` (eccezione se `$LASTEXITCODE -ne 0`); applicare `Disabled` ferma anche il servizio. Considerato "gia' a posto" se il livello attuale e' gia' pari o inferiore (Auto 3 > Manual 2 > Disabled 1).
  - Esecutore `scheda-energia`, parametri `{ scheda }` (nome) o `{ tutte_fisiche: true }`: classe WMI `root\wmi MSPower_DeviceEnable` con `InstanceName -like "<PnPDeviceID>*"`, come `Set-NicPowerSave` in `vm-netcheck-win.ps1`; stato `$null` se la classe non ha l'istanza.
  - Azioni nel catalogo (livello `sicura` salvo dove indicato):
    - Da `-OttimizzaServizi`: `DiagTrack` Disabled, `dmwappushservice` Disabled, `RemoteRegistry` Disabled, `RetailDemo` Disabled, `MapsBroker` Manual, `lfsvc` Manual, `Fax` Manual, `WMPNetworkSvc` Manual, `XblAuthManager`/`XblGameSave`/`XboxNetApiSvc`/`XboxGipSvc` Manual (bloccate da `gaming`), `SSDPSrv` Manual (bloccata da `condivisione`).
    - Per profilo: `Spooler` Manual (bloccata da `stampa`); `bthserv`, `BTAGService` Manual (bloccate da `bluetooth`); `TabletInputService` Manual (bloccata da `touch`); `WSearch` non si tocca.
    - Risparmio energia delle schede (`scheda-energia`, `tutte_fisiche`) con sintomo `internet`.
    - Avanzate: nessuna nella prima versione per i servizi Microsoft; i servizi di terzi si gestiscono dal modulo Avvio (Task 5).

- [ ] **Step 1: Test che falliscono** (`tests/Services.Tests.ps1`). `BeforeAll` crea un servizio finto `VMCCTest` (`sc.exe create VMCCTest binPath= "C:\Windows\System32\svchost.exe -k vmcctest" start= auto`), `AfterAll` lo cancella (`sc.exe delete`):
  - `servizio: auto -> disabled -> ripristino auto`.
  - `servizio: delayed-auto viene ripristinato come ritardato`.
  - `servizio gia' manuale: l'azione Manual non compare nel piano`.
  - `servizio inesistente: GetState restituisce $null` (Review Focus 1).
  - `scheda-energia senza istanza WMI: GetState $null`.
  - `tutte le azioni servizio del catalogo hanno nomi non protetti`.

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare** esecutori e voci di catalogo.
- [ ] **Step 4: Verificare** - test verdi in CI.
- [ ] **Step 5: Commit** - `git commit -m "motore: servizi e risparmio energia schede"`

---

### Task 5: Programmi all'avvio

**Files:**
- Create: `engine/modules/Startup.ps1`, `engine/catalog/avvio-noti.json`, `tests/Startup.Tests.ps1`
- Modify: `engine/core/Catalog.ps1` (azioni generate dall'inventario)

**Interfaces:**
- Consumes: esecutori (Task 2), `Get-CCPlan` (Task 3).
- Produces:
  - `Get-CCStartupItems` -> `[{ id, origine: 'run-utente'|'run-macchina'|'cartella-utente'|'cartella-comune'|'attivita'|'servizio-terzi', nome, comando, percorso_file, editore, firma: 'Valid'|...|'n/d', attiva: bool, nota: string, sospetta: bool }]`. Sorgenti: `HKCU/HKLM(\WOW6432Node)\...\Run`, cartelle Esecuzione automatica, attivita' pianificate non `\Microsoft\` con trigger all'accesso o all'avvio, servizi di terzi automatici. Stato "disattivata" letto da `...\Explorer\StartupApproved\Run|Run32|StartupFolder` (primo byte dispari = disattivata). `sospetta` con la regex dei comandi sospetti di `vm-netcheck-win.ps1`.
  - `avvio-noti.json`: `[{ "modello": regex sul nome o sul percorso, "nota": "aggiornamento automatico di ...", "livello": "sicura"|"avanzata" }]` (es. updater di Adobe/Java/Google/Spotify/Steam/Discord/OneDrive-no: OneDrive non si tocca per il cliente).
  - Esecutore `avvio-run`, parametri `{ approvato: 'Run'|'Run32'|'StartupFolder', radice: 'HKCU'|'HKLM', nome }`: disattiva come Gestione attivita' (scrive il valore binario `StartupApproved` con primo byte `03`, ripristina il valore precedente o lo rimuove). Non cancella mai la voce Run.
  - Esecutore `attivita`, parametri `{ percorso, nome }`: `Disable-ScheduledTask` / `Enable-ScheduledTask`.
  - Esecutore `servizio` (Task 4) riusato per i servizi di terzi, solo livello `avanzata`.
  - `Get-CCPlan` aggiunge azioni generate: voci attive che corrispondono ad `avvio-noti.json` con il livello indicato; tutte le altre voci attive solo in modalita' tecnico come `avanzata`.
  - CLI: comando `avvio` -> inventario.

- [ ] **Step 1: Test che falliscono** (`tests/Startup.Tests.ps1`), voce di prova `HKCU\...\Run\VMCCTestUpdater` = `"C:\Program Files\Vm Test Ò\updater.exe" /bg` e attivita' `\VMCCTest\Aggiorna`:
  - `l'inventario trova la voce Run con percorso accentato e il JSON resta valido` (Review Focus 4).
  - `disattivare e ripristinare una voce Run come Gestione attivita'`: dopo applica `StartupApproved\Run\VMCCTestUpdater` ha primo byte 3 e la voce Run esiste ancora; dopo ripristino il valore torna come prima (assente).
  - `attivita': disattiva e riattiva`.
  - `voce nota: compare al cliente se il modello e' sicuro`; `voce sconosciuta: solo al tecnico`.
  - `comando sospetto viene segnalato` (`powershell -w hidden -enc ...`).

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Verificare.**
- [ ] **Step 5: Commit** - `git commit -m "motore: programmi all'avvio"`

---

### Task 6: Programmi installati

**Files:**
- Create: `engine/modules/Apps.ps1`, `engine/catalog/bloatware.json`, `tests/Apps.Tests.ps1`
- Modify: `engine/core/Catalog.ps1`

**Interfaces:**
- Consumes: esecutori (Task 2), `Get-CCPlan` (Task 3).
- Produces:
  - `Get-CCInstalledApps` -> `[{ id, nome, versione, editore, installato_il, dimensione_mb, tipo: 'desktop'|'store', pacchetto, disinstalla, disinstalla_silenziosa, segnali: [string] }]` da `HKLM\...\Uninstall`, `HKLM\WOW6432Node\...\Uninstall`, `HKCU\...\Uninstall` (escludi `SystemComponent=1` e voci senza `DisplayName`) e `Get-AppxPackage` dell'utente (escludi `IsFramework`, `NonRemovable`, `SignatureKind -eq 'System'`).
  - `segnali`: `bloatware` (nome in `bloatware.json.store`), `da-evitare` (pulitori di registro / booster, `bloatware.json.da_evitare`), `antivirus-doppio` (piu' di un prodotto in `root\SecurityCenter2 AntiVirusProduct` oltre a Defender attivo), `vecchio` (installato da piu' di 5 anni e editore non Microsoft), `abbandonato` (`bloatware.json.abbandonati`: es. Adobe Flash, Java 6/7, QuickTime, Silverlight).
  - `bloatware.json`: `{ "store": [nomi pacchetto Appx], "da_evitare": [regex], "abbandonati": [regex] }`. Fonte: Win11Debloat e WinUtil, verificati uno per uno; nessun pacchetto di sistema (Store, Calcolatrice, Foto, Blocco note, Terminale, Impostazioni).
  - Esecutore `appx`, parametri `{ pacchetto }`: `Remove-AppxPackage` per l'utente corrente; stato = `PackageFullName` o `$null`; `Reversibile $false` (si reinstalla dallo Store, lo Storico lo dice). Livello `sicura` solo per pacchetti di `bloatware.json.store`.
  - Esecutore `disinstalla`, parametri `{ id }`: lancia `QuietUninstallString` se presente, altrimenti `UninstallString` in primo piano e attende; `Reversibile $false`; livello sempre `avanzata`.
  - CLI: comando `programmi`.

- [ ] **Step 1: Test che falliscono** (`tests/Apps.Tests.ps1`), voce finta `HKCU\...\Uninstall\VMCCFinto` con `DisplayName 'Super Registry Booster'`, `InstallDate` di 6 anni fa:
  - `inventario trova la voce desktop con segnali da-evitare e vecchio`.
  - `SystemComponent=1 viene escluso`.
  - `appx: Remove-AppxPackage viene chiamato per l'utente corrente` (Pester `Mock Remove-AppxPackage`, nessun `-AllUsers`).
  - `disinstalla e' sempre avanzata e non reversibile`.
  - `bloatware.json non contiene pacchetti di sistema` (elenco vietato: `Microsoft.WindowsStore`, `Microsoft.WindowsCalculator`, `Microsoft.Windows.Photos`, `Microsoft.WindowsNotepad`, `Microsoft.WindowsTerminal`, `Microsoft.DesktopAppInstaller`, `Microsoft.SecHealthUI`).

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Verificare.**
- [ ] **Step 5: Commit** - `git commit -m "motore: programmi installati"`

---

### Task 7: Pulizia

**Files:**
- Create: `engine/modules/Cleanup.ps1`, `tests/Cleanup.Tests.ps1`
- Modify: `engine/catalog/azioni.json`

**Interfaces:**
- Consumes: esecutori (Task 2).
- Produces:
  - `Get-CCCleanupTargets` -> `[{ id, titolo, percorso, file, byte }]` per: `temp-utente` (`$env:TEMP`), `temp-sistema` (`%SystemRoot%\Temp`), `wu-cache` (`%SystemRoot%\SoftwareDistribution\Download`), `do-cache` (Ottimizzazione recapito: `Delete-DeliveryOptimizationCache` se disponibile, altrimenti `%SystemRoot%\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache`), `dump` (`%SystemRoot%\Minidump`, `%SystemRoot%\MEMORY.DMP`, `%LOCALAPPDATA%\CrashDumps`), `miniature` (`%LOCALAPPDATA%\Microsoft\Windows\Explorer\thumbcache_*.db`), `cestino`. Solo file piu' vecchi di 24 ore nelle cartelle temp.
  - Esecutore `pulizia`, parametri `{ bersaglio }`: stato = `{ file, byte }`; applica cancella, salta i file bloccati e li conta, non segue junction/symlink (si enumera con `Get-ChildItem -Force -Attributes !ReparsePoint` ricorsivo e si cancellano solo i figli reali); per `wu-cache` ferma `wuauserv` e `bits` prima e li riavvia dopo anche in caso di errore; risultato `{ liberati_byte, saltati }`. `Reversibile $false`. Azioni nel catalogo: una per bersaglio, livello `sicura`, sintomo `spazio`.
  - CLI: comando `pulizia` -> bersagli con dimensioni (non cancella).

- [ ] **Step 1: Test che falliscono** (`tests/Cleanup.Tests.ps1`) con una cartella temp finta (`$env:TEMP` reindirizzato su `$TestDrive\Utente Ò\Temp`):
  - `conta file e byte` e `cancella solo i file vecchi di oltre 24 ore` (date impostate con `LastWriteTime`).
  - `file bloccato viene saltato e contato` (aperto con `[IO.File]::Open(..., 'Open', 'Read', 'None')` durante l'applica) - Review Focus 5.
  - `junction verso una cartella esterna non viene seguita`: junction `temp\link -> $TestDrive\fuori` (`New-Item -ItemType Junction`), dopo l'applica il file in `fuori` esiste ancora - Review Focus 5.
  - `percorso con spazi e accenti` - Review Focus 4.
  - `wu-cache riavvia i servizi anche se la cancellazione fallisce` (Mock `Remove-Item` che lancia, Mock `Start-Service` chiamato 2 volte).

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Verificare.**
- [ ] **Step 5: Commit** - `git commit -m "motore: pulizia"`

---

### Task 8: Misure, punteggio, consigli PC vecchio, misura dopo il riavvio

**Files:**
- Create: `engine/modules/Measure.ps1`, `tests/Measure.Tests.ps1`

**Interfaces:**
- Consumes: `Get-CCStartupItems` (Task 5), `Get-CCDataDir` (Task 2), `Invoke-CCNetQuick` (Task 9, chiamata solo se disponibile: fino al Task 9 il campo rete e' `$null`).
- Produces:
  - `Get-CCMeasure [-Secondi <int>]` -> `{ data, avvio_s, avvio_principale_s, ram_usata_pct, ram_totale_gb, processi, avvio_attivi, servizi_automatici_attivi, spazio_libero_gb, spazio_libero_pct, rete: { critici, avvisi } | $null }`. Avvio: ultimo evento ID 100 di `Microsoft-Windows-Diagnostics-Performance/Operational` (`BootTime`, `MainPathBootTime` in ms -> s, una cifra decimale), `$null` se assente. RAM e processi: media di campioni ogni 5 s per `-Secondi`. Salvata in `misure\<data>.json`.
  - `Get-CCScore -Misura <obj>` -> `{ punteggio: 0..100, penalita: [{ voce, punti, motivo }] }` con questi pesi:
    - avvio_s > 30: `min(25, round((avvio_s - 30) / 3))`
    - ram_usata_pct > 50: `min(20, round((ram_usata_pct - 50) / 2))`
    - avvio_attivi > 8: `min(15, 2 * (avvio_attivi - 8))`
    - spazio_libero_pct < 15: 20; < 25: 10
    - rete: `min(20, 10 * critici) + min(10, 3 * avvisi)`
    - punteggio = `max(0, 100 - somma)`; misure `$null` non penalizzano.
  - `Compare-CCMeasure -Prima <obj> -Dopo <obj>` -> `[{ voce, prima, dopo, differenza, migliorato: bool }]`.
  - `Get-CCOldPcAdvice` -> risultati `New-CCResult` categoria `PC vecchio`: disco di sistema HDD (`Get-PhysicalDisk MediaType`) -> WARN "Passare a un SSD: e' il miglioramento piu' grande"; RAM < 8 GB -> WARN; spazio libero < 15% -> WARN; processore con piu' di 8 anni (`Win32_Processor` + data BIOS come stima) -> INFO; batteria con capacita' piena < 60% della progettata (`root\wmi BatteryFullChargedCapacity` / `BatteryStaticData`) -> INFO.
  - `Register-CCAfterReboot -Sessione <string>`: copia `engine\` in `motore\`, registra l'attivita' `\VM ClearCheck\MisuraDopo` all'accesso dell'utente corrente che esegue `motore\clearcheck.ps1 -Comando misura-dopo -Sessione <id>`; `misura-dopo` salva la misura nella sessione (`misura_dopo`) e cancella l'attivita'.
  - CLI: `misura`, `punteggio`, `consigli`, `misura-dopo`.

- [ ] **Step 1: Test che falliscono** (`tests/Measure.Tests.ps1`):
  - `Get-CCScore` con tabella di casi: misura perfetta -> 100; `avvio_s=90` -> 80; `ram_usata_pct=90` -> 80; `avvio_attivi=20` -> 85; `spazio_libero_pct=10` -> 80; `rete {critici:3, avvisi:5}` -> 70; tutto `$null` -> 100.
  - `Get-CCMeasure -Secondi 5` restituisce tutti i campi e salva il file.
  - `Compare-CCMeasure`: avvio 90 -> 60 `migliorato: true`; RAM 40 -> 45 `migliorato: false`.
  - `misura-dopo cancella l'attivita'` (registrata con un percorso in `$TestDrive`).

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Verificare.**
- [ ] **Step 5: Commit** - `git commit -m "motore: misure, punteggio, consigli, misura dopo il riavvio"`

---

### Task 9: Modulo Rete

**Files:**
- Create: `engine/modules/Network.ps1`, `tests/Network.Tests.ps1`
- Modify: `engine/catalog/azioni.json`, `engine/core/Catalog.ps1` (`Get-CCPlan` aggiunge le azioni di `Get-CCNetFixes`)
- Origine: `windows/vm-netcheck-win.ps1` 1.0.0 del repo `Mivenner/vm-network-check` (copiare, non collegare).

**Interfaces:**
- Consumes: `New-CCResult` (Task 1), esecutori (Task 2).
- Produces:
  - Trasformare le sezioni dello script in funzioni che restituiscono risultati (niente `Write-Host`, niente variabili `$script:` condivise: lo stato passa per parametri o per un oggetto contesto `$Ctx`): `Invoke-CCNetDiagnosi [-Completa] [-Siti <string[]>]` -> `{ risultati: [...], dati: {...} }`. Senza `-Completa` esegue: adattatori/gateway, proxy, registro/dirottamenti, DNS, connettivita' (senza MTU e IP pubblico). Con `-Completa` aggiunge MTU, IP pubblico, percorso (traceroute), porte, eventi, servizi e filtri.
  - `Invoke-CCNetQuick` -> `{ critici, avvisi }` dalla diagnosi rapida (usata da `Get-CCMeasure`).
  - `Invoke-CCNetMonitor -Minuti <int> -Intervallo <int> [-Siti]` -> campioni ed eventi come in `-Monitora`; scrive anche il CSV in `report\`.
  - Esecutore `rete`, parametri `{ operazione: 'flush-dns'|'flush-arp'|'reset-winhttp'|'reset-winsock'|'reset-ip'|'proxy-utente-off'|'hosts-pulisci'|'hosts-percorso'|'dns-dhcp' , ... }`. Reversibili (con stato salvato): `proxy-utente-off`, `hosts-pulisci` (copia del file), `hosts-percorso`, `dns-dhcp` (server precedenti). Non reversibili: `flush-*`, `reset-*`. Livelli: `flush-dns`, `flush-arp` = `sicura`; tutte le altre = `avanzata`. Le azioni con condizione (proxy locale, righe hosts dirottate, DNS sconosciuti) compaiono nel piano solo se la diagnosi le ha trovate: `Get-CCPlan` riceve i suggerimenti tramite `Get-CCNetFixes` -> `[ { operazione, parametri, motivo } ]`.
  - CLI: `rete` (rapida), `rete -Completa`, `monitora -Minuti -Intervallo`.

- [ ] **Step 1: Test che falliscono** (`tests/Network.Tests.ps1`):
  - `diagnosi rapida su runner: nessun 'Controllo non completato'` e almeno 15 risultati; categorie presenti: Adattatori, Proxy, Registro, DNS, Connettivita'.
  - `hosts con dirottamento finto`: file hosts di prova (il percorso del file hosts e' un parametro del contesto) con `1.2.3.4 www.paypal.com` -> CRIT e `Get-CCNetFixes` propone `hosts-pulisci`; applica + ripristina riporta il file identico (hash).
  - `proxy-utente-off` applica e ripristina `ProxyEnable/ProxyServer/AutoConfigURL` (valori di prova in HKCU, ripristinati in `AfterAll`).
  - `il cliente vede solo flush-dns e flush-arp`.
  - `Invoke-CCNetMonitor -Minuti 1 -Intervallo 15` -> almeno 2 campioni e il riepilogo non sovrascrive i risultati (regressione del bug `$r`/`$R`).

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare** partendo dal codice esistente; portare con se' le correzioni gia' fatte (alias `H`, route predefinite con ripiego WMI, `MSPower_DeviceEnable`, niente closure).
- [ ] **Step 4: Verificare** - test verdi su tutta la matrice CI.
- [ ] **Step 5: Commit** - `git commit -m "motore: modulo rete"`

---

### Task 10: Report, storico e flusso completo dalla CLI

**Files:**
- Create: `engine/report/Report.ps1`, `tests/EndToEnd.Tests.ps1`
- Modify: `engine/clearcheck.ps1`, `README.md`

**Interfaces:**
- Consumes: tutto quanto sopra.
- Produces:
  - `New-CCReport -Sessione <string> [-Cliente <string>] [-Tecnico <string>] [-Semplice]` -> scrive `report\<computer>_<data>.html` e `.json`, restituisce i percorsi. Contenuto: intestazione col marchio (icona `assets/icona.png` incorporata in base64), misure prima/dopo con `Compare-CCMeasure`, punteggio prima/dopo, azioni fatte con esito e se annullabili, risultati della diagnosi (rete, PC vecchio), sezione "Come annullare". Stile identico ai report di VM Network Check (stessi colori, semaforo, righe). `-Semplice` per il cliente: niente dettagli tecnici, solo testi e numeri.
  - Comandi CLI finali: `versione, domande, profilo-auto, piano, applica, ripristina, sessioni, misura, misura-dopo, punteggio, consigli, avvio, programmi, pulizia, rete, monitora, report`. `applica` richiede `-Azioni` (id del piano) e amministratore, salva una misura "prima" se non presente nelle ultime 2 ore, crea la sessione, registra `Register-CCAfterReboot` se almeno un'azione ha `riavvio: true` o se e' cambiato un servizio o l'avvio, e restituisce la sessione. Prima della prima azione crea un punto di ripristino di Windows (`Checkpoint-Computer -Description 'VM ClearCheck' -RestorePointType MODIFY_SETTINGS`); se la protezione e' disattivata o Windows rifiuta (limite di uno ogni 24 ore) la sessione registra `punto_ripristino: false` con il motivo e si prosegue (il ripristino proprio resta valido).
  - Codice d'uscita della CLI per i comandi di diagnosi: 2 con almeno un CRIT, 1 con almeno un WARN, altrimenti 0.
  - README: cos'e', comandi della CLI con esempi, garanzie (cosa si annulla e cosa no), elenco di cosa non viene mai toccato.

- [ ] **Step 1: Test che falliscono** (`tests/EndToEnd.Tests.ps1`), su runner come amministratore:
  - `flusso completo`: `profilo-auto` -> profilo `{etichette:[], sintomi:['avvio']}` -> `piano` (cliente) non vuoto -> `applica` delle prime 3 azioni reversibili -> `sessioni` contiene la sessione -> `report` crea HTML e JSON validi -> `ripristina` -> lo stato di ogni azione torna `stato_prima`.
  - `applica senza amministratore esce con 3 e non crea sessioni`: eseguito con `Start-Process` sotto un utente standard creato nel test (`New-LocalUser`, rimosso in `AfterAll`) oppure, se non possibile sul runner, con `$env:VMCC_FORCE_NONADMIN=1` letto dalla funzione di controllo dei diritti (Review Focus 3).
  - `applica con un id inesistente`: codice 3, nessuna modifica.
  - `la sessione registra l'esito del punto di ripristino` (`punto_ripristino` presente, true o false con motivo).
  - `il report HTML contiene il punteggio e la sezione Come annullare`.

- [ ] **Step 2: Verificare che falliscano.**
- [ ] **Step 3: Implementare** report e comandi mancanti della CLI; aggiornare il README.
- [ ] **Step 4: Verificare** - CI verde su tutta la matrice.
- [ ] **Step 5: Commit e rilascio motore** - `git commit -m "motore: report, storico, flusso completo"`; tag `v0.1.0-motore` solo dopo CI verde (pubblicazione della release a cura di Mike se la sessione non puo' crearla).
