#requires -Version 5.1
<#
    NSFWGuard — bao cao tinh trang.
    .\status.ps1
#>
param([switch]$Json)

$ErrorActionPreference = 'SilentlyContinue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libCandidates = @(
    (Join-Path $here 'lib\Common.ps1'),
    (Join-Path $env:SystemRoot 'System32\NSFWGuard\Common.ps1')
)
$lib = $libCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $lib) { Write-Host 'Khong tim thay Common.ps1.' -ForegroundColor Red; exit 1 }
. $lib

$installed  = Test-Path (Join-Path $script:GuardSealed 'Guard.ps1')
$tasksOk    = Test-GuardTasks
$hostsOk    = Test-HostsBlockPresent
$fwOk       = Test-FirewallRules
$dnsOk      = Test-DnsHealth
$st         = Get-LockState
$locked     = Test-LockActive
$domains    = @(Get-BlockDomains)

$dnsServers = @()
foreach ($a in (Get-DnsTargetAdapters)) {
    try { $dnsServers += @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses } catch { }
}

$lastRun = 0; $lastTamper = 0
$lr = Get-StateValue -Name 'LastRun'
if ($null -ne $lr -and "$lr" -ne '') { $lastRun = [int64]$lr }
$lt = Get-StateValue -Name 'LastTamper'
if ($null -ne $lt -and "$lt" -ne '') { $lastTamper = [int64]$lt }

if ($Json) {
    [ordered]@{
        installed   = [bool]$installed
        domains     = $domains.Count
        tasks       = [bool]$tasksOk
        hosts       = [bool]$hostsOk
        firewall    = [bool]$fwOk
        dnsHealthy  = [bool]$dnsOk
        dnsServers  = $dnsServers
        locked      = [bool]$locked
        lockValid   = [bool]($st -and $st.Valid)
        remaining   = (Get-RemainingText)
        violations  = $(if ($st -and $st.ContainsKey('Violations')) { [int64]$st['Violations'] } else { 0 })
        lastRun     = $lastRun
        lastTamper  = $lastTamper
    } | ConvertTo-Json -Compress
    exit 0
}

function Line([string]$Label, [string]$Value, [string]$Color = 'Gray') {
    Write-Host ('  {0,-14}: ' -f $Label) -NoNewline
    Write-Host $Value -ForegroundColor $Color
}

Write-Host ''
Write-Host '  NSFWGuard — Windows 10/11' -ForegroundColor Cyan
Write-Host '  ------------------------------------------------'
if ($installed) { Line 'Cai dat' 'co' 'Green' } else { Line 'Cai dat' 'KHONG (chua chay install.ps1)' 'Red' }

$cnt = $(if ($hostsOk) { ('' + $domains.Count + ' muc') } else { 'THIEU khoi chan' })
if ($hostsOk) { Line 'Hosts' $cnt 'Green' } else { Line 'Hosts' $cnt 'Red' }

if ($fwOk) { Line 'Firewall' 'du rule (DoT + resolver)' 'Green' } else { Line 'Firewall' 'THIEU rule' 'Yellow' }

if ($tasksOk) { Line 'Task' '2 neo dang bat' 'Green' } else { Line 'Task' 'THIEU / bi tat' 'Red' }

if ($dnsServers.Count -gt 0) { Line 'DNS' ($dnsServers -join ', ') } else { Line 'DNS' 'khong doc duoc' }
if ($dnsOk) { Line 'Mang' 'phan giai binh thuong' 'Green' } else { Line 'Mang' 'KHONG phan giai duoc' 'Red' }

if (-not $st) {
    Line 'Khoa' 'khong co'
} elseif (-not $st.Valid) {
    Line 'Khoa' 'trang thai hong chu ky (tu bo khoa)' 'Yellow'
} elseif ($locked) {
    Line 'Khoa' ('DANG BAT — con ' + (Get-RemainingText)) 'Yellow'
} else {
    Line 'Khoa' 'da het han'
}

if ($lastRun -gt 0) {
    Line 'Lan chay cuoi' ([DateTimeOffset]::FromUnixTimeSeconds($lastRun).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss'))
} else {
    Line 'Lan chay cuoi' 'chua chay'
}
$stale = $true
if ($lastRun -gt 0) {
    $age = (Get-NowEpoch) - $lastRun
    if ($age -ge 0 -and $age -lt 1200) { $stale = $false }
}
if ($tasksOk -and $stale) {
    Line 'Canh bao' 'guard khong chay trong 20 phut — kiem tra Task Scheduler' 'Red'
}
$dnsOpt = Get-StateValue -Name 'DnsOptOut'
if ("$dnsOpt" -eq '1') { Line 'DNS opt-out' 'dang bat (khong doi DNS cua may)' 'Yellow' }
Line 'Vi pham' ([string]$lastTamper + ' (lan chay gan nhat)')

if (Test-Path $script:LogFile) {
    Write-Host '  ------------------------------------------------'
    Write-Host '  Log gan nhat:' -ForegroundColor DarkGray
    Get-Content -Path $script:LogFile -Tail 8 | ForEach-Object { Write-Host ('    ' + $_) -ForegroundColor DarkGray }
}
Write-Host ''
exit 0
