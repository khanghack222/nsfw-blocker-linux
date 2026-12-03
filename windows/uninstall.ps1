#requires -Version 5.1
<#
    NSFWGuard — go cai dat.

    .\uninstall.ps1              # hoi xac nhan
    .\uninstall.ps1 -Yes         # khong hoi
    .\uninstall.ps1 -Token ABCD  # bat buoc khi dang bi khoa

    Chi go khoi hosts do NSFWGuard ghi (giua 2 marker), giu nguyen moi dong
    khac. DNS duoc khoi phuc tu ban sao luu luc cai.
#>
param(
    [switch]$Yes,
    [string]$Token = ''
)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libCandidates = @(
    (Join-Path $here 'lib\Common.ps1'),
    (Join-Path $env:SystemRoot 'System32\NSFWGuard\Common.ps1')
)
$lib = $libCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $lib) {
    Write-Host 'Khong tim thay Common.ps1. Neu NSFWGuard da bi xoa tay, kiem tra:' -ForegroundColor Yellow
    Write-Host '  C:\Windows\System32\NSFWGuard'
    exit 1
}
. $lib

Assert-Admin

if (Test-LockActive) {
    $st = Get-LockState
    $ok = $false
    if ($Token -ne '' -and $st -and $st.ContainsKey('TokenHash')) {
        if ((Get-StrHashToken $Token.Trim().ToUpper()) -eq $st['TokenHash']) { $ok = $true }
    }
    if (-not $ok) {
        Write-Host ''
        Write-Host ('  Dang bi khoa, con ' + (Get-RemainingText) + '.') -ForegroundColor Yellow
        Write-Host '  Can token de go. Xem lai: .\lock.ps1 -Token'
        Write-Host '  Hoac cho het han.'
        Write-Host ''
        if ($Token -ne '') { Write-GuardLog 'Go cai that bai: sai token.' 'WARN' }
        exit 1
    }
}

if (-not $Yes) {
    Write-Host ''
    Write-Host '  Se go: hosts block, firewall rules, DNS gia dinh, browser policy, scheduled tasks.' -ForegroundColor Yellow
    $ans = Read-Host '  Go cai dat? (y/N)'
    if ($ans -notmatch '^(y|Y)$') { Write-Host '  Huy.'; exit 0 }
}

Write-Step '[1/6] Dung va xoa scheduled task...'
Remove-GuardTasks
Write-Ok 'da xoa NSFWGuardGuard + NSFWGuardGuardAlt'

Write-Step '[2/6] Khoi phuc hosts...'
if (Remove-HostsBlock) { Write-Ok 'da go khoi chan trong hosts (cac dong khac giu nguyen)' }
else { Write-Warn2 'khong ghi duoc hosts — mo bang Notepad (admin) va xoa khoi giua 2 marker' }

Write-Step '[3/6] Khoi phuc DNS...'
Restore-DnsSettings
Write-Ok 'da tra DNS tu dns-backup.json (neu co)'
try { ipconfig /flushdns | Out-Null } catch { }

Write-Step '[4/6] Go firewall + policy...'
Remove-FirewallRules
Write-Ok 'da go rule NSFWGuard-*'
Remove-BrowserPolicies
Write-Ok 'da go policy Chrome / Edge / Brave / Chromium'
Remove-FirefoxPolicies
Write-Ok 'da go policy Firefox'
try {
    $p = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
    if (Test-Path $p) { New-ItemProperty -Path $p -Name 'EnableAutoDoh' -Value 1 -PropertyType DWord -Force | Out-Null }
} catch { }

Write-Step '[5/6] Xoa trang thai...'
Clear-LockState
Remove-StateStore
Write-Ok 'da xoa HKLM\SOFTWARE\NSFWGuard'

Write-Step '[6/6] Xoa file...'
foreach ($p in @($script:GuardRoot, $script:GuardSealed)) {
    if (Test-Path $p) {
        try { Remove-Item -Path $p -Recurse -Force -ErrorAction Stop } catch {
            Write-Warn2 ('khong xoa duoc ' + $p + ' — co the dang bi khoa boi process khac')
        }
    }
}
Write-Ok 'da xoa C:\ProgramData\NSFWGuard va C:\Windows\System32\NSFWGuard'

Write-Host ''
Write-Host '  Da go xong. Khoi dong lai trinh duyet.' -ForegroundColor Green
Write-Host ''
exit 0
