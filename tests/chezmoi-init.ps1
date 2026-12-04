# Acceptance checks for optional chezmoi during init.
# Run: pwsh -NoProfile -File tests/chezmoi-init.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\config.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\bootstrap.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\chezmoi.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-chezmoi-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $personal = 'https://github.com/someone/windots.git'
    $statePath = Join-Path $root 'state.psd1'
    $calls = [System.Collections.Generic.List[string]]::new()
    $ctx = [pscustomobject]@{ WhatIf = $false; StatePath = $statePath }
    Invoke-WindotsChezmoi -Ctx $ctx -State @{
        Chezmoi_Use   = $false
        Chezmoi_User  = ''
        Chezmoi_Apply = $false
        Conflict_Mode = 'backup'
        Link_Mode     = 'hardlink'
        Scoop_Mirror  = $false
    } -PersonalRemote $personal -Chezmoi {
        $calls.Add(($args -join ' '))
    }
    Assert-Equal -Actual $calls.Count -Expected 0 -Message 'skipping chezmoi does not call chezmoi init'
    $saved = Import-PowerShellDataFile -Path $statePath
    Assert-Equal -Actual ([string]$saved.Chezmoi_Use) -Expected 'False' -Message 'skip records chezmoi as disabled'
    Assert-True -Condition ($saved.Contains('Chezmoi_User')) -Message 'state keeps the chezmoi user field'
    Assert-True -Condition ($saved.Contains('Chezmoi_Apply')) -Message 'state keeps the chezmoi apply field'

    $calls.Clear()
    Invoke-WindotsChezmoi -Ctx $ctx -State @{
        Chezmoi_Use   = $true
        Chezmoi_User  = 'octocat'
        Chezmoi_Apply = $false
        Conflict_Mode = 'backup'
        Link_Mode     = 'hardlink'
        Scoop_Mirror  = $false
    } -PersonalRemote $personal -Chezmoi {
        $calls.Add(($args -join ' '))
    }
    Assert-Equal -Actual $calls.Count -Expected 1 -Message 'enabling chezmoi calls init once'
    Assert-Equal -Actual $calls[0] -Expected 'init octocat' -Message 'chezmoi uses the given source, not the personal repo'
    $saved = Import-PowerShellDataFile -Path $statePath
    Assert-Equal -Actual ([string]$saved.Chezmoi_User) -Expected 'octocat' -Message 'state keeps the given chezmoi source'
    Assert-Equal -Actual ([string]$saved.Chezmoi_Apply) -Expected 'False' -Message 'state keeps apply off'

    $calls.Clear()
    $source = 'https://github.com/octocat/dotfiles.git'
    Invoke-WindotsChezmoi -Ctx $ctx -State @{
        Chezmoi_Use   = $true
        Chezmoi_User  = $source
        Chezmoi_Apply = $true
        Conflict_Mode = 'keep'
        Link_Mode     = 'copy'
        Scoop_Mirror  = $true
    } -PersonalRemote $personal -Chezmoi {
        $calls.Add(($args -join ' '))
    }
    Assert-Equal -Actual $calls[0] -Expected "init --apply $source" -Message 'apply calls chezmoi init --apply with the given source'
    $saved = Import-PowerShellDataFile -Path $statePath
    Assert-Equal -Actual ([string]$saved.Chezmoi_Apply) -Expected 'True' -Message 'state keeps apply on'

    $calls.Clear()
    Invoke-WindotsChezmoi -Ctx ([pscustomobject]@{ WhatIf = $true; StatePath = (Join-Path $root 'whatif.psd1') }) -State @{
        Chezmoi_Use   = $true
        Chezmoi_User  = 'octocat'
        Chezmoi_Apply = $true
    } -PersonalRemote $personal -Chezmoi { $calls.Add('called') }
    Assert-Equal -Actual $calls.Count -Expected 0 -Message 'WhatIf does not call chezmoi'
    Assert-True -Condition (-not (Test-Path -LiteralPath (Join-Path $root 'whatif.psd1'))) -Message 'WhatIf does not write state'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$chezmoiText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\lib\commands\chezmoi.ps1') -Raw
Assert-True -Condition ($chezmoiText -notmatch 'git clone') -Message 'windots does not clone the chezmoi source repo'
$setup = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
$initAt = $setup.LastIndexOf("'init'")
Assert-True -Condition ($setup.Substring($initAt).Contains('Invoke-WindotsChezmoi')) -Message 'new init runs chezmoi after the catalog handoff'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'chezmoi-init: ok'
exit 0
