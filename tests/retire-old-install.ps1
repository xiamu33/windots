# Acceptance checks for retiring the psd1 install path.
# Run: pwsh -NoProfile -File tests/retire-old-install.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\config.ps1')
. (Join-Path $PSScriptRoot '..\lib\context.ps1')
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

function Write-Utf8 {
    param([string] $Path, [string] $Text)
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $Text, $utf8)
}

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-retire-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $statePath = Join-Path $root '.windots-state.psd1'
    Save-WindotsState -Path $statePath -State @{
        Chezmoi_Use   = $false
        Chezmoi_User  = ''
        Chezmoi_Apply = $false
        Conflict_Mode = 'backup'
        Link_Mode     = 'hardlink'
        Scoop_Mirror  = $false
    }
    $loaded = Get-State -StatePath $statePath
    Assert-True -Condition ($null -ne $loaded) -Message 'slim runtime state still counts as existing state'
    foreach ($banned in @('Selected_Packages', 'Scoop_Apps', 'Package_Global', 'Proxy_Enabled', 'Proxy_Url')) {
        Assert-True -Condition (-not $loaded.Contains($banned)) -Message "saved state omits $banned"
    }

    $slim = ConvertTo-WindotsBootstrapState -State @{
        Chezmoi_Use       = $true
        Chezmoi_User      = 'octocat'
        Chezmoi_Apply     = $true
        Conflict_Mode     = 'keep'
        Link_Mode         = 'copy'
        Scoop_Mirror      = $true
        Selected_Packages = @('7zip')
        Scoop_Apps        = @('7zip')
        Package_Global    = @('zed')
        Proxy_Enabled     = $true
        Proxy_Url         = 'socks5://127.0.0.1:10808'
    }
    foreach ($banned in @('Selected_Packages', 'Scoop_Apps', 'Package_Global', 'Proxy_Enabled', 'Proxy_Url')) {
        Assert-True -Condition (-not $slim.Contains($banned)) -Message "new state writer omits $banned"
    }
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$repo = Split-Path $PSScriptRoot -Parent
$setup = Get-Content -LiteralPath (Join-Path $repo 'setup.ps1') -Raw
foreach ($gone in @('Invoke-Doctor', 'Invoke-Uninstall', 'Invoke-Migrate', 'Invoke-Init', 'Invoke-Install', 'Invoke-InteractivePackages')) {
    Assert-True -Condition (-not $setup.Contains($gone)) -Message "setup no longer calls $gone"
}
Assert-True -Condition ($setup.Contains('Invoke-WindotsCatalogInstall')) -Message 'catalog packages are installed through UniGetUI'
Assert-True -Condition ($setup.Contains('catalog.missing')) -Message 'init and install require packages.json'
$questions = Get-Content -LiteralPath (Join-Path $repo 'lib\commands\catalog-questions.ps1') -Raw
Assert-True -Condition ($questions -notmatch 'Selected_Packages') -Message 'init questions do not record a package selection'
Assert-True -Condition ($questions -notmatch 'Proxy_') -Message 'init questions do not record a proxy'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'retire-old-install: ok'
exit 0
