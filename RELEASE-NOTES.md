# VM Network Check 1.1.1

Release di correzione e confezione: sostituisce la 1.1.0, i cui asset non erano scaricabili correttamente. Non spostare il tag v1.1.0: scaricare la v1.1.1.

## Correzioni

- Versione 1.1.1 allineata in script Linux, script Windows, README, tag e Release.
- **Baseline LAN protetta (Linux):** se nmap fallisce o la scansione è incompleta, confronto dichiarato N/D e storico precedente non sovrascritto. Una voce ARP residua da sola non conta più come dispositivo acceso.
- `--serve` pubblica solo il report corrente, non l'intera cartella dello storico; porta validata.
- **Backup pre-riparazione verificato (Windows):** fotografia IP/gateway/DNS, hosts con hash coincidente, export di registro non vuoti e JSON servizi rileggibile. Se una verifica fallisce, nessuna azione viene eseguita.
- **Reset TCP/IP protetto:** con configurazione statica rilevata viene escluso dal piano guidato e dichiarato; per quel caso usare VM ClearCheck Tecnico con fotografia, riapplicazione e verifica dopo riavvio.
- `-ProfiloGaming` esclude i servizi Xbox da `-OttimizzaServizi`; `-ProfiloRemoto` esclude Registro remoto e UPnP. Il backup schede include le impostazioni di risveglio.
- ipinfo.io dichiarato nel report e disattivabile con `-NoIpPubblico`.
- Launcher `.cmd` robusto: verifica lo script, propaga il codice di uscita e mette in pausa solo nell'avvio senza parametri.

## Download e verifica

Scaricare dalla Release v1.1.1 `vm-netcheck.sh`, `vm-netcheck-win.ps1`, `vm-netcheck-win.cmd` e `SHA256SUMS.txt`; verificare gli SHA256 come nel README prima di eseguire.

Licenza MIT, © 2026 vm technology.
