#requires -Version 5.1
# NSFWGuard — vong lap giam sat.
#
# Chay bang Task Scheduler (SYSTEM), 5 phut/lan. Moi lan:
#   1. tu phuc hoi script tu ban dong dau (seal)
#   2. kiem tra hosts, firewall, DNS, policy trinh duyet
#   3. cai lai cai gi bi go, dem vi pham, cong thoi gian khoa neu dang lock
#
# Nguyen tac an toan:
#   - khong bao gio dong vao vung hosts ngoai marker cua minh
#   - khong bao gio doi DNS khi mang dang khong phan giai duoc
#   - khong restart adapter, khong dung dich vu mang
#   - loi o bat ky buoc nao -> ghi log, di tiep, khong lam gi khac
$ErrorActionPreference = 'SilentlyContinue'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$sealDir = Join-Path $root 'seal'

# --- Tu phuc hoi tu ban dong dau -------------------------------------------
function Get-StrHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLower()
    } finally { $sha.Dispose() }
}

$manifestPath = Join-Path $sealDir 'manifest.json'
if (Test-Path $manifestPath) {
    try {
        $manifest = Get-Content -Path $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($entry in @($manifest.files)) {
            $target = Join-Path $root $entry.name
            $sealed = Join-Path $sealDir $entry.name
            if (-not (Test-Path $sealed)) { continue }
            $actual = ''
            if (Test-Path $target) {
                $actual = Get-StrHash ([IO.File]::ReadAllText($target))
            }
            if ($actual -ne $entry.sha256) {
                Copy-Item -Path $sealed -Destination $target -Force -ErrorAction Stop
            }
        }
    } catch { }
}

. (Join-Path $root 'Common.ps1')

if (-not (Test-IsAdmin)) { exit 0 }

Initialize-GuardFolders
Write-GuardLog 'guard cycle start'

$tamper = 0

# --- 1. Hosts ---------------------------------------------------------------
function Get-ExpectedHostsBlock {
    param([string[]]$Domains)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($script:HostsBegin)
    [void]$sb.AppendLine('# Sinh tu dong boi NSFWGuard. Dung sua tay.')
    foreach ($d in $Domains) { [void]$sb.AppendLine('0.0.0.0 ' + $d) }
    [void]$sb.AppendLine($script:HostsEnd)
    return $sb.ToString()
}

$domains = @(Get-BlockDomains)
if ($domains.Count -lt 50) {
    # Danh sach bi xoa hoac bi cat: lay lai tu ban dong dau.
    $sealedCfg = Join-Path $sealDir 'domains.txt'
    if (Test-Path $sealedCfg) {
        Copy-Item -Path $sealedCfg -Destination $script:ConfigFile -Force -ErrorAction SilentlyContinue
        $domains = @(Get-BlockDomains)
    }
    if ($domains.Count -ge 50) { $tamper++ } else { Write-GuardLog 'Thieu domains.txt, bo qua hosts.' 'ERR' }
}

if ($domains.Count -ge 50) {
    $expected = Get-ExpectedHostsBlock -Domains $domains
    $have = ''
    if (Test-Path $script:HostsFile) {
        $text = [IO.File]::ReadAllText($script:HostsFile)
        $i = $text.IndexOf($script:HostsBegin)
        $j = $text.IndexOf($script:HostsEnd)
        if ($i -ge 0 -and $j -gt $i) {
            $have = $text.Substring($i, ($j - $i) + $script:HostsEnd.Length)
        }
    }
    if ((Get-StrHash $have) -ne (Get-StrHash $expected)) {
        if (Set-HostsBlock -Domains $domains) {
            Write-GuardLog 'hosts bi lech — da ghi lai khoi chan.' 'WARN'
            $tamper++
        }
    }
}

# --- 2. Firewall ------------------------------------------------------------
if (-not (Test-FirewallRules)) {
    Install-FirewallRules
    if (Test-FirewallRules) { Write-GuardLog 'firewall thieu rule — da cai lai.' 'WARN'; $tamper++ }
}

# --- 3. Browser policies ----------------------------------------------------
if ($domains.Count -ge 50) {
    $policyOk = $true
    foreach ($p in (Get-BrowserPolicyRoots)) {
        if (-not (Test-Path $p)) { $policyOk = $false; break }
        $v = @((Get-ItemProperty -Path $p -Name 'URLBlocklist' -ErrorAction SilentlyContinue).URLBlocklist)
        # domains + 4 TLD (*.porn/*.sex/*.xxx/*.adult)
        if ($v.Count -lt ($domains.Count + 4)) { $policyOk = $false; break }
        if (-not ($v -contains '*.porn')) { $policyOk = $false; break }
    }
    if (-not $policyOk) {
        Set-BrowserPolicies -Domains $domains
        Write-GuardLog 'policy trinh duyet thieu — da cai lai.' 'WARN'
        $tamper++
    }
    if (-not (Test-DohDisabled)) {
        Set-DohDisabled
        Write-GuardLog 'DoH bi bat lai — da tat.' 'WARN'
        $tamper++
    }
}

# --- 4. Firefox -------------------------------------------------------------
$ffMissing = $false
foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
    if (-not $base) { continue }
    $dist = Join-Path $base 'Mozilla Firefox\distribution'
    if (-not (Test-Path (Split-Path $dist -Parent))) { continue }
    $pf = Join-Path $dist 'policies.json'
    if (-not (Test-Path $pf)) { $ffMissing = $true; break }
    # Kiem tra noi dung: file ton tai nhung bi ghi de = policy da mat.
    $ffText = Get-Content -Path $pf -Raw -ErrorAction SilentlyContinue
    if ("$ffText" -notmatch 'pornhub\.com' -or "$ffText" -notmatch 'WebsiteFilter') {
        $ffMissing = $true
        break
    }
}
if ($ffMissing) {
    Set-FirefoxPolicies -Domains $domains
    Write-GuardLog 'policy Firefox bi go — da cai lai.' 'WARN'
    $tamper++
}

# --- 5. DNS (chi thu 15 phut/lan) -------------------------------------------
$dnsOptOut = Get-StateValue -Name 'DnsOptOut'
if ("$dnsOptOut" -eq '1') {
    Write-GuardLog 'DNS opt-out dang bat — bo qua buoc doi DNS.' 'WARN'
} else {
$lastDnsTry = 0
$lt = Get-StateValue -Name 'LastDnsTry'
if ($null -ne $lt -and "$lt" -ne '') { $lastDnsTry = [int64]$lt }
$nowEpoch = Get-NowEpoch
if ((($nowEpoch - $lastDnsTry) -ge 900) -or (($nowEpoch - $lastDnsTry) -lt 0)) {
    Set-StateValue -Name 'LastDnsTry' -Value ([int64]$nowEpoch)
    $dnsOk = $true
    $targets = @(Get-DnsTargetAdapters)
    foreach ($a in $targets) {
        $cur = @()
        try { $cur = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses } catch { continue }
        if ($cur.Count -ne $script:DnsPrimary.Count) { $dnsOk = $false; break }
        for ($k = 0; $k -lt $script:DnsPrimary.Count; $k++) {
            if ($cur[$k] -ne $script:DnsPrimary[$k]) { $dnsOk = $false; break }
        }
        if (-not $dnsOk) { break }
    }
    if (-not $dnsOk) {
        if (Set-FamilyDnsSafe) {
            Write-GuardLog 'DNS bi doi — da dat lai DNS gia dinh.' 'WARN'
            $tamper++
        }
    }
}
}

# Rule chan resolver phu thuoc DNS hien tai: kiem tra lai sau buoc DNS.
if (-not (Test-FirewallRules)) {
    Install-FirewallRules
    if (Test-FirewallRules) { Write-GuardLog 'firewall cap nhat theo trang thai DNS.' 'WARN'; $tamper++ }
}

# --- 6. Scheduled tasks (neo) ----------------------------------------------
if (-not (Test-GuardTasks)) {
    try { Install-GuardTasks; Write-GuardLog 'task bi go — da tao lai.' 'WARN'; $tamper++ } catch { }
}

# --- 7. Lock ----------------------------------------------------------------
if (Test-LockActive) {
    $st = Get-LockState
    if ($st -and $st.Valid) {
        $now = Get-EffectiveNow
        $seen = 0
        if ($st.ContainsKey('MaxSeen')) { $seen = [int64]$st['MaxSeen'] }
        if (($now - $seen) -ge 300) {
            $st['MaxSeen'] = [string]$now
            Set-LockState -Values $st
        }
        if ($tamper -gt 0) { Add-TamperPenalty }
        Write-GuardLog ('lock dang bat, con ' + (Get-RemainingText))
    }
} elseif ($tamper -gt 0) {
    Write-GuardLog ("co $tamper thay doi trai phep (khong co lock, chi ghi log).") 'WARN'
}

Set-StateValue -Name 'LastRun' -Value ([int64](Get-NowEpoch))
Set-StateValue -Name 'LastTamper' -Value ([int64]$tamper)
Write-GuardLog ("guard cycle end, tamper=$tamper")
exit 0
