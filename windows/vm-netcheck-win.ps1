<#
.SYNOPSIS
  VM Network Check per Windows - percorso dei pacchetti, proxy, VPN, DNS, dirottamenti nel registro e servizi.

.DESCRIPTION
  Controlla che il traffico Internet esca in modo pulito: adattatori, gateway, VPN, proxy (WinINET, WinHTTP,
  PAC, criteri dei browser), file hosts, DNS (confronto con un DNS pubblico), catalogo Winsock (LSP), route
  persistenti, avvio automatico e operazioni pianificate sospette, certificati di intercettazione HTTPS,
  percorso dei pacchetti (traceroute + perdita per salto, come pathping), MTU, IPv6, porte TCP, eventi di rete
  e servizi di Windows.

  Con -Monitora N osserva il PC per N minuti e registra quando la connessione peggiora e cosa e' cambiato
  subito prima (proxy attivato, DNS cambiato, VPN accesa, nuovo programma avviato...).

  Non modifica nulla senza -Applica: -Ripara e -OttimizzaServizi mostrano prima il piano.

  (c) 2026 vm technology. Licenza MIT: vedi il file LICENSE nella radice del repository.

.EXAMPLE
  .\vm-netcheck-win.ps1
  .\vm-netcheck-win.ps1 -Monitora 15
  .\vm-netcheck-win.ps1 -Ripara                 (solo piano)
  .\vm-netcheck-win.ps1 -Ripara -Applica        (esegue, con backup)
  .\vm-netcheck-win.ps1 -OttimizzaServizi -Applica
  .\vm-netcheck-win.ps1 -OttimizzaServizi -ProfiloGaming -ProfiloRemoto
  .\vm-netcheck-win.ps1 -Ripristina .\netcheck\backup_servizi_20260101-101010.json
#>
[CmdletBinding()]
param(
    [string[]]$Siti = @('www.google.com', 'www.microsoft.com', 'it.wikipedia.org', 'www.amazon.it'),
    [string[]]$Traccia = @(),
    [string]$Out = '',
    [int]$Monitora = 0,
    [int]$Intervallo = 30,
    [switch]$NoTraccia,
    [switch]$NoIpPubblico,
    [switch]$Ripara,
    [switch]$ResetStack,
    [switch]$OttimizzaServizi,
    [switch]$ProfiloGaming,
    [switch]$ProfiloRemoto,
    [switch]$Applica,
    [string]$Ripristina = '',
    [string]$Cliente = '',
    [string]$Tecnico = $env:USERNAME,
    [switch]$Json,
    [switch]$Quiet,
    [switch]$Apri,
    [switch]$Versione
)

$VERSION = '1.1.1'
$TOOL = 'VM Network Check per Windows'
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

if ($Versione) { Write-Output $VERSION; exit 0 }
if ($env:OS -ne 'Windows_NT') { [Console]::Error.WriteLine('Questo strumento funziona solo su Windows. Per Linux usare vm-netcheck.sh.'); exit 3 }
if ($Json) { $Quiet = $true }

# con -File i parametri arrivano come "a,b": li separo
$Siti = @($Siti | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Traccia = @($Traccia | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($Siti.Count -eq 0) { [Console]::Error.WriteLine('Indicare almeno un sito con -Siti.'); exit 3 }
if ($Monitora -lt 0 -or $Monitora -gt 720) { [Console]::Error.WriteLine('-Monitora: da 1 a 720 minuti.'); exit 3 }
if ($Intervallo -lt 10) { $Intervallo = 10 }
if ($Applica -and -not ($Ripara -or $OttimizzaServizi)) { [Console]::Error.WriteLine('-Applica va usato con -Ripara o -OttimizzaServizi.'); exit 3 }

if (-not $Out) {
    if ($PSScriptRoot) { $Out = Join-Path $PSScriptRoot 'netcheck' } else { $Out = Join-Path (Get-Location).Path 'netcheck' }
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { Write-Verbose 'Tls12 non impostabile' }

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$HostName = $env:COMPUTERNAME
$Start = Get-Date
$Stamp = $Start.ToString('yyyyMMdd-HHmmss')
$Utf8 = New-Object System.Text.UTF8Encoding $false

# ---------------------------------------------------------------- risultati ---------------------------------------
$script:Results = New-Object System.Collections.Generic.List[object]
$script:LastCat = ''
$script:Extra = New-Object System.Collections.Generic.List[string]
$script:Dati = [ordered]@{}
$script:Fix = @{}

function Say([string]$Text, [string]$Color = 'Gray') { if (-not $Quiet) { Write-Host $Text -ForegroundColor $Color } }

# Add-R CATEGORIA TITOLO STATO MESSAGGIO [DETTAGLI] [AZIONE]   STATO = OK|WARN|CRIT|INFO|NA
function Add-R {
    param([string]$Cat, [string]$Tit, [string]$St, [string]$Msg, [string]$Det = '', [string]$Act = '')
    $script:Results.Add([pscustomobject][ordered]@{ categoria = $Cat; titolo = $Tit; stato = $St; messaggio = $Msg; dettagli = $Det; azione = $Act })
    if ($Quiet) { return }
    if ($Cat -ne $script:LastCat) { Write-Host ''; Write-Host "== $Cat ==" -ForegroundColor White; $script:LastCat = $Cat }
    switch ($St) {
        'OK' { $c = 'Green'; $l = ' OK ' }
        'WARN' { $c = 'Yellow'; $l = 'WARN' }
        'CRIT' { $c = 'Red'; $l = 'CRIT' }
        'INFO' { $c = 'Cyan'; $l = 'INFO' }
        default { $c = 'DarkGray'; $l = 'N/D ' }
    }
    Write-Host ("  [{0}] " -f $l) -ForegroundColor $c -NoNewline
    Write-Host ("{0}: {1}" -f $Tit, $Msg)
    if ($Det) {
        $lines = @($Det -split "`n")
        $lines | Select-Object -First 8 | ForEach-Object { Write-Host "           $_" -ForegroundColor DarkGray }
        if ($lines.Count -gt 8) { Write-Host ("           ... altre {0} righe nel report" -f ($lines.Count - 8)) -ForegroundColor DarkGray }
    }
    if ($Act) { Write-Host "         -> $Act" -ForegroundColor DarkGray }
}

function Invoke-Section([string]$Name, [scriptblock]$Body) {
    try { & $Body }
    catch { Add-R $Name 'Controllo non completato' 'NA' $_.Exception.Message }
}

function Get-RegValue([string]$Path, [string]$Name) {
    try { (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { $null }
}

function HtmlEnc([string]$s) { [System.Net.WebUtility]::HtmlEncode([string]$s) }

function Test-PrivateIP([string]$Ip) {
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse($Ip, [ref]$a)) { return $false }
    $b = $a.GetAddressBytes()
    if ($a.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
        if ($a.IsIPv6LinkLocal -or $a.IsIPv6SiteLocal -or $Ip -eq '::1' -or $Ip -eq '::') { return $true }
        return (($b[0] -band 0xFE) -eq 0xFC)
    }
    return ($b[0] -eq 10 -or $b[0] -eq 127 -or $b[0] -eq 0 -or
        ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or
        ($b[0] -eq 192 -and $b[1] -eq 168) -or
        ($b[0] -eq 169 -and $b[1] -eq 254) -or
        ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127))
}
function Test-Loopback([string]$Ip) { return ($Ip -match '^(127\.|0\.0\.0\.0$|::1$|::$)') }

function Resolve-V4([string]$Name, [int]$TimeoutMs = 5000) {
    $a = $null
    if ([System.Net.IPAddress]::TryParse($Name, [ref]$a)) { return $a }
    try {
        $t = [System.Net.Dns]::GetHostAddressesAsync($Name)
        if (-not $t.Wait($TimeoutMs)) { return $null }
        return ($t.Result | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } | Select-Object -First 1)
    } catch { return $null }
}

function Invoke-Ping([string]$Target, [int]$Count = 4, [int]$Timeout = 1000, [int]$Size = 32, [switch]$DF) {
    $p = New-Object System.Net.NetworkInformation.Ping
    $opt = New-Object System.Net.NetworkInformation.PingOptions(128, [bool]$DF)
    $buf = New-Object byte[] $Size
    $ok = 0; $times = @(); $last = ''
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $r = $p.Send($Target, $Timeout, $buf, $opt)
            $last = [string]$r.Status
            if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) { $ok++; $times += [int]$r.RoundtripTime }
        } catch { $last = 'Errore' }
    }
    $p.Dispose()
    $avg = -1; $max = -1
    if ($times.Count) { $avg = [int][math]::Round(($times | Measure-Object -Average).Average); $max = [int]($times | Measure-Object -Maximum).Maximum }
    [pscustomobject]@{ Inviati = $Count; Ricevuti = $ok; Perdita = [int][math]::Round(100 * ($Count - $ok) / $Count); Media = $avg; Max = $max; Stato = $last }
}

# Prova completa di un sito: DNS, connessione TCP, TLS (con emittente del certificato), risposta HTTP. Connessione diretta.
function Test-Site([string]$Site, [int]$Port = 443, [int]$Timeout = 6000) {
    $o = [ordered]@{ sito = $Site; ip = ''; dns_ms = -1; tcp_ms = -1; tls_ms = -1; http_ms = -1; http = ''; emittente = ''; cert_errori = ''; errore = '' }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $addr = Resolve-V4 $Site $Timeout
    if (-not $addr) {
        try { $t = [System.Net.Dns]::GetHostAddressesAsync($Site); if ($t.Wait($Timeout)) { $addr = $t.Result | Select-Object -First 1 } } catch { $addr = $null }
    }
    $o.dns_ms = [int]$sw.ElapsedMilliseconds
    if (-not $addr) { $o.errore = 'nome non risolto'; return [pscustomobject]$o }
    $o.ip = $addr.ToString()
    $c = New-Object System.Net.Sockets.TcpClient($addr.AddressFamily)
    try {
        $sw.Restart()
        $ct = $c.ConnectAsync($addr, $Port)
        $done = $false
        try { $done = $ct.Wait($Timeout) } catch { $done = $false }
        if (-not $done -or -not $c.Connected) { $o.errore = 'connessione TCP non riuscita'; return [pscustomobject]$o }
        $o.tcp_ms = [int]$sw.ElapsedMilliseconds
        $c.ReceiveTimeout = $Timeout; $c.SendTimeout = $Timeout
        $script:CertErr = ''
        $cb = [System.Net.Security.RemoteCertificateValidationCallback] { param($s, $cert, $chain, $err) $script:CertErr = [string]$err; return $true }
        $ssl = New-Object System.Net.Security.SslStream($c.GetStream(), $false, $cb)
        try {
            $sw.Restart()
            $ssl.AuthenticateAsClient($Site, $null, [System.Security.Authentication.SslProtocols]::Tls12, $false)
            $o.tls_ms = [int]$sw.ElapsedMilliseconds
            if ($ssl.RemoteCertificate) { $o.emittente = $ssl.RemoteCertificate.Issuer }
            if ($script:CertErr -and $script:CertErr -ne 'None') { $o.cert_errori = $script:CertErr }
            $sw.Restart()
            $req = [Text.Encoding]::ASCII.GetBytes("HEAD / HTTP/1.1`r`nHost: $Site`r`nUser-Agent: vm-netcheck-win/$VERSION`r`nAccept: */*`r`nConnection: close`r`n`r`n")
            $ssl.Write($req, 0, $req.Length); $ssl.Flush()
            $rd = New-Object System.IO.StreamReader($ssl)
            $line = $rd.ReadLine()
            $o.http_ms = [int]$sw.ElapsedMilliseconds
            $o.http = [string]$line
        } catch {
            if ($o.tls_ms -lt 0) { $o.errore = 'TLS non riuscito: ' + $_.Exception.GetBaseException().Message }
            else { $o.errore = 'nessuna risposta HTTP: ' + $_.Exception.GetBaseException().Message }
        } finally { $ssl.Dispose() }
    } finally { $c.Close() }
    return [pscustomobject]$o
}

# Traceroute veloce (tutti i TTL in parallelo) + perdita e latenza per ogni salto (pinga ogni router, come pathping)
function Invoke-Trace([string]$Target, [int]$MaxHops = 30, [int]$Probes = 6) {
    $dst = Resolve-V4 $Target
    if (-not $dst) { return $null }
    $hopIp = @{}
    for ($round = 0; $round -lt 2; $round++) {
        $pings = @(); $tasks = @()
        for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
            $p = New-Object System.Net.NetworkInformation.Ping
            $pings += $p
            $tasks += $p.SendPingAsync($dst, 2000, (New-Object byte[] 32), (New-Object System.Net.NetworkInformation.PingOptions($ttl, $true)))
        }
        try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tasks, 4000) } catch { Write-Verbose 'attesa ping interrotta' }
        for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
            $t = $tasks[$ttl - 1]
            if ($t.Status -ne 'RanToCompletion') { continue }
            $rep = $t.Result
            if (($rep.Status -eq 'TtlExpired' -or $rep.Status -eq 'Success') -and $rep.Address -and -not $hopIp.ContainsKey($ttl)) {
                $hopIp[$ttl] = [pscustomobject]@{ ip = $rep.Address.ToString(); arrivo = ($rep.Status -eq 'Success') }
            }
        }
        $pings | ForEach-Object { $_.Dispose() }
    }
    $last = $MaxHops
    foreach ($k in ($hopIp.Keys | Sort-Object)) { if ($hopIp[$k].arrivo) { $last = $k; break } }
    $reached = $hopIp.ContainsKey($last) -and $hopIp[$last].arrivo
    if (-not $reached) { $last = (@($hopIp.Keys) + 0 | Measure-Object -Maximum).Maximum; if ($last -lt 1) { $last = 1 } }

    $ips = @(); for ($i = 1; $i -le $last; $i++) { if ($hopIp.ContainsKey($i)) { $ips += $hopIp[$i].ip } }
    $ips = @($ips | Select-Object -Unique)
    $stat = @{}; foreach ($ip in $ips) { $stat[$ip] = New-Object System.Collections.Generic.List[int] }
    for ($n = 0; $n -lt $Probes; $n++) {
        $pings = @(); $tasks = @()
        foreach ($ip in $ips) { $p = New-Object System.Net.NetworkInformation.Ping; $pings += $p; $tasks += $p.SendPingAsync($ip, 1000) }
        if ($tasks.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tasks, 2500) } catch { Write-Verbose 'attesa ping interrotta' } }
        for ($j = 0; $j -lt $ips.Count; $j++) {
            $t = $tasks[$j]
            if ($t.Status -eq 'RanToCompletion' -and $t.Result.Status -eq 'Success') { $stat[$ips[$j]].Add([int]$t.Result.RoundtripTime) } else { $stat[$ips[$j]].Add(-1) }
        }
        $pings | ForEach-Object { $_.Dispose() }
    }
    $names = @{}
    $dt = @{}; foreach ($ip in $ips) { try { $dt[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip) } catch { Write-Verbose "rDNS $ip" } }
    if ($dt.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($dt.Values), 2500) } catch { Write-Verbose 'rDNS parziale' } }
    foreach ($ip in $dt.Keys) { if ($dt[$ip].Status -eq 'RanToCompletion' -and $dt[$ip].Result.HostName -ne $ip) { $names[$ip] = $dt[$ip].Result.HostName } }

    $hops = @()
    for ($i = 1; $i -le $last; $i++) {
        if (-not $hopIp.ContainsKey($i)) { $hops += [pscustomobject]@{ salto = $i; ip = '*'; nome = ''; perdita = -1; media = -1; privato = $false }; continue }
        $ip = $hopIp[$i].ip
        $v = @($stat[$ip]); $okv = @($v | Where-Object { $_ -ge 0 })
        $avg = -1; if ($okv.Count) { $avg = [int][math]::Round(($okv | Measure-Object -Average).Average) }
        $hops += [pscustomobject]@{ salto = $i; ip = $ip; nome = [string]$names[$ip]; perdita = [int][math]::Round(100 * ($v.Count - $okv.Count) / [math]::Max(1, $v.Count)); media = $avg; privato = (Test-PrivateIP $ip) }
    }
    [pscustomobject]@{ destinazione = $Target; ip = $dst.ToString(); raggiunta = $reached; salti = $hops }
}

function Get-ProxySummary {
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $en = Get-RegValue $k 'ProxyEnable'; $srv = Get-RegValue $k 'ProxyServer'; $pac = Get-RegValue $k 'AutoConfigURL'
    $s = 'diretto'
    if ($en -eq 1 -and $srv) { $s = "proxy $srv" }
    if ($pac) { $s += " | PAC $pac" }
    $s
}
function Get-WinHttpProxy {
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Internet Settings\Connections') {
        $b = Get-RegValue $k 'WinHttpSettings'
        if ($b -and $b.Length -ge 16) {
            $len = [BitConverter]::ToInt32($b, 12)
            if ($len -gt 0 -and (16 + $len) -le $b.Length) { return [Text.Encoding]::ASCII.GetString($b, 16, $len) }
        }
    }
    return ''
}
function Get-DefaultRoutes {
    $r = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' })
    if (-not $r.Count) { $r = @(Get-NetRoute -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' -and $_.NextHop -ne '0.0.0.0' }) }
    if (-not $r.Count) {
        $r = @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue | Where-Object { $_.DefaultIPGateway } | ForEach-Object {
                $ix = $_.InterfaceIndex; $al = (Get-NetAdapter -InterfaceIndex $ix -ErrorAction SilentlyContinue).Name
                foreach ($g in $_.DefaultIPGateway) { if ($g -match '^\d+\.') { [pscustomobject]@{ NextHop = $g; InterfaceAlias = $al; InterfaceIndex = $ix; RouteMetric = 0 } } } })
    }
    $r = @($r | Sort-Object NextHop, InterfaceIndex -Unique | Sort-Object RouteMetric)
    $r
}

function Get-NetworkSnapshot {
    $items = @(); $static = $false; $reasons = @()
    foreach ($c in @(Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.NetAdapter.Status -eq 'Up' })) {
        $iface = Get-NetIPInterface -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
        $ips = @($c.IPv4Address | ForEach-Object { [ordered]@{ indirizzo = $_.IPAddress; prefisso = $_.PrefixLength; origine = [string]$_.PrefixOrigin; suffisso = [string]$_.SuffixOrigin } })
        foreach ($ip in $ips) { if ($ip.origine -eq 'Manual') { $static = $true; $reasons += "$($c.InterfaceAlias): IP manuale $($ip.indirizzo)/$($ip.prefisso)" } }
        if ($iface -and [string]$iface.Dhcp -eq 'Disabled') { $static = $true; $reasons += "$($c.InterfaceAlias): DHCP disattivato" }
        $items += [ordered]@{
            scheda = $c.InterfaceAlias; descrizione = $c.NetAdapter.InterfaceDescription; mac = $c.NetAdapter.MacAddress
            dhcp = if ($iface) { [string]$iface.Dhcp } else { 'N/D' }; ip = $ips
            gateway = @($c.IPv4DefaultGateway | ForEach-Object { $_.NextHop })
            dns = @($c.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses })
        }
    }
    $manualDns = @()
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces' -ErrorAction SilentlyContinue | ForEach-Object {
        $ns = [string](Get-RegValue $_.PSPath 'NameServer'); if ($ns) { $manualDns += "$($_.PSChildName)=$ns" }
    }
    $gns = [string](Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' 'NameServer')
    if ($gns) { $manualDns += "globale=$gns" }
    if ($manualDns.Count) { $static = $true; $reasons += "DNS manuali: $($manualDns -join ', ')" }
    [ordered]@{ creato = (Get-Date).ToString('s'); computer = $HostName; configurazione_statica = $static; motivi = $reasons; dns_manuali = $manualDns; schede = $items }
}
function Test-BackupFile([string]$Path, [int]$MinBytes = 1) {
    return (Test-Path -LiteralPath $Path -PathType Leaf) -and ((Get-Item -LiteralPath $Path).Length -ge $MinBytes)
}

# "Consenti al computer di spegnere il dispositivo" (scheda Risparmio energia): classe WMI MSPower_DeviceEnable
function Set-NicPowerSave([string]$Name, [bool]$Enable) {
    $ad = Get-NetAdapter -Name $Name -ErrorAction Stop
    $w = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction Stop | Where-Object { $_.InstanceName -like "$($ad.PnPDeviceID)*" })
    if (-not $w.Count) { throw 'impostazione di risparmio energia non disponibile per questa scheda' }
    $w | Set-CimInstance -Property @{ Enable = $Enable } -ErrorAction Stop
}

# ================================================================== RIPRISTINO SERVIZI =============================
if ($Ripristina) {
    if (-not $IsAdmin) { [Console]::Error.WriteLine('Per il ripristino serve una finestra da amministratore.'); exit 3 }
    if (-not (Test-Path -LiteralPath $Ripristina)) { [Console]::Error.WriteLine("File non trovato: $Ripristina"); exit 3 }
    try { $bk = Get-Content -LiteralPath $Ripristina -Raw | ConvertFrom-Json } catch { [Console]::Error.WriteLine("File di backup non valido: $Ripristina"); exit 3 }
    $err = 0
    foreach ($s in @($bk.servizi)) {
        $mode = switch ($s.avvio) { 'Auto' { if ($s.ritardato) { 'delayed-auto' } else { 'auto' } } 'Manual' { 'demand' } 'Disabled' { 'disabled' } default { '' } }
        if (-not $mode) { continue }
        & sc.exe config $s.nome start= $mode | Out-Null
        if ($LASTEXITCODE -eq 0) { Say "  ripristinato $($s.nome) -> $mode" 'Green' } else { Say "  ERRORE su $($s.nome)" 'Red'; $err++ }
    }
    foreach ($a in @($bk.schede)) {
        try {
            Set-NicPowerSave $a.nome ($a.valore -eq 'Enabled')
            if ($a.PSObject.Properties['risveglio']) {
                $pmArgs = @{ Name = $a.nome; ErrorAction = 'Stop' }
                foreach ($prop in 'WakeOnMagicPacket', 'WakeOnPattern', 'DeviceSleepOnDisconnect') {
                    if ($a.risveglio.PSObject.Properties[$prop] -and [string]$a.risveglio.$prop -in 'Enabled', 'Disabled') { $pmArgs[$prop] = [string]$a.risveglio.$prop }
                }
                if ($pmArgs.Count -gt 2) { Set-NetAdapterPowerManagement @pmArgs }
            }
            Say "  ripristinata scheda $($a.nome)" 'Green' }
        catch { Say "  ERRORE scheda $($a.nome): $($_.Exception.Message)" 'Red'; $err++ }
    }
    foreach ($g in @($bk.registro)) {
        try {
            if ($null -eq $g.valore) { Remove-ItemProperty -LiteralPath $g.chiave -Name $g.nome -ErrorAction SilentlyContinue }
            else { if (-not (Test-Path -LiteralPath $g.chiave)) { New-Item -Path $g.chiave -Force | Out-Null }; Set-ItemProperty -LiteralPath $g.chiave -Name $g.nome -Value $g.valore -Type DWord }
            Say "  ripristinato $($g.chiave)\$($g.nome)" 'Green'
        } catch { Say "  ERRORE $($g.nome): $($_.Exception.Message)" 'Red'; $err++ }
    }
    if ($err) { exit 2 } else { exit 0 }
}

if ($Applica -and -not $IsAdmin) { [Console]::Error.WriteLine('-Applica richiede una finestra di PowerShell aperta come amministratore.'); exit 3 }

$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$OsName = if ($os) { "$($os.Caption) ($($os.Version))" } else { [Environment]::OSVersion.VersionString }
$Boot = if ($os) { $os.LastBootUpTime } else { $null }

if (-not $Quiet) {
    Write-Host ''
    Write-Host " $TOOL $VERSION" -ForegroundColor Cyan
    Write-Host " $HostName - $OsName" -ForegroundColor DarkGray
}

# ================================================================== SISTEMA =======================================
Invoke-Section 'Sistema' {
    $cat = 'Sistema'
    if ($IsAdmin) { Add-R $cat 'Permessi' 'OK' 'eseguito come amministratore' }
    else { Add-R $cat 'Permessi' 'INFO' 'eseguito senza diritti di amministratore: alcuni controlli sono parziali' '' 'Per il controllo completo: PowerShell come amministratore' }
    if ($Boot) {
        $up = (Get-Date) - $Boot
        $script:Dati.avvio = $Boot.ToString('yyyy-MM-dd HH:mm:ss')
        Add-R $cat 'Ultimo avvio' 'INFO' ("{0} (acceso da {1}g {2}h {3}m)" -f $Boot.ToString('dd/MM/yyyy HH:mm'), $up.Days, $up.Hours, $up.Minutes)
    }
    $fs = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
    if ($fs -eq 1) { Add-R $cat 'Avvio rapido' 'INFO' 'attivo: lo spegnimento non riavvia davvero driver e rete' '' 'Se i problemi spariscono con "Riavvia" ma non con "Arresta", disattivare l''avvio rapido' }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $script:Dominio = [bool]($cs -and $cs.PartOfDomain)
    if ($script:Dominio) { Add-R $cat 'Dominio' 'INFO' "PC in dominio $($cs.Domain): proxy e criteri possono essere impostati dall'azienda" }
}

# ================================================================== ADATTATORI ====================================
$VpnRx = 'TAP-|TUN|WireGuard|Wintun|Fortinet|FortiClient|AnyConnect|Cisco|Juniper|Pulse|Ivanti|GlobalProtect|PANGP|OpenVPN|NordLynx|Nord|ProtonVPN|ExpressVPN|Surfshark|Hamachi|ZeroTier|Tailscale|SonicWall|NetExtender|Check Point|Zscaler|WARP|Cloudflare|Hotspot Shield|Windscribe|PPP|WAN Miniport|SSTP|L2TP|IKEv2|Hyper-V Virtual Ethernet|VirtualBox|VMware|Npcap|Loopback'
Invoke-Section 'Adattatori e gateway' {
    $cat = 'Adattatori e gateway'
    $cfg = @(Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.NetAdapter.Status -eq 'Up' })
    $script:Gateways = @()
    if (-not $cfg.Count) { Add-R $cat 'Schede di rete' 'CRIT' 'nessuna scheda di rete collegata' '' 'Controllare cavo/Wi-Fi e driver della scheda'; return }
    foreach ($c in $cfg) {
        $ad = $c.NetAdapter
        $ip4 = @($c.IPv4Address | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', '
        $gw = @($c.IPv4DefaultGateway | ForEach-Object { $_.NextHop }) -join ', '
        $dns = @($c.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses }) -join ', '
        $det = "Descrizione: $($ad.InterfaceDescription)`nIPv4: $ip4`nGateway: $gw`nDNS: $dns`nVelocita': $($ad.LinkSpeed)  MAC: $($ad.MacAddress)"
        $isVpn = ($ad.InterfaceDescription -match $VpnRx -or $c.InterfaceAlias -match $VpnRx)
        $st = 'OK'; $msg = "$ip4"; $act = ''
        if ($ip4 -match '169\.254\.') { $st = 'CRIT'; $msg = "$ip4 - indirizzo automatico APIPA: il DHCP non risponde"; $act = 'Controllare router/DHCP; ipconfig /renew' }
        elseif (-not $ip4) { $st = 'INFO'; $msg = 'nessun indirizzo IPv4' }
        if ($isVpn) { $msg = "VPN o scheda virtuale attiva - $msg"; if ($st -eq 'OK') { $st = 'INFO' } }
        Add-R $cat $c.InterfaceAlias $st $msg $det $act
        if ($c.IPv4DefaultGateway) { foreach ($g in $c.IPv4DefaultGateway) { $script:Gateways += [pscustomobject]@{ ip = $g.NextHop; ifindex = $c.InterfaceIndex; alias = $c.InterfaceAlias; vpn = $isVpn } } }
    }
    $routes = @(Get-DefaultRoutes)
    if ($routes.Count -gt 1) {
        $d = ($routes | ForEach-Object { "$($_.NextHop) via $($_.InterfaceAlias) (metrica $($_.RouteMetric))" }) -join "`n"
        Add-R $cat 'Uscite verso Internet' 'WARN' "$($routes.Count) gateway predefiniti contemporaneamente: il traffico puo' alternarsi tra le connessioni" $d 'Lasciare una sola connessione attiva (es. scollegare il Wi-Fi quando c''e'' il cavo) o sistemare le metriche'
    } elseif ($routes.Count -eq 1) { Add-R $cat 'Uscita verso Internet' 'OK' "$($routes[0].NextHop) via $($routes[0].InterfaceAlias)" }
    else { Add-R $cat 'Uscita verso Internet' 'CRIT' 'nessun gateway predefinito IPv4' '' 'Controllare la configurazione IP o il DHCP' }
    $split = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -in '0.0.0.0/1', '128.0.0.0/1' })
    if ($split.Count) { Add-R $cat 'Route di VPN' 'INFO' "tutto il traffico e' forzato in una VPN ($($split[0].InterfaceAlias))" (($split | ForEach-Object { "$($_.DestinationPrefix) -> $($_.NextHop) $($_.InterfaceAlias)" }) -join "`n") }

    # gateway: MAC e possibili duplicati (ARP spoofing)
    $gw0 = $script:Gateways | Where-Object { -not $_.vpn } | Select-Object -First 1
    if ($gw0) {
        $null = Invoke-Ping $gw0.ip 1 500
        $nb = Get-NetNeighbor -IPAddress $gw0.ip -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($nb -and $nb.LinkLayerAddress -and $nb.LinkLayerAddress -notmatch '^(00-){5}00$') {
            $script:GwMac = $nb.LinkLayerAddress
            $dup = @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.LinkLayerAddress -eq $nb.LinkLayerAddress -and $_.IPAddress -ne $gw0.ip -and $_.InterfaceIndex -eq $nb.InterfaceIndex })
            if ($dup.Count) { Add-R $cat 'MAC del gateway' 'WARN' "il MAC del gateway ($($nb.LinkLayerAddress)) risponde anche per altri indirizzi" (($dup | ForEach-Object { $_.IPAddress }) -join ', ') 'Possibile ARP spoofing, oppure il router ha piu'' indirizzi: verificare con il tecnico di rete' }
            else { Add-R $cat 'MAC del gateway' 'OK' "$($gw0.ip) = $($nb.LinkLayerAddress)" }
        }
    }
    # risparmio energetico sulle schede: classico "dopo qualche minuto non va"
    $pm = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { Get-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue } | Where-Object { $_ -and [string]$_.AllowComputerToTurnOffDevice -eq 'Enabled' })
    $script:PmAdapters = $pm
    if ($pm.Count) { Add-R $cat 'Risparmio energia schede' 'WARN' "Windows puo' spegnere la scheda per risparmiare energia: $(($pm | ForEach-Object { $_.Name }) -join ', ')" '' 'Disattivarlo con -OttimizzaServizi (causa tipica di cali dopo qualche minuto)' }
    try {
        $lease = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True AND DHCPEnabled=True' -ErrorAction Stop | Where-Object { $_.DHCPLeaseExpires -and $_.DHCPLeaseObtained }
        foreach ($l in $lease) {
            $dur = ($l.DHCPLeaseExpires - $l.DHCPLeaseObtained).TotalMinutes
            if ($dur -gt 0 -and $dur -lt 60) { Add-R $cat 'Lease DHCP' 'WARN' ("{0}: il DHCP assegna l'indirizzo per soli {1} minuti" -f $l.Description, [int]$dur) '' 'Lease molto brevi possono causare interruzioni: controllare il server DHCP' }
        }
    } catch { Write-Verbose 'lease non disponibili' }
}

# ================================================================== PROXY E VPN ===================================
Invoke-Section 'Proxy' {
    $cat = 'Proxy'
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $en = Get-RegValue $k 'ProxyEnable'; $srv = Get-RegValue $k 'ProxyServer'; $ovr = Get-RegValue $k 'ProxyOverride'; $pac = Get-RegValue $k 'AutoConfigURL'
    $conn = Get-RegValue "$k\Connections" 'DefaultConnectionSettings'
    $autodetect = ($conn -and $conn.Length -gt 8 -and ($conn[8] -band 8))
    $script:Fix.ProxyHost = $false
    if ($en -eq 1 -and $srv) {
        if ($srv -match '(^|=)(127\.|localhost|\[?::1)') {
            Add-R $cat 'Proxy di sistema (utente)' 'CRIT' "il traffico passa da un proxy locale: $srv" "Eccezioni: $ovr" 'Tipico di adware o programmi che intercettano il traffico; se non lo riconoscete: -Ripara -Applica'
            $script:Fix.ProxyHost = $true
        } else { Add-R $cat 'Proxy di sistema (utente)' 'WARN' "proxy attivo: $srv" "Eccezioni: $ovr" 'Va bene solo se e'' il proxy aziendale; altrimenti disattivarlo da Impostazioni > Rete > Proxy' }
    } else { Add-R $cat 'Proxy di sistema (utente)' 'OK' 'nessun proxy manuale' }
    if ($pac) {
        $pacTxt = ''
        try {
            if ($pac -match '^https?://') { $pacTxt = (Invoke-WebRequest -Uri $pac -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop).Content }
            elseif ($pac -match '^file://') { $pacTxt = Get-Content -LiteralPath (([uri]$pac).LocalPath) -Raw -ErrorAction Stop }
        } catch { $pacTxt = "(non scaricabile: $($_.Exception.Message))" }
        $sus = ($pac -match '^file://' -or $pac -match '(127\.|localhost)' -or $pacTxt -match 'PROXY\s+(127\.|localhost)')
        if ($sus) { $script:Fix.ProxyHost = $true }
        $st = 'WARN'; if ($sus) { $st = 'CRIT' }
        $prev = (($pacTxt -split "`n") | Select-Object -First 15) -join "`n"
        Add-R $cat 'Script di configurazione (PAC)' $st "il browser decide il proxy con lo script $pac" $prev 'Se non e'' aziendale e'' un dirottamento: rimuoverlo con -Ripara -Applica'
    }
    if ($autodetect) {
        $w = Resolve-V4 'wpad' 2000
        if ($w) { Add-R $cat 'Rilevamento automatico (WPAD)' 'WARN' "attivo e il nome 'wpad' risponde ($w): qualcuno in rete distribuisce una configurazione proxy" '' 'Se non e'' voluto, disattivare "Rileva automaticamente impostazioni" (Impostazioni > Rete > Proxy)' }
        else { Add-R $cat 'Rilevamento automatico (WPAD)' 'INFO' "attivo, nessun server WPAD trovato (puo' rallentare l'apertura delle prime pagine)" }
    }
    foreach ($pk in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings', 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings') {
        if (Test-Path -LiteralPath $pk) {
            $p = Get-ItemProperty -LiteralPath $pk -ErrorAction SilentlyContinue
            $vals = ($p.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { "$($_.Name) = $($_.Value)" }) -join "`n"
            if ($vals) { Add-R $cat 'Criteri proxy (Group Policy)' 'INFO' "impostazioni imposte da criterio in $pk" $vals }
        }
    }
    $wh = Get-WinHttpProxy
    $script:Fix.WinHttp = $false
    if ($wh) {
        if ($wh -match '(127\.|localhost)') { Add-R $cat 'Proxy WinHTTP (servizi e Windows Update)' 'CRIT' "proxy locale: $wh" '' 'netsh winhttp reset proxy (incluso in -Ripara)'; $script:Fix.WinHttp = $true }
        else { Add-R $cat 'Proxy WinHTTP (servizi e Windows Update)' 'WARN' "proxy impostato: $wh" '' 'Se non e'' aziendale: netsh winhttp reset proxy' }
    } else { Add-R $cat 'Proxy WinHTTP (servizi e Windows Update)' 'OK' 'accesso diretto' }
    $envp = @()
    foreach ($scope in 'User', 'Machine') { foreach ($n in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY') { $v = [Environment]::GetEnvironmentVariable($n, $scope); if ($v) { $envp += "$scope $n=$v" } } }
    if ($envp.Count) { Add-R $cat 'Variabili d''ambiente proxy' 'WARN' 'alcuni programmi usano questo proxy' ($envp -join "`n") 'Rimuoverle da Sistema > Variabili d''ambiente se non volute' }
    # criteri dei browser: proxy, DNS, estensioni imposte (tipico dei dirottatori)
    $bp = @()
    foreach ($b in @(
            @{ n = 'Chrome'; k = 'SOFTWARE\Policies\Google\Chrome' }, @{ n = 'Edge'; k = 'SOFTWARE\Policies\Microsoft\Edge' },
            @{ n = 'Brave'; k = 'SOFTWARE\Policies\BraveSoftware\Brave' })) {
        foreach ($hive in 'HKLM:', 'HKCU:') {
            $kk = "$hive\$($b.k)"
            if (-not (Test-Path -LiteralPath $kk)) { continue }
            $p = Get-ItemProperty -LiteralPath $kk -ErrorAction SilentlyContinue
            foreach ($n in 'ProxyMode', 'ProxyServer', 'ProxyPacUrl', 'ProxySettings', 'DnsOverHttpsMode', 'DnsOverHttpsTemplates', 'HomepageLocation', 'DefaultSearchProviderSearchURL', 'NewTabPageLocation') {
                if ($null -ne $p.$n) { $bp += "$($b.n) $hive $n = $($p.$n)" }
            }
            $f = "$kk\ExtensionInstallForcelist"
            if (Test-Path -LiteralPath $f) {
                (Get-ItemProperty -LiteralPath $f).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $bp += "$($b.n) $hive estensione imposta: $($_.Value)" }
            }
        }
    }
    $ffp = Join-Path $env:ProgramFiles 'Mozilla Firefox\distribution\policies.json'
    if (Test-Path -LiteralPath $ffp) { $bp += "Firefox policies.json presente: $ffp" }
    if ($bp.Count) {
        $st = 'WARN'; if ($script:Dominio) { $st = 'INFO' }
        Add-R $cat 'Criteri dei browser' $st 'proxy, ricerca, pagina iniziale o estensioni imposti da criterio' ($bp -join "`n") 'Su un PC non aziendale sono tipici dei dirottatori del browser: AdwCleaner li rimuove'
    } else { Add-R $cat 'Criteri dei browser' 'OK' 'nessun criterio su proxy, ricerca o estensioni' }
}

# ================================================================== REGISTRO / DIROTTAMENTI =======================
Invoke-Section 'Registro e dirottamenti' {
    $cat = 'Registro e dirottamenti'
    $tcp = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'
    $dbp = [string](Get-RegValue $tcp 'DataBasePath')
    $script:Fix.DbPath = $false
    if ($dbp -and ([Environment]::ExpandEnvironmentVariables($dbp).TrimEnd('\') -ne (Join-Path $env:SystemRoot 'System32\drivers\etc'))) {
        Add-R $cat 'Percorso del file hosts' 'CRIT' "Windows legge il file hosts da una cartella non standard: $dbp" '' 'Ripristinare %SystemRoot%\System32\drivers\etc con -Ripara -Applica'
        $script:Fix.DbPath = $true
    } else { Add-R $cat 'Percorso del file hosts' 'OK' 'standard' }

    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $script:Fix.HostsLines = @()
    if (Test-Path -LiteralPath $hostsPath) {
        $lines = @(Get-Content -LiteralPath $hostsPath -ErrorAction SilentlyContinue)
        $ent = @(); $crit = @(); $warn = @(); $info = @()
        $big = 'google|gstatic|youtube|microsoft|windowsupdate|live\.com|office|outlook|bing|msn|facebook|instagram|whatsapp|amazon|apple|icloud|paypal|bank|banca|intesa|unicredit|poste|fineco|bper|bnl|mediolanum|ing\.|avast|avg|kaspersky|eset|norton|symantec|mcafee|bitdefender|malwarebytes|sophos|trendmicro|virustotal|wikipedia|cloudflare|akamai|github|adobe'
        foreach ($l in $lines) {
            $t = ($l -replace '#.*$', '').Trim()
            if (-not $t) { continue }
            $f = $t -split '\s+'
            if ($f.Count -lt 2) { continue }
            $ip = $f[0]
            foreach ($d in $f[1..($f.Count - 1)]) {
                if ($d -match '^(localhost|localhost\.localdomain|ip6-localhost|ip6-loopback)$') { continue }
                $ent += "$ip $d"
                if (Test-Loopback $ip) { if ($d -match $big) { $warn += "$ip $d  (bloccato)" } }
                elseif (Test-PrivateIP $ip) { $info += "$ip $d" }
                elseif ($d -match $big) { $crit += "$ip $d  (DIROTTATO)" ; $script:Fix.HostsLines += $l }
                else { $warn += "$ip $d  (indirizzo pubblico forzato)" }
            }
        }
        if ($crit.Count) { Add-R $cat 'File hosts' 'CRIT' "$($crit.Count) siti noti mandati verso indirizzi diversi da quelli reali" ($crit -join "`n") 'Rimuovere le righe con -Ripara -Applica (viene fatto un backup)' }
        elseif ($warn.Count) { Add-R $cat 'File hosts' 'WARN' "$($ent.Count) voci, $($warn.Count) da verificare" ($warn -join "`n") 'Se non le avete inserite voi, cancellarle dal file hosts' }
        elseif ($ent.Count -gt 500) { Add-R $cat 'File hosts' 'INFO' "$($ent.Count) voci: sembra una lista di blocco pubblicita' (puo' rallentare la risoluzione dei nomi)" }
        elseif ($ent.Count) { Add-R $cat 'File hosts' 'INFO' "$($ent.Count) voci locali" ($info -join "`n") }
        else { Add-R $cat 'File hosts' 'OK' 'pulito (solo commenti)' }
    } else { Add-R $cat 'File hosts' 'INFO' 'file hosts assente (non e'' un problema)' }

    # DNS statici: DNSChanger e simili
    $known = '^(1\.1\.1\.[13]|1\.0\.0\.[13]|8\.8\.8\.8|8\.8\.4\.4|9\.9\.9\.(9|10|11)|149\.112\.112\.(112|10|11)|208\.67\.22[02]\.(220|222|123)|94\.140\.1[45]\.(14|15|140|141)|76\.76\.(2|10)\.\d+|185\.228\.16[89]\.\d+|156\.154\.7[01]\.\d+|64\.6\.6[45]\.6|84\.200\.(69|70)\.80|8\.26\.56\.26|8\.20\.247\.20|45\.90\.(28|30)\.\d+|194\.242\.2\.\d+)$'
    $static = @()
    $script:Fix.DnsIf = @()
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces' -ErrorAction SilentlyContinue | ForEach-Object {
        $ns = [string](Get-RegValue $_.PSPath 'NameServer')
        if ($ns) { foreach ($s in ($ns -split '[ ,]+' | Where-Object { $_ })) { $static += [pscustomobject]@{ guid = $_.PSChildName; dns = $s } } }
    }
    $gns = [string](Get-RegValue $tcp 'NameServer')
    if ($gns) { foreach ($s in ($gns -split '[ ,]+' | Where-Object { $_ })) { $static += [pscustomobject]@{ guid = 'globale'; dns = $s } } }
    if ($static.Count) {
        $unk = @($static | Where-Object { -not (Test-PrivateIP $_.dns) -and $_.dns -notmatch $known })
        $d = ($static | ForEach-Object { "$($_.dns)  ($($_.guid))" }) -join "`n"
        if ($unk.Count) {
            Add-R $cat 'DNS impostati a mano' 'CRIT' "server DNS pubblici sconosciuti: $(($unk | ForEach-Object { $_.dns } | Select-Object -Unique) -join ', ')" $d 'Se non li avete scelti voi e'' un dirottamento DNS: -Ripara -Applica li rimette automatici (DHCP)'
            $script:Fix.DnsIf = @($unk | ForEach-Object { $_.guid } | Select-Object -Unique)
        } else { Add-R $cat 'DNS impostati a mano' 'INFO' 'DNS statici, tutti locali o pubblici noti' $d }
    } else { Add-R $cat 'DNS impostati a mano' 'OK' 'nessuno: DNS dal DHCP' }

    # Winsock: LSP e name-space provider fuori da Windows
    $bad = @()
    foreach ($ck in 'Catalog_Entries', 'Catalog_Entries64') {
        $base = "HKLM:\SYSTEM\CurrentControlSet\Services\WinSock2\Parameters\Protocol_Catalog9\$ck"
        Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue | ForEach-Object {
            $b = Get-RegValue $_.PSPath 'PackedCatalogItem'
            if ($b) {
                $n = [Array]::IndexOf($b, [byte]0); if ($n -lt 0) { $n = [math]::Min(260, $b.Length) }
                $path = [Text.Encoding]::Default.GetString($b, 0, $n)
                $exp = [Environment]::ExpandEnvironmentVariables($path)
                if ($exp -notmatch '(?i)\\(system32|syswow64)\\[^\\]+\.dll$') { $bad += "LSP: $path" }
            }
        }
        $nsb = "HKLM:\SYSTEM\CurrentControlSet\Services\WinSock2\Parameters\NameSpace_Catalog5\$ck"
        Get-ChildItem -LiteralPath $nsb -ErrorAction SilentlyContinue | ForEach-Object {
            $p = [string](Get-RegValue $_.PSPath 'LibraryPath'); $dn = [string](Get-RegValue $_.PSPath 'DisplayString')
            if ($p -and [Environment]::ExpandEnvironmentVariables($p) -notmatch '(?i)\\(system32|syswow64)\\[^\\]+\.dll$') { $bad += "NSP: $p  $dn" }
        }
    }
    $bad = @($bad | Select-Object -Unique)
    $script:Fix.Winsock = ($bad.Count -gt 0)
    if ($bad.Count) { Add-R $cat 'Catalogo Winsock' 'WARN' "$($bad.Count) componenti non di Windows agganciati allo stack di rete" ($bad -join "`n") 'Possono essere antivirus/VPN legittimi o malware. Se non li riconoscete: -Ripara -ResetStack -Applica (poi riavvio)' }
    else { Add-R $cat 'Catalogo Winsock' 'OK' 'solo componenti di Windows' }

    $pr = Get-Item -LiteralPath "$tcp\PersistentRoutes" -ErrorAction SilentlyContinue
    if ($pr -and $pr.ValueCount) { Add-R $cat 'Route persistenti' 'WARN' "$($pr.ValueCount) route aggiunte in modo permanente" (($pr.GetValueNames()) -join "`n") 'Formato: rete,maschera,gateway,metrica. Se non volute: route delete <rete>' }
    else { Add-R $cat 'Route persistenti' 'OK' 'nessuna' }

    try {
        $nrpt = @(Get-DnsClientNrptPolicy -ErrorAction Stop)
        if ($nrpt.Count) { Add-R $cat 'Regole DNS (NRPT)' 'INFO' "$($nrpt.Count) regole: alcuni domini usano DNS diversi (normale con VPN aziendali)" (($nrpt | ForEach-Object { "$($_.Namespace) -> $($_.NameServers -join ',')" }) -join "`n") }
    } catch { Write-Verbose 'NRPT non disponibile' }

    $wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $sh = [string](Get-RegValue $wl 'Shell'); $ui = [string](Get-RegValue $wl 'Userinit')
    $wlBad = @()
    if ($sh -and $sh.Trim() -notmatch '^(explorer\.exe)$') { $wlBad += "Shell = $sh" }
    if ($ui -and $ui.Trim().TrimEnd(',') -notmatch '(?i)^[a-z]:\\windows\\system32\\userinit\.exe$') { $wlBad += "Userinit = $ui" }
    $ai = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows'
    if ((Get-RegValue $ai 'LoadAppInit_DLLs') -eq 1 -and [string](Get-RegValue $ai 'AppInit_DLLs')) { $wlBad += "AppInit_DLLs = $(Get-RegValue $ai 'AppInit_DLLs')" }
    if ($wlBad.Count) { Add-R $cat 'Avvio di Windows (Winlogon)' 'CRIT' 'programmi agganciati all''accesso di Windows' ($wlBad -join "`n") 'Tipico di malware: scansione con Malwarebytes / Microsoft Defender offline' }
    else { Add-R $cat 'Avvio di Windows (Winlogon)' 'OK' 'Shell e Userinit standard' }

    # esecuzione automatica: Run/RunOnce e cartelle Esecuzione automatica
    $rx = '(?i)(powershell[^|]*(-enc|-e\s|hidden|bypass|downloadstring|iex|invoke-webrequest)|mshta|wscript|cscript|\.vbs\b|\.js\b|\.hta\b|rundll32[^|]*(http|javascript)|regsvr32[^|]*/i:|netsh[^|]*(proxy|winsock|interface)|route\s+(add|-p)|\\AppData\\Local\\Temp\\|\\Users\\Public\\|bitsadmin|certutil[^|]*-urlcache)'
    $runs = @(); $susp = @()
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce') {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        (Get-ItemProperty -LiteralPath $k).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
            $e = "$($_.Name): $($_.Value)"; $runs += $e; if ([string]$_.Value -match $rx) { $susp += $e }
        }
    }
    foreach ($dir in ([Environment]::GetFolderPath('Startup')), ([Environment]::GetFolderPath('CommonStartup'))) {
        if ($dir -and (Test-Path -LiteralPath $dir)) { Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object { $e = "Esecuzione automatica: $($_.FullName)"; $runs += $e; if ($_.Extension -match '(?i)\.(vbs|js|hta|bat|cmd|ps1)$') { $susp += $e } } }
    }
    $script:Dati.avvio_automatico = $runs
    if ($susp.Count) { Add-R $cat 'Programmi all''avvio' 'CRIT' "$($susp.Count) voci con comandi sospetti (script nascosti, download, modifica rete)" ($susp -join "`n") 'Verificare e rimuovere con Autoruns (Microsoft Sysinternals) o Gestione attivita'' > Avvio' }
    else { Add-R $cat 'Programmi all''avvio' 'INFO' "$($runs.Count) programmi partono all'accesso: sono i primi sospettati se la rete peggiora qualche minuto dopo l'avvio" ($runs -join "`n") }

    try {
        $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' })
        $tsus = @(); $tall = @()
        foreach ($t in $tasks) {
            foreach ($a in @($t.Actions)) {
                if (-not $a.Execute) { continue }
                $line = "$($t.TaskPath)$($t.TaskName): $($a.Execute) $($a.Arguments)"
                $tall += $line; if ($line -match $rx) { $tsus += $line }
            }
        }
        if ($tsus.Count) { Add-R $cat 'Operazioni pianificate' 'CRIT' "$($tsus.Count) operazioni con comandi sospetti" ($tsus -join "`n") 'Controllarle in Utilita'' di pianificazione e disabilitare quelle sconosciute' }
        else { Add-R $cat 'Operazioni pianificate' 'INFO' "$($tall.Count) operazioni non Microsoft attive, nessuna con comandi sospetti" ($tall -join "`n") }
    } catch { Write-Verbose 'operazioni pianificate non leggibili' }

    # certificati radice usati per intercettare HTTPS
    $mitm = @()
    foreach ($store in 'Cert:\LocalMachine\Root', 'Cert:\CurrentUser\Root') {
        Get-ChildItem -Path $store -ErrorAction SilentlyContinue | ForEach-Object {
            $s = "$($_.Subject) $($_.Issuer)"
            if ($s -match '(?i)Superfish|eDellRoot|Komodia|PrivDog|DSDTestProvider') { $mitm += "CRIT|$store $($_.Subject)" }
            elseif ($s -match '(?i)Fiddler|Charles Proxy|mitmproxy|PortSwigger|Burp|HTTP Toolkit|Proxyman') { $mitm += "WARN|$store $($_.Subject)" }
            elseif ($s -match '(?i)Avast|AVG|Kaspersky|ESET|Bitdefender|Norton|Sophos|Fortinet|FortiGate|Zscaler|Netskope|Umbrella|Palo Alto|Forcepoint|Check Point|WatchGuard|SonicWall|Cyberoam|Barracuda') { $mitm += "INFO|$store $($_.Subject)" }
        }
    }
    if ($mitm | Where-Object { $_ -like 'CRIT|*' }) { Add-R $cat 'Certificati radice' 'CRIT' 'certificati noti per intercettare il traffico HTTPS (adware)' (($mitm | ForEach-Object { $_.Substring(5) }) -join "`n") 'Rimuoverli da certlm.msc / certmgr.msc e disinstallare il programma che li ha messi' }
    elseif ($mitm | Where-Object { $_ -like 'WARN|*' }) { Add-R $cat 'Certificati radice' 'WARN' 'certificati di programmi di analisi del traffico (Fiddler, Burp...)' (($mitm | ForEach-Object { $_.Substring(5) }) -join "`n") 'Se non li usate, rimuoverli: possono leggere il traffico HTTPS' }
    elseif ($mitm.Count) { Add-R $cat 'Certificati radice' 'INFO' 'antivirus o firewall aziendale ispezionano il traffico HTTPS' (($mitm | ForEach-Object { $_.Substring(5) }) -join "`n") }
    else { Add-R $cat 'Certificati radice' 'OK' 'nessun certificato di intercettazione conosciuto' }

    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled })
        if ($fw.Count) { Add-R $cat 'Firewall di Windows' 'WARN' "disattivato per i profili: $(($fw | ForEach-Object { $_.Name }) -join ', ')" '' 'Riattivarlo, salvo che ci sia un altro firewall' }
        else { Add-R $cat 'Firewall di Windows' 'OK' 'attivo su tutti i profili' }
    } catch { Write-Verbose 'firewall non leggibile' }
}

# ================================================================== FILTRI DI RETE E SERVIZI ======================
$NetSvcRx = '(?i)proxy|vpn|tunnel|filter|redirect|inspect|netfilter|windivert|wfp|ndis|adguard|webcompanion|safe ?search|browser ?protect|shield|surf'
Invoke-Section 'Servizi e filtri di rete' {
    $cat = 'Servizi e filtri di rete'
    $svc = @(Get-CimInstance Win32_Service -ErrorAction Stop)
    $script:Svc = $svc
    $byName = @{}; foreach ($s in $svc) { $byName[$s.Name] = $s }
    $hasWifi = [bool](Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.PhysicalMediaType -match '802\.11' -or $_.InterfaceDescription -match '(?i)wi-?fi|wireless|802\.11' })
    $ess = [ordered]@{
        'Dhcp' = 'Client DHCP'; 'Dnscache' = 'Client DNS'; 'NlaSvc' = 'Riconoscimento posizione rete'; 'nsi' = 'Interfaccia archivio di rete'
        'LanmanWorkstation' = 'Workstation'; 'BFE' = 'Base Filtering Engine'; 'mpssvc' = 'Windows Defender Firewall'; 'Wcmsvc' = 'Gestione connessioni Windows'
        'netprofm' = 'Servizio elenco reti'; 'WinHttpAutoProxySvc' = 'Rilevamento automatico proxy WinHTTP'
    }
    if ($hasWifi) { $ess['WlanSvc'] = 'Configurazione automatica WLAN' }
    $bad = @(); $ok = 0
    foreach ($n in $ess.Keys) {
        $s = $byName[$n]
        if (-not $s) { continue }
        if ($s.StartMode -eq 'Disabled') { $bad += "CRIT|$($ess[$n]) ($n) e' DISATTIVATO" }
        elseif ($s.State -ne 'Running' -and $n -notin 'WinHttpAutoProxySvc', 'netprofm') { $bad += "WARN|$($ess[$n]) ($n) e' fermo (avvio: $($s.StartMode))" }
        else { $ok++ }
    }
    if ($bad | Where-Object { $_ -like 'CRIT|*' }) { Add-R $cat 'Servizi essenziali di rete' 'CRIT' 'servizi necessari alla rete disattivati' (($bad | ForEach-Object { $_.Substring(5) }) -join "`n") 'Riportarli ad Automatico da services.msc (qualche "ottimizzatore" li disattiva per errore)' }
    elseif ($bad.Count) { Add-R $cat 'Servizi essenziali di rete' 'WARN' 'servizi di rete fermi' (($bad | ForEach-Object { $_.Substring(5) }) -join "`n") 'Avviarli da services.msc o riavviare il PC' }
    else { Add-R $cat 'Servizi essenziali di rete' 'OK' "$ok servizi essenziali attivi" }

    # servizi di terzi in esecuzione: firma e nomi legati a proxy/VPN/filtri
    $third = @(); $uns = @(); $netl = @()
    foreach ($s in ($svc | Where-Object { $_.State -eq 'Running' -and $_.PathName })) {
        $pn = [string]$s.PathName
        if ($pn -match '^"([^"]+)"') { $exe = $Matches[1] } elseif ($pn -match '^(.+?\.exe)') { $exe = $Matches[1] } else { $exe = $pn }
        $exe = [Environment]::ExpandEnvironmentVariables($exe)
        if ($exe -match '(?i)^([a-z]:\\windows\\|\\systemroot\\|system32\\)') { continue }
        $comp = ''
        try { $comp = (Get-Item -LiteralPath $exe -ErrorAction Stop).VersionInfo.CompanyName } catch { $comp = '' }
        if ($comp -match '^Microsoft') { continue }
        $sig = 'n/d'
        try { $sig = [string](Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction Stop).Status } catch { $sig = 'n/d' }
        $line = "$($s.Name) [$($s.StartMode)] $comp - $exe"
        $third += $line
        if ($sig -ne 'Valid' -and $sig -ne 'n/d') { $uns += "$line  (firma: $sig)" }
        if ("$($s.Name) $($s.DisplayName) $exe" -match $NetSvcRx) { $netl += $line }
    }
    $script:Dati.servizi_terzi = $third
    if ($uns.Count) { Add-R $cat 'Servizi senza firma valida' 'WARN' "$($uns.Count) servizi di terzi in esecuzione senza firma digitale valida" ($uns -join "`n") 'Verificare che siano programmi conosciuti; in caso di dubbio caricare il file su virustotal.com' }
    if ($netl.Count) { Add-R $cat 'Servizi che toccano la rete' 'INFO' 'servizi di terzi legati a proxy, VPN o filtri del traffico: candidati principali se la rete peggiora dopo l''avvio' ($netl -join "`n") 'Provare a fermarli uno alla volta (services.msc) e ripetere il test con -Monitora' }
    Add-R $cat 'Servizi di terzi in esecuzione' 'INFO' "$($third.Count) servizi non Microsoft" ($third -join "`n")

    $drv = @(Get-CimInstance Win32_SystemDriver -Filter "State='Running'" -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)^(netfilter\d*|nfwfp|windivert\d*|ndisrd|adgnetworkwfpdrv|adgnetworktdidrv)$' -or $_.DisplayName -match '(?i)NetFilter|WinDivert' })
    if ($drv.Count) { Add-R $cat 'Driver di intercettazione' 'WARN' 'driver che possono deviare o filtrare il traffico' (($drv | ForEach-Object { "$($_.Name) - $($_.DisplayName) - $($_.PathName)" }) -join "`n") 'NetFilter SDK e WinDivert sono usati da alcuni programmi legittimi ma anche da adware: verificare a quale programma appartengono' }
    try {
        $bind = @(Get-NetAdapterBinding -ErrorAction Stop | Where-Object { $_.Enabled -and $_.ComponentID -notmatch '^(ms_|vms_pp|netvsc_)' -and $_.DisplayName -notmatch '^Microsoft' })
        if ($bind.Count) { Add-R $cat 'Componenti aggiunti alle schede' 'INFO' 'filtri di terzi collegati alle schede di rete' (($bind | ForEach-Object { "$($_.Name): $($_.DisplayName) ($($_.ComponentID))" } | Select-Object -Unique) -join "`n") 'Se uno non e'' riconosciuto, disattivarlo nelle Proprieta'' della scheda e riprovare' }
        else { Add-R $cat 'Componenti aggiunti alle schede' 'OK' 'solo componenti Microsoft' }
    } catch { Write-Verbose 'binding non leggibili' }
}

# ================================================================== DNS ===========================================
Invoke-Section 'DNS' {
    $cat = 'DNS'
    $hasRDN = [bool](Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)
    if (-not $hasRDN) { Add-R $cat 'Risoluzione nomi' 'NA' 'Resolve-DnsName non disponibile su questo Windows'; return }
    $rows = @()
    $pubOk = $true
    foreach ($s in $Siti) {
        $sys = @(); $pub = @(); $msSys = -1; $msPub = -1; $err = ''
        try { $sw = [Diagnostics.Stopwatch]::StartNew(); $sys = @(Resolve-DnsName -Name $s -Type A -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop | Where-Object { $_.IP4Address } | ForEach-Object { $_.IP4Address }); $msSys = [int]$sw.ElapsedMilliseconds } catch { $err = $_.Exception.Message }
        if ($pubOk) {
            try { $sw = [Diagnostics.Stopwatch]::StartNew(); $pub = @(Resolve-DnsName -Name $s -Type A -DnsOnly -NoHostsFile -QuickTimeout -Server 1.1.1.1 -ErrorAction Stop | Where-Object { $_.IP4Address } | ForEach-Object { $_.IP4Address }); $msPub = [int]$sw.ElapsedMilliseconds } catch { $pubOk = $false }
        }
        $rows += [pscustomobject]@{ sito = $s; sistema = ($sys -join ' '); ms = $msSys; pubblico = ($pub -join ' '); ms_pub = $msPub; errore = $err }
        if (-not $sys.Count) { Add-R $cat "Risoluzione $s" 'CRIT' "il DNS del PC non risolve il nome ($err)" '' 'Provare un altro DNS (es. 1.1.1.1) o -Ripara'; continue }
        $priv = @($sys | Where-Object { Test-PrivateIP $_ })
        if ($priv.Count -and $pub.Count -and -not @($pub | Where-Object { Test-PrivateIP $_ }).Count) {
            Add-R $cat "Risoluzione $s" 'CRIT' "il DNS del PC risponde con un indirizzo locale ($($priv -join ', ')), quello pubblico con $($pub -join ', ')" '' 'DNS che blocca o dirotta il sito: controllare router, filtro DNS o malware'
        } elseif ($msSys -gt 800) { Add-R $cat "Risoluzione $s" 'WARN' "lenta: $msSys ms ($($sys -join ', '))" '' 'DNS lento: valutare un DNS piu'' veloce o verificare il router' }
        else { Add-R $cat "Risoluzione $s" 'OK' "$msSys ms -> $($sys -join ', ')" }
    }
    $script:Dati.dns = $rows
    if (-not $pubOk) { Add-R $cat 'DNS pubblico 1.1.1.1' 'INFO' 'non raggiungibile direttamente (porta 53 filtrata): confronto non possibile. Normale in reti aziendali' }
    # NXDOMAIN: un nome inesistente non deve avere un indirizzo
    $fake = 'vmnc-' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.com'
    try {
        $r = @(Resolve-DnsName -Name $fake -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.IP4Address })
        if ($r.Count) { Add-R $cat 'Nomi inesistenti' 'WARN' "il DNS risponde anche per siti che non esistono ($fake -> $($r[0].IP4Address))" '' 'DNS del provider o dirottato che manda gli errori a pagine pubblicitarie: cambiare DNS' }
        else { Add-R $cat 'Nomi inesistenti' 'OK' 'gestiti correttamente' }
    } catch { Add-R $cat 'Nomi inesistenti' 'OK' 'gestiti correttamente (NXDOMAIN)' }
    try {
        $doh = @(Get-DnsClientDohServerAddress -ErrorAction Stop)
        if ($doh.Count) { Add-R $cat 'DNS cifrato (DoH)' 'INFO' "$($doh.Count) server DoH configurati in Windows" }
    } catch { Write-Verbose 'DoH non disponibile' }
    $cache = @(Get-DnsClientCache -ErrorAction SilentlyContinue)
    $cbad = @($cache | Where-Object { $_.Entry -match '(google|microsoft|bing|facebook|amazon|wikipedia|paypal|apple)\.' -and $_.Data -and (Test-Loopback $_.Data) })
    if ($cbad.Count) { Add-R $cat 'Cache DNS' 'WARN' 'la cache contiene siti noti puntati a indirizzi locali' (($cbad | ForEach-Object { "$($_.Entry) -> $($_.Data)" } | Select-Object -Unique -First 20) -join "`n") 'ipconfig /flushdns (incluso in -Ripara)' }
}

# ================================================================== CONNETTIVITA' ==================================
Invoke-Section 'Connettivita' {
    $cat = "Connettivita'"
    $gw0 = $script:Gateways | Where-Object { -not $_.vpn } | Select-Object -First 1
    if (-not $gw0) { $gw0 = $script:Gateways | Select-Object -First 1 }
    if ($gw0) {
        $p = Invoke-Ping $gw0.ip 10 1000
        $script:GwPing = $p
        if ($p.Ricevuti -eq 0) { Add-R $cat 'Gateway (router)' 'WARN' "$($gw0.ip) non risponde al ping (alcuni router lo bloccano)" }
        elseif ($p.Perdita -gt 0) { Add-R $cat 'Gateway (router)' 'CRIT' "$($gw0.ip): $($p.Perdita)% pacchetti persi, media $($p.Media) ms" '' 'Persi gia'' verso il router: cavo, Wi-Fi debole o scheda di rete. Il problema e'' in casa/ufficio, non su Internet' }
        elseif ($p.Media -gt 30) { Add-R $cat 'Gateway (router)' 'WARN' "$($gw0.ip): media $($p.Media) ms, max $($p.Max) ms" '' 'Latenza alta verso il router: Wi-Fi disturbato o rete locale congestionata' }
        else { Add-R $cat 'Gateway (router)' 'OK' "$($gw0.ip): 0% persi, media $($p.Media) ms" }
    }
    $icmp = $false
    foreach ($t in '1.1.1.1', '8.8.8.8') {
        $p = Invoke-Ping $t 6 1500
        if ($p.Ricevuti -gt 0) { $icmp = $true }
        if ($p.Ricevuti -eq 0) { Add-R $cat "Ping $t" 'INFO' 'nessuna risposta (ICMP filtrato o rete assente)' }
        elseif ($p.Perdita -ge 20) { Add-R $cat "Ping $t" 'WARN' "$($p.Perdita)% persi, media $($p.Media) ms" }
        else { Add-R $cat "Ping $t" 'OK' "$($p.Perdita)% persi, media $($p.Media) ms" }
    }
    $script:Icmp = $icmp

    # siti: DNS, TCP, TLS, HTTP (diretti) + emittente certificato
    $known = '(?i)O=(DigiCert|GlobalSign|Let''s Encrypt|Internet Security Research|Google Trust Services|Microsoft|Sectigo|COMODO|Amazon|Entrust|GeoTrust|Thawte|RapidSSL|Cloudflare|Certum|Unizeto|Buypass|Actalis|GoDaddy|Starfield|IdenTrust|QuoVadis|SSL Corporation|USERTrust|The USERTRUST|Gandi|HARICA|Hellenic|Deutsche Telekom|T-Systems|ZeroSSL|TrustAsia|Apple|VeriSign|Symantec|SwissSign|Network Solutions|Encryption Everywhere|Baltimore|Trustwave|Certainly|Telia|Izenpe|Firmaprofesional|Namirial|InfoCert|Aruba|Telecom Italia|Asseco|GEANT|TERENA|SECOM|Cybertrust|Verizon|WoSign|Wikimedia)'
    $rows = @()
    foreach ($s in $Siti) {
        $r = Test-Site $s
        $rows += $r
        $tm = "DNS $($r.dns_ms) ms, TCP $($r.tcp_ms) ms, TLS $($r.tls_ms) ms, HTTP $($r.http_ms) ms"
        $det = "IP $($r.ip)`nCertificato emesso da: $($r.emittente)`nRisposta: $($r.http)"
        if ($r.errore) {
            $act = 'Se il TCP riesce ma il TLS no: filtro HTTPS, antivirus o MTU. Se fallisce il TCP: firewall o instradamento'
            Add-R $cat "Sito $s" 'CRIT' "$($r.errore) ($tm)" $det $act
        } elseif ($r.cert_errori) {
            Add-R $cat "Sito $s" 'CRIT' "certificato non valido ($($r.cert_errori)): la connessione HTTPS e' intercettata" $det 'Qualcosa tra PC e sito (proxy, antivirus, malware) sostituisce il certificato'
        } elseif ($r.emittente -and $r.emittente -notmatch $known) {
            Add-R $cat "Sito $s" 'WARN' "certificato emesso da un'autorita' insolita: $($r.emittente)" $det 'Tipico di antivirus con scansione HTTPS, proxy aziendali o programmi che intercettano il traffico'
        } elseif (($r.tcp_ms + $r.tls_ms + $r.http_ms) -gt 3000) {
            Add-R $cat "Sito $s" 'WARN' "lento: $tm" $det
        } else { Add-R $cat "Sito $s" 'OK' $tm $det }
    }
    $script:Dati.siti = $rows

    # tramite il proxy di sistema (come fa il browser)
    try {
        $req = [System.Net.WebRequest]::Create("https://$($Siti[0])/")
        $req.Method = 'HEAD'; $req.Timeout = 10000; $req.Proxy = [System.Net.WebRequest]::GetSystemWebProxy(); $req.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials
        $sw = [Diagnostics.Stopwatch]::StartNew(); $resp = $req.GetResponse(); $ms = $sw.ElapsedMilliseconds; $resp.Close()
        $via = $req.Proxy.GetProxy([uri]"https://$($Siti[0])/")
        $how = 'diretto'; if ($via.Host -ne $Siti[0]) { $how = "proxy $($via.Authority)" }
        Add-R $cat 'Come il browser (impostazioni di sistema)' 'OK' "$($Siti[0]) in $ms ms ($how)"
    } catch {
        $direct = $rows | Where-Object { $_.sito -eq $Siti[0] -and -not $_.errore }
        if ($direct) { Add-R $cat 'Come il browser (impostazioni di sistema)' 'CRIT' "diretto funziona, con le impostazioni di sistema no: $($_.Exception.GetBaseException().Message)" '' 'Il proxy configurato e'' guasto o non raggiungibile: vedere sezione Proxy' }
        else { Add-R $cat 'Come il browser (impostazioni di sistema)' 'WARN' "non riuscito: $($_.Exception.GetBaseException().Message)" }
    }

    # IPv6: presente ma non funzionante = attese lunghe su molti siti
    $v6 = @(Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.PrefixOrigin -ne 'WellKnown' -and $_.IPAddress -notmatch '^(fe80|::1|fd|fc)' -and $_.AddressState -eq 'Preferred' })
    if ($v6.Count) {
        $ok6 = $false
        try {
            $c = New-Object System.Net.Sockets.TcpClient([System.Net.Sockets.AddressFamily]::InterNetworkV6)
            $t = $c.ConnectAsync([System.Net.IPAddress]::Parse('2606:4700:4700::1111'), 443)
            $ok6 = ($t.Wait(4000) -and $c.Connected); $c.Close()
        } catch { $ok6 = $false }
        if ($ok6) { Add-R $cat 'IPv6' 'OK' "funzionante ($($v6[0].IPAddress))" }
        else { Add-R $cat 'IPv6' 'CRIT' "il PC ha un indirizzo IPv6 ($($v6[0].IPAddress)) ma Internet IPv6 non risponde" '' 'Causa tipica di siti che "girano" a lungo: sistemare IPv6 sul router o dare precedenza a IPv4 (DisabledComponents=0x20)' }
    } else { Add-R $cat 'IPv6' 'INFO' 'nessun indirizzo IPv6 pubblico: si usa solo IPv4' }

    # MTU: pacchetti grandi con "non frammentare"
    if ($icmp) {
        $mtu = 0
        foreach ($sz in 1472, 1464, 1452, 1440, 1420, 1400, 1372, 1300, 1200) {
            $p = Invoke-Ping '1.1.1.1' 2 1500 $sz -DF
            if ($p.Ricevuti -gt 0) { $mtu = $sz + 28; break }
        }
        if ($mtu -eq 0) { Add-R $cat 'MTU del percorso' 'WARN' 'i pacchetti grandi non passano (nemmeno 1228 byte)' '' 'Possibile "buco nero" MTU: pagine che si aprono a meta''. Verificare router/VPN o ridurre la MTU' }
        elseif ($mtu -lt 1500) { Add-R $cat 'MTU del percorso' 'INFO' "MTU massima $mtu byte (PPPoE, VPN o tunnel lungo il percorso)" }
        else { Add-R $cat 'MTU del percorso' 'OK' '1500 byte' }
        $script:Dati.mtu = $mtu
    }

    if ($NoIpPubblico) {
        $script:Dati.ip_pubblico = [ordered]@{ fonte = 'ipinfo.io'; disattivato = $true }
        Add-R $cat 'Uscita su Internet' 'INFO' 'contatto a ipinfo.io disattivato con -NoIpPubblico: IP pubblico non rilevato'
    } else {
        try {
            $ipi = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 8 -ErrorAction Stop
            $script:Dati.ip_pubblico = $ipi
            Add-R $cat 'Uscita su Internet' 'INFO' "$($ipi.ip) - $($ipi.org) - $($ipi.city) $($ipi.country) (fonte: ipinfo.io)" '' 'Per non contattare ipinfo.io usare -NoIpPubblico. Se il provider indicato non e'' il vostro, il traffico esce da una VPN o da un proxy'
        } catch { Add-R $cat 'Uscita su Internet' 'NA' 'IP pubblico non rilevato tramite ipinfo.io' '' 'Per saltare questa chiamata usare -NoIpPubblico' }
    }
}

# ================================================================== PERCORSO (TRACEROUTE) ==========================
if (-not $NoTraccia) {
    Invoke-Section 'Percorso dei pacchetti' {
        $cat = 'Percorso dei pacchetti'
        if (-not $script:Icmp) { Add-R $cat 'Traceroute' 'NA' 'ICMP bloccato su questa rete: percorso non tracciabile'; return }
        $targets = $Traccia; if (-not $targets.Count) { $targets = @('1.1.1.1', $Siti[0]) }
        $script:Dati.percorsi = @()
        foreach ($t in $targets) {
            Say "  tracciamento verso $t ..." 'DarkGray'
            $tr = Invoke-Trace $t
            if (-not $tr) { Add-R $cat "Percorso verso $t" 'WARN' 'nome non risolto'; continue }
            $script:Dati.percorsi += $tr
            $h = $tr.salti
            $issues = @(); $st = 'OK'
            $first = $h | Where-Object { $_.ip -ne '*' } | Select-Object -First 1
            $gws = @($script:Gateways | ForEach-Object { $_.ip })
            if ($first -and $gws.Count -and $first.salto -eq 1 -and $first.ip -notin $gws) {
                $issues += "il primo salto ($($first.ip)) non e' il gateway configurato ($($gws -join ', ')): il traffico passa da un altro apparato o da una VPN"; $st = 'WARN'
            }
            $seenPub = $false
            foreach ($x in $h) {
                if ($x.ip -eq '*') { continue }
                if (-not $x.privato) { $seenPub = $true }
                elseif ($seenPub -and $x.ip -match '^192\.168\.') { $issues += "salto $($x.salto): indirizzo di rete domestica $($x.ip) dopo salti pubblici: instradamento anomalo"; $st = 'WARN' }
                elseif ($seenPub -and $x.ip -notmatch '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.' -and -not ($issues -match 'interni del provider')) { $issues += "indirizzi privati dopo salti pubblici (es. $($x.ip)): di solito router interni del provider"; if ($st -eq 'OK') { $st = 'INFO' } }
            }
            $priv0 = @($h | Where-Object { $_.ip -ne '*' } | ForEach-Object { $_ } | Select-Object -First 4 | Where-Object { $_.privato -and $_.ip -notmatch '^100\.' })
            if ($priv0.Count -ge 3) { $issues += "$($priv0.Count) router privati prima di Internet (doppio NAT o rete annidata)" ; if ($st -eq 'OK') { $st = 'INFO' } }
            if (-not $tr.raggiunta) { $issues += "destinazione non raggiunta in $($h.Count) salti"; $st = 'WARN' }
            $dst = $h | Where-Object { $_.ip -eq $tr.ip } | Select-Object -Last 1
            if ($dst -and $dst.perdita -gt 0) { $issues += "$($dst.perdita)% di pacchetti persi fino alla destinazione"; if ($dst.perdita -ge 20) { $st = 'CRIT' } elseif ($st -ne 'CRIT') { $st = 'WARN' } }
            # salto in cui la latenza aumenta e resta alta fino alla fine
            $lat = @($h | Where-Object { $_.media -ge 0 })
            for ($i = 1; $i -lt $lat.Count; $i++) {
                $jump = $lat[$i].media - $lat[$i - 1].media
                $rest = @($lat[$i..($lat.Count - 1)] | Where-Object { $_.media -lt ($lat[$i - 1].media + $jump / 2) })
                if ($jump -ge 80 -and -not $rest.Count) { $issues += "la latenza sale di $jump ms al salto $($lat[$i].salto) ($($lat[$i].ip)) e resta alta: il rallentamento nasce li'"; if ($st -eq 'OK') { $st = 'WARN' }; break }
            }
            $tab = ($h | ForEach-Object {
                    $pl = if ($_.perdita -lt 0) { '  -' } else { "{0,3}%" -f $_.perdita }
                    $ms = if ($_.media -lt 0) { '   *' } else { "{0,4} ms" -f $_.media }
                    "{0,2}  {1,-15} {2} {3}  {4}" -f $_.salto, $_.ip, $ms, $pl, $_.nome
                }) -join "`n"
            $msg = if ($issues.Count) { $issues -join '; ' } else { "$($h.Count) salti, percorso pulito" }
            Add-R $cat "Percorso verso $t" $st $msg $tab 'La perdita solo sui salti intermedi e'' normale (i router danno poca priorita'' al ping): conta quella sulla destinazione'
            $sb = New-Object System.Text.StringBuilder
            [void]$sb.Append("<h2>Percorso verso $(HtmlEnc $t) ($(HtmlEnc $tr.ip))</h2><div class='tblwrap'><table><tr><th>#</th><th>Indirizzo</th><th>Nome</th><th>Media</th><th>Persi</th></tr>")
            foreach ($x in $h) {
                $cls = ''; if ($x.privato -and $x.salto -gt 1) { $cls = " class='chg'" }
                $m = if ($x.media -lt 0) { '*' } else { "$($x.media) ms" }; $pp = if ($x.perdita -lt 0) { '-' } else { "$($x.perdita)%" }
                [void]$sb.Append("<tr$cls><td>$($x.salto)</td><td class='mono'>$(HtmlEnc $x.ip)</td><td class='mono'>$(HtmlEnc $x.nome)</td><td>$m</td><td>$pp</td></tr>")
            }
            [void]$sb.Append('</table></div>')
            $script:Extra.Add($sb.ToString())
        }
    }
}

# ================================================================== CONNESSIONI E EVENTI ===========================
Invoke-Section 'Connessioni e porte' {
    $cat = 'Connessioni e porte'
    $conns = @(Get-NetTCPConnection -ErrorAction Stop)
    $start = 49152; $num = 16384
    try { $nums = [regex]::Matches((& netsh int ipv4 show dynamicport tcp | Out-String), '\d{3,}'); if ($nums.Count -ge 2) { $start = [int]$nums[0].Value; $num = [int]$nums[1].Value } } catch { Write-Verbose 'dynamicport' }
    $eph = @($conns | Where-Object { $_.LocalPort -ge $start -and $_.LocalPort -lt ($start + $num) -and $_.State -ne 'Listen' })
    $tw = @($conns | Where-Object { $_.State -eq 'TimeWait' }).Count
    $pct = [math]::Round(100 * $eph.Count / [math]::Max(1, $num))
    $top = $conns | Where-Object { $_.State -ne 'Listen' } | Group-Object OwningProcess | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object {
        $pn = try { (Get-Process -Id $_.Name -ErrorAction Stop).ProcessName } catch { "pid $($_.Name)" }
        "{0,6}  {1}" -f $_.Count, $pn
    }
    $det = "Porte dinamiche: $start-$($start + $num - 1) ($num)`nIn uso: $($eph.Count) ($pct%), TIME_WAIT: $tw`nProcessi con piu' connessioni:`n$($top -join "`n")"
    $script:Dati.tcp = [ordered]@{ totali = $conns.Count; effimere = $eph.Count; time_wait = $tw; porte = $num }
    if ($pct -ge 60) { Add-R $cat 'Porte TCP in uso' 'CRIT' "$pct% delle porte dinamiche occupate: a breve nuove connessioni falliranno" $det 'Esaurimento porte: il primo processo in elenco apre troppe connessioni (spesso malware, P2P o programma guasto)' }
    elseif ($pct -ge 25 -or $tw -gt 8000) { Add-R $cat 'Porte TCP in uso' 'WARN' "$($eph.Count) porte in uso ($pct%), $tw in TIME_WAIT" $det 'Tenere d''occhio con -Monitora: se cresce nel tempo spiega il "dopo qualche minuto non va"' }
    else { Add-R $cat 'Porte TCP in uso' 'OK' "$($conns.Count) connessioni, $pct% porte dinamiche usate" $det }
}

Invoke-Section 'Eventi di rete (24 ore)' {
    $cat = 'Eventi di rete (24 ore)'
    $since = (Get-Date).AddHours(-24)
    $q = @(
        @{ n = 'Timeout del DNS (1014)'; f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-DNS-Client'; Id = 1014; StartTime = $since }; w = 20; a = 'Il DNS non risponde in tempo: router/DNS lento o connessione che cade' },
        @{ n = 'Porte TCP esaurite (4227/4231)'; f = @{ LogName = 'System'; ProviderName = 'Tcpip'; Id = 4227, 4231; StartTime = $since }; w = 1; a = 'Un programma apre troppe connessioni: vedere Connessioni e porte' },
        @{ n = 'Conflitto di indirizzo IP (4199)'; f = @{ LogName = 'System'; ProviderName = 'Tcpip'; Id = 4199; StartTime = $since }; w = 1; a = 'Un altro dispositivo usa lo stesso IP: dopo qualche minuto la connessione impazzisce. Controllare IP statici/DHCP' },
        @{ n = 'Errori client DHCP'; f = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Dhcp-Client'; Level = 2, 3; StartTime = $since }; w = 3; a = 'Problemi a ottenere/rinnovare l''indirizzo' },
        @{ n = 'Disconnessioni Wi-Fi (8003)'; f = @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; Id = 8003; StartTime = $since }; w = 5; a = 'Segnale debole, risparmio energetico o driver Wi-Fi' },
        @{ n = 'Rete persa/ritrovata (NCSI 4042)'; f = @{ LogName = 'Microsoft-Windows-NCSI/Operational'; Id = 4042; StartTime = $since }; w = 10; a = 'Windows ha visto cambiare lo stato di Internet piu'' volte' }
    )
    $none = $true
    foreach ($e in $q) {
        $ev = @()
        try { $ev = @(Get-WinEvent -FilterHashtable $e.f -MaxEvents 500 -ErrorAction Stop) } catch { $ev = @() }
        if (-not $ev.Count) { continue }
        $none = $false
        $det = "Ultimo: $($ev[0].TimeCreated.ToString('dd/MM HH:mm:ss'))"
        if ($Boot) {
            $after = @($ev | Where-Object { $_.TimeCreated -ge $Boot })
            if ($after.Count) { $fm = [int](($after[-1].TimeCreated - $Boot).TotalMinutes); $det += "`nDall'ultimo avvio: $($after.Count) eventi, il primo $fm minuti dopo l'accensione" }
        }
        if ($e.f.Id -eq 1014) {
            $names = $ev | ForEach-Object { try { [string]$_.Properties[0].Value } catch { '' } } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Count)x $($_.Name)" }
            $det += "`nNomi piu' colpiti:`n$($names -join "`n")"
        }
        $st = 'INFO'; if ($ev.Count -ge $e.w) { $st = 'WARN' }
        if ($e.f.Id -contains 4199 -or $e.f.Id -contains 4227) { $st = 'CRIT' }
        Add-R $cat $e.n $st "$($ev.Count) eventi nelle ultime 24 ore" $det $e.a
    }
    if ($none) { Add-R $cat 'Registro eventi' 'OK' 'nessun evento di rete anomalo nelle ultime 24 ore' }
}

# ================================================================== MONITORAGGIO ==================================
function Get-Snapshot {
    $s = [ordered]@{}
    $s['Proxy utente'] = Get-ProxySummary
    $s['Proxy WinHTTP'] = Get-WinHttpProxy
    $hp = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $s['File hosts'] = if (Test-Path -LiteralPath $hp) { (Get-FileHash -LiteralPath $hp -Algorithm SHA256).Hash.Substring(0, 16) } else { 'assente' }
    $s['Server DNS'] = (@(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } | ForEach-Object { "$($_.InterfaceAlias)=$($_.ServerAddresses -join ',')" }) -join '; ')
    $s['Gateway'] = (@(Get-DefaultRoutes | ForEach-Object { "$($_.NextHop) via $($_.InterfaceAlias)" }) -join '; ')
    $s['Schede attive'] = (@(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { $_.Name }) -join ', ')
    $g = (Get-DefaultRoutes | Select-Object -First 1)
    $s['MAC gateway'] = if ($g) { [string](Get-NetNeighbor -IPAddress $g.NextHop -ErrorAction SilentlyContinue | Select-Object -First 1).LinkLayerAddress } else { '' }
    $s
}

if ($Monitora -gt 0) {
    $cat = 'Monitoraggio'
    $csv = Join-Path $Out "monitor_${HostName}_$Stamp.csv"
    $null = New-Item -ItemType Directory -Path $Out -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($csv, "ora;minuti_da_avvio;gateway_ms;internet_ms;dns_ms;tcp_ms;tls_ms;http_ms;connessioni;time_wait;esito;cambiamenti`r`n", $Utf8)
    $noise = '^(conhost|svchost|RuntimeBroker|backgroundTaskHost|dllhost|SearchProtocolHost|SearchFilterHost|WmiPrvSE|smartscreen|taskhostw|audiodg|WMIC|ping|netsh|sc|powershell|pwsh|cmd|consent|SearchApp|SearchHost|StartMenuExperienceHost|TextInputHost|ShellExperienceHost|MoUsoCoreWorker|TiWorker|TrustedInstaller|sppsvc|WUDFHost|CompPkgSrv|msiexec|rundll32|SgrmBroker|MpCmdRun|MsMpEng|NisSrv|ctfmon|Widgets|WidgetService|ApplicationFrameHost|SystemSettings|UserOOBEBroker|LockApp|smss|wermgr|WerFault|git|gpg-agent)$'
    $prev = Get-Snapshot
    $procPrev = @{}; Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procPrev[$_.ProcessName] = 1 }
    $rows = New-Object System.Collections.Generic.List[object]
    $events = New-Object System.Collections.Generic.List[object]
    $end = (Get-Date).AddMinutes($Monitora)
    Say ''
    Say "== Monitoraggio per $Monitora minuti, un campione ogni $Intervallo s (Ctrl+C per interrompere; i dati restano in $csv) ==" 'White'
    $gwIp = ($script:Gateways | Where-Object { -not $_.vpn } | Select-Object -First 1).ip
    while ((Get-Date) -lt $end) {
        $t0 = Get-Date
        $snap = Get-Snapshot
        $chg = @()
        foreach ($k in $snap.Keys) { if ([string]$snap[$k] -ne [string]$prev[$k]) { $chg += "$k`: '$($prev[$k])' -> '$($snap[$k])'" } }
        $procNow = @{}; $newp = @()
        Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procNow[$_.ProcessName] = 1; if (-not $procPrev.ContainsKey($_.ProcessName) -and $_.ProcessName -notmatch $noise) { $newp += $_.ProcessName } }
        $newp = @($newp | Select-Object -Unique)
        if ($newp.Count) { $chg += "Programmi avviati: $($newp -join ', ')" }
        $procPrev = $procNow; $prev = $snap
        $gms = -1; if ($gwIp) { $gms = (Invoke-Ping $gwIp 1 1000).Media }
        $ims = (Invoke-Ping '1.1.1.1' 1 1500).Media
        $dms = -1
        try { $sw = [Diagnostics.Stopwatch]::StartNew(); $null = Resolve-DnsName -Name $Siti[0] -Type A -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop; $dms = [int]$sw.ElapsedMilliseconds } catch { $dms = -1 }
        $site = Test-Site $Siti[($rows.Count % $Siti.Count)] 443 8000
        $cn = @(Get-NetTCPConnection -ErrorAction SilentlyContinue); $twn = @($cn | Where-Object { $_.State -eq 'TimeWait' }).Count
        $esito = 'ok'
        if ($dms -lt 0) { $esito = 'DNS fallito' } elseif ($site.errore) { $esito = "$($site.sito): $($site.errore)" } elseif (($site.tcp_ms + $site.tls_ms + $site.http_ms) -gt 3000 -or $dms -gt 1000) { $esito = 'lento' }
        $mb = if ($Boot) { [int](($t0 - $Boot).TotalMinutes) } else { -1 }
        $row = [pscustomobject][ordered]@{ ora = $t0.ToString('HH:mm:ss'); minuti_da_avvio = $mb; gateway_ms = $gms; internet_ms = $ims; dns_ms = $dms; tcp_ms = $site.tcp_ms; tls_ms = $site.tls_ms; http_ms = $site.http_ms; connessioni = $cn.Count; time_wait = $twn; esito = $esito; cambiamenti = ($chg -join ' | ') }
        $rows.Add($row)
        foreach ($c in $chg) { $events.Add([pscustomobject]@{ ora = $row.ora; cosa = $c }) }
        [IO.File]::AppendAllText($csv, ((@($row.PSObject.Properties | ForEach-Object { ([string]$_.Value) -replace ';', ',' }) -join ';') + "`r`n"), $Utf8)
        $col = 'Green'; if ($esito -eq 'lento') { $col = 'Yellow' } elseif ($esito -ne 'ok') { $col = 'Red' }
        Say ("  {0}  gw {1,4}  inet {2,4}  dns {3,4}  sito {4,5} ms  conn {5,5}  {6}" -f $row.ora, $gms, $ims, $dms, ($site.tcp_ms + $site.tls_ms + $site.http_ms), $cn.Count, $esito) $col
        foreach ($c in $chg) { Say "           CAMBIO: $c" 'Cyan' }
        $wait = $Intervallo - ((Get-Date) - $t0).TotalSeconds
        if ($wait -gt 0 -and (Get-Date).AddSeconds($wait) -lt $end) { Start-Sleep -Seconds ([int][math]::Ceiling($wait)) } elseif ($wait -gt 0) { break }
    }
    $script:Dati.monitoraggio = [ordered]@{ campioni = $rows; cambiamenti = $events; csv = $csv }
    $bad = @($rows | Where-Object { $_.esito -ne 'ok' })
    if (-not $bad.Count) { Add-R $cat 'Andamento' 'OK' "$($rows.Count) campioni in $Monitora minuti, nessun problema" }
    else {
        $f = $bad[0]
        $idx = $rows.IndexOf($f)
        $before = @($events | Where-Object { $_.ora -le $f.ora -and $_.ora -ge $rows[[math]::Max(0, $idx - 2)].ora })
        $d = "Primo problema alle $($f.ora)"; if ($f.minuti_da_avvio -ge 0) { $d += " ($($f.minuti_da_avvio) minuti dopo l'accensione)" }
        $d += ": $($f.esito)"
        if ($before.Count) { $d += "`nSubito prima e' cambiato:`n" + (($before | ForEach-Object { "$($_.ora)  $($_.cosa)" }) -join "`n") }
        else { $d += "`nNessun cambiamento di configurazione rilevato subito prima: guardare connessioni, gateway_ms e dns_ms nel CSV" }
        $st = 'WARN'; if ($bad.Count -ge [math]::Max(2, $rows.Count / 4)) { $st = 'CRIT' }
        Add-R $cat 'Andamento' $st "$($bad.Count) campioni su $($rows.Count) con problemi" $d 'Il cambiamento elencato subito prima del primo problema e'' il primo sospettato'
    }
    if ($events.Count) { Add-R $cat 'Cambiamenti durante il monitoraggio' 'WARN' "$($events.Count) cambiamenti" (($events | ForEach-Object { "$($_.ora)  $($_.cosa)" }) -join "`n") }
    $cn0 = $rows[0].connessioni; $cn1 = $rows[$rows.Count - 1].connessioni
    if ($rows.Count -ge 4 -and $cn1 -gt (2 * [math]::Max(200, $cn0))) { Add-R $cat 'Crescita connessioni' 'WARN' "le connessioni TCP sono passate da $cn0 a $cn1" '' 'Un programma accumula connessioni: vedere Connessioni e porte' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<h2>Andamento nel tempo</h2><div class='tblwrap'><table><tr><th>Ora</th><th>Min. da avvio</th><th>Gateway</th><th>Internet</th><th>DNS</th><th>TCP</th><th>TLS</th><th>HTTP</th><th>Conn.</th><th>Esito</th><th>Cambiamenti</th></tr>")
    foreach ($r in $rows) { $cls = ''; if ($r.esito -ne 'ok') { $cls = " class='chg'" }; [void]$sb.Append("<tr$cls><td>$($r.ora)</td><td>$($r.minuti_da_avvio)</td><td>$($r.gateway_ms)</td><td>$($r.internet_ms)</td><td>$($r.dns_ms)</td><td>$($r.tcp_ms)</td><td>$($r.tls_ms)</td><td>$($r.http_ms)</td><td>$($r.connessioni)</td><td>$(HtmlEnc $r.esito)</td><td class='mono'>$(HtmlEnc $r.cambiamenti)</td></tr>") }
    [void]$sb.Append('</table></div>')
    $script:Extra.Add($sb.ToString())
}

# ================================================================== PIANI: RIPARA / OTTIMIZZA ======================
$Plan = New-Object System.Collections.Generic.List[object]
function Add-Plan([string]$Desc, [string]$Why, [scriptblock]$Do, $Arg = $null) { $Plan.Add([pscustomobject]@{ desc = $Desc; why = $Why; do = $Do; arg = $Arg }) }
$BackupDir = Join-Path $Out "backup_$Stamp"

if ($Ripara) {
    Add-Plan 'Svuotare la cache DNS (ipconfig /flushdns)' 'elimina risposte DNS vecchie o avvelenate' { & ipconfig /flushdns | Out-Null }
    Add-Plan 'Svuotare la cache ARP' 'elimina associazioni IP-MAC vecchie o falsificate' { & netsh interface ip delete arpcache | Out-Null }
    if ($script:Fix.HostsLines.Count) {
        $lines = $script:Fix.HostsLines
        Add-Plan "Rimuovere $($lines.Count) righe di dirottamento dal file hosts" 'siti noti deviati verso indirizzi falsi' {
            param($lines)
            $hp = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
            $keep = Get-Content -LiteralPath $hp | Where-Object { $lines -notcontains $_ }
            [IO.File]::WriteAllLines($hp, [string[]]$keep, (New-Object System.Text.ASCIIEncoding))
        } $lines
    }
    if ($script:Fix.DbPath) { Add-Plan 'Ripristinare il percorso standard del file hosts' 'DataBasePath dirottato' { Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -Name DataBasePath -Value '%SystemRoot%\System32\drivers\etc' -Type ExpandString } }
    if ($script:Fix.ProxyHost) {
        Add-Plan 'Disattivare il proxy locale e lo script PAC dell''utente' 'proxy su 127.0.0.1 o PAC sospetto' {
            $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            Set-ItemProperty -LiteralPath $k -Name ProxyEnable -Value 0 -Type DWord
            Remove-ItemProperty -LiteralPath $k -Name ProxyServer -ErrorAction SilentlyContinue
            Remove-ItemProperty -LiteralPath $k -Name AutoConfigURL -ErrorAction SilentlyContinue
        }
    }
    if ($script:Fix.WinHttp -or $ResetStack) { Add-Plan 'Azzerare il proxy WinHTTP (netsh winhttp reset proxy)' 'proxy dei servizi di Windows' { & netsh winhttp reset proxy | Out-Null } }
    foreach ($g in $script:Fix.DnsIf) {
        if ($g -eq 'globale') { Add-Plan 'Rimuovere il DNS globale impostato a mano' 'DNS sconosciuto' { Remove-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -Name NameServer -ErrorAction SilentlyContinue } }
        else {
            $guid = $g
            Add-Plan "Riportare il DNS automatico (DHCP) sulla scheda $guid" 'DNS sconosciuto impostato a mano' {
                param($guid)
                $ad = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceGuid -eq $guid }
                if ($ad) { Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses } else { Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid" -Name NameServer -Value '' }
            } $guid
        }
    }
    if ($script:Fix.Winsock -or $ResetStack) {
        Add-Plan 'Reset di Winsock (netsh winsock reset) - serve il riavvio' 'rimuove LSP di terzi; antivirus/VPN potrebbero doversi reinstallare' { & netsh winsock reset | Out-Null; if ($LASTEXITCODE -ne 0) { throw "netsh winsock reset ha restituito $LASTEXITCODE" } }
        $snap = Get-NetworkSnapshot
        $script:NetworkSnapshot = $snap
        if ($snap.configurazione_statica) {
            $script:ResetTcpExcluded = ($snap.motivi -join '; ')
        } else {
            Add-Plan 'Reset dello stack TCP/IP (netsh int ip reset) - serve il riavvio' 'solo perche'' nessuna configurazione statica rilevata; fotografia di rete salvata e verificata nel backup prima di applicare' { & netsh int ip reset | Out-Null; if ($LASTEXITCODE -ne 0) { throw "netsh int ip reset ha restituito $LASTEXITCODE" } }
        }
    }
    Add-Plan 'Registrare di nuovo il nome nel DNS (ipconfig /registerdns)' 'utile nelle reti aziendali' { & ipconfig /registerdns | Out-Null }
}

$SvcBackup = [ordered]@{ creato = $Start.ToString('s'); computer = $HostName; servizi = @(); schede = @(); registro = @() }
if ($OttimizzaServizi) {
    $rank = @{ 'Auto' = 3; 'Manual' = 2; 'Disabled' = 1 }
    $opt = @(
        @{ n = 'DiagTrack'; t = 'Disabled'; m = 'Telemetria (Esperienze utente connesse): traffico continuo verso Microsoft' },
        @{ n = 'dmwappushservice'; t = 'Disabled'; m = 'Messaggi push WAP usati dalla telemetria' },
        @{ n = 'RemoteRegistry'; t = 'Disabled'; m = 'Registro remoto: rischio di sicurezza, quasi mai necessario' },
        @{ n = 'RetailDemo'; t = 'Disabled'; m = 'Modalita'' dimostrativa per negozi' },
        @{ n = 'MapsBroker'; t = 'Manual'; m = 'Download mappe offline in background' },
        @{ n = 'lfsvc'; t = 'Manual'; m = 'Geolocalizzazione' },
        @{ n = 'Fax'; t = 'Manual'; m = 'Fax' },
        @{ n = 'WMPNetworkSvc'; t = 'Manual'; m = 'Condivisione multimediale di Windows Media Player' },
        @{ n = 'XblAuthManager'; t = 'Manual'; m = 'Xbox Live' }, @{ n = 'XblGameSave'; t = 'Manual'; m = 'Xbox Live salvataggi' },
        @{ n = 'XboxNetApiSvc'; t = 'Manual'; m = 'Xbox Live rete' }, @{ n = 'XboxGipSvc'; t = 'Manual'; m = 'Accessori Xbox' },
        @{ n = 'SSDPSrv'; t = 'Manual'; m = 'Scoperta dispositivi UPnP (traffico multicast continuo)' }
    )
    $byName = @{}; foreach ($s in @($script:Svc)) { $byName[$s.Name] = $s }
    foreach ($o in $opt) {
        if ($ProfiloGaming -and $o.n -like 'Xb*') { continue }
        if ($ProfiloRemoto -and $o.n -in 'RemoteRegistry', 'SSDPSrv') { continue }
        $s = $byName[$o.n]
        if (-not $s) { continue }
        if ($rank[[string]$s.StartMode] -le $rank[$o.t]) { continue }
        $delayed = ((Get-RegValue "HKLM:\SYSTEM\CurrentControlSet\Services\$($o.n)" 'DelayedAutostart') -eq 1)
        $SvcBackup.servizi += [pscustomobject]@{ nome = $o.n; avvio = [string]$s.StartMode; ritardato = $delayed }
        $name = $o.n; $mode = if ($o.t -eq 'Disabled') { 'disabled' } else { 'demand' }
        Add-Plan "Servizio $($o.n): $($s.StartMode) -> $($o.t)" $o.m { param($x) & sc.exe config $x[0] start= $x[1] | Out-Null; if ($LASTEXITCODE -ne 0) { throw "sc.exe ha restituito $LASTEXITCODE" }; if ($x[1] -eq 'disabled') { Stop-Service -Name $x[0] -Force -ErrorAction SilentlyContinue } } @($name, $mode)
    }
    foreach ($a in @($script:PmAdapters)) {
        $an = $a.Name
        $pnp = (Get-NetAdapter -Name $an -ErrorAction SilentlyContinue).PnPDeviceID
        if (-not $pnp -or -not @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue | Where-Object { $_.InstanceName -like "$pnp*" }).Count) { continue }
        $wake = [ordered]@{}
        $pmObj = Get-NetAdapterPowerManagement -Name $an -ErrorAction SilentlyContinue
        if ($pmObj) { foreach ($prop in 'WakeOnMagicPacket', 'WakeOnPattern', 'DeviceSleepOnDisconnect') { if ($pmObj.PSObject.Properties[$prop]) { $wake[$prop] = [string]$pmObj.$prop } } }
        $SvcBackup.schede += [pscustomobject]@{ nome = $an; valore = 'Enabled'; risveglio = $wake }
        Add-Plan "Scheda $an`: non lasciare che Windows la spenga per risparmiare energia" 'le schede che vanno in risparmio causano cali dopo qualche minuto' { param($n) Set-NicPowerSave $n $false } $an
    }
    $doK = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    $doV = Get-RegValue $doK 'DODownloadMode'
    if ($null -eq $doV -or $doV -ge 2) {
        $SvcBackup.registro += [pscustomobject]@{ chiave = $doK; nome = 'DODownloadMode'; valore = $doV }
        Add-Plan 'Ottimizzazione recapito: solo dalla rete locale, niente invio di aggiornamenti ad altri PC su Internet' 'evita che Windows Update usi la banda in upload' { param($k) if (-not (Test-Path -LiteralPath $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty -LiteralPath $k -Name DODownloadMode -Value 1 -Type DWord } $doK
    }
}

if ($Ripara -or $OttimizzaServizi) {
    $cat = 'Azioni'
    if ($ProfiloGaming -or $ProfiloRemoto) { Add-R $cat 'Profilo dichiarato' 'INFO' (@(if ($ProfiloGaming) { 'gaming: servizi Xbox esclusi' }; if ($ProfiloRemoto) { 'remoto: Registro remoto e UPnP esclusi' }) -join '; ') }
    if ($script:ResetTcpExcluded) { Add-R $cat 'Reset TCP/IP escluso' 'WARN' "configurazione statica rilevata ($script:ResetTcpExcluded): il reset TCP/IP non e' nel piano guidato" '' 'Usare VM ClearCheck Tecnico con fotografia, riapplicazione e verifica dopo riavvio, oppure reinserire a mano IP/gateway/DNS' }
    if (-not $Plan.Count) { Add-R $cat 'Piano' 'OK' 'niente da cambiare' }
    elseif (-not $Applica) {
        Add-R $cat 'Piano (nessuna modifica fatta)' 'INFO' "$($Plan.Count) azioni proposte" (($Plan | ForEach-Object { "- $($_.desc)  [$($_.why)]" }) -join "`n") 'Per eseguirle ripetere il comando con -Applica (in PowerShell da amministratore)'
    } else {
        $backupErrors = @()
        try { $null = New-Item -ItemType Directory -Path $BackupDir -Force -ErrorAction Stop } catch { $backupErrors += "cartella backup: $($_.Exception.Message)" }
        if (-not $backupErrors.Count) {
            try {
                $snap = if ($script:NetworkSnapshot) { $script:NetworkSnapshot } else { Get-NetworkSnapshot }
                $snapFile = Join-Path $BackupDir 'configurazione_rete.json'
                [IO.File]::WriteAllText($snapFile, ($snap | ConvertTo-Json -Depth 8), $Utf8)
                $null = Get-Content -LiteralPath $snapFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                if (-not (Test-BackupFile $snapFile 20)) { throw 'fotografia di rete vuota o non leggibile' }
            } catch { $backupErrors += "fotografia di rete: $($_.Exception.Message)" }
        }
        if ($Ripara -and -not $backupErrors.Count) {
            $hostsSrc = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
            if (Test-Path -LiteralPath $hostsSrc) {
                try {
                    Copy-Item -LiteralPath $hostsSrc -Destination $BackupDir -ErrorAction Stop
                    $hostsDst = Join-Path $BackupDir 'hosts'
                    if (-not (Test-BackupFile $hostsDst) -or (Get-FileHash -LiteralPath $hostsSrc).Hash -ne (Get-FileHash -LiteralPath $hostsDst).Hash) { throw 'hash del backup hosts non coincide' }
                } catch { $backupErrors += "hosts: $($_.Exception.Message)" }
            } else { [IO.File]::WriteAllText((Join-Path $BackupDir 'hosts.assente.txt'), 'File hosts assente prima della riparazione.', $Utf8) }
            $regExports = @(
                @{ key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings'; file = 'internet_settings_utente.reg' },
                @{ key = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections'; file = 'winhttp.reg' },
                @{ key = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'; file = 'tcpip.reg' },
                @{ key = 'HKLM\SYSTEM\CurrentControlSet\Services\WinSock2\Parameters'; file = 'winsock.reg' }
            )
            foreach ($rx in $regExports) {
                $dst = Join-Path $BackupDir $rx.file
                if (-not (Test-Path -LiteralPath ('Registry::' + $rx.key))) { [IO.File]::WriteAllText(($dst + '.assente.txt'), "Chiave assente: $($rx.key)", $Utf8); continue }
                & reg.exe export $rx.key $dst /y | Out-Null
                if ($LASTEXITCODE -ne 0 -or -not (Test-BackupFile $dst 20)) { $backupErrors += "export registro $($rx.file) non verificato" }
            }
        }
        $bkFile = ''
        if ($OttimizzaServizi -and -not $backupErrors.Count) {
            try {
                $bkFile = Join-Path $Out "backup_servizi_$Stamp.json"
                [IO.File]::WriteAllText($bkFile, ($SvcBackup | ConvertTo-Json -Depth 6), $Utf8)
                $parsed = Get-Content -LiteralPath $bkFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                if (@($parsed.servizi).Count -ne @($SvcBackup.servizi).Count -or @($parsed.schede).Count -ne @($SvcBackup.schede).Count) { throw 'conteggi del backup servizi non coincidono' }
            } catch { $backupErrors += "backup servizi: $($_.Exception.Message)" }
        }
        if ($backupErrors.Count) {
            Add-R $cat 'Backup non verificato' 'CRIT' 'nessuna azione eseguita: il backup pre-riparazione non e'' completo o non e'' leggibile' ($backupErrors -join "`n") 'Liberare spazio o scegliere un''altra cartella con -Out, poi ripetere'
            $Plan.Clear()
        }
        $done = @(); $fail = @()
        foreach ($p in $Plan) {
            try { & $p.do $p.arg; $done += $p.desc; Say "  fatto: $($p.desc)" 'Green' }
            catch { $fail += "$($p.desc): $($_.Exception.Message)"; Say "  ERRORE: $($p.desc): $($_.Exception.Message)" 'Red' }
        }
        $det = "Backup verificato: $BackupDir"; if ($bkFile) { $det += "`nRipristino servizi: .\vm-netcheck-win.ps1 -Ripristina `"$bkFile`"" }
        if ($backupErrors.Count) { }
        elseif ($fail.Count) { Add-R $cat 'Azioni eseguite' 'WARN' "$($done.Count) riuscite, $($fail.Count) fallite" (($fail + @('') + $det) -join "`n") }
        else { Add-R $cat 'Azioni eseguite' 'OK' "$($done.Count) azioni completate" ((($done | ForEach-Object { "- $_" }) + @('') + $det) -join "`n") }
        if ($Plan | Where-Object { $_.desc -match 'riavvio' }) { Add-R $cat 'Riavvio' 'WARN' 'riavviare il PC per completare il reset di rete' }
    }
}

# ================================================================== REPORT ========================================
$Dur = [int]((Get-Date) - $Start).TotalSeconds
$nC = @($script:Results | Where-Object { $_.stato -eq 'CRIT' }).Count
$nW = @($script:Results | Where-Object { $_.stato -eq 'WARN' }).Count
$nO = @($script:Results | Where-Object { $_.stato -eq 'OK' }).Count
$Sem = 'VERDE'; $Code = 0
if ($nW) { $Sem = 'GIALLO'; $Code = 1 }
if ($nC) { $Sem = 'ROSSO'; $Code = 2 }
$SemTxt = switch ($Sem) { 'VERDE' { 'Percorso di rete pulito, nessun problema rilevato.' } 'GIALLO' { 'Ci sono punti da verificare: vedere le voci gialle.' } default { 'Problemi da risolvere subito: vedere le voci rosse.' } }

$report = [ordered]@{
    strumento = $TOOL; versione = $VERSION; computer = $HostName; sistema = $OsName; inizio = $Start.ToString('yyyy-MM-dd HH:mm:ss'); durata_secondi = $Dur
    cliente = $Cliente; tecnico = $Tecnico; amministratore = $IsAdmin; semaforo = $Sem; critici = $nC; avvisi = $nW; ok = $nO
    dati = $script:Dati; risultati = $script:Results
}
$jsonTxt = $report | ConvertTo-Json -Depth 8
if ($Json) { Write-Output $jsonTxt; exit $Code }

function New-Html {
    $semcol = switch ($Sem) { 'VERDE' { '#2ecc71' } 'GIALLO' { '#f1c40f' } default { '#e74c3c' } }
    $sb = New-Object System.Text.StringBuilder
    $sub = "$(HtmlEnc $HostName) - $(HtmlEnc $OsName) - $($Start.ToString('yyyy-MM-dd HH:mm:ss')) - durata $Dur s"
    if ($Cliente) { $sub += " - Cliente: $(HtmlEnc $Cliente)" }; if ($Tecnico) { $sub += " - Tecnico: $(HtmlEnc $Tecnico)" }
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="it"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$TOOL - $(HtmlEnc $HostName)</title><style>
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
<div class="hdr"><h1>$TOOL</h1><small>$sub</small></div>
<div class="wrap"><div class="sem"><div class="dot"></div><div><div style="font-size:18px;font-weight:700">Stato generale: $Sem</div><div class="m">$(HtmlEnc $SemTxt)</div></div>
<div class="kpi"><div><b style="color:#e74c3c">$nC</b>critici</div><div><b style="color:#d4ac0d">$nW</b>avvisi</div><div><b style="color:#27ae60">$nO</b>ok</div></div></div>
"@)
    $cats = @($script:Results | ForEach-Object { $_.categoria } | Select-Object -Unique)
    foreach ($c in $cats) {
        [void]$sb.Append("<h2>$(HtmlEnc $c)</h2>`n")
        foreach ($st in 'CRIT', 'WARN', 'OK', 'INFO', 'NA') {
            foreach ($r in ($script:Results | Where-Object { $_.categoria -eq $c -and $_.stato -eq $st })) {
                $col, $lab = switch ($st) { 'OK' { '#2ecc71', 'OK' } 'WARN' { '#f1c40f', 'Attenzione' } 'CRIT' { '#e74c3c', 'Critico' } 'INFO' { '#38d6ff', 'Info' } default { '#8fa3c7', 'N/D' } }
                [void]$sb.Append("<div class='row'><div><span class='badge' style='background:$col'>$lab</span></div><div><div class='t'>$(HtmlEnc $r.titolo)</div><div class='m'>$(HtmlEnc $r.messaggio)</div>")
                if ($r.dettagli) { [void]$sb.Append("<div class='d'>$(HtmlEnc $r.dettagli)</div>") }
                if ($r.azione) { [void]$sb.Append("<div class='a'>&#9654; $(HtmlEnc $r.azione)</div>") }
                [void]$sb.Append("</div></div>`n")
            }
        }
    }
    foreach ($x in $script:Extra) { [void]$sb.Append($x) }
    [void]$sb.Append("<div class='foot'>$TOOL v$VERSION - vm technology - diagnosi del percorso di rete; nessuna modifica senza -Applica.</div></div></body></html>")
    $sb.ToString()
}

try {
    $null = New-Item -ItemType Directory -Path $Out -Force -ErrorAction Stop
    $base = Join-Path $Out "netcheck-win_${HostName}_$Stamp"
    [IO.File]::WriteAllText("$base.json", $jsonTxt, $Utf8)
    $html = New-Html
    [IO.File]::WriteAllText("$base.html", $html, $Utf8)
    [IO.File]::WriteAllText((Join-Path $Out 'index.html'), $html, $Utf8)
} catch { [Console]::Error.WriteLine("Errore nella scrittura del report in ${Out}: $($_.Exception.Message)"); exit 3 }

if (-not $Quiet) {
    $sc = switch ($Sem) { 'VERDE' { 'Green' } 'GIALLO' { 'Yellow' } default { 'Red' } }
    Write-Host ''
    Write-Host 'Stato generale: ' -NoNewline; Write-Host $Sem -ForegroundColor $sc -NoNewline
    Write-Host (" - {0} critici, {1} avvisi, {2} ok ({3} s)" -f $nC, $nW, $nO, $Dur)
    Write-Host "Report: $base.html"
    Write-Host "        $base.json"
}
if ($Apri) { Start-Process "$base.html" }
exit $Code
