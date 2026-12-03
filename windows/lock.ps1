#requires -Version 5.1
<#
    NSFWGuard — che do cai nghien (lock).

    Khoa     : .\lock.ps1 -Days 30
    Kiem tra : .\lock.ps1 -Status
    Xem token: .\lock.ps1 -Token
    Mo khoa  : .\lock.ps1 -Unlock <token>

    Khong bao gio tu khoa vinh vien: tran 365 ngay, phat toi da 7 ngay,
    va trang thai hong chu ky thi tu bo khoa (fail-open).
#>
param(
    [int]$Days = 0,
    [switch]$Status,
    [switch]$Token,
    [string]$Unlock = '',
    [switch]$Json
)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libCandidates = @(
    (Join-Path $here 'lib\Common.ps1'),
    (Join-Path $env:SystemRoot 'System32\NSFWGuard\Common.ps1')
)
$lib = $libCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $lib) { Write-Host 'Khong tim thay Common.ps1.' -ForegroundColor Red; exit 1 }
. $lib

function Show-State {
    $st = Get-LockState
    $installed = Test-Path $script:GuardSealed
    if ($Json) {
        $o = [ordered]@{
            installed = [bool]$installed
            locked    = [bool](Test-LockActive)
            valid     = [bool]($st -and $st.Valid)
            remaining = (Get-RemainingText)
            violations = 0
            penalty   = 0
            unlockAt  = 0
        }
        if ($st) {
            if ($st.ContainsKey('Violations')) { $o.violations = [int64]$st['Violations'] }
            if ($st.ContainsKey('Penalty'))    { $o.penalty    = [int64]$st['Penalty'] }
            if ($st.ContainsKey('Unlock'))     { $o.unlockAt   = [int64]$st['Unlock'] }
        }
        $o | ConvertTo-Json -Compress
        return
    }
    Write-Host ''
    Write-Host '  NSFWGuard' -ForegroundColor Cyan
    Write-Host ('  Cai dat      : ' + $(if ($installed) { 'co' } else { 'khong' }))
    if (-not $st) {
        Write-Host '  Khoa         : khong co'
    } elseif (-not $st.Valid) {
        Write-Host '  Khoa         : trang thai hong chu ky (se tu bo khoa)' -ForegroundColor Yellow
    } elseif (Test-LockActive) {
        $v = 0; $p = 0
        if ($st.ContainsKey('Violations')) { $v = [int64]$st['Violations'] }
        if ($st.ContainsKey('Penalty'))    { $p = [int64]$st['Penalty'] }
        Write-Host ('  Khoa         : DANG BAT, con ' + (Get-RemainingText)) -ForegroundColor Yellow
        Write-Host ('  Vi pham      : ' + $v + ' lan, phat them ' + [Math]::Round($p / 86400, 2) + ' ngay')
    } else {
        Write-Host '  Khoa         : da het han'
    }
    if (Test-Path $script:LogFile) {
        $last = (Get-Item $script:LogFile).LastWriteTime
        Write-Host ('  Log          : ' + $script:LogFile + ' (cap nhat ' + $last.ToString('HH:mm:ss') + ')')
    }
    Write-Host ''
}

if ($Status -or ($Days -eq 0 -and -not $Token -and $Unlock -eq '')) {
    Show-State
    exit 0
}

if ($Token) {
    Assert-Admin
    $t = Get-StateValue -Name 'RecoveryToken'
    if ([string]::IsNullOrEmpty($t)) {
        Write-Host 'Khong co token (chua khoa bao gio, hoac da mo khoa).' -ForegroundColor Yellow
        exit 1
    }
    Write-Host ''
    Write-Host ('  Token mo khoa: ' + $t) -ForegroundColor Cyan
    Write-Host '  Ghi ra giay. Dung de mo khoa hoac go cai dat khi dang bi khoa.'
    Write-Host ''
    exit 0
}

if ($Unlock -ne '') {
    Assert-Admin
    $st = Get-LockState
    if (-not $st -or -not $st.Valid) {
        Write-Host 'Khong co khoa hop le de mo.' -ForegroundColor Yellow
        exit 1
    }
    $hash = (Get-StrHashToken $Unlock.Trim().ToUpper())
    if (-not $st.ContainsKey('TokenHash') -or $st['TokenHash'] -ne $hash) {
        Write-GuardLog 'Sai token mo khoa.' 'WARN'
        if (Test-LockActive) { Add-TamperPenalty }
        Write-Host 'Token sai.' -ForegroundColor Red
        exit 1
    }
    Clear-LockState
    try { Remove-StateValue -Name 'RecoveryToken' } catch { }
    Write-GuardLog 'Da mo khoa bang token.'
    Write-Host ''
    Write-Host '  Da mo khoa. Lop chan 18+ van hoat dong.' -ForegroundColor Green
    Write-Host '  Muon go han: .\uninstall.ps1'
    Write-Host ''
    exit 0
}

# --- Tao khoa ---------------------------------------------------------------
Assert-Admin

if ($Days -lt 1) { $Days = 1 }
if ($Days -gt 365) { $Days = 365 }

$existing = Get-LockState
if ($existing -and $existing.Valid -and (Test-LockActive)) {
    Write-Host ''
    Write-Host ('  Da dang khoa, con ' + (Get-RemainingText)) -ForegroundColor Yellow
    Write-Host '  Khong the dat lai khi khoa chua het han.'
    Write-Host ''
    exit 1
}

$alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
$chars = New-Object char[] 16
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$buf = New-Object byte[] 16
$rng.GetBytes($buf)
for ($i = 0; $i -lt 16; $i++) { $chars[$i] = $alphabet[$buf[$i] % $alphabet.Length] }
$plain = -join $chars

$now = Get-EffectiveNow
$state = @{
    V          = '1'
    LockedAt   = [string]$now
    Days       = [string]$Days
    Penalty    = '0'
    Violations = '0'
    MaxSeen    = [string]$now
    Unlock     = [string]($now + ($Days * 86400))
    TokenHash  = (Get-StrHashToken $plain)
}
Set-LockState -Values $state
Set-StateValue -Name 'RecoveryToken' -Value $plain

$check = Get-LockState
if (-not $check -or -not $check.Valid) {
    Write-Host 'Loi: khong ky duoc trang thai khoa. Da huy khoa.' -ForegroundColor Red
    Clear-LockState
    exit 1
}

Clear-Host
Write-Host ''
Write-Host '  ============================================' -ForegroundColor Yellow
Write-Host ('   KHOA ' + $Days + ' NGAY — TOKEN MO KHOA') -ForegroundColor Yellow
Write-Host '  ============================================' -ForegroundColor Yellow
Write-Host ''
Write-Host ('      ' + $plain) -ForegroundColor Cyan
Write-Host ''
Write-Host '  Ghi token ra giay NGAY BAY GIO.'
Write-Host '  Khong co token: phai cho het han hoac go tay bang quyen admin.'
Write-Host ('  Het han luc: ' + ([DateTimeOffset]::FromUnixTimeSeconds([int64]$state.Unlock).ToLocalTime().ToString('yyyy-MM-dd HH:mm')))
Write-Host ''
Write-GuardLog ('Da khoa ' + $Days + ' ngay.')
exit 0
