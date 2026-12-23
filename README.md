<p align="center"><img src="logo.png" width="96" alt="vm technology"></p>
<h1 align="center">VM Network Check</h1>
<p align="center">Linux: chi c'è in rete, quali porte espone e cosa è cambiato dall'ultima scansione.<br>Windows: il percorso dei pacchetti è pulito? Proxy, VPN, DNS, dirottamenti, servizi.</p>

---

## Download

La versione corrente è la **1.1.1**: scaricare i file dalla [Release v1.1.1 su GitHub](https://github.com/Mivenner/vm-network-check/releases/tag/v1.1.1), non dal ramo `main` (che può contenere modifiche non ancora rilasciate). Le novità della versione sono in [RELEASE-NOTES.md](RELEASE-NOTES.md).

Linux:

```bash
curl -fsSLO https://github.com/Mivenner/vm-network-check/releases/download/v1.1.1/vm-netcheck.sh
curl -fsSLO https://github.com/Mivenner/vm-network-check/releases/download/v1.1.1/SHA256SUMS.txt
```

Windows: dalla stessa Release scaricare `vm-netcheck-win.ps1` e `vm-netcheck-win.cmd` nella stessa cartella, insieme a `SHA256SUMS.txt`.

### Verifica del download

Prima di eseguire gli script, confrontare l'impronta SHA256 del file scaricato con quella pubblicata in `SHA256SUMS.txt` nella Release: se non coincidono, il file è corrotto o alterato — non eseguirlo e scaricarlo di nuovo.

Linux (nella cartella dei download):

```bash
grep vm-netcheck.sh SHA256SUMS.txt | sha256sum -c -
# deve rispondere: vm-netcheck.sh: OK
```

Windows (PowerShell, nella cartella dei download):

```powershell
Get-FileHash .\vm-netcheck-win.ps1 -Algorithm SHA256
Get-FileHash .\vm-netcheck-win.cmd -Algorithm SHA256
# confrontare i valori Hash con le righe corrispondenti in SHA256SUMS.txt
```

## Uso rapido

```bash
chmod +x vm-netcheck.sh
sudo ./vm-netcheck.sh                       # scandisce la rete del gateway
sudo ./vm-netcheck.sh -n 192.168.10.0/24    # una rete precisa (ripetibile, da /20 a /32)
```

La prima scansione diventa il riferimento. Dalla seconda in poi lo script segnala:

| Novità | Stato |
|---|---|
| Dispositivo mai visto prima | attenzione |
| Nuove porte aperte su un dispositivo già noto | attenzione |
| Stesso indirizzo IP, MAC diverso | attenzione |
| Telnet (porta 23) aperto | attenzione |
| Dispositivo non più visibile, indirizzo cambiato, porte chiuse | informazione |

Report e storico finiscono in `./netcheck/` (HTML, JSON e un file `.tsv` per scansione). Se nmap fallisce o la scansione è incompleta, la baseline precedente **non viene sovrascritta** e il confronto viene dichiarato N/D; una voce ARP residua da sola non conta come dispositivo acceso. Per vederlo dal browser: `--serve` pubblica solo il report corrente (solo da questa macchina, porta 8080) oppure `--serve 9000` per un'altra porta. Per l'accesso da altre macchine vedi l'avvertenza su `--bind` qui sotto.

## Con nmap è meglio

Lo script funziona anche con il solo bash, ma con `nmap` installato e i permessi di root l'inventario è più completo: trova anche i dispositivi che non rispondono al ping e riporta MAC e produttore. Senza nmap usa ping e prove di connessione TCP; MAC dalla tabella ARP del sistema.

```bash
sudo apt install nmap      # Debian/Ubuntu
sudo dnf install nmap      # RHEL/Rocky/Alma/Fedora
```

## Dare un nome ai dispositivi

Un file di testo con una riga per dispositivo, `MAC nome`:

```
# dispositivi-noti.txt
74:ac:b9:11:22:33  UniFi Dream Machine
00:11:32:aa:bb:cc  NAS ufficio
```

```bash
sudo ./vm-netcheck.sh --nomi dispositivi-noti.txt
```

I nomi compaiono nel report, e quelli che non sono in elenco vengono riportati a parte.

## Opzioni

```
-n, --net CIDR       rete da scandire (ripetibile)
-p, --porte LISTA    porte TCP da provare, es. 22,80,443
    --no-porte       solo inventario
    --nomi FILE      elenco dei dispositivi noti
    --no-nmap        non usare nmap anche se installato
-o, --out DIR        cartella di report e storico (default ./netcheck)
-c, --cliente NOME   cliente o sede
-t, --tecnico NOME   tecnico
    --json           solo JSON su stdout (non aggiorna lo storico)
-q, --quiet          nessun output
    --no-color       output senza colori (utile in log e cron)
    --serve [PORTA]  pubblica il report via web (default porta 8080)
    --bind INDIRIZZO indirizzo di ascolto per --serve (default 127.0.0.1)
-h, --help           aiuto con l'elenco delle opzioni
    --version        stampa la versione ed esce
```

> **Avvertenza su `--serve --bind 0.0.0.0`:** il report viene pubblicato con `python3 -m http.server`, senza autenticazione e senza cifratura. Con `--bind 0.0.0.0` chiunque riesca a raggiungere la porta (tutta la rete locale, e oltre se la porta è esposta) può leggere l'inventario completo: indirizzi IP e MAC, porte aperte e nomi dei dispositivi. Lasciare il default `127.0.0.1` e, per consultarlo da un'altra macchina, usare un tunnel SSH (per esempio `ssh -L 8080:127.0.0.1:8080 utente@macchina`) invece di aprire l'ascolto a tutti.

## Automazione

Codice di uscita: `0` nessuna novità, `1` novità da guardare, `3` errore. Con cron, ogni notte alle 2:

```
0 2 * * * /usr/local/bin/vm-netcheck.sh -q -n 192.168.1.0/24 -o /var/lib/netcheck || logger -t netcheck "novita' in rete"
```

## Limiti

- **Solo reti proprie o per cui si ha l'autorizzazione.** Una scansione delle porte su reti altrui può essere un illecito.
- MAC e produttore si vedono solo per i dispositivi della stessa rete locale (stesso segmento); attraverso un router restano vuoti.
- Telefoni e portatili recenti usano MAC casuali: possono comparire come "nuovo dispositivo" a ogni cambio. Lo script li etichetta come "MAC privato/casuale".
- Senza MAC il confronto si basa sull'indirizzo IP: con il DHCP un cambio di indirizzo sembra un dispositivo nuovo.
- Non è un sistema di monitoraggio continuo né un IDS. Per quello esistono arpwatch, NetAlertX, e la console UniFi per chi ha apparati Ubiquiti.

---

## Windows: il percorso dei pacchetti è pulito?

`windows/vm-netcheck-win.ps1` controlla un PC Windows dalla scheda di rete fino al sito: proxy, VPN, DNS, dirottamenti nel registro, percorso dei pacchetti e servizi. Pensato per il caso classico **"all'avvio va, dopo qualche minuto i siti non si aprono più"**.

**Uso più semplice:** dalla [Release v1.1.1](https://github.com/Mivenner/vm-network-check/releases/tag/v1.1.1) scaricare `vm-netcheck-win.ps1` e `vm-netcheck-win.cmd` nella stessa cartella, verificare gli SHA256 come sopra, poi doppio clic su `vm-netcheck-win.cmd` (chiede i diritti di amministratore): il report si apre nel browser.

Da PowerShell come amministratore:

```powershell
.\vm-netcheck-win.ps1                         # controllo completo, report in .\netcheck
.\vm-netcheck-win.ps1 -Monitora 15            # osserva il PC per 15 minuti: quando peggiora e cosa è cambiato subito prima
.\vm-netcheck-win.ps1 -Ripara                 # mostra cosa pulirebbe (non tocca nulla)
.\vm-netcheck-win.ps1 -Ripara -Applica        # pulisce, con backup
.\vm-netcheck-win.ps1 -OttimizzaServizi       # piano di ottimizzazione dei servizi
.\vm-netcheck-win.ps1 -OttimizzaServizi -Applica
.\vm-netcheck-win.ps1 -Ripristina .\netcheck\backup_servizi_AAAAMMGG-HHMMSS.json
```

Se Windows blocca lo script: `powershell -ExecutionPolicy Bypass -File .\vm-netcheck-win.ps1`.

### Parametri

| Parametro | Significato |
|---|---|
| `-Siti` | Siti da provare (DNS, TCP, TLS, HTTP). Elenco separato da virgole; default `www.google.com,www.microsoft.com,it.wikipedia.org,www.amazon.it`. Serve almeno un sito. |
| `-Traccia` | Destinazioni del traceroute. Default: `1.1.1.1` e il primo sito di `-Siti`. |
| `-Out` | Cartella dei report e dei backup. Default: `netcheck` accanto allo script. |
| `-Monitora N` | Osserva il PC per N minuti (da 1 a 720) invece di un singolo controllo; campioni anche in CSV. |
| `-Intervallo N` | Secondi tra un campione e l'altro in monitoraggio (default 30, minimo 10). |
| `-NoTraccia` | Salta il traceroute del percorso dei pacchetti. |
| `-NoIpPubblico` | Non chiama ipinfo.io per rilevare IP pubblico, provider e città (vedi Privacy). |
| `-Ripara` | Prepara il piano di riparazione (dettagli sotto). Senza `-Applica` non modifica nulla. |
| `-ResetStack` | Con `-Ripara`: include nel piano anche azzeramento del proxy WinHTTP e reset di Winsock e TCP/IP anche se non sono stati rilevati componenti estranei. Richiede il riavvio (vedi l'avviso sugli IP statici sotto). |
| `-OttimizzaServizi` | Prepara il piano di ottimizzazione dei servizi (dettagli sotto). Senza `-Applica` non modifica nulla. |
| `-ProfiloGaming` | Con `-OttimizzaServizi`: esclude i servizi Xbox dal piano. |
| `-ProfiloRemoto` | Con `-OttimizzaServizi`: esclude Registro remoto e UPnP dal piano. |
| `-Applica` | Esegue il piano di `-Ripara` e/o `-OttimizzaServizi`, salvando prima i backup. Da solo, senza uno dei due, lo script esce con codice 3. |
| `-Ripristina FILE` | Ripristina servizi e impostazioni da un backup JSON salvato da `-OttimizzaServizi -Applica` (in `netcheck\backup_servizi_*.json`). |
| `-Cliente` | Nome cliente o sede riportato nell'intestazione del report. |
| `-Tecnico` | Nome tecnico riportato nel report (default: utente Windows corrente). |
| `-Json` | Stampa solo il JSON su stdout ed esce, senza scrivere i file di report (implica `-Quiet`). |
| `-Quiet` | Nessun output a schermo; i file di report vengono comunque scritti. |
| `-Apri` | A fine controllo apre il report HTML nel browser (è il comportamento del doppio clic sul `.cmd`). |
| `-Versione` | Stampa la versione ed esce. |

### Cosa controlla

| Area | Controlli |
|---|---|
| Schede e gateway | IP, gateway, DNS, schede VPN/virtuali attive, più uscite verso Internet insieme, APIPA, MAC del gateway duplicato (ARP spoofing), risparmio energetico della scheda, lease DHCP brevi |
| Proxy e VPN | proxy dell'utente, script PAC (scaricato e mostrato), WPAD, proxy WinHTTP, variabili d'ambiente, criteri di Chrome/Edge/Brave (proxy, DNS, ricerca, estensioni imposte), route che forzano tutto in VPN, IP pubblico e provider di uscita |
| Registro e dirottamenti | file hosts (siti noti deviati), percorso del file hosts, DNS impostati a mano su server sconosciuti, catalogo Winsock (LSP), route persistenti, regole NRPT, Winlogon/AppInit, programmi all'avvio e operazioni pianificate con comandi sospetti, certificati radice di intercettazione HTTPS, firewall |
| Servizi e filtri | servizi essenziali di rete, servizi di terzi senza firma o legati a proxy/VPN/filtri, driver di intercettazione (NetFilter SDK, WinDivert), componenti aggiunti alle schede |
| DNS | tempi, confronto con 1.1.1.1, risposte locali per siti pubblici, nomi inesistenti che risolvono, cache avvelenata |
| Connettività | perdita verso il router e verso Internet, per ogni sito: DNS, TCP, TLS, HTTP e chi ha emesso il certificato; confronto connessione diretta / impostazioni di sistema; IPv6 rotto; MTU |
| Percorso | traceroute veloce con perdita e latenza per salto (come `pathping`): primo salto diverso dal gateway, reti domestiche dopo Internet, doppio NAT, salto dove nasce il rallentamento |
| Porte ed eventi | esaurimento delle porte TCP e processo responsabile; eventi delle ultime 24 ore: timeout DNS, conflitti di IP, porte esaurite, DHCP, disconnessioni Wi-Fi, con i minuti dall'accensione |

### "Dopo qualche minuto non va più"

Lanciare subito dopo l'accensione `-Monitora 15` (o 30). Ogni 30 secondi misura router, Internet, DNS e un sito, e registra ogni cambiamento: proxy attivato, DNS o gateway cambiati, VPN accesa, MAC del router cambiato, file hosts modificato, nuovi programmi avviati. Nel report compare il primo campione con problemi, quanti minuti dopo l'avvio, e cosa è cambiato subito prima. I campioni sono anche in un CSV.

### Cosa fanno -Ripara e -OttimizzaServizi

Senza `-Applica` mostrano solo il piano. Con `-Applica` salvano e **verificano** prima il backup: fotografia IP/gateway/DNS in `configurazione_rete.json`, hosts con hash coincidente, export di registro non vuoti e JSON servizi rileggibile. Se una verifica fallisce, nessuna azione viene eseguita.

- **-Ripara**: svuota cache DNS e ARP; toglie dal file hosts solo le righe che deviano siti noti; ripristina il percorso del file hosts; disattiva proxy e PAC solo se locali o sospetti (un proxy aziendale non viene toccato); riporta al DHCP solo i DNS sconosciuti; reset di Winsock solo se ci sono componenti estranei nello stack o con `-ResetStack`; il reset TCP/IP entra nel piano solo se non viene rilevata alcuna configurazione statica (IP, gateway/DNS manuali o DHCP disattivato), altrimenti viene escluso e dichiarato.

> **Reset TCP/IP e IP statici:** se viene rilevata una configurazione statica, il reset TCP/IP **non viene eseguito** da questo strumento: per quel caso serve VM ClearCheck Tecnico, con fotografia, riapplicazione e verifica dopo il riavvio. Senza configurazione statica il reset può entrare nel piano con `-ResetStack` o componenti estranei, dopo fotografia verificata nel backup. Il reset di Winsock può richiedere di reinstallare VPN o antivirus che si agganciano allo stack di rete.
- **-OttimizzaServizi**: telemetria, registro remoto, demo, Xbox, mappe, fax, UPnP passano a Manuale o Disattivato (solo se sono più attivi di così); la scheda di rete non viene più spenta per risparmio energetico; Windows Update smette di inviare aggiornamenti ad altri PC su Internet. Non tocca servizi necessari alla rete o alla sicurezza.

Uscita: `0` tutto pulito, `1` avvisi, `2` problemi, `3` errore dello strumento.

### Strumenti simili

- [Complete Internet Repair](https://rizonesoft.com/downloads/complete-internet-repair/): ripara (Winsock, TCP/IP, proxy) ma non dice cosa c'era di sbagliato.
- [AdwCleaner](https://www.malwarebytes.com/adwcleaner): rimuove adware e dirottatori del browser; da usare se qui compaiono criteri, estensioni o proxy sospetti.
- [Autoruns](https://learn.microsoft.com/sysinternals/downloads/autoruns) e [TCPView](https://learn.microsoft.com/sysinternals/downloads/tcpview): per approfondire programmi all'avvio e connessioni aperte.
- `pathping` e `tracert` di Windows: lo stesso percorso, ma lenti e senza interpretazione.

Questo strumento non sostituisce un antivirus: se trova dirottamenti, dopo la pulizia fare una scansione completa (Microsoft Defender offline o Malwarebytes).

Altri strumenti vm technology per Linux: [Health Check](https://github.com/Mivenner/vm-linux-health-check) · [Network Check](https://github.com/Mivenner/vm-network-check) · [Server Setup](https://github.com/Mivenner/vm-server-setup) · [Proxmox Toolkit](https://github.com/Mivenner/vm-proxmox-toolkit)

## Privacy: le attività di rete

I report restano sul PC (cartella `netcheck/`, esclusa da git tramite `.gitignore` perché contiene indirizzi IP e MAC della rete locale): nessuno strumento carica i report su un server. Le attività di rete sono solo quelle della diagnosi:

**Linux (`vm-netcheck.sh`)** — nessun contatto con servizi su Internet. Lo script interroga solo la rete da scandire: scoperta dei dispositivi con `nmap` (oppure ping ICMP e prove di connessione TCP se nmap manca) e prova delle porte TCP elencate con `-p`. Il produttore dal MAC viene da file locali (database OUI di nmap/sistema), senza ricerche sul web. Con `--serve` avvia un piccolo server HTTP locale (`python3 -m http.server`) che pubblica il report all'indirizzo scelto con `--bind` (vedi l'avvertenza più sopra).

**Windows (`windows/vm-netcheck-win.ps1`)** — per verificare il percorso verso Internet lo script contatta, oltre al gateway locale:

- **i siti di test** (`-Siti`, default `www.google.com`, `www.microsoft.com`, `it.wikipedia.org`, `www.amazon.it`): per ciascuno fa risoluzione DNS, connessione TCP, handshake TLS e una richiesta HTTP `HEAD` con User-Agent `vm-netcheck-win/<versione>`. I siti vedono l'IP pubblico del PC, come per una normale visita.
- **il DNS configurato sul PC e 1.1.1.1**: le stesse risoluzioni vengono ripetute verso 1.1.1.1 per confronto; i nomi dei siti di test sono quindi visibili ai resolver interrogati. Viene anche risolto un nome inesistente, per scoprire DNS che rispondono a tutto.
- **1.1.1.1 e 8.8.8.8** con ping ICMP (perdita e latenza verso Internet, prove MTU verso 1.1.1.1) e il traceroute verso 1.1.1.1 e il primo sito di test (o verso gli indirizzi di `-Traccia`; si disattiva con `-NoTraccia`).
- **il server dello script PAC**, se sul PC è configurato un proxy PAC con URL `http://` o `https://`: lo script lo scarica per mostrarne il contenuto nel report.
- **ipinfo.io (opzionale)**: una richiesta HTTPS a `https://ipinfo.io/json`, senza parametri e senza dati del report. Il servizio vede necessariamente l'IP pubblico da cui arriva la richiesta — è lo scopo della chiamata: rilevare quell'IP — e risponde con IP, provider (organizzazione) e città/Paese stimati, che compaiono nella diagnosi per capire da dove esce il traffico (per esempio se passa da una VPN). Per disattivare questa chiamata: `-NoIpPubblico`.

## Licenza

VM Network Check è distribuito con licenza MIT: vedi il file [LICENSE](LICENSE). Copyright © 2026 vm technology.
