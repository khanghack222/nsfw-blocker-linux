#requires -Version 5.1
<#
    NSFWGuard — cai dat tren Windows 10 / 11.
    Chay trong PowerShell (Run as administrator):
        powershell -ExecutionPolicy Bypass -File .\install.ps1
#>
param(
    [switch]$SkipDns
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $repo 'lib\Common.ps1')

Assert-Admin

Write-Step '[1/7] Kiem tra moi truong...'
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Err2 'Can PowerShell 5.1 tro len.'
    exit 1
}
$isWin11 = ([Environment]::OSVersion.Version.Build -ge 22000)
Write-Ok ('Windows build ' + [Environment]::OSVersion.Version.Build + $(if ($isWin11) { ' (11)' } else { ' (10)' }))

Write-Step '[2/7] Tao thu muc va phan quyen...'
Initialize-GuardFolders
Write-Ok $script:GuardRoot
Write-Ok $script:GuardSealed

Write-Step '[3/7] Dong dau ban sao script...'
$sealDir = Join-Path $script:GuardSealed 'seal'
if (-not (Test-Path $sealDir)) { New-Item -ItemType Directory -Path $sealDir -Force | Out-Null }

foreach ($f in @('Common.ps1', 'Guard.ps1')) {
    $src = Join-Path $repo ('lib\' + $f)
    if ($f -eq 'Guard.ps1') { $src = Join-Path $repo 'Guard.ps1' }
    if (-not (Test-Path $src)) { Write-Err2 ('Thieu file: ' + $src); exit 1 }
    Copy-Item -Path $src -Destination (Join-Path $script:GuardSealed $f) -Force
    Copy-Item -Path $src -Destination (Join-Path $sealDir $f) -Force
}

$domainsSrc = Join-Path $repo 'config\domains.txt'
if (-not (Test-Path $domainsSrc)) { Write-Err2 ('Thieu file: ' + $domainsSrc); exit 1 }
Copy-Item -Path $domainsSrc -Destination $script:ConfigFile -Force
Copy-Item -Path $domainsSrc -Destination (Join-Path $sealDir 'domains.txt') -Force

function Get-StrHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLower()
    } finally { $sha.Dispose() }
}

$files = @()
foreach ($f in @('Common.ps1', 'Guard.ps1')) {
    $p = Join-Path $sealDir $f
    $files += [pscustomobject]@{ name = $f; sha256 = (Get-StrHash ([IO.File]::ReadAllText($p))) }
}
[pscustomobject]@{ version = 1; files = $files } |
    ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $sealDir 'manifest.json') -Encoding UTF8 -Force
Write-Ok ('dong dau ' + $files.Count + ' file')

# Dong dau lai phan quyen sau khi ghi (icacls o buoc 2 chay truoc khi co file).
foreach ($p in @($script:GuardRoot, $script:GuardSealed)) {
    try { & icacls $p /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' 'Users:(OI)(CI)RX' /T /C 2>$null | Out-Null } catch { }
}

Write-Step '[4/7] Ghi khoi chan vao hosts...'
$domains = @(Get-BlockDomains)
if ($domains.Count -lt 50) { Write-Err2 ('Danh sach qua ngan (' + $domains.Count + ' muc).'); exit 1 }
if (Set-HostsBlock -Domains $domains) {
    Write-Ok ($domains.Count.ToString() + ' ten mien -> hosts (chi trong khoi NSFWGuard)')
} else {
    Write-Err2 'Khong ghi duoc hosts. Chay lai voi quyen Administrator.'
}

Write-Step '[5/7] Firewall + DoH + policy trinh duyet...'
Install-FirewallRules
if (Test-FirewallRules) { Write-Ok 'chan DoT 853 + resolver cong cong' } else { Write-Warn2 'khong tao duoc rule firewall (co the do policy cong ty)' }

Set-DohDisabled
Write-Ok 'tat DoH tu dong cua Windows (Dnscache)'

Set-BrowserPolicies -Domains $domains
Write-Ok 'policy Chrome / Edge / Brave / Chromium'

Set-FirefoxPolicies -Domains $domains
Write-Ok 'policy Firefox (neu da cai)'

Write-Step '[6/7] DNS...'
if ($SkipDns) {
    Set-StateValue -Name 'DnsOptOut' -Value '1'
    Write-Warn2 'bo qua doi DNS theo yeu cau (-SkipDns) — guard cung se khong doi lai'
} else {
    Remove-StateValue -Name 'DnsOptOut'
    if (Set-FamilyDnsSafe) {
        Write-Ok ('DNS -> ' + ($script:DnsPrimary -join ', ') + ' (co kiem tra mang truoc/sau)')
    } else {
        Write-Warn2 'khong doi DNS: mang khong phan giai duoc bang DNS hien tai, hoac DNS moi khong tra loi.'
        Write-Warn2 'Lop chan van hoat dong qua hosts + policy trinh duyet.'
    }
}

# Rule chan resolver cong cong chi hop le khi DNS da la DNS gia dinh.
Install-FirewallRules
if (Test-FirewallRules) { Write-Ok 'firewall da dong bo voi trang thai DNS' }

Write-Step '[7/7] Tao scheduled task (2 neo doc lap)...'
try {
    Install-GuardTasks
    if (Test-GuardTasks) { Write-Ok 'NSFWGuardGuard (5 phut) + NSFWGuardGuardAlt (15 phut / logon)' }
    else { Write-Warn2 'da tao task nhung khong xac minh duoc' }
} catch {
    Write-Err2 ('Tao task that bai: ' + $_.Exception.Message)
    Write-Warn2 'Lop chan van chay, nhung khong tu phuc hoi. Kiem tra Task Scheduler.'
}

Set-StateValue -Name 'InstalledAt' -Value ([int64](Get-NowEpoch))
Set-StateValue -Name 'Version' -Value '1'
Set-StateValue -Name 'LastRun' -Value ([int64](Get-NowEpoch))

Write-Host ''
Write-Host 'Hoan tat.' -ForegroundColor Green
Write-Host '  Kiem tra : powershell -ExecutionPolicy Bypass -File .\status.ps1'
Write-Host '  Khoa     : powershell -ExecutionPolicy Bypass -File .\lock.ps1 -Days 30'
Write-Host '  Go cai   : powershell -ExecutionPolicy Bypass -File .\uninstall.ps1'
Write-Host ''
Write-Host 'Khoi dong lai Chrome/Edge/Firefox de policy co hieu luc.' -ForegroundColor Yellow
