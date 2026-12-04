# Acceptance checks for handing the current selection to UniGetUI.
# Run: pwsh -NoProfile -File tests/catalog-install.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\catalog.ps1')
. (Join-Path $PSScriptRoot '..\lib\catalog-sync.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\catalog-install.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-install-" + [guid]::NewGuid().ToString('n'))
$scoop = Join-Path $root 'scoop'
New-Item -ItemType Directory -Path (Join-Path $root 'dotfiles\7zip') -Force | Out-Null
try {
    Write-Utf8 -Path (Join-Path $root 'dotfiles\7zip\a.txt') -Text 'from-src'
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text @'
{"groups":[{"title":"CLI","packages":[
  {"Id":"7zip","Name":"7zip","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true,"configs":[{"src":"dotfiles/7zip/a.txt","dest":"SCOOP_PATH\\persist\\7zip\\a.txt"}]}
]}]}
'@
    $state = @{ Link_Mode = 'copy'; Conflict_Mode = 'overwrite' }
    $bundlePath = Join-Path $root 'packages.ubundle'
    $steps = [System.Collections.Generic.List[string]]::new()

    $missing = $false
    try {
        Invoke-WindotsCatalogInstall -ConfigRoot $root -ScoopRoot $scoop -State $state -Ctx ([pscustomobject]@{ WhatIf = $false }) -SessionStart {
            $steps.Add('session')
        } -SessionProbe { $false } -BundleImport {
            $steps.Add('import')
        } -BundleInstall {
            $steps.Add('install')
        }
    }
    catch {
        $missing = $true
        Assert-True -Condition ($_.Exception.Message -match 'session') -Message 'a missing session fails the install'
    }
    Assert-True -Condition $missing -Message 'install does not report success without a session'
    Assert-Equal -Actual ($steps -join ',') -Expected 'session' -Message 'import and install are not called without a session'
    Assert-True -Condition (Test-Path -LiteralPath $bundlePath) -Message 'the selection file is written before UniGetUI is asked'
    $bundle = Get-Content -LiteralPath $bundlePath -Raw | ConvertFrom-Json
    Assert-Equal -Actual $bundle.export_version -Expected 3 -Message 'the temp file is an export_version 3 bundle'
    Assert-Equal -Actual @($bundle.packages).Count -Expected 1 -Message 'the temp file contains the current selection'
    $dest = Join-Path $scoop 'persist\7zip\a.txt'
    Assert-True -Condition (-not (Test-Path -LiteralPath $dest)) -Message 'config sync does not run after a failed install'

    $steps.Clear()
    $importPath = ''
    $installArgs = -1
    Invoke-WindotsCatalogInstall -ConfigRoot $root -ScoopRoot $scoop -State $state -Ctx ([pscustomobject]@{ WhatIf = $false }) -SessionStart {
        $steps.Add('session')
    } -SessionProbe { $true } -BundleImport {
        param($Path)
        $script:importPath = $Path
        $steps.Add('import')
    } -BundleInstall {
        $script:installArgs = $args.Count
        $steps.Add('install')
    }
    Assert-Equal -Actual ($steps -join ',') -Expected 'session,import,install' -Message 'order is session, bundle import, then bundle install'
    Assert-Equal -Actual $importPath -Expected $bundlePath -Message 'bundle import reads the temp selection file'
    Assert-Equal -Actual $installArgs -Expected 0 -Message 'bundle install does not take a file path'
    Assert-Equal -Actual (Get-Content -LiteralPath $dest -Raw).Trim() -Expected 'from-src' -Message 'config mappings are applied after a successful install'

    Remove-Item -LiteralPath $bundlePath -Force
    $steps.Clear()
    Invoke-WindotsCatalogInstall -ConfigRoot $root -ScoopRoot $scoop -State $state -Ctx ([pscustomobject]@{ WhatIf = $true }) -SessionStart {
        $steps.Add('session')
    } -SessionProbe { $true } -BundleImport { $steps.Add('import') } -BundleInstall { $steps.Add('install') }
    Assert-Equal -Actual $steps.Count -Expected 0 -Message 'WhatIf does not start a session or install'
    Assert-True -Condition (-not (Test-Path -LiteralPath $bundlePath)) -Message 'WhatIf does not write the temp selection file'

    $elevated = $null
    Invoke-WindotsCatalogInstall -ConfigRoot $root -ScoopRoot $scoop -State $state -Ctx ([pscustomobject]@{ WhatIf = $false }) -Elevate -SessionStart {
        param($IsElevated)
        $script:elevated = [bool]$IsElevated
    } -SessionProbe { $true } -BundleImport { } -BundleInstall { }
    Assert-Equal -Actual $elevated -Expected True -Message 'init may start the session elevated'
    $elevated = $null
    Invoke-WindotsCatalogInstall -ConfigRoot $root -ScoopRoot $scoop -State $state -Ctx ([pscustomobject]@{ WhatIf = $false }) -SessionStart {
        param($IsElevated)
        $script:elevated = [bool]$IsElevated
    } -SessionProbe { $true } -BundleImport { } -BundleInstall { }
    Assert-Equal -Actual $elevated -Expected False -Message 'a later run does not elevate windots itself'

    $installText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\lib\commands\catalog-install.ps1') -Raw
    Assert-True -Condition ($installText -notmatch 'scoop install') -Message 'catalog packages are not installed with scoop'
    Assert-True -Condition ($installText -notmatch 'winget install') -Message 'catalog packages are not installed with winget'

    $repo = Split-Path $PSScriptRoot -Parent
    $setup = Get-Content -LiteralPath (Join-Path $repo 'setup.ps1') -Raw
    Assert-True -Condition ($setup -match "if \(\`$Reconfigure -or -not \`$state\) \{ \`$cmd = 'init' \}") -Message 'no state still enters init'
    Assert-True -Condition ($setup -match "else \{ \`$cmd = 'install' \}") -Message 'existing state enters install'
    $installAt = $setup.LastIndexOf("'install'")
    $initAt = $setup.LastIndexOf("'init'")
    $installBlock = $setup.Substring($installAt, $initAt - $installAt)
    Assert-True -Condition ($installBlock.Contains('Invoke-WindotsCatalogInstall')) -Message 'install hands the selection to UniGetUI'
    Assert-True -Condition (-not $installBlock.Contains('-Elevate')) -Message 'the install command does not elevate'
    Assert-True -Condition ($setup.Substring($initAt).Contains('Invoke-WindotsCatalogInstall')) -Message 'init hands the selection to UniGetUI after bootstrap'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$toolRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-uniget-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $toolRoot | Out-Null
try {
    $fake = Join-Path $toolRoot 'uniget.exe'
    New-Item -ItemType File -Path $fake | Out-Null
    $resolved = Resolve-WindotsUniGetExecutable -Name 'uniget.exe' -SearchPaths @($toolRoot)
    Assert-Equal -Actual $resolved -Expected ([System.IO.Path]::GetFullPath($fake)) -Message 'uniget is found from a saved PATH entry when the session PATH lacks it'
    Assert-Equal -Actual (Resolve-WindotsUniGetExecutable -Name 'uniget.exe' -SearchPaths @()) -Expected $null -Message 'a missing uniget executable is reported as not found'
}
finally {
    Remove-Item -LiteralPath $toolRoot -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'catalog-install: ok'
exit 0
