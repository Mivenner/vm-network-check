<p align="center"><img src="logo.png" width="96" alt="vm technology"></p>
<h1 align="center">VM Network Check</h1>
<p align="center">Chi c'è in rete, quali porte espone e cosa è cambiato dall'ultima scansione. Un solo script, report HTML.</p>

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

Altri strumenti vm technology per Linux: [Health Check](https://github.com/Mivenner/vm-linux-health-check) · [Network Check](https://github.com/Mivenner/vm-network-check) · [Server Setup](https://github.com/Mivenner/vm-server-setup) · [Proxmox Toolkit](https://github.com/Mivenner/vm-proxmox-toolkit)
