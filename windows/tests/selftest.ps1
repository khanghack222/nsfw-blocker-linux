#requires -Version 5.1
<#
    Self-test cho lop trang thai + hosts cua NSFWGuard.
    Chay duoc ca tren Windows (PowerShell 5.1) va tren Linux/macOS co pwsh:
        pwsh -NoProfile -File windows/tests/selftest.ps1

    Khong cham vao registry, hosts, DNS hay firewall that: moi thu chay trong
    thu muc tam voi backend file (NSFWGUARD_STATE_FILE).
#>
param()

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$common = Join-Path $repo 'windows\lib\Common.ps1'
if (-not (Test-Path $common)) {
    $common = Join-Path $repo 'windows/lib/Common.ps1'
}
if (-not (Test-Path $common)) {
    Write-Host "FAIL khong tim thay windows/lib/Common.ps1" -ForegroundColor Red
    exit 1
}

$base = Join-Path ([IO.Path]::GetTempPath()) ('nsfwguard-selftest-' + [guid]::NewGuid().ToString('N'))
foreach ($d in @(
        (Join-Path $base 'pd'),
        (Join-Path $base 'win'),
        (Join-Path $base 'win/System32/NSFWGuard')
    )) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

$env:ProgramData = Join-Path $base 'pd'
$env:SystemRoot = Join-Path $base 'win'
$env:NSFWGUARD_STATE_FILE = Join-Path $base 'state.json'

$script:fail = 0
function Check([string]$Name, [bool]$Condition) {
    if ($Condition) {
        Write-Host "  OK   $Name"
    } else {
        Write-Host "  FAIL $Name" -ForegroundColor Red
        $script:fail++
    }
}

try {
    . $common

    Write-Host '[1] ky va doc trang thai'
    $k1 = Get-GuardKeyRaw
    Check 'khoa on dinh' ($k1 -eq (Get-GuardKeyRaw))
    Check 'hmac 64 hex' ((Get-HmacHex 'abc').Length -eq 64)
    Check 'hmac on dinh' ((Get-HmacHex 'abc') -eq (Get-HmacHex 'abc'))
    Check 'hmac phan biet input' ((Get-HmacHex 'abc') -ne (Get-HmacHex 'abd'))

    $now = Get-NowEpoch
    Set-LockState -Values @{
        V = '1'; LockedAt = [string]$now; Days = '30'; Penalty = '0'; Violations = '0'
        MaxSeen = [string]$now; Unlock = [string]($now + 30 * 86400)
        TokenHash = (Get-StrHashToken 'ABCDEFGH23456789')
    }
    $st = Get-LockState
    Check 'state hop le' ($st -and $st.Valid)
    Check 'state dang khoa' (Test-LockActive)
    Check 'con ~30 ngay' ((Get-RemainingText) -match '^29 ngay|^30 ngay')

    Write-Host '[2] chong sua trang thai'
    $raw = Get-StateValue -Name 'LockState'
    Set-StateValue -Name 'LockState' -Value ($raw -replace 'Days=30', 'Days=365')
    $st = Get-LockState
    Check 'sua raw -> chu ky hong' ($st -and -not $st.Valid)
    Check 'chu ky hong -> mo khoa (fail-open)' (-not (Test-LockActive))
    Check 'da xoa state hong' ($null -eq (Get-LockState))

    Write-Host '[3] ban sao du phong'
    Set-LockState -Values @{
        V = '1'; LockedAt = [string]$now; Days = '10'; Penalty = '0'; Violations = '0'
        MaxSeen = [string]$now; Unlock = [string]($now + 10 * 86400); TokenHash = 'x'
    }
    Check 'replica duoc ghi' (Test-Path (Join-Path $script:GuardSealed 'lock.replica'))
    Remove-StateValue -Name 'LockState'
    Remove-StateValue -Name 'LockSig'
    $st = Get-LockState
    Check 'doc tu replica khi mat registry' ($st -and $st.Valid)

    Write-Host '[4] phat khi bi pha'
    $before = [int64]$st['Penalty']
    Add-TamperPenalty
    $st = Get-LockState
    Check 'phat +1 ngay' ([int64]$st['Penalty'] -eq ($before + 86400))
    Check 'vi pham = 1' ([int64]$st['Violations'] -eq 1)
    Add-TamperPenalty
    $st = Get-LockState
    Check 'cooldown chan phat lien tiep' ([int64]$st['Penalty'] -eq 86400)

    for ($i = 0; $i -lt 10; $i++) {
        Set-StateValue -Name 'LastPenalty' -Value '1'
        Add-TamperPenalty
    }
    $st = Get-LockState
    Check 'phat cap 7 ngay' ([int64]$st['Penalty'] -eq 604800)
    Check 'khong vuot tran 365 ngay' ([int64]$st['Unlock'] -le ([int64]$st['LockedAt'] + 31536000))

    Write-Host '[5] het han + lui dong ho'
    Set-LockState -Values @{
        V = '1'; LockedAt = [string]($now - 40 * 86400); Days = '30'; Penalty = '0'; Violations = '0'
        MaxSeen = [string]$now; Unlock = [string]($now - 10 * 86400); TokenHash = 'x'
    }
    Check 'het han -> khong khoa' (-not (Test-LockActive))

    $future = $now + 5 * 86400
    Set-LockState -Values @{
        V = '1'; LockedAt = [string]$now; Days = '10'; Penalty = '0'; Violations = '0'
        MaxSeen = [string]$future; Unlock = [string]($future + 86400); TokenHash = 'x'
    }
    Check 'lui dong ho bi chan' ((Get-EffectiveNow) -ge ($future - 900))

    Write-Host '[6] hosts'
    $script:HostsFile = Join-Path $base 'hosts'
    @(
        '# hosts goc cua nguoi dung',
        '127.0.0.1 localhost',
        '192.168.1.10 nas.lan  # giu nguyen',
        ''
    ) | Set-Content -Path $script:HostsFile -Encoding UTF8

    $domains = @('a.example', 'b.example', 'c.example')
    Check 'ghi block' (Set-HostsBlock -Domains $domains)
    $t = Get-Content $script:HostsFile -Raw
    Check 'giu localhost' ($t -match '127\.0\.0\.1 localhost')
    Check 'giu nas.lan' ($t -match '192\.168\.1\.10 nas\.lan')
    Check 'du 3 domain' (([regex]::Matches($t, '0\.0\.0\.0 ')).Count -eq 3)
    Check 'co marker' ($t.Contains($script:HostsBegin) -and $t.Contains($script:HostsEnd))

    Check 'ghi lan 2' (Set-HostsBlock -Domains $domains)
    $t2 = Get-Content $script:HostsFile -Raw
    Check 'idempotent domain' (([regex]::Matches($t2, '0\.0\.0\.0 ')).Count -eq 3)
    Check 'idempotent marker' (([regex]::Matches($t2, [regex]::Escape($script:HostsBegin))).Count -eq 1)
    Check 'khong them dong trong' ($t2.TrimEnd("`r", "`n") -eq $t.TrimEnd("`r", "`n"))

    Check 'go block' (Remove-HostsBlock)
    $t3 = Get-Content $script:HostsFile -Raw
    Check 'go xong giu localhost' ($t3 -match '127\.0\.0\.1 localhost')
    Check 'go xong giu nas.lan' ($t3 -match '192\.168\.1\.10 nas\.lan')
    Check 'go xong khong con domain' ($t3 -notmatch '0\.0\.0\.0 ')
    Check 'go xong khong con marker' (-not $t3.Contains($script:HostsBegin))

    Write-Host '[7] loc danh sach'
    $script:ConfigFile = Join-Path $base 'domains.txt'
    @('# comment', '', 'PornHub.COM', '  spaced.example  ', 'not_a_domain', 'http://bad.example', 'good.example') |
        Set-Content -Path $script:ConfigFile -Encoding UTF8
    $list = @(Get-BlockDomains)
    Check 'loc dung so domain' ($list.Count -eq 3)
    Check 'chuan hoa chu thuong' ($list -contains 'pornhub.com')
    Check 'cat khoang trang' ($list -contains 'spaced.example')
    Check 'loai rac' (-not ($list -contains 'not_a_domain'))
    Check 'loai URL' (-not ($list -contains 'http://bad.example'))

    Write-Host '[8] token'
    Check 'hash on dinh' ((Get-StrHashToken 'ABC') -eq (Get-StrHashToken 'ABC'))
    Check 'phan biet hoa thuong' ((Get-StrHashToken 'ABC') -ne (Get-StrHashToken 'abc'))
}
finally {
    Remove-Item -Path $base -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host 'ALL PASS' -ForegroundColor Green
    exit 0
}
Write-Host ("$($script:fail) FAIL") -ForegroundColor Red
exit 1
