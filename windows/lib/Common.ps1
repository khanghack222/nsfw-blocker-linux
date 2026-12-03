# NSFWGuard — thu vien dung chung (PowerShell 5.1, Windows 10/11)
# Khong co dependency ngoai: chi dung thanh phan co san cua Windows.

$script:GuardRoot   = Join-Path $env:ProgramData 'NSFWGuard'
$script:GuardSealed = Join-Path $env:SystemRoot 'System32\NSFWGuard'
$script:RegPath     = 'HKLM:\SOFTWARE\NSFWGuard'
$script:DnsPrimary  = @('1.1.1.3', '1.0.0.3')
$script:ConfigFile  = Join-Path $script:GuardRoot 'domains.txt'
$script:LogFile     = Join-Path $script:GuardRoot 'guard.log'
# Khi bien nay duoc dat, trang thai luu ra file JSON thay vi registry.
# Chi dung cho test tren he khac Windows.
$script:UseFileState = -not [string]::IsNullOrEmpty($env:NSFWGUARD_STATE_FILE)
$script:HostsFile   = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$script:HostsBegin  = '# >>> NSFWGuard BEGIN >>>'
$script:HostsEnd    = '# <<< NSFWGuard END <<<'
$script:RulePrefix  = 'NSFWGuard-'
$script:TaskName    = 'NSFWGuardGuard'
$script:TaskNameAlt = 'NSFWGuardGuardAlt'

# Tham so phat khi bi pha: moi lan phat +1 ngay, toi da 7 ngay, tran cung 365 ngay.
$script:PenaltyStep     = 86400
$script:PenaltyMax      = 604800
$script:HardCap         = 31536000
$script:PenaltyCooldown = 300

# Cac resolver cong cong bi chan o cong 53 de ep dung DNS gia dinh.
$script:PublicResolvers = @(
    '8.8.8.8', '8.8.4.4',
    '9.9.9.9', '149.112.112.112',
    '208.67.222.222', '208.67.220.220',
    '1.1.1.1', '1.0.0.1',
    '94.140.14.14', '94.140.15.15',
    '76.76.2.0', '76.76.10.0',
    '185.228.168.9', '185.228.169.9',
    '45.90.28.0', '45.90.30.0',
    '77.88.8.8', '77.88.8.1'
)

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    if (-not (Test-IsAdmin)) {
        Write-Host 'Vui long chay PowerShell voi quyen Administrator.' -ForegroundColor Red
        Write-Host '  Mo Start > go "powershell" > chuot phai > Run as administrator'
        exit 1
    }
}

function Write-GuardLog {
    param([string]$Message, [string]$Level = 'INFO')
    try {
        if (-not (Test-Path $script:GuardRoot)) { return }
        $line = '{0} [{1}] {2}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Level, $Message
        Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Write-Step {
    param([string]$Text)
    Write-Host $Text -ForegroundColor Cyan
}

function Write-Ok    { param([string]$T) Write-Host ('  OK   ' + $T) -ForegroundColor Green }
function Write-Warn2 { param([string]$T) Write-Host ('  !!   ' + $T) -ForegroundColor Yellow }
function Write-Err2  { param([string]$T) Write-Host ('  XX   ' + $T) -ForegroundColor Red }

function Initialize-GuardFolders {
    foreach ($p in @($script:GuardRoot, $script:GuardSealed)) {
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    if (-not (Test-Path $script:RegPath)) { New-Item -Path $script:RegPath -Force | Out-Null }
    # Chi SYSTEM + Administrators duoc ghi; nguoi dung thuong chi doc.
    try {
        & icacls $script:GuardRoot /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' 'Users:(OI)(CI)RX' /T /C | Out-Null
        & icacls $script:GuardSealed /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' 'Users:(OI)(CI)RX' /T /C | Out-Null
    } catch { }
}

# ---------------------------------------------------------------------------
# Danh sach ten mien
# ---------------------------------------------------------------------------
function Get-BlockDomains {
    $list = New-Object System.Collections.Generic.List[string]
    if (Test-Path $script:ConfigFile) {
        foreach ($line in (Get-Content -Path $script:ConfigFile -Encoding UTF8)) {
            $d = $line.Trim().ToLower()
            if ($d -eq '' -or $d.StartsWith('#')) { continue }
            if ($d -match '^[a-z0-9][a-z0-9\.\-]*\.[a-z]{2,}$') { $list.Add($d) }
        }
    }
    return $list
}

# ---------------------------------------------------------------------------
# Hosts file
# ---------------------------------------------------------------------------
function Get-HostsOutsideBlock {
    if (-not (Test-Path $script:HostsFile)) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in (Get-Content -Path $script:HostsFile -ErrorAction SilentlyContinue)) {
        if ($line -eq $script:HostsBegin) { $inside = $true; continue }
        if ($line -eq $script:HostsEnd)   { $inside = $false; continue }
        if (-not $inside) { $out.Add($line) }
    }
    return $out
}

function Test-HostsBlockPresent {
    if (-not (Test-Path $script:HostsFile)) { return $false }
    $text = Get-Content -Path $script:HostsFile -Raw -ErrorAction SilentlyContinue
    if ($null -eq $text) { return $false }
    return ($text.Contains($script:HostsBegin) -and $text.Contains($script:HostsEnd))
}

function Set-HostsBlock {
    param([string[]]$Domains)
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Get-HostsOutsideBlock)) { $lines.Add($l) }
    while ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -eq '') {
        $lines.RemoveAt($lines.Count - 1)
    }
    $lines.Add('')
    $lines.Add($script:HostsBegin)
    $lines.Add('# Sinh tu dong boi NSFWGuard. Dung sua tay.')
    foreach ($d in $Domains) {
        $lines.Add('0.0.0.0 ' + $d)
    }
    $lines.Add($script:HostsEnd)
    $lines.Add('')
    try {
        # Sao luu hosts goc mot lan, de nguoi dung doi chieu/khoi phuc.
        $backup = Join-Path $script:GuardRoot 'hosts.backup'
        if (-not (Test-Path $backup) -and (Test-Path $script:HostsFile)) {
            Copy-Item -Path $script:HostsFile -Destination $backup -Force -ErrorAction SilentlyContinue
        }
        # Encoding Default (ANSI tren PS 5.1) de khong lam hong comment co dau
        # cua nguoi dung trong hosts.
        Set-Content -Path $script:HostsFile -Value $lines -Encoding Default -Force -ErrorAction Stop
        return $true
    } catch {
        Write-GuardLog ("Khong ghi duoc hosts: " + $_.Exception.Message) 'ERR'
        return $false
    }
}

function Remove-HostsBlock {
    $lines = Get-HostsOutsideBlock
    try {
        Set-Content -Path $script:HostsFile -Value $lines -Encoding Default -Force -ErrorAction Stop
        return $true
    } catch { return $false }
}

# ---------------------------------------------------------------------------
# DNS
# ---------------------------------------------------------------------------
function Get-ActiveAdapters {
    try {
        return @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
    } catch { return @() }
}

# Adapter duoc phep doi DNS. Bo qua VPN/tunnel/hyper-v: dat DNS cong cong len
# cac adapter do se pha split-DNS cua cong ty/VPN, mat mang noi bo.
$script:AdapterSkipPattern = '(?i)vpn|tap|tun|wireguard|tailscale|zerotier|openvpn|hyper-v|vethernet|vmware|virtualbox|loopback|teredo|isatap|bluetooth'

function Get-DnsTargetAdapters {
    $out = @()
    foreach ($a in (Get-ActiveAdapters)) {
        $desc = [string]$a.InterfaceDescription
        if ($desc -match $script:AdapterSkipPattern) { continue }
        $out += $a
    }
    return $out
}

function Backup-DnsSettings {
    $path = Join-Path $script:GuardRoot 'dns-backup.json'
    if (Test-Path $path) { return }
    $data = @()
    foreach ($a in (Get-ActiveAdapters)) {
        $srv = @()
        try { $srv = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses } catch { }
        $data += [pscustomobject]@{ ifIndex = $a.ifIndex; Name = $a.Name; Servers = $srv }
    }
    try { $data | ConvertTo-Json -Depth 4 | Set-Content -Path $path -Encoding UTF8 -Force } catch { }
}

function Set-FamilyDns {
    $ok = 0
    foreach ($a in (Get-DnsTargetAdapters)) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $script:DnsPrimary -ErrorAction Stop
            $ok++
        } catch {
            Write-GuardLog ("Khong dat duoc DNS cho " + $a.Name + ": " + $_.Exception.Message) 'WARN'
        }
    }
    if ($ok -gt 0) { try { ipconfig /flushdns | Out-Null } catch { } }
    return $ok
}

# Kiem tra DNS co tra loi khong. Dung ten mien trung tinh (RFC 2606) de khong
# phu thuoc vao bat ky site thuong mai nao.
function Test-DnsHealth {
    foreach ($name in @('example.com', 'www.iana.org')) {
        try {
            $r = Resolve-DnsName -Name $name -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
            if (@($r | Where-Object { $_.IPAddress }).Count -gt 0) { return $true }
        } catch { }
    }
    return $false
}

# Ap DNS gia dinh, nhung neu sau khi ap ma khong phan giai duoc thi tra lai
# DNS cu. Day la chan an toan: khong bao gio de may mat mang vi doi DNS.
function Set-FamilyDnsSafe {
    if (-not (Test-DnsHealth)) {
        # Mang dang khong co DNS tu dau (hoac dang offline) -> khong doi gi.
        Write-GuardLog 'DNS hien tai khong phan giai duoc — bo qua doi DNS.' 'WARN'
        return $false
    }
    Backup-DnsSettings
    $targets = @(Get-DnsTargetAdapters)
    if ($targets.Count -eq 0) { return $false }
    $applied = Set-FamilyDns
    if ($applied -eq 0) { return $false }
    Start-Sleep -Seconds 2
    if (Test-DnsHealth) { return $true }
    Write-GuardLog 'DNS gia dinh khong tra loi — khoi phuc DNS cu de giu mang.' 'ERR'
    Restore-DnsSettings
    return $false
}

function Restore-DnsSettings {
    $path = Join-Path $script:GuardRoot 'dns-backup.json'
    if (-not (Test-Path $path)) { return }
    try {
        $data = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($item in @($data)) {
            try {
                if ($item.Servers -and @($item.Servers).Count -gt 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $item.ifIndex -ServerAddresses @($item.Servers) -ErrorAction Stop
                } else {
                    Set-DnsClientServerAddress -InterfaceIndex $item.ifIndex -ResetServerAddresses -ErrorAction Stop
                }
            } catch { }
        }
        ipconfig /flushdns | Out-Null
    } catch { }
}

# ---------------------------------------------------------------------------
# Firewall
# ---------------------------------------------------------------------------
function Remove-FirewallRules {
    try {
        Get-NetFirewallRule -DisplayName 'NSFWGuard-*' -ErrorAction SilentlyContinue |
            Remove-NetFirewallRule -ErrorAction SilentlyContinue
    } catch { }
}

function Test-FamilyDnsInUse {
    foreach ($a in (Get-DnsTargetAdapters)) {
        $srv = @()
        try { $srv = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses } catch { continue }
        foreach ($x in $srv) {
            if ($script:DnsPrimary -contains [string]$x) { return $true }
        }
    }
    return $false
}

function Install-FirewallRules {
    # Khong xoa toan bo truoc: neu tao rule moi that bai (policy cong ty,
    # firewall ben thu 3), rule cu van con tac dung.
    $rules = @(
        @{ Name = 'NSFWGuard-DoT-TCP'; Proto = 'TCP'; Port = '853'; Desc = 'NSFWGuard: chan DNS over TLS' },
        @{ Name = 'NSFWGuard-DoT-UDP'; Proto = 'UDP'; Port = '853'; Desc = 'NSFWGuard: chan DNS over TLS' }
    )
    foreach ($r in $rules) {
        try {
            Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue |
                Remove-NetFirewallRule -ErrorAction SilentlyContinue
        } catch { }
        try {
            New-NetFirewallRule -DisplayName $r.Name -Direction Outbound -Action Block `
                -Protocol $r.Proto -RemotePort $r.Port -Profile Any -Enabled True `
                -Description $r.Desc -ErrorAction Stop | Out-Null
        } catch {
            Write-GuardLog ("Tao rule " + $r.Name + " that bai: " + $_.Exception.Message) 'WARN'
        }
    }

    # Chi chan resolver cong cong khi may dang dung DNS gia dinh. Neu khong,
    # mot may dung DNS noi bo se mat phan giai.
    if (-not (Test-FamilyDnsInUse)) {
        foreach ($proto in @('TCP', 'UDP')) {
            try {
                Get-NetFirewallRule -DisplayName ('NSFWGuard-PublicResolver-' + $proto) -ErrorAction SilentlyContinue |
                    Remove-NetFirewallRule -ErrorAction SilentlyContinue
            } catch { }
        }
        return
    }
    foreach ($proto in @('TCP', 'UDP')) {
        $name = 'NSFWGuard-PublicResolver-' + $proto
        try {
            Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue |
                Remove-NetFirewallRule -ErrorAction SilentlyContinue
        } catch { }
        try {
            New-NetFirewallRule -DisplayName $name -Direction Outbound -Action Block `
                -Protocol $proto -RemotePort 53 -RemoteAddress $script:PublicResolvers -Profile Any -Enabled True `
                -Description 'NSFWGuard: chan DNS truc tiep ra resolver cong cong' -ErrorAction Stop | Out-Null
        } catch {
            Write-GuardLog ("Tao rule resolver " + $proto + " that bai: " + $_.Exception.Message) 'WARN'
        }
    }
}

function Test-FirewallRules {
    try {
        $n = @(Get-NetFirewallRule -DisplayName 'NSFWGuard-*' -ErrorAction SilentlyContinue).Count
        if (Test-FamilyDnsInUse) { return ($n -ge 4) }
        # Khong co DNS gia dinh: chi can 2 rule DoT, va khong duoc co rule chan
        # resolver (co the da tao tu lan cai truoc do).
        $resolver = @(Get-NetFirewallRule -DisplayName 'NSFWGuard-PublicResolver-*' -ErrorAction SilentlyContinue).Count
        if ($resolver -gt 0) { return $false }
        return ($n -ge 2)
    } catch { return $false }
}

# ---------------------------------------------------------------------------
# DoH + policy trinh duyet
# ---------------------------------------------------------------------------
function Set-DohDisabled {
    $p = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
    if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
    try { New-ItemProperty -Path $p -Name 'EnableAutoDoh' -Value 0 -PropertyType DWord -Force | Out-Null } catch { }
}

# Kiem tra truoc khi ghi, de guard khong ghi registry moi 5 phut (churn vo ich).
function Test-DohDisabled {
    $p = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
    try {
        $v = (Get-ItemProperty -Path $p -Name 'EnableAutoDoh' -ErrorAction Stop).EnableAutoDoh
        return ([int]$v -eq 0)
    } catch { return $false }
}

function Get-BrowserPolicyRoots {
    return @(
        'HKLM:\SOFTWARE\Policies\Google\Chrome',
        'HKLM:\SOFTWARE\Policies\Microsoft\Edge',
        'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave',
        'HKLM:\SOFTWARE\Policies\Chromium'
    )
}

function Set-BrowserPolicies {
    param([string[]]$Domains)
    foreach ($root in (Get-BrowserPolicyRoots)) {
        try {
            if (-not (Test-Path $root)) { New-Item -Path $root -Force | Out-Null }
            $urlList = @($Domains) + @('*.porn', '*.sex', '*.xxx', '*.adult')
            New-ItemProperty -Path $root -Name 'URLBlocklist' -Value $urlList -PropertyType MultiString -Force | Out-Null
            New-ItemProperty -Path $root -Name 'ForceGoogleSafeSearch' -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'ForceYouTubeRestrict' -Value 2 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'DnsOverHttpsMode' -Value 'off' -PropertyType String -Force | Out-Null
            New-ItemProperty -Path $root -Name 'SavingBrowserHistoryDisabled' -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'IncognitoModeAvailability' -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'SyncDisabled' -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'BrowserSignin' -Value 0 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $root -Name 'BackgroundModeEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
        } catch {
            Write-GuardLog ("Khong ghi duoc policy " + $root + ": " + $_.Exception.Message) 'WARN'
        }
    }
}

function Remove-BrowserPolicies {
    foreach ($root in (Get-BrowserPolicyRoots)) {
        if (Test-Path $root) {
            try { Remove-Item -Path $root -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Set-FirefoxPolicies {
    param([string[]]$Domains)
    $dirs = @()
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ([string]::IsNullOrEmpty($base)) { continue }
        $dirs += (Join-Path $base 'Mozilla Firefox\distribution')
    }
    $block = @()
    foreach ($d in $Domains) { $block += ('*://*.' + $d + '/*') }
    $obj = @{
        policies = @{
            DNSOverHTTPS            = @{ Enabled = $false; Locked = $true }
            DisableTelemetry        = $true
            DisableFirefoxStudies   = $true
            DisablePocket           = $true
            DisableFormHistory      = $true
            OfferToSaveLogins       = $false
            PasswordManagerEnabled  = $false
            DontCheckDefaultBrowser = $true
            SanitizeOnShutdown      = @{ History = $true; Downloads = $true; FormData = $true; Cache = $true }
            WebsiteFilter           = @{ Block = $block }
            SearchEngines           = @{
                Default = 'Google'
            }
        }
    }
    $json = $obj | ConvertTo-Json -Depth 8
    foreach ($dir in $dirs) {
        try {
            if (Test-Path (Split-Path $dir -Parent)) {
                if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                Set-Content -Path (Join-Path $dir 'policies.json') -Value $json -Encoding UTF8 -Force
            }
        } catch {
            Write-GuardLog ("Khong ghi duoc policy Firefox: " + $_.Exception.Message) 'WARN'
        }
    }
}

function Remove-FirefoxPolicies {
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        $f = Join-Path $base 'Mozilla Firefox\distribution\policies.json'
        if (Test-Path $f) { try { Remove-Item $f -Force -ErrorAction SilentlyContinue } catch { } }
    }
}

# ---------------------------------------------------------------------------
# Khoa / chu ky
# ---------------------------------------------------------------------------
# Luu tru trang thai: registry tren Windows that; file JSON khi chay test tren
# he khac (NSFWGUARD_STATE_FILE). Moi gia tri deu la string.
function Get-StateValue {
    param([string]$Name)
    if ($script:UseFileState) {
        if (-not (Test-Path $env:NSFWGUARD_STATE_FILE)) { return $null }
        try {
            $o = Get-Content -Path $env:NSFWGUARD_STATE_FILE -Raw -Encoding UTF8 | ConvertFrom-Json
            $p = $o.PSObject.Properties[$Name]
            if ($p) { return $p.Value }
        } catch { }
        return $null
    }
    return (Get-ItemProperty -Path $script:RegPath -Name $Name -ErrorAction SilentlyContinue).$Name
}

function Set-StateValue {
    param([string]$Name, $Value)
    if ($script:UseFileState) {
        $o = [ordered]@{}
        if (Test-Path $env:NSFWGUARD_STATE_FILE) {
            try {
                $j = Get-Content -Path $env:NSFWGUARD_STATE_FILE -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($p in $j.PSObject.Properties) { $o[$p.Name] = $p.Value }
            } catch { }
        }
        $o[$Name] = [string]$Value
        $o | ConvertTo-Json -Compress | Set-Content -Path $env:NSFWGUARD_STATE_FILE -Encoding UTF8 -Force
        return
    }
    if (-not (Test-Path $script:RegPath)) { New-Item -Path $script:RegPath -Force | Out-Null }
    New-ItemProperty -Path $script:RegPath -Name $Name -Value $Value -PropertyType String -Force | Out-Null
}

function Remove-StateValue {
    param([string]$Name)
    if ($script:UseFileState) {
        if (-not (Test-Path $env:NSFWGUARD_STATE_FILE)) { return }
        try {
            $o = [ordered]@{}
            $j = Get-Content -Path $env:NSFWGUARD_STATE_FILE -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($p.Name -ne $Name) { $o[$p.Name] = $p.Value } }
            $o | ConvertTo-Json -Compress | Set-Content -Path $env:NSFWGUARD_STATE_FILE -Encoding UTF8 -Force
        } catch { }
        return
    }
    if (Test-Path $script:RegPath) {
        Remove-ItemProperty -Path $script:RegPath -Name $Name -Force -ErrorAction SilentlyContinue
    }
}

function Remove-StateStore {
    if ($script:UseFileState) {
        if (Test-Path $env:NSFWGUARD_STATE_FILE) { Remove-Item -Path $env:NSFWGUARD_STATE_FILE -Force -ErrorAction SilentlyContinue }
        return
    }
    if (Test-Path $script:RegPath) { Remove-Item -Path $script:RegPath -Recurse -Force -ErrorAction SilentlyContinue }
}

function Get-GuardKeyRaw {
    $k = Get-StateValue -Name 'Key'
    if ([string]::IsNullOrEmpty($k)) {
        $bytes = New-Object byte[] 32
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($bytes)
        $k = [Convert]::ToBase64String($bytes)
        Set-StateValue -Name 'Key' -Value $k
    }
    return $k
}

function Get-HmacHex {
    param([string]$Text)
    $key = [Convert]::FromBase64String((Get-GuardKeyRaw))
    $h = [Security.Cryptography.HMACSHA256]::new($key)
    try {
        $bytes = $h.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))
    } finally {
        $h.Dispose()
    }
    return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLower()
}

function Get-NowEpoch {
    return [int64][Math]::Floor(([DateTime]::UtcNow - [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds)
}

# Băm token mo khoa (khong phai HMAC: state da duoc ky rieng).
function Get-StrHashToken {
    param([string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))
        return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLower()
    } finally { $sha.Dispose() }
}

# Lay gio tu mang (2 nguon), chong chinh dong ho. Offline thi dung dong ho may
# nhung khong bao gio lui so voi moc da thay.
function Get-NetworkEpoch {
    foreach ($host_ in @('example.com', 'www.iana.org')) {
        try {
            $resp = Invoke-WebRequest -Uri ('http://' + $host_) -Method Head -TimeoutSec 4 -UseBasicParsing -ErrorAction Stop
            $d = $resp.Headers['Date']
            if ($d) {
                $dt = [DateTime]::Parse($d, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal)
                return [int64][Math]::Floor(($dt - [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds)
            }
        } catch { }
    }
    return 0
}

function Get-LockState {
    $raw = [string](Get-StateValue -Name 'LockState')
    $sig = [string](Get-StateValue -Name 'LockSig')

    # Ban sao du phong: neu registry bi xoa, doc tu file dong dau.
    $replica = Join-Path $script:GuardSealed 'lock.replica'
    if ([string]::IsNullOrEmpty($raw) -and (Test-Path $replica)) {
        try {
            $j = Get-Content -Path $replica -Raw -Encoding UTF8 | ConvertFrom-Json
            $raw = [string]$j.raw
            $sig = [string]$j.sig
        } catch { }
    }
    if ([string]::IsNullOrEmpty($raw)) { return $null }

    $state = @{ Valid = $false; Raw = $raw }
    foreach ($pair in $raw.Split(';')) {
        $kv = $pair.Split('=', 2)
        if ($kv.Count -eq 2) { $state[$kv[0]] = $kv[1] }
    }
    if (-not [string]::IsNullOrEmpty($sig)) {
        $calc = Get-HmacHex $raw
        if ($calc -eq $sig) { $state.Valid = $true }
    }
    return $state
}

function Set-LockState {
    param([hashtable]$Values)
    $order = @('V', 'LockedAt', 'Days', 'Penalty', 'Violations', 'MaxSeen', 'Unlock', 'TokenHash')
    $parts = @()
    foreach ($k in $order) {
        $v = ''
        if ($Values.ContainsKey($k)) { $v = [string]$Values[$k] }
        $parts += ($k + '=' + $v)
    }
    $raw = $parts -join ';'
    $sig = Get-HmacHex $raw
    Set-StateValue -Name 'LockState' -Value $raw
    Set-StateValue -Name 'LockSig' -Value $sig

    $replica = Join-Path $script:GuardSealed 'lock.replica'
    try {
        if (Test-Path (Split-Path $replica -Parent)) {
            [pscustomobject]@{ raw = $raw; sig = $sig } |
                ConvertTo-Json -Compress | Set-Content -Path $replica -Encoding UTF8 -Force
        }
    } catch { }
}

function Clear-LockState {
    Remove-StateValue -Name 'LockState'
    Remove-StateValue -Name 'LockSig'
    $replica = Join-Path $script:GuardSealed 'lock.replica'
    if (Test-Path $replica) { try { Remove-Item -Path $replica -Force -ErrorAction SilentlyContinue } catch { } }
}

# O day khong co thu vien chuan nao co the viet hoa duoc ma van "khong the crack".
# Muc tieu: khong the sua bang tay (HMAC), khong lui duoc dong ho (MaxSeen),
# va bat ky thao tac pha nao cung bi dem va cong them thoi gian.
function Get-EffectiveNow {
    $now = Get-NowEpoch
    $st = Get-LockState
    if ($st -and $st.ContainsKey('MaxSeen')) {
        $seen = [int64]$st['MaxSeen']
        if ($now -lt ($seen - 900)) {
            # Chi goi mang khi nghi ngo lui dong ho — tranh request moi chu ky.
            $seed = Get-NetworkEpoch
            if ($seed -gt $now) { $now = $seed }
            if ($now -lt ($seen - 900)) {
                Write-GuardLog ("Phat hien lui dong ho: now=$now maxSeen=$seen") 'WARN'
                $now = $seen
            }
        }
    }
    return $now
}

function Test-LockActive {
    $st = Get-LockState
    if (-not $st) { return $false }
    if (-not $st.Valid) {
        # Chu ky hong: KHONG tu khoa. Bo trang thai de khong bao gio khoa vinh vien.
        Write-GuardLog 'Chu ky trang thai khoa khong hop le — bo khoa (fail-open).' 'ERR'
        Clear-LockState
        return $false
    }
    if (-not $st.ContainsKey('Unlock')) { return $false }
    $unlock = [int64]$st['Unlock']
    if ($unlock -le 0) { return $false }
    return ((Get-EffectiveNow) -lt $unlock)
}

function Get-RemainingText {
    $st = Get-LockState
    if (-not $st -or -not $st.ContainsKey('Unlock')) { return 'khong co khoa' }
    $rem = [int64]$st['Unlock'] - (Get-EffectiveNow)
    if ($rem -le 0) { return 'da het han' }
    $d = [Math]::Floor($rem / 86400)
    $h = [Math]::Floor(($rem % 86400) / 3600)
    return ("$d ngay $h gio")
}

# ---------------------------------------------------------------------------
# Phat khi bi pha (dung chung giua lock.ps1 va Guard.ps1)
# ---------------------------------------------------------------------------
function Add-TamperPenalty {
    $st = Get-LockState
    if (-not $st -or -not $st.Valid) { return }
    $now = Get-EffectiveNow
    $unlock = 0
    if ($st.ContainsKey('Unlock')) { $unlock = [int64]$st['Unlock'] }
    if ($unlock -le $now) { return }

    $last = 0
    $lp = Get-StateValue -Name 'LastPenalty'
    if ($null -ne $lp -and "$lp" -ne '') { $last = [int64]$lp }
    if (($now - $last) -lt $script:PenaltyCooldown -and ($now - $last) -ge 0) { return }

    $penalty = 0
    if ($st.ContainsKey('Penalty')) { $penalty = [int64]$st['Penalty'] }
    $violations = 0
    if ($st.ContainsKey('Violations')) { $violations = [int64]$st['Violations'] }
    $lockedAt = 0
    if ($st.ContainsKey('LockedAt')) { $lockedAt = [int64]$st['LockedAt'] }
    $days = 1
    if ($st.ContainsKey('Days')) { $days = [int64]$st['Days'] }
    if ($lockedAt -le 0) { $lockedAt = $now }

    $penalty = [Math]::Min($penalty + $script:PenaltyStep, $script:PenaltyMax)
    $violations++

    $target = $lockedAt + ($days * 86400) + $penalty
    $cap = $lockedAt + $script:HardCap
    if ($target -gt $cap) { $target = $cap }
    # Neu phat day unlock ra sau tran cung thi van giu khoa them it nhat 1 phut.
    if ($target -lt ($now + 60)) { $target = [Math]::Min($now + 60, $cap) }

    $new = @{}
    foreach ($k in @('V', 'LockedAt', 'Days', 'TokenHash')) {
        if ($st.ContainsKey($k)) { $new[$k] = $st[$k] }
    }
    $new['LockedAt']  = [string]$lockedAt
    $new['Days']      = [string]$days
    $new['Penalty']   = [string]$penalty
    $new['Violations'] = [string]$violations
    $new['MaxSeen']   = [string][Math]::Max($now, [int64]($st['MaxSeen']))
    $new['Unlock']    = [string]$target
    Set-LockState -Values $new
    Set-StateValue -Name 'LastPenalty' -Value ([int64]$now)
    Write-GuardLog ("Phat do pha: violations=" + $violations + " penalty=" + $penalty + " unlock=" + $target) 'WARN'
}

# ---------------------------------------------------------------------------
# Scheduled tasks — hai neo doc lap, moi cai kiem tra/phuc hoi cai kia.
# ---------------------------------------------------------------------------
function Get-GuardScriptPath {
    return (Join-Path $script:GuardSealed 'Guard.ps1')
}

function Register-SingleGuardTask {
    param([string]$Name, [object[]]$Trigger)
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument (
        '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f (Get-GuardScriptPath)
    )
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::FromMinutes(10))
    Register-ScheduledTask -TaskName $Name -Action $action -Trigger $Trigger -Principal $principal `
        -Settings $settings -Description 'NSFWGuard: giam sat va phuc hoi cau hinh chan 18+.' -Force | Out-Null
}

function Install-GuardTasks {
    $once = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(1)) `
        -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration ([TimeSpan]::FromDays(3650))
    $atStart = New-ScheduledTaskTrigger -AtStartup
    $atLogon = New-ScheduledTaskTrigger -AtLogOn

    Register-SingleGuardTask -Name $script:TaskName -Trigger @($atStart, $once)

    $onceAlt = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(2)) `
        -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration ([TimeSpan]::FromDays(3650))
    Register-SingleGuardTask -Name $script:TaskNameAlt -Trigger @($atLogon, $onceAlt)
}

function Test-GuardTasks {
    try {
        $a = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction Stop
        $b = Get-ScheduledTask -TaskName $script:TaskNameAlt -ErrorAction Stop
        return (($a.State -ne 'Disabled') -and ($b.State -ne 'Disabled'))
    } catch { return $false }
}

function Remove-GuardTasks {
    foreach ($n in @($script:TaskName, $script:TaskNameAlt)) {
        try { Unregister-ScheduledTask -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue } catch { }
        try { & schtasks.exe /Delete /TN $n /F 2>$null | Out-Null } catch { }
    }
}
