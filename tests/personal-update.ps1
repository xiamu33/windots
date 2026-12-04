# Acceptance checks for updating the personal config repo.
# Run: pwsh -NoProfile -File tests/personal-update.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\commands\personal-update.ps1')

$script:Failed = 0

function Assert-True {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) {
        $script:Failed++
        Write-Host "FAIL: $Message"
    }
}

function Assert-Equal {
    param($Actual, $Expected, [string] $Message)
    if ("$Actual" -ne "$Expected") {
        $script:Failed++
        Write-Host "FAIL: $Message (actual='$Actual' expected='$Expected')"
    }
}

function Write-Utf8 {
    param([string] $Path, [string] $Text)
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $Text, $utf8)
}

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-update-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $statePath = Join-Path $root '.windots-state.psd1'
    Write-Utf8 -Path $statePath -Text "@{ Conflict_Mode = 'backup' }`n"
    $before = [System.IO.File]::ReadAllBytes($statePath)
    $pulled = ''
    Invoke-WindotsPersonalUpdate -ConfigRoot $root -Ctx ([pscustomobject]@{ WhatIf = $false }) -Git {
        param([string] $Dir)
        $script:pulled = $Dir
        Write-Utf8 -Path (Join-Path $Dir 'packages.json') -Text '{"updated":true}'
        Write-Utf8 -Path (Join-Path $Dir '.windots-state.psd1') -Text "@{ Conflict_Mode = 'overwrite' }`n"
    }
    Assert-Equal -Actual $pulled -Expected $root -Message 'update pulls the personal config directory'
    Assert-Equal -Actual (Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw).Trim() -Expected '{"updated":true}' -Message 'pulled catalog content is kept'
    $after = [System.IO.File]::ReadAllBytes($statePath)
    Assert-True -Condition ([Convert]::ToBase64String($before) -eq [Convert]::ToBase64String($after)) -Message 'local runtime state survives the pull'

    $calls = 0
    try {
        Invoke-WindotsPersonalUpdate -ConfigRoot $root -Ctx ([pscustomobject]@{ WhatIf = $false }) -Git {
            $script:calls++
            Write-Utf8 -Path (Join-Path $root '.windots-state.psd1') -Text "@{ Conflict_Mode = 'keep' }`n"
            throw 'git pull failed'
        }
    }
    catch {
        Assert-True -Condition ($_.Exception.Message -match 'git pull failed') -Message 'a failed pull is still a failure'
    }
    Assert-Equal -Actual $calls -Expected 1 -Message 'a failed pull was attempted'
    $afterFailed = [System.IO.File]::ReadAllBytes($statePath)
    Assert-True -Condition ([Convert]::ToBase64String($before) -eq [Convert]::ToBase64String($afterFailed)) -Message 'a failed pull still restores runtime state'

    $marker = Join-Path $root 'whatif.txt'
    Invoke-WindotsPersonalUpdate -ConfigRoot $root -Ctx ([pscustomobject]@{ WhatIf = $true }) -Git {
        Write-Utf8 -Path $marker -Text 'pulled'
    }
    Assert-True -Condition (-not (Test-Path -LiteralPath $marker)) -Message 'WhatIf does not pull'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$updateText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\lib\commands\personal-update.ps1') -Raw
Assert-True -Condition ($updateText -notmatch 'scoop') -Message 'update does not upgrade installed software'
Assert-True -Condition ($updateText -notmatch 'Register-WindotsShim') -Message 'update does not replace the windots command'
$setup = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
Assert-True -Condition ($setup.Contains('Invoke-WindotsPersonalUpdate')) -Message 'update uses the personal repo path'
Assert-True -Condition ($setup.Contains('Invoke-Update')) -Message 'the old update path remains until the catalog file exists'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'personal-update: ok'
exit 0
