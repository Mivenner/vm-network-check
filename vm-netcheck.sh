#!/usr/bin/env bash
# VM Network Check - inventario dei dispositivi in rete, porte aperte e differenze rispetto alla scansione precedente.
# (c) 2026 vm technology. Licenza MIT: vedi il file LICENSE. Da usare solo su reti proprie o per cui si ha l'autorizzazione.
# Usa nmap se presente (consigliato), altrimenti ping e bash. Richiede bash >= 4.
# Uso: sudo ./vm-netcheck.sh [opzioni]   (vedi --help). Uscita: 0 nessuna novita', 1 novita' da guardare, 3 errore.

VERSION="1.1.1"; TOOL="VM Network Check"; PREFIX="netcheck"
OUT_DIR=""; CLIENTE=""; TECNICO="${SUDO_USER:-${USER:-}}"; QUIET=0; JSON_ONLY=0; NO_COLOR=0
SERVE=0; SERVE_PORT=8080; SERVE_BIND="127.0.0.1"
NETS=(); NO_PORTS=0; NAMES_FILE=""; NO_NMAP=0; MAX_HOSTS=4096
PORTS="21,22,23,25,53,80,110,139,143,443,445,515,631,993,995,1433,1883,3306,3389,5000,5432,5900,8006,8080,8443,9100"
FOOT="inventario di rete; da usare solo su reti proprie o autorizzate."
TXT_VERDE="Nessuna novita' rispetto alla scansione precedente."
TXT_GIALLO="Ci sono novita' in rete: vedere le voci gialle."
TXT_ROSSO="Situazione da verificare subito: vedere le voci rosse."

usage() {
cat <<'EOF'
VM Network Check - chi c'e' in rete, quali porte espone, cosa e' cambiato dall'ultima volta.

Uso: sudo ./vm-netcheck.sh [opzioni]

  -n, --net CIDR       rete da scandire, es. 192.168.1.0/24 (ripetibile; default: la rete del gateway)
  -p, --porte LISTA    porte TCP da provare, separate da virgola (default: le piu' comuni)
      --no-porte       solo inventario, senza scansione delle porte
      --nomi FILE      elenco dei dispositivi noti: una riga per dispositivo, "MAC nome"
      --no-nmap        non usare nmap anche se installato
  -o, --out DIR        cartella dei report e dello storico (default: ./netcheck)
  -c, --cliente NOME   cliente o sede
  -t, --tecnico NOME   tecnico
      --json           stampa solo il JSON su stdout (non aggiorna lo storico)
  -q, --quiet          nessun output a schermo
      --no-color       output senza colori
      --serve [PORTA]  dopo la scansione pubblica il report via web (default 8080, solo localhost)
      --bind INDIRIZZO indirizzo di ascolto per --serve
  -h, --help           questo aiuto
      --version        versione

Con root e nmap si ottengono anche MAC e produttore dei dispositivi della propria rete.
Il confronto e' con l'ultima scansione salvata nella stessa cartella (--out) per la stessa rete.
Codice di uscita: 0 = nessuna novita', 1 = novita' (nuovi dispositivi o porte), 3 = errore.
EOF
}
need() { [ $# -ge 2 ] || { echo "L'opzione $1 richiede un valore." >&2; exit 3; }; }
while [ $# -gt 0 ]; do
    case "$1" in
        -n|--net) need "$@"; NETS+=("$2"); shift 2 ;;
        -p|--porte) need "$@"; PORTS="$2"; shift 2 ;;
        --no-porte) NO_PORTS=1; shift ;;
        --nomi) need "$@"; NAMES_FILE="$2"; shift 2 ;;
        --no-nmap) NO_NMAP=1; shift ;;
        -o|--out) need "$@"; OUT_DIR="$2"; shift 2 ;;
        -c|--cliente) need "$@"; CLIENTE="$2"; shift 2 ;;
        -t|--tecnico) need "$@"; TECNICO="$2"; shift 2 ;;
        --json) JSON_ONLY=1; QUIET=1; shift ;;
        -q|--quiet) QUIET=1; shift ;;
        --no-color) NO_COLOR=1; shift ;;
        --serve) SERVE=1; if [[ "${2:-}" =~ ^[0-9]+$ ]]; then SERVE_PORT="$2"; shift; fi; shift ;;
        --bind) need "$@"; SERVE_BIND="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --version) echo "$VERSION"; exit 0 ;;
        *) echo "Opzione sconosciuta: $1 (usa --help)" >&2; exit 3 ;;
    esac
done
[ -z "$OUT_DIR" ] && OUT_DIR="./netcheck"
case "$SERVE_PORT" in ''|*[!0-9]*) echo "Porta --serve non valida: $SERVE_PORT" >&2; exit 3;; esac
[ "$SERVE_PORT" -ge 1 ] && [ "$SERVE_PORT" -le 65535 ] || { echo "Porta --serve fuori intervallo: $SERVE_PORT" >&2; exit 3; }
# --- parte comune vm technology (uguale in tutti gli strumenti Linux) -----------------------------
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then echo "Serve bash 4 o successivo." >&2; exit 3; fi
export LC_ALL=C LANG=C
IS_ROOT=0; [ "$(id -u)" -eq 0 ] && IS_ROOT=1
have() { command -v "$1" >/dev/null 2>&1; }
tmo() { local s="$1"; shift; if have timeout; then timeout "$s" "$@"; else "$@"; fi; }
if [ "$NO_COLOR" -eq 0 ] && [ -t 1 ]; then C_OK=$'\e[32m'; C_WARN=$'\e[33m'; C_CRIT=$'\e[31m'; C_INFO=$'\e[36m'; C_NA=$'\e[90m'; C_B=$'\e[1m'; C_0=$'\e[0m'
else C_OK=""; C_WARN=""; C_CRIT=""; C_INFO=""; C_NA=""; C_B=""; C_0=""; fi
say() { [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"; return 0; }

R_CAT=(); R_TIT=(); R_ST=(); R_MSG=(); R_DET=(); R_ACT=()
N_OK=0; N_WARN=0; N_CRIT=0; N_NA=0; LAST_CAT=""
# add CATEGORIA TITOLO STATO MESSAGGIO [DETTAGLI] [AZIONE]   STATO = OK|WARN|CRIT|INFO|NA
add() {
    local cat="$1" tit="$2" st="$3" msg="$4" det="${5:-}" act="${6:-}"
    R_CAT+=("$cat"); R_TIT+=("$tit"); R_ST+=("$st"); R_MSG+=("$msg"); R_DET+=("$det"); R_ACT+=("$act")
    case "$st" in OK) N_OK=$((N_OK+1));; WARN) N_WARN=$((N_WARN+1));; CRIT) N_CRIT=$((N_CRIT+1));; NA) N_NA=$((N_NA+1));; esac
    [ "$QUIET" -eq 1 ] && return 0
    if [ "$cat" != "$LAST_CAT" ]; then printf '\n%s== %s ==%s\n' "$C_B" "$cat" "$C_0"; LAST_CAT="$cat"; fi
    local col lab
    case "$st" in OK) col="$C_OK"; lab=" OK ";; WARN) col="$C_WARN"; lab="WARN";; CRIT) col="$C_CRIT"; lab="CRIT";; INFO) col="$C_INFO"; lab="INFO";; *) col="$C_NA"; lab="N/D ";; esac
    printf '  %s[%s]%s %s: %s\n' "$col" "$lab" "$C_0" "$tit" "$msg"
    if [ -n "$det" ]; then
        local nl; nl="$(printf '%s\n' "$det" | wc -l)"
        printf '%s\n' "$det" | head -n 8 | sed 's/^/           /'
        [ "$nl" -gt 8 ] && printf '           ... altre %d righe nel report\n' "$((nl-8))"
    fi
    [ -n "$act" ] && printf '         %s-> %s%s\n' "$C_NA" "$act" "$C_0"
    return 0
}
human() { awk -v b="${1:-0}" 'BEGIN{ split("B KB MB GB TB PB",u," "); i=1; while (b>=1024 && i<6) { b/=1024; i++ } if (i==1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i] }'; }

OS_ID=""; OS_NAME=""; OS_LIKE=""
if [ -r /etc/os-release ]; then
    OS_ID="$(. /etc/os-release 2>/dev/null; echo "${ID:-}")"
    OS_NAME="$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-${NAME:-}}")"
    OS_LIKE="$(. /etc/os-release 2>/dev/null; echo "${ID_LIKE:-}")"
fi
PKG=""
if have apt-get; then PKG="apt"; elif have dnf; then PKG="dnf"; elif have yum; then PKG="yum"; elif have zypper; then PKG="zypper"; elif have pacman; then PKG="pacman"; elif have apk; then PKG="apk"; fi
HAS_SYSTEMD=0; [ -d /run/systemd/system ] && have systemctl && HAS_SYSTEMD=1
HOST="$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || echo sconosciuto)"; HOST="${HOST%%.*}"
START_TS="$(date +%s)"; START_ISO="$(date '+%Y-%m-%d %H:%M:%S')"; STAMP="$(date '+%Y%m%d-%H%M%S')"

json_esc() { local s="$1"; s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\r'/}"; s="${s//$'\t'/\\t}"; printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037'; }
html_esc() { local s="$1"; s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; s="${s//\"/&quot;}"; printf '%s' "$s"; }

make_json() {
    local i
    printf '{\n  "strumento": "%s",\n  "versione": "%s",\n  "computer": "%s",\n  "distribuzione": "%s",\n  "inizio": "%s",\n  "durata_secondi": %d,\n  "cliente": "%s",\n  "tecnico": "%s",\n  "semaforo": "%s",\n  "critici": %d,\n  "avvisi": %d,\n  "ok": %d,\n' \
        "$TOOL" "$VERSION" "$(json_esc "$HOST")" "$(json_esc "$OS_NAME")" "$START_ISO" "$DUR" "$(json_esc "$CLIENTE")" "$(json_esc "$TECNICO")" "$SEM" "$N_CRIT" "$N_WARN" "$N_OK"
    declare -F extra_json >/dev/null && extra_json
    printf '  "risultati": [\n'
    for i in "${!R_CAT[@]}"; do
        printf '    {"categoria": "%s", "titolo": "%s", "stato": "%s", "messaggio": "%s", "dettagli": "%s", "azione": "%s"}%s\n' \
            "$(json_esc "${R_CAT[$i]}")" "$(json_esc "${R_TIT[$i]}")" "${R_ST[$i]}" "$(json_esc "${R_MSG[$i]}")" "$(json_esc "${R_DET[$i]}")" "$(json_esc "${R_ACT[$i]}")" "$([ "$i" -lt $(( ${#R_CAT[@]} - 1 )) ] && echo ,)"
    done
    printf '  ]\n}\n'
}

make_html() {
    local semcol i j cat st col lab seen=" "
    case "$SEM" in VERDE) semcol="#2ecc71";; GIALLO) semcol="#f1c40f";; *) semcol="#e74c3c";; esac
    cat <<EOF
<!DOCTYPE html><html lang="it"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$TOOL - $(html_esc "$HOST")</title><style>
body{font-family:Segoe UI,Ubuntu,Helvetica,Arial,sans-serif;margin:0;background:#f4f6fa;color:#1b2740}
.hdr{background:#0a1428;color:#e6f1ff;padding:18px 28px}.hdr h1{margin:0;font-size:20px;color:#38d6ff}.hdr small{color:#8fa3c7}
.wrap{max-width:1100px;margin:20px auto;padding:0 16px}
.sem{display:flex;flex-wrap:wrap;gap:14px;align-items:center;background:#fff;border-radius:10px;padding:16px 20px;box-shadow:0 1px 4px rgba(0,0,0,.08);margin-bottom:18px}
.dot{width:46px;height:46px;border-radius:50%;background:$semcol}
.kpi{display:flex;gap:10px;margin-left:auto}.kpi div{background:#f4f6fa;border-radius:8px;padding:8px 14px;text-align:center;font-size:12px;color:#5a6a8a}.kpi b{display:block;font-size:20px;color:#1b2740}
h2{font-size:15px;margin:22px 0 8px;color:#0a1428;border-bottom:2px solid #dfe6f2;padding-bottom:4px}
.row{background:#fff;border-radius:8px;padding:10px 14px;margin-bottom:6px;display:grid;grid-template-columns:110px 1fr;gap:10px;box-shadow:0 1px 3px rgba(0,0,0,.06)}
.badge{display:inline-block;padding:3px 10px;border-radius:12px;font-size:11px;font-weight:600;color:#0a1428}
.t{font-weight:600}.m{color:#3b4a66;font-size:13px}.d{color:#6b7a95;font-size:12px;margin-top:4px;white-space:pre-wrap;font-family:Consolas,Menlo,monospace}.a{color:#b03a2e;font-size:12px;margin-top:4px}
table{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.06);font-size:13px}
th{background:#0a1428;color:#e6f1ff;text-align:left;padding:8px 10px;font-weight:600}td{padding:7px 10px;border-top:1px solid #edf1f7;vertical-align:top}
td.mono{font-family:Consolas,Menlo,monospace;font-size:12px}tr.new td{background:#eafaf1}tr.chg td{background:#fef9e7}.tblwrap{overflow-x:auto}
.foot{color:#8fa3c7;font-size:11px;text-align:center;margin:26px 0}@media print{.row{break-inside:avoid}body{background:#fff}}
</style></head><body>
<div class="hdr"><h1>$TOOL</h1><small>$(html_esc "$HOST") - $(html_esc "$OS_NAME") - $START_ISO - durata ${DUR} s$([ -n "$CLIENTE" ] && printf ' - Cliente: %s' "$(html_esc "$CLIENTE")")$([ -n "$TECNICO" ] && printf ' - Tecnico: %s' "$(html_esc "$TECNICO")")</small></div>
<div class="wrap"><div class="sem"><div class="dot"></div><div><div style="font-size:18px;font-weight:700">Stato generale: $SEM</div><div class="m">$(html_esc "$SEM_TXT")</div></div>
<div class="kpi"><div><b style="color:#e74c3c">$N_CRIT</b>critici</div><div><b style="color:#d4ac0d">$N_WARN</b>avvisi</div><div><b style="color:#27ae60">$N_OK</b>ok</div></div></div>
EOF
    declare -F extra_html >/dev/null && extra_html
    for i in "${!R_CAT[@]}"; do
        cat="${R_CAT[$i]}"
        case "$seen" in *"|$cat|"*) continue ;; esac
        seen="$seen|$cat|"
        printf '<h2>%s</h2>\n' "$(html_esc "$cat")"
        for st in CRIT WARN OK INFO NA; do
            for j in "${!R_CAT[@]}"; do
                [ "${R_CAT[$j]}" = "$cat" ] && [ "${R_ST[$j]}" = "$st" ] || continue
                case "$st" in OK) col="#2ecc71"; lab="OK";; WARN) col="#f1c40f"; lab="Attenzione";; CRIT) col="#e74c3c"; lab="Critico";; INFO) col="#38d6ff"; lab="Info";; *) col="#8fa3c7"; lab="N/D";; esac
                printf '<div class="row"><div><span class="badge" style="background:%s">%s</span></div><div><div class="t">%s</div><div class="m">%s</div>' "$col" "$lab" "$(html_esc "${R_TIT[$j]}")" "$(html_esc "${R_MSG[$j]}")"
                [ -n "${R_DET[$j]}" ] && printf '<div class="d">%s</div>' "$(html_esc "${R_DET[$j]}")"
                [ -n "${R_ACT[$j]}" ] && printf '<div class="a">&#9654; %s</div>' "$(html_esc "${R_ACT[$j]}")"
                printf '</div></div>\n'
            done
        done
    done
    printf '<div class="foot">%s v%s - vm technology - %s</div></div></body></html>\n' "$TOOL" "$VERSION" "$(html_esc "$FOOT")"
}

# finish: calcola il semaforo, scrive i report, pubblica via web se richiesto ed esce
finish() {
    DUR=$(( $(date +%s) - START_TS ))
    SEM="VERDE"; { [ "$N_WARN" -gt 0 ] || [ "$N_NA" -gt 0 ] || [ "${EXIT_MIN:-0}" -ge 1 ]; } && SEM="GIALLO"; [ "$N_CRIT" -gt 0 ] && SEM="ROSSO"
    case "$SEM" in VERDE) SEM_TXT="$TXT_VERDE";; GIALLO) SEM_TXT="$TXT_GIALLO";; *) SEM_TXT="$TXT_ROSSO";; esac
    local code=0 sc; [ "$SEM" = "GIALLO" ] && code=1; [ "$SEM" = "ROSSO" ] && code=2
    [ "${EXIT_MIN:-0}" -gt "$code" ] && code="$EXIT_MIN"
    if [ "$JSON_ONLY" -eq 1 ]; then make_json; exit "$code"; fi
    mkdir -p "$OUT_DIR" 2>/dev/null || { echo "Impossibile creare la cartella $OUT_DIR" >&2; exit 3; }
    local base="$OUT_DIR/${PREFIX}_${HOST}_${STAMP}"
    make_json > "$base.json" && make_html > "$base.html" || { echo "Errore nella scrittura del report in $OUT_DIR" >&2; exit 3; }
    cp -f "$base.html" "$OUT_DIR/index.html" 2>/dev/null
    if [ "$QUIET" -eq 0 ]; then
        case "$SEM" in VERDE) sc="$C_OK";; GIALLO) sc="$C_WARN";; *) sc="$C_CRIT";; esac
        printf '\n%sStato generale: %s%s%s - %d critici, %d avvisi, %d ok (%d s)\n' "$C_B" "$sc" "$SEM" "$C_0" "$N_CRIT" "$N_WARN" "$N_OK" "$DUR"
        printf 'Report: %s\n        %s\n' "$base.html" "$base.json"
    fi
    if [ "$SERVE" -eq 1 ]; then
        local py=""; have python3 && py=python3; [ -z "$py" ] && have python && py=python
        if [ -z "$py" ]; then echo "Per --serve serve python3 (non trovato). Il report resta in $OUT_DIR." >&2; exit "$code"; fi
        echo; echo "Report disponibile su http://${SERVE_BIND}:${SERVE_PORT}/  (Ctrl+C per terminare)"
        [ "$SERVE_BIND" != "127.0.0.1" ] && echo "ATTENZIONE: il report e' visibile a chiunque raggiunga questo indirizzo."
        local serve_dir; serve_dir="$(mktemp -d 2>/dev/null || echo "$OUT_DIR/.serve-$$")"; mkdir -p "$serve_dir" && cp -f "$base.html" "$serve_dir/index.html" || { echo "Impossibile preparare il report da pubblicare." >&2; exit "$code"; }
        cd "$serve_dir" && exec "$py" -m http.server "$SERVE_PORT" --bind "$SERVE_BIND"
    fi
    exit "$code"
}
# --- fine parte comune ---------------------------------------------------------------------------

[[ "$PORTS" =~ ^[0-9]+(,[0-9]+)*$ ]] || { echo "Elenco porte non valido: $PORTS" >&2; exit 3; }
[ -n "$NAMES_FILE" ] && [ ! -r "$NAMES_FILE" ] && { echo "File dei nomi non leggibile: $NAMES_FILE" >&2; exit 3; }
USE_NMAP=0; [ "$NO_NMAP" -eq 0 ] && have nmap && USE_NMAP=1
TMP="$(mktemp -d 2>/dev/null || echo "/tmp/vmnet.$$")"; mkdir -p "$TMP"; trap 'rm -rf "$TMP"' EXIT

# --- indirizzi ---------------------------------------------------------------------------------
ip2int() { local a b c d; IFS=. read -r a b c d <<<"$1"; echo $(( (a<<24) + (b<<16) + (c<<8) + d )); }
int2ip() { echo "$(( ($1>>24)&255 )).$(( ($1>>16)&255 )).$(( ($1>>8)&255 )).$(( $1&255 ))"; }
valid_cidr() { [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/([0-9]{1,2})$ ]] || return 1
    local i; for i in 1 2 3 4; do [ "${BASH_REMATCH[$i]}" -le 255 ] || return 1; done; [ "${BASH_REMATCH[5]}" -ge 20 ] && [ "${BASH_REMATCH[5]}" -le 32 ]; }
# stampa gli indirizzi utilizzabili di una rete
expand_cidr() {
    local base="${1%/*}" pfx="${1#*/}" n mask net bc i
    n="$(ip2int "$base")"; mask=$(( (0xFFFFFFFF << (32-pfx)) & 0xFFFFFFFF )); net=$(( n & mask )); bc=$(( net | (~mask & 0xFFFFFFFF) ))
    if [ "$pfx" -ge 31 ]; then for ((i=net; i<=bc; i++)); do int2ip "$i"; done
    else for ((i=net+1; i<bc; i++)); do int2ip "$i"; done; fi
}
norm_cidr() { local base="${1%/*}" pfx="${1#*/}" n mask; n="$(ip2int "$base")"; mask=$(( (0xFFFFFFFF << (32-pfx)) & 0xFFFFFFFF )); echo "$(int2ip $(( n & mask )))/$pfx"; }

GW_DEV=""
if have ip; then
    GW_DEV="$(ip -4 route show default 2>/dev/null | awk '/^default/ {for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')"
fi
if [ "${#NETS[@]}" -eq 0 ]; then
    if [ -n "$GW_DEV" ]; then
        auto="$(ip -4 -o addr show dev "$GW_DEV" scope global 2>/dev/null | awk '{print $4; exit}')"
        [ -n "$auto" ] && NETS+=("$auto")
    fi
    [ "${#NETS[@]}" -eq 0 ] && { echo "Non riesco a ricavare la rete da sola: indicala con --net, es. --net 192.168.1.0/24" >&2; exit 3; }
    apfx="${NETS[0]#*/}"
    [ "$apfx" -lt 22 ] && { echo "La rete rilevata (${NETS[0]}) e' molto grande: indicane una piu' piccola con --net." >&2; exit 3; }
fi
TOTAL=0
for i in "${!NETS[@]}"; do
    valid_cidr "${NETS[$i]}" || { echo "Rete non valida: ${NETS[$i]} (formato atteso 192.168.1.0/24, da /20 a /32)" >&2; exit 3; }
    NETS[$i]="$(norm_cidr "${NETS[$i]}")"
    TOTAL=$(( TOTAL + (1 << (32 - ${NETS[$i]#*/})) ))
done
[ "$TOTAL" -gt "$MAX_HOSTS" ] && { echo "Troppi indirizzi ($TOTAL, massimo $MAX_HOSTS): restringi la rete." >&2; exit 3; }
NET_LABEL="${NETS[*]}"; NET_KEY="$(printf '%s' "$NET_LABEL" | tr -c '0-9A-Za-z' '_')"

declare -A D_MAC D_VEND D_NAME D_PORTS D_FLAG KNOWN
for n in "${NETS[@]}"; do expand_cidr "$n"; done | sort -u > "$TMP/targets"
# Indirizzi dichiarati scansionati nel footer nmap ("# Nmap done ... -- N IP addresses ...").
# Nei file -oN/-oG il footer inizia con '#': senza, l'output e' tronco anche con codice 0.
nmap_scanned() { awk '/^# Nmap done /{for(i=1;i<=NF;i++) if($i=="--"){print $(i+1); exit}}' "$1" 2>/dev/null; }

# --- dispositivi noti --------------------------------------------------------------------------
if [ -n "$NAMES_FILE" ]; then
    while read -r m nome; do
        case "$m" in ''|'#'*) continue ;; esac
        m="$(printf '%s' "$m" | tr 'A-F-' 'a-f:')"
        [[ "$m" =~ ^([0-9a-f]{2}:){5}[0-9a-f]{2}$ ]] && KNOWN[$m]="$nome"
    done < "$NAMES_FILE"
fi

# --- ricerca dei dispositivi accesi ------------------------------------------------------------
METHOD=""; SCAN_COMPLETE=1; SCAN_ERROR=""
tcp_alive() { # vivo se una porta risponde oppure rifiuta la connessione
    local ip="$1" p err rc
    for p in 80 443 22 445; do
        err="$(tmo 1 bash -c "exec 3<>/dev/tcp/$ip/$p" 2>&1)"; rc=$?
        if [ "$rc" -eq 0 ] || [[ "$err" == *refused* ]]; then echo "$ip"; return 0; fi
    done
    return 1
}
say "Rete: $NET_LABEL ($(wc -l < "$TMP/targets") indirizzi)"
if [ "$USE_NMAP" -eq 1 ]; then
    METHOD="nmap"
    say "Ricerca dei dispositivi con nmap..."
    touch "$TMP/disc"; nmap -sn -n -T4 -iL "$TMP/targets" -oN "$TMP/disc" >/dev/null 2>&1; nmap_rc=$?
    disc_attesi="$(awk 'END{print NR}' "$TMP/targets")"; disc_fatti="$(nmap_scanned "$TMP/disc")"
    if [ "$nmap_rc" -ne 0 ]; then SCAN_COMPLETE=0; SCAN_ERROR="nmap scoperta fallito (codice $nmap_rc)"; EXIT_MIN=1
    elif [ "$disc_fatti" != "$disc_attesi" ]; then SCAN_COMPLETE=0; SCAN_ERROR="nmap scoperta incompleta (indirizzi scansionati ${disc_fatti:-non dichiarati} su $disc_attesi attesi)"; EXIT_MIN=1; fi
    awk '/^Nmap scan report for /{ip=$NF; gsub(/[()]/,"",ip); print "H\t" ip}
         /^MAC Address: /{mac=$3; v=$0; sub(/^MAC Address: [^ ]+ ?/,"",v); gsub(/^\(|\)$/,"",v); print "M\t" ip "\t" mac "\t" v}' "$TMP/disc" > "$TMP/disc.tsv"
    while IFS=$'\t' read -r k ip mac v; do
        if [ "$k" = "H" ]; then D_MAC[$ip]="${D_MAC[$ip]:-}"
        else D_MAC[$ip]="$(printf '%s' "$mac" | tr 'A-F' 'a-f')"; [ "$v" != "Unknown" ] && D_VEND[$ip]="$v"; fi
    done < "$TMP/disc.tsv"
else
    if have ping; then METHOD="ping"; say "Ricerca dei dispositivi con ping (nmap non presente: risultato meno completo)..."
    else METHOD="tcp"; say "Ricerca dei dispositivi con prove TCP (ne' nmap ne' ping presenti: risultato parziale)..."; fi
    c=0
    while read -r ip; do
        if [ "$METHOD" = "ping" ]; then
            ( if ping -c 1 -W 1 "$ip" >/dev/null 2>&1; then echo "$ip"; else tcp_alive "$ip"; fi ) >> "$TMP/alive.$((c % 64))" 2>/dev/null &
        else
            tcp_alive "$ip" >> "$TMP/alive.$((c % 64))" 2>/dev/null &
        fi
        c=$((c+1)); [ $((c % 64)) -eq 0 ] && wait
    done < "$TMP/targets"
    wait
    while read -r ip; do [ -n "$ip" ] && D_MAC[$ip]=""; done < <(cat "$TMP"/alive.* 2>/dev/null)
fi

# MAC dalla tabella dei vicini (solo rete locale) e indirizzi di questo computer
if [ -r /proc/net/arp ]; then
    while read -r ip _ flags mac _; do
        [ "$flags" = "0x0" ] && continue; [ "$mac" = "00:00:00:00:00:00" ] && continue
        # ARP residua non prova che il dispositivo sia acceso: arricchisce solo chi ha gia' risposto.
        if [ -n "${D_MAC[$ip]+x}" ] && [ -z "${D_MAC[$ip]}" ]; then D_MAC[$ip]="$mac"; fi
    done < <(tail -n +2 /proc/net/arp)
fi
if have ip; then
    while read -r dev addr; do
        ip="${addr%/*}"
        if grep -qxF "$ip" "$TMP/targets"; then
            D_MAC[$ip]="$(cat "/sys/class/net/$dev/address" 2>/dev/null)"; [ "${D_MAC[$ip]}" = "00:00:00:00:00:00" ] && D_MAC[$ip]=""; D_NAME[$ip]="$HOST (questo computer)"
        fi
    done < <(ip -4 -o addr show 2>/dev/null | awk '{print $2, $4}')
fi
N_DEV="${#D_MAC[@]}"
say "Dispositivi trovati: $N_DEV"

# --- produttore e nome -------------------------------------------------------------------------
OUI_FILE=""
for f in /usr/share/nmap/nmap-mac-prefixes /usr/share/arp-scan/ieee-oui.txt /usr/share/ieee-data/oui.txt /var/lib/ieee-data/oui.txt /usr/share/hwdata/oui.txt; do [ -r "$f" ] && { OUI_FILE="$f"; break; }; done
vendor_of() {
    local mac="$1" p d
    d="${mac:1:1}"
    case "$d" in 2|6|a|e) echo "MAC privato/casuale"; return ;; esac
    [ -z "$OUI_FILE" ] && return
    p="$(printf '%s' "${mac:0:8}" | tr -d ':' | tr 'a-f' 'A-F')"
    case "$OUI_FILE" in
        */oui.txt) grep -m1 -i "^${p:0:2}-${p:2:2}-${p:4:2}" "$OUI_FILE" 2>/dev/null | sed 's/^.*(hex)[[:space:]]*//' | tr -d '\r' ;;
        *) grep -m1 "^${p}[[:space:]]" "$OUI_FILE" 2>/dev/null | sed "s/^${p}[[:space:]]*//" ;;
    esac
}
for ip in "${!D_MAC[@]}"; do
    mac="${D_MAC[$ip]}"
    if [ -n "$mac" ]; then
        [ -z "${D_VEND[$ip]:-}" ] && D_VEND[$ip]="$(vendor_of "$mac")"
        [ -n "${KNOWN[$mac]:-}" ] && D_NAME[$ip]="${KNOWN[$mac]}"
    fi
    if [ -z "${D_NAME[$ip]:-}" ] && have getent; then
        D_NAME[$ip]="$(tmo 2 getent hosts "$ip" 2>/dev/null | awk '{print $2; exit}')"
    fi
done

# --- porte -------------------------------------------------------------------------------------
if [ "$NO_PORTS" -eq 0 ] && [ "$N_DEV" -gt 0 ]; then
    printf '%s\n' "${!D_MAC[@]}" > "$TMP/alive"
    say "Scansione delle porte su $N_DEV dispositivi..."
    if [ "$USE_NMAP" -eq 1 ]; then
        touch "$TMP/ports"; nmap -n -Pn -T4 --open -p "$PORTS" -iL "$TMP/alive" -oG "$TMP/ports" >/dev/null 2>&1; nmap_rc=$?
        porte_attesi="$(awk 'END{print NR}' "$TMP/alive")"; porte_fatti="$(nmap_scanned "$TMP/ports")"
        if [ "$nmap_rc" -ne 0 ]; then SCAN_COMPLETE=0; [ -z "$SCAN_ERROR" ] && SCAN_ERROR="nmap porte fallito (codice $nmap_rc)"; EXIT_MIN=1
        elif [ "$porte_fatti" != "$porte_attesi" ]; then SCAN_COMPLETE=0; [ -z "$SCAN_ERROR" ] && SCAN_ERROR="nmap porte incompleta (indirizzi scansionati ${porte_fatti:-non dichiarati} su $porte_attesi attesi)"; EXIT_MIN=1; fi
        while IFS=$'\t' read -r ip pl; do D_PORTS[$ip]="$pl"; done < <(awk -F'\t' '/Ports: /{split($1,h," "); ip=h[2]; out="";
            for(i=2;i<=NF;i++) if ($i ~ /^Ports: /) { s=$i; sub(/^Ports: /,"",s); n=split(s,a,", "); for(j=1;j<=n;j++){split(a[j],f,"/"); if(f[2]=="open") out=out (out==""?"":",") f[1]} }
            if(out!="") print ip "\t" out}' "$TMP/ports")
    else
        IFS=, read -r -a PL <<<"$PORTS"
        scan_host() { local ip="$1" p out=""; for p in "${PL[@]}"; do tmo 1 bash -c "exec 3<>/dev/tcp/$ip/$p" 2>/dev/null && out="$out${out:+,}$p"; done; printf '%s\t%s\n' "$ip" "$out"; }
        c=0
        while read -r ip; do scan_host "$ip" > "$TMP/p.$c" & c=$((c+1)); [ $((c % 32)) -eq 0 ] && wait; done < "$TMP/alive"
        wait
        while IFS=$'\t' read -r ip pl; do [ -n "$pl" ] && D_PORTS[$ip]="$pl"; done < <(cat "$TMP"/p.* 2>/dev/null)
    fi
fi

# --- inventario ordinato e confronto con la scansione precedente -------------------------------
rd() { tr '\t' '\037' < "$1"; }
CUR="$TMP/cur.tsv"; : > "$CUR"
for ip in "${!D_MAC[@]}"; do
    printf '%s\t%s\t%s\t%s\t%s\n' "$ip" "${D_MAC[$ip]}" "${D_VEND[$ip]:-}" "${D_NAME[$ip]:-}" "${D_PORTS[$ip]:-}" | tr -d '\r'
done | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n > "$CUR"
PREV="$OUT_DIR/ultima_${NET_KEY}.tsv"
label() { local ip="$1" mac="$2" name="$3"; printf '%s' "$ip"; [ -n "$name" ] && printf ' (%s)' "$name"; [ -n "$mac" ] && printf ' [%s]' "$mac"; }
N_NEW=0; N_GONE=0
case "$METHOD" in
    nmap) add "Scansione" "Metodo" INFO "nmap$([ $IS_ROOT -eq 0 ] && printf ' senza root: MAC e produttore non disponibili')" ;;
    ping) add "Scansione" "Metodo" INFO "ping e prove TCP: i dispositivi che non rispondono al ping possono sfuggire" "" "Installare nmap per un inventario piu' completo" ;;
    *)    add "Scansione" "Metodo" INFO "solo prove TCP: inventario parziale" "" "Installare nmap per un inventario completo" ;;
esac
add "Scansione" "Dispositivi" INFO "$N_DEV dispositivi accesi su $NET_LABEL"
if [ "$SCAN_COMPLETE" -eq 0 ]; then
    add "Novita'" "Baseline protetta" NA "Scansione incompleta: $SCAN_ERROR. Confronto non eseguito e storico precedente non sovrascritto" "" "Ripetere la scansione; finche' non riesce, la baseline resta quella precedente"
elif [ ! -r "$PREV" ]; then
    add "Novita'" "Prima scansione" INFO "Nessuna scansione precedente per questa rete: questa diventa il riferimento"
else
    declare -A P_IP P_PORTS P_MACBYIP SEEN
    while IFS=$'\037' read -r ip mac vend name ports; do
        key="${mac:-ip:$ip}"; P_IP[$key]="$ip"; P_PORTS[$key]="$ports"; P_MACBYIP[$ip]="$mac"
    done < <(rd "$PREV")
    while IFS=$'\037' read -r ip mac vend name ports; do
        key="${mac:-ip:$ip}"; SEEN[$key]=1
        if [ -z "${P_IP[$key]+x}" ]; then
            # senza MAC in una delle due scansioni lo stesso IP conta come stesso dispositivo
            if [ -n "$mac" ] && [ -n "${P_MACBYIP[$ip]+x}" ] && [ -z "${P_MACBYIP[$ip]}" ]; then SEEN["ip:$ip"]=1; pp="${P_PORTS[ip:$ip]}"
            elif [ -z "$mac" ] && [ -n "${P_MACBYIP[$ip]:-}" ]; then SEEN["${P_MACBYIP[$ip]}"]=1; pp="${P_PORTS[${P_MACBYIP[$ip]}]}"
            elif [ -n "$mac" ] && [ -n "${P_MACBYIP[$ip]:-}" ]; then
                D_FLAG[$ip]="chg"
                add "Novita'" "MAC diverso su $ip" WARN "Prima ${P_MACBYIP[$ip]}, ora $mac$([ -n "$vend" ] && printf ' (%s)' "$vend")" "" "Dispositivo sostituito, oppure due apparati con lo stesso indirizzo: verificare"
                continue
            else
                D_FLAG[$ip]="new"; N_NEW=$((N_NEW+1))
                add "Novita'" "Nuovo dispositivo" WARN "$(label "$ip" "$mac" "$name")$([ -n "$vend" ] && printf ' - %s' "$vend")$([ -n "$ports" ] && printf ' - porte %s' "$ports")" "" "Se non e' un dispositivo atteso, individuarlo e verificarlo"
                continue
            fi
        else
            pp="${P_PORTS[$key]}"
            [ "${P_IP[$key]}" != "$ip" ] && add "Novita'" "Indirizzo cambiato" INFO "$(label "$ip" "$mac" "$name"): prima era ${P_IP[$key]}"
        fi
        if [ "$NO_PORTS" -eq 0 ]; then
            newp="$(comm -13 <(tr ',' '\n' <<<"$pp" | sort -u) <(tr ',' '\n' <<<"$ports" | sort -u) | grep -v '^$' | sort -n | paste -sd, -)"
            oldp="$(comm -23 <(tr ',' '\n' <<<"$pp" | sort -u) <(tr ',' '\n' <<<"$ports" | sort -u) | grep -v '^$' | sort -n | paste -sd, -)"
            if [ -n "$newp" ]; then D_FLAG[$ip]="chg"; add "Novita'" "Nuove porte aperte" WARN "$(label "$ip" "$mac" "$name"): $newp" "" "Verificare che il servizio sia voluto"; fi
            [ -n "$oldp" ] && add "Novita'" "Porte non piu' aperte" INFO "$(label "$ip" "$mac" "$name"): $oldp"
        fi
    done < <(rd "$CUR")
    gone=""
    while IFS=$'\037' read -r ip mac vend name ports; do
        key="${mac:-ip:$ip}"
        if [ -z "${SEEN[$key]+x}" ]; then
            [ -n "$mac" ] && [ -n "${D_MAC[$ip]+x}" ] && continue   # gia' segnalato come MAC diverso
            N_GONE=$((N_GONE+1)); gone="$gone$(label "$ip" "$mac" "$name")"$'\n'
        fi
    done < <(rd "$PREV")
    [ "$N_GONE" -gt 0 ] && add "Novita'" "Non piu' visibili" INFO "$N_GONE dispositivi presenti l'ultima volta e ora assenti (spenti o scollegati)" "${gone%$'\n'}"
    [ "$N_WARN" -eq 0 ] && add "Novita'" "Confronto" OK "Nessun nuovo dispositivo e nessuna nuova porta rispetto alla scansione del $(date -r "$PREV" '+%Y-%m-%d %H:%M' 2>/dev/null)"
fi
# servizi in chiaro e dispositivi senza nome
tel=""; while IFS=$'\037' read -r ip mac vend name ports; do case ",$ports," in *,23,*) tel="$tel$(label "$ip" "$mac" "$name")"$'\n' ;; esac; done < <(rd "$CUR")
[ -n "$tel" ] && add "Attenzione" "Telnet attivo" WARN "Dispositivi con la porta 23 aperta: accesso in chiaro" "${tel%$'\n'}" "Disattivare Telnet e usare SSH dove possibile"
if [ -n "$NAMES_FILE" ]; then
    unk=""; nu=0
    while IFS=$'\037' read -r ip mac vend name ports; do
        if [ -z "$mac" ] || [ -z "${KNOWN[$mac]:-}" ]; then [[ "$name" == *"(questo computer)" ]] && continue; nu=$((nu+1)); unk="$unk$(label "$ip" "$mac" "$name")$([ -n "$vend" ] && printf ' - %s' "$vend")"$'\n'; fi
    done < <(rd "$CUR")
    if [ "$nu" -gt 0 ]; then add "Attenzione" "Dispositivi non in elenco" INFO "$nu dispositivi non presenti nel file dei nomi" "${unk%$'\n'}"
    else add "Attenzione" "Dispositivi non in elenco" OK "Tutti i dispositivi trovati sono nel file dei nomi"; fi
fi

extra_json() {
    local n=0 tot; tot="$(wc -l < "$CUR")"
    printf '  "rete": "%s",\n  "metodo": "%s",\n  "scansione_completa": %s,\n  "dispositivi": [\n' "$(json_esc "$NET_LABEL")" "$METHOD" "$([ "$SCAN_COMPLETE" -eq 1 ] && echo true || echo false)"
    while IFS=$'\037' read -r ip mac vend name ports; do
        n=$((n+1))
        printf '    {"ip": "%s", "mac": "%s", "produttore": "%s", "nome": "%s", "porte": [%s], "stato": "%s"}%s\n' "$ip" "$mac" "$(json_esc "$vend")" "$(json_esc "$name")" "$ports" "${D_FLAG[$ip]:-}" "$([ "$n" -lt "$tot" ] && echo ,)"
    done < <(rd "$CUR")
    printf '  ],\n'
}
extra_html() {
    printf '<h2>Dispositivi in rete (%s) - %s</h2>\n<div class="tblwrap"><table><tr><th>IP</th><th>Nome</th><th>MAC</th><th>Produttore</th><th>Porte aperte</th><th></th></tr>\n' "$N_DEV" "$(html_esc "$NET_LABEL")"
    local cls lab
    while IFS=$'\037' read -r ip mac vend name ports; do
        case "${D_FLAG[$ip]:-}" in new) cls=' class="new"'; lab="nuovo";; chg) cls=' class="chg"'; lab="cambiato";; *) cls=""; lab="";; esac
        printf '<tr%s><td class="mono">%s</td><td>%s</td><td class="mono">%s</td><td>%s</td><td class="mono">%s</td><td>%s</td></tr>\n' "$cls" "$ip" "$(html_esc "$name")" "$mac" "$(html_esc "$vend")" "${ports//,/, }" "$lab"
    done < <(rd "$CUR")
    printf '</table></div>\n'
}

if [ "$QUIET" -eq 0 ]; then
    printf '\n%s== Dispositivi ==%s\n' "$C_B" "$C_0"
    printf '  %-15s  %-17s  %-28s  %-24s  %s\n' "IP" "MAC" "Nome" "Produttore" "Porte"
    while IFS=$'\037' read -r ip mac vend name ports; do
        col=""; case "${D_FLAG[$ip]:-}" in new|chg) col="$C_WARN";; esac
        printf '  %s%-15s  %-17s  %-28.28s  %-24.24s  %s%s\n' "$col" "$ip" "${mac:--}" "${name:--}" "${vend:--}" "${ports:--}" "$C_0"
    done < <(rd "$CUR")
fi
if [ "$JSON_ONLY" -eq 0 ]; then
    mkdir -p "$OUT_DIR" 2>/dev/null || { echo "Impossibile creare la cartella $OUT_DIR" >&2; exit 3; }
    if [ "$SCAN_COMPLETE" -eq 1 ]; then
        cp -f "$CUR" "$OUT_DIR/scansione_${NET_KEY}_${STAMP}.tsv" || { echo "Impossibile salvare lo storico in $OUT_DIR" >&2; exit 3; }
        cp -f "$CUR" "$PREV.tmp.$$" && mv -f "$PREV.tmp.$$" "$PREV" || { rm -f "$PREV.tmp.$$"; echo "Impossibile aggiornare la baseline in $OUT_DIR" >&2; exit 3; }
    fi
fi
finish
