<p align="center"><img src="logo.png" width="96" alt="vm technology"></p>
<h1 align="center">VM Network Check</h1>
<p align="center">Linux: chi c'è in rete, quali porte espone e cosa è cambiato dall'ultima scansione.<br>Windows: il percorso dei pacchetti è pulito? Proxy, VPN, DNS, dirottamenti, servizi.</p>

---

## Uso rapido

```bash
curl -fsSLO https://raw.githubusercontent.com/Mivenner/vm-network-check/main/vm-netcheck.sh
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

Report e storico finiscono in `./netcheck/` (HTML, JSON e un file `.tsv` per scansione). Per vederlo dal browser: `--serve` (solo da questa macchina) oppure `--serve 9000 --bind 0.0.0.0`.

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
    --serve [PORTA]  pubblica il report via web
    --bind INDIRIZZO indirizzo di ascolto per --serve
```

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

**Uso più semplice:** scaricare la cartella `windows`, doppio clic su `vm-netcheck-win.cmd` (chiede i diritti di amministratore), il report si apre nel browser.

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

Senza `-Applica` mostrano solo il piano. Con `-Applica` salvano prima un backup (hosts e chiavi di registro in `netcheck\backup_*`, servizi in un JSON ripristinabile con `-Ripristina`).

- **-Ripara**: svuota cache DNS e ARP; toglie dal file hosts solo le righe che deviano siti noti; ripristina il percorso del file hosts; disattiva proxy e PAC solo se locali o sospetti (un proxy aziendale non viene toccato); riporta al DHCP solo i DNS sconosciuti; reset di Winsock e TCP/IP solo se ci sono componenti estranei nello stack o con `-ResetStack` (poi va riavviato).
- **-OttimizzaServizi**: telemetria, registro remoto, demo, Xbox, mappe, fax, UPnP passano a Manuale o Disattivato (solo se sono più attivi di così); la scheda di rete non viene più spenta per risparmio energetico; Windows Update smette di inviare aggiornamenti ad altri PC su Internet. Non tocca servizi necessari alla rete o alla sicurezza.

Uscita: `0` tutto pulito, `1` avvisi, `2` problemi, `3` errore dello strumento.

### Strumenti simili

- [Complete Internet Repair](https://rizonesoft.com/downloads/complete-internet-repair/): ripara (Winsock, TCP/IP, proxy) ma non dice cosa c'era di sbagliato.
- [AdwCleaner](https://www.malwarebytes.com/adwcleaner): rimuove adware e dirottatori del browser; da usare se qui compaiono criteri, estensioni o proxy sospetti.
- [Autoruns](https://learn.microsoft.com/sysinternals/downloads/autoruns) e [TCPView](https://learn.microsoft.com/sysinternals/downloads/tcpview): per approfondire programmi all'avvio e connessioni aperte.
- `pathping` e `tracert` di Windows: lo stesso percorso, ma lenti e senza interpretazione.

Questo strumento non sostituisce un antivirus: se trova dirottamenti, dopo la pulizia fare una scansione completa (Microsoft Defender offline o Malwarebytes).

Altri strumenti vm technology per Linux: [Health Check](https://github.com/Mivenner/vm-linux-health-check) · [Network Check](https://github.com/Mivenner/vm-network-check) · [Server Setup](https://github.com/Mivenner/vm-server-setup) · [Proxmox Toolkit](https://github.com/Mivenner/vm-proxmox-toolkit)
