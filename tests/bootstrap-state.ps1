# Acceptance checks for bootstrap install and the slim runtime state.
# Run: pwsh -NoProfile -File tests/bootstrap-state.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\config.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\bootstrap.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-bootstrap-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $statePath = Join-Path $root 'state.psd1'
    $state = @{
        Chezmoi_Use       = $true
        Chezmoi_User      = 'xiamu33'
        Chezmoi_Apply     = $false
        Conflict_Mode     = 'backup'
        Link_Mode         = 'symlink'
        Scoop_Mirror      = $true
        Selected_Packages = @('7zip')
        Scoop_Apps        = @('7zip')
        Package_Global    = @('zed')
        Proxy_Enabled     = $true
        Proxy_Url         = 'socks5://127.0.0.1:10808'
    }
    $winget = [System.Collections.Generic.List[string]]::new()
    $scoop = [System.Collections.Generic.List[bool]]::new()
    $ctx = [pscustomobject]@{ WhatIf = $false; StatePath = $statePath }
    Invoke-WindotsBootstrap -Ctx $ctx -State $state -WingetInstall {
        param($Id)
        $winget.Add([string]$Id)
    } -ScoopInstall {
        param([bool]$UseMirror)
        $scoop.Add($UseMirror)
    }

    Assert-Equal -Actual $winget.Count -Expected 3 -Message 'bootstrap installs three winget packages'
    Assert-Equal -Actual $winget[0] -Expected 'Microsoft.PowerShell' -Message 'PowerShell 7 is installed with winget'
    Assert-Equal -Actual $winget[1] -Expected 'Git.Git' -Message 'git is installed with winget'
    Assert-Equal -Actual $winget[2] -Expected 'MartiCliment.UniGetUI' -Message 'UniGetUI is installed with winget'
    Assert-True -Condition (-not ($winget -contains '7zip')) -Message 'catalog packages are not installed with winget'
    Assert-Equal -Actual $scoop.Count -Expected 1 -Message 'scoop is installed once'
    Assert-True -Condition ($scoop[0]) -Message 'scoop china mirror follows the state'

    $saved = Import-PowerShellDataFile -Path $statePath
    $keys = @($saved.Keys)
    foreach ($key in @('Chezmoi_Use', 'Chezmoi_User', 'Chezmoi_Apply', 'Conflict_Mode', 'Link_Mode', 'Scoop_Mirror')) {
        Assert-True -Condition ($keys -contains $key) -Message "state keeps $key"
    }
    Assert-Equal -Actual ([string]$saved.Chezmoi_User) -Expected 'xiamu33' -Message 'chezmoi user is kept'
    Assert-Equal -Actual ([string]$saved.Conflict_Mode) -Expected 'backup' -Message 'conflict mode is kept'
    Assert-Equal -Actual ([string]$saved.Link_Mode) -Expected 'symlink' -Message 'link mode is kept'
    foreach ($banned in @('Selected_Packages', 'Scoop_Apps', 'Package_Global', 'Proxy_Enabled', 'Proxy_Url')) {
        Assert-True -Condition (-not ($keys -contains $banned)) -Message "state omits $banned"
    }

    $whatIfPath = Join-Path $root 'whatif.psd1'
    $whatIfCalls = 0
    Invoke-WindotsBootstrap -Ctx ([pscustomobject]@{ WhatIf = $true; StatePath = $whatIfPath }) -State $state -WingetInstall {
        $script:whatIfCalls++
    } -ScoopInstall { $script:whatIfCalls++ }
    Assert-Equal -Actual $whatIfCalls -Expected 0 -Message 'WhatIf does not install'
    Assert-True -Condition (-not (Test-Path -LiteralPath $whatIfPath)) -Message 'WhatIf does not write state'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$initText = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'lib\commands\init.ps1') -Raw
Assert-True -Condition ($initText -match 'Install-WindotsScoopApps') -Message 'old init can still install from the psd1 catalog'
$setupText = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
Assert-True -Condition ($setupText -match 'Invoke-WindotsBootstrap') -Message 'new init uses the bootstrap path'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'bootstrap-state: ok'
exit 0
