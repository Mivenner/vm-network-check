# VM ClearCheck - documento di progetto

Data: 2026-12-04. Autore: Mike Venneri (vm technology), con Claude.
Stato: in attesa di approvazione (decisioni di Mike su licenza e firma incluse, sezione 10).

## 1. Perché

Mike (vm technology) ha costruito strumenti di diagnosi singoli (per Windows: VM Network Check per Windows,
`windows/vm-netcheck-win.ps1` in `Mivenner/vm-network-check`). Vuole un'unica applicazione Windows installabile,
con il suo marchio, che:

- renda più puliti e veloci i PC Windows, anche quelli vecchi;
- faccia bella figura davanti al cliente (scenografica, con l'avatar di Mike come guida);
- sia onesta: niente "pulitori di registro" o "liberatori di RAM", ogni modifica spiegata, misurata e annullabile;
- serva sia ai clienti (da soli, guidati) sia ai tecnici di vm technology (controllo completo e report).

Successo: un cliente usa l'app da solo senza rompere niente e vede un miglioramento misurato; un tecnico in 15 minuti
su un PC sconosciuto ha diagnosi, interventi fatti e un report col marchio vm technology da consegnare.

## 2. Utenti e modalità

Un'unica app, due modalità.

**Modalità Cliente** (predefinita all'avvio)
- L'avatar accoglie, fa un colloquio breve (6-10 domande), propone un piano spiegato riga per riga.
- Applica solo azioni classificate "sicure" (vedi 5.3), sempre reversibili, dopo conferma.
- Mostra il punteggio prima/dopo e salva un report semplice.

**Modalità Tecnico**
- Si sblocca con una licenza firmata personale del tecnico (vedi sezione 10), letta dalla chiavetta o importata
  una volta nell'app.
- Vede tutti i moduli e tutti i dettagli, può applicare anche azioni "avanzate", inserisce cliente e tecnico,
  genera il report vm technology, consulta lo storico del PC.

## 3. Obiettivi, non obiettivi, anti-obiettivi

Obiettivi della prima versione:
1. Colloquio e profilo d'uso.
2. Servizi di Windows non necessari per quel profilo.
3. Programmi all'avvio.
4. Software preinstallato inutile (bloatware) e programmi abbandonati.
5. Pulizia dei file temporanei (temp utente e sistema, cache di Windows Update, cestino, dump, cache miniature).
6. Controllo rete: il motore di `vm-netcheck-win.ps1` (diagnosi, monitoraggio, ripara).
7. Punteggio del PC e confronto prima/dopo con numeri reali.
8. Report HTML + JSON col marchio vm technology.
9. Ripristino di ogni modifica.

Non obiettivi (per ora): driver, aggiornamenti di Windows, confronto tra più PC / console centrale, altre lingue,
Windows 7/8, macOS/Linux.

Anti-obiettivi (se succede, il prodotto ha fallito anche se funziona):
- Modifiche irreversibili o fatte senza conferma.
- Promesse non misurabili (pulizia registro, "booster" RAM, numeri gonfiati).
- Dati dei clienti inviati a servizi cloud. Report e storico restano in locale.
- Disattivare qualcosa che il cliente usa (stampante, Bluetooth, VPN aziendale, antivirus, aggiornamenti di sicurezza).

## 4. Vincoli

- Windows 10 (1809+) e 11, 64 bit. Diritti di amministratore richiesti per applicare (UAC all'avvio delle azioni).
- Solo italiano. Testi chiari per non tecnici in modalità Cliente.
- Nessun dato verso cloud. Unica connessione esterna dell'app: controllo aggiornamenti su GitHub Releases
  (e le prove di rete del modulo Rete, già esistenti).
- Marchio: icona "vm technology" (impronta digitale a circuiti ciano su blu notte) e avatar di Mike:
  Mike deve fornire i file immagine. Palette e stile dei report esistenti (#0a1428, #38d6ff, ...).
- Codice firmato per la distribuzione ai clienti (certificato di firma del codice da acquistare, ~200-400 EUR/anno);
  senza firma Windows SmartScreen mostra un avviso.

## 5. Come funziona

### 5.1 Flusso Cliente
```
[Benvenuto: avatar + "Ciao, sono Mike..."]  -> [Misura iniziale ~1 min, barra animata]
-> [Colloquio: una domanda per schermata, risposte a pulsanti]
-> [Piano: elenco azioni con spiegazione, interruttore per ognuna, tutte sicure]
-> [Applico: punto di ripristino + avanzamento]  -> [Prima/Dopo: punteggio, grafici]  -> [Report]
```
Le misure "dopo" che richiedono un riavvio (tempo di avvio) vengono completate al riavvio successivo:
l'app si riapre una volta sola (attività pianificata all'accesso, rimossa dopo) e completa il confronto.

### 5.2 Colloquio e profilo
Domande (bozza, il testo finale è del builder con questo spirito):
- Stampi o scansioni da questo PC?
- Usi il Bluetooth (cuffie, mouse, telefono)?
- Giochi o usi l'app Xbox?
- È un PC aziendale / in dominio / usi una VPN di lavoro? (in parte rilevato automaticamente)
- Usi il PC da remoto o fai assistenza remota su di esso?
- Condividi cartelle o stampanti con altri PC in rete?
- Usi touch/penna/tablet mode?
- Cosa ti dà più fastidio? (avvio lento, programmi lenti, internet che si blocca, ventola/rumore, poco spazio, popup)

Il profilo è un insieme di etichette (es. `stampa`, `bluetooth`, `gaming`, `aziendale`, `remoto`, `condivisione`,
`touch`) più i sintomi. Ogni regola di ottimizzazione dichiara quali etichette la bloccano.
Dove possibile il rilevamento automatico precompila la risposta (stampanti installate, adattatore Bluetooth,
dominio, client VPN, ecc.) e l'utente conferma.

I sintomi scelgono i moduli da enfatizzare: "internet si blocca" avvia la diagnosi rete e propone il monitoraggio;
"poco spazio" mette in testa la pulizia; "avvio lento" mette in testa avvio e servizi.

### 5.3 Catalogo azioni
Tutte le azioni sono dati (file JSON/PSD1 nel pacchetto), non codice sparso: id, modulo, titolo, spiegazione per
il cliente, livello (`sicura` | `avanzata`), etichette che la bloccano, condizione di applicabilità, comando di
applicazione, cosa salvare per il ripristino, comando di ripristino, se richiede riavvio.

- `sicura`: reversibile, non tocca rete/sicurezza/aggiornamenti, nessun effetto sui dati. Visibile al cliente.
- `avanzata`: solo modalità Tecnico (es. reset Winsock/TCP-IP, disinstallazioni, servizi di terzi).

Moduli e azioni della prima versione:
- **Servizi**: elenco di partenza da `-OttimizzaServizi` (telemetria, registro remoto, demo, Xbox, mappe, fax, UPnP)
  + servizi legati al profilo (spooler se niente stampa, servizi Bluetooth se niente Bluetooth, servizi touch...).
  Solo passaggio ad Avvio manuale/Disattivato, mai eliminazione. Mai toccare servizi di sicurezza, rete
  essenziale, Windows Update, audio, servizi di terzi (questi ultimi: solo Tecnico).
- **Avvio**: elenca Run/RunOnce, cartelle Esecuzione automatica, attività pianificate all'accesso, servizi di terzi
  automatici. Per ogni voce: editore, firma, impatto stimato. Azione cliente: disattivare (non eliminare)
  le voci note come non necessarie (updater, launcher, helper); il resto solo Tecnico.
- **Programmi installati**: elenco da registro (HKLM/HKCU Uninstall + app Store). Segnala bloatware noto
  (elenco curato nel pacchetto), programmi non usati da molto tempo (dove misurabile), duplicati (più
  antivirus, più "ottimizzatori"), programmi abbandonati/senza supporto, pulitori/booster da evitare.
  Disinstallazione: cliente solo per app Store preinstallate dell'elenco curato; tutto il resto solo Tecnico,
  sempre tramite il disinstallatore ufficiale del programma.
- **Pulizia**: cartelle temporanee, cache Windows Update (con servizio fermo durante la pulizia), cestino,
  dump di errore, cache miniature, file di Ottimizzazione recapito. Mostra lo spazio prima di cancellare.
  Non tocca Download, Documenti, cache dei browser (per non far perdere accessi).
- **Rete**: integrare il motore di `vm-netcheck-win.ps1` (tutti i controlli, `-Monitora`, `-Ripara`).
  Le azioni di `-Ripara` sono `avanzate` tranne flush DNS/ARP.
- **PC vecchio** (consigli, non azioni): disco HDD vs SSD, RAM, età del processore, spazio libero, stato della
  batteria; consigli concreti ("passare a SSD: il guadagno più grande").

### 5.4 Punteggio e misure
Misure reali, salvate prima e dopo:
- Tempo di avvio: eventi `Microsoft-Windows-Diagnostics-Performance/Operational` ID 100 (BootTime, MainPathBootTime).
- RAM usata e numero di processi a riposo (dopo 2 minuti dall'apertura, campionati per 30 s).
- Programmi all'avvio attivi, servizi automatici attivi.
- Spazio libero sul disco di sistema.
- Esito della diagnosi rete (critici/avvisi).
Punteggio 0-100 ottenuto da queste misure con pesi fissi documentati nel codice. Il punteggio non è mai l'unico
dato mostrato: accanto ci sono sempre i numeri.

### 5.5 Sicurezza delle modifiche
- Prima di applicare: punto di ripristino di Windows (se la protezione è attiva; altrimenti avviso) e backup
  proprio (JSON con stato precedente di ogni elemento toccato, export delle chiavi di registro).
- Ogni sessione di modifiche è una "sessione" annullabile in blocco o voce per voce, dalla schermata Storico.
- Se un'azione fallisce, le altre continuano e il report lo dice.

### 5.6 Report e storico
- Report HTML + JSON nello stile dei report vm technology, con cliente, tecnico, misure prima/dopo, azioni fatte,
  diagnosi rete. Cliente: versione semplificata.
- Storico per PC in `%ProgramData%\VM ClearCheck\` (installato) o nella cartella `dati\` sulla chiavetta (portatile).
  Nessun invio in rete.

## 6. Approcci considerati

- **A. Un'unica app con due modalità** (scelto da Mike): un solo programma da mantenere; il cliente vede la stessa
  interfaccia del tecnico; la modalità Tecnico si sblocca con PIN o chiavetta.
- B. Due programmi separati (cliente leggero + kit tecnico): più semplici singolarmente, ma ogni funzione va fatta
  e aggiornata due volte.
- C. Solo script PowerShell con finestra semplice: veloce e riusa tutto, ma non scenografico.

## 7. Decisioni tecniche (scelte di Claude, approvabili con il documento)

- Interfaccia: app desktop **Tauri 2** (WebView2, presente su Windows 10/11 aggiornati) con interfaccia HTML/CSS/JS:
  animazioni, avatar, grafici. Eseguibile piccolo.
- Motore: **moduli PowerShell 5.1** (presenti su ogni Windows 10/11), un modulo per area, che rispondono in JSON.
  L'app li invoca come processo separato con elevazione. Il motore funziona anche da riga di comando
  (utile ai tecnici e per i test).
- Distribuzione: installer (MSI/NSIS generato da Tauri) e versione portatile (zip con exe + motore) per la chiavetta.
  Aggiornamenti tramite GitHub Releases (updater di Tauri, pacchetti firmati).
- Repository nuovo `Mivenner/vm-clearcheck` (da creare a cura di Mike), README in italiano, versioni semantiche.
- CI GitHub Actions su runner Windows 2022/2025: PSScriptAnalyzer, test dei moduli (Pester) con applica+ripristina
  reale sul runner, build dell'app.

## 8. Lasciato al builder

- Testi esatti delle domande e delle spiegazioni (tono: diretto, amichevole, italiano semplice).
- Elenco curato di bloatware/programmi da evitare e servizi per profilo (partendo da fonti pubbliche come
  Win11Debloat, WinUtil, O&O ShutUp10, verificati uno per uno).
- Pesi del punteggio, layout delle schermate entro lo stile vm technology, animazioni dell'avatar.
- Struttura interna dei moduli e del catalogo azioni.

## 9. Chiarimenti dopo la revisione (scelte di Claude, da verificare)

- **Reversibilita'.** "Annullabile" vale per servizi, avvio, impostazioni e rete (backup + ripristino).
  Per le azioni che per natura non si annullano vale "mostrato prima, confermato esplicitamente":
  pulizia file (si mostra quanto spazio e cosa), disinstallazioni. Le app Store si rimuovono solo per l'utente
  corrente (reinstallabili dallo Store); la rimozione per tutti gli utenti (deprovisioning) e la disinstallazione
  di programmi desktop sono solo Tecnico, con avviso "non annullabile". Lo Storico lo indica voce per voce.
- **Portatile.** Backup e dati di ripristino stanno sempre sul PC del cliente (`%ProgramData%\VM ClearCheck\`),
  cosi' il cliente puo' annullare anche dopo che il tecnico e' andato via. Sulla chiavetta finisce una copia dei
  report e lo storico del tecnico. Per la misura dopo il riavvio l'app lascia sul PC una copia del motore
  (`%ProgramData%\VM ClearCheck\motore\`) e un'attivita' all'accesso che si cancella da sola.
- **Motore rete.** Il codice di `vm-netcheck-win.ps1` viene spostato in `vm-clearcheck` come modulo `Rete`,
  con piano azione per azione (flush DNS/ARP sicure, il resto avanzate) e ripristino esteso a tutto.
  Lo script autonomo del repo `vm-network-check` resta com'e' (1.0.x, solo correzioni). `-OttimizzaServizi`
  passa al modulo Servizi.
- **WebView2.** Si usa quello installato (presente su Windows 10/11 aggiornati). Se manca: l'installer lo
  installa (serve rete); la versione portatile senza WebView2 propone di installarlo o, offline, lancia il motore
  da riga di comando che produce comunque il report HTML.
- **Tempi delle misure.** Misura rapida (circa 1 minuto: avvio da eventi, servizi, avvio automatico, spazio,
  RAM/processi in 30 s, controllo rete veloce senza traceroute) per il punteggio. La diagnosi rete completa
  e il monitoraggio partono solo se il cliente sceglie il sintomo "internet" o in modalita' Tecnico.
  RAM e processi "dopo" si confrontano dopo il riavvio.

## 10. Decisioni di Mike

- **Sblocco Tecnico: licenza firmata per tecnico.**
  - File `tecnico.lic` (JSON: nome tecnico, id, data di emissione, scadenza, eventuali permessi) firmato con
    chiave privata Ed25519 di vm technology. L'app contiene solo la chiave pubblica e verifica la firma offline.
  - La chiave privata non sta mai nel repository (che resta pubblico): la conserva Mike, fuori da GitHub.
  - Serve un piccolo strumento per Mike: `nuova-licenza` (riga di comando) che genera la coppia di chiavi una volta
    e poi emette le licenze. Durata consigliata: 12 mesi; licenza scaduta = modalita' Cliente.
  - L'app cerca la licenza accanto all'eseguibile (chiavetta) o in `%ProgramData%\VM ClearCheck\licenze\`
    se il tecnico l'ha importata. Il nome del tecnico compare nei report.
- **Firma del codice: piu' avanti.**
  - La prima versione esce non firmata ed e' destinata ai soli tecnici (avviso di SmartScreen accettato).
  - Gli script del motore si lanciano con `-ExecutionPolicy Bypass` dall'app.
  - La CI va preparata in modo che aggiungere la firma (Azure Artifact Signing o certificato) sia un passaggio
    in piu', senza riorganizzare la pipeline. Distribuzione ai clienti solo dopo la firma.
  - Le chiavi dell'updater di Tauri (separate dalla firma del codice) servono comunque da subito: chiave privata
    come segreto di GitHub Actions, mai nel repository.
