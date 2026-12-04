# Acceptance checks for catalog link and harvest.
# Run: pwsh -NoProfile -File tests/catalog-sync.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '..\lib\config.ps1')
. (Join-Path $PSScriptRoot '..\lib\catalog.ps1')
. (Join-Path $PSScriptRoot '..\lib\catalog-sync.ps1')
. (Join-Path $PSScriptRoot '..\lib\links.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-sync-" + [guid]::NewGuid().ToString('n'))
$scoop = Join-Path $root 'scoop'
New-Item -ItemType Directory -Path $root | Out-Null
try {
    New-Item -ItemType Directory -Path (Join-Path $root 'dotfiles\7zip') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $root 'dotfiles\bat') -Force | Out-Null
    Write-Utf8 -Path (Join-Path $root 'dotfiles\7zip\a.txt') -Text 'from-src'
    Write-Utf8 -Path (Join-Path $root 'dotfiles\bat\b.txt') -Text 'bat'
    $catalog = @'
{"groups":[{"title":"CLI","packages":[
  {"Id":"7zip","Name":"7zip","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true,"configs":[{"src":"dotfiles/7zip/a.txt","dest":"SCOOP_PATH\\persist\\7zip\\a.txt"}]},
  {"Id":"bat","Name":"bat","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":false,"configs":[{"src":"dotfiles/bat/b.txt","dest":"SCOOP_PATH\\persist\\bat\\b.txt"}]},
  {"Id":"git","Name":"Git","Version":"1","Source":"winget","ManagerName":"winget","defaultSelected":true}
]}]}
'@
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text $catalog
    $statePath = Join-Path $root 'state.psd1'
    Write-Utf8 -Path $statePath -Text "@{ Link_Mode = 'copy'; Conflict_Mode = 'overwrite' }`n"
    $beforeState = [System.IO.File]::ReadAllBytes($statePath)

    $links = @(Get-WindotsCatalogConfigLinks -ConfigRoot $root -ScoopRoot $scoop)
    Assert-Equal -Actual $links.Count -Expected 1 -Message 'only the selected package with a config mapping is linked'
    Assert-Equal -Actual $links[0].Id -Expected '7zip' -Message 'unselected package configs are skipped'
    Assert-True -Condition ($links[0].Dest.StartsWith($scoop)) -Message 'SCOOP_PATH expands to the user scoop root'
    Assert-True -Condition ($links[0].Dest -notmatch 'SCOOP_PATH') -Message 'SCOOP_PATH token is expanded'

    $state = @{ Link_Mode = 'copy'; Conflict_Mode = 'overwrite' }
    Invoke-WindotsCatalogLink -ConfigRoot $root -ScoopRoot $scoop -State $state
    $dest = $links[0].Dest
    Assert-Equal -Actual (Get-Content -LiteralPath $dest -Raw).Trim() -Expected 'from-src' -Message 'link copies the source to the destination'
    $destWrite = (Get-Item -LiteralPath $dest).LastWriteTimeUtc
    Invoke-WindotsCatalogLink -ConfigRoot $root -ScoopRoot $scoop -State $state
    Assert-Equal -Actual (Get-Item -LiteralPath $dest).LastWriteTimeUtc -Expected $destWrite -Message 'an already applied file is skipped'

    Invoke-WindotsCatalogHarvest -ConfigRoot $root -ScoopRoot $scoop -State $state
    Assert-Equal -Actual (Get-Content -LiteralPath $links[0].Src -Raw).Trim() -Expected 'from-src' -Message 'identical files are not copied back'
    Write-Utf8 -Path $dest -Text 'from-app'
    Invoke-WindotsCatalogHarvest -ConfigRoot $root -ScoopRoot $scoop -State $state
    Assert-Equal -Actual (Get-Content -LiteralPath $links[0].Src -Raw).Trim() -Expected 'from-app' -Message 'changed destination is harvested back to the source'
    $afterState = [System.IO.File]::ReadAllBytes($statePath)
    Assert-True -Condition ([Convert]::ToBase64String($beforeState) -eq [Convert]::ToBase64String($afterState)) -Message 'harvest does not modify runtime state'

    $fixedRoot = Join-Path $root 'fixed'
    $fixedScoop = Join-Path $fixedRoot 'scoop'
    New-Item -ItemType Directory -Path (Join-Path $fixedRoot 'dotfiles\powershell\functions') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $fixedRoot 'dotfiles\flow\Settings\Plugins\One') -Force | Out-Null
    Write-Utf8 -Path (Join-Path $fixedRoot 'dotfiles\powershell\Profile.ps1') -Text 'profile'
    Write-Utf8 -Path (Join-Path $fixedRoot 'dotfiles\powershell\functions\abbr.ps1') -Text 'abbr'
    Write-Utf8 -Path (Join-Path $fixedRoot 'dotfiles\flow\Settings\Plugins\One\Settings.json') -Text '{}'
    $fixedCatalog = @'
{"configs":[
  {"src":"dotfiles/powershell/Profile.ps1","dest":"PROFILE"},
  {"src":"dotfiles/powershell/**/*.ps1","dest":"PROFILE_ROOT\\**\\*.ps1"}
],"groups":[{"title":"CLI","packages":[
  {"Id":"7zip","Name":"7zip","Source":"main","ManagerName":"scoop","defaultSelected":true,"configs":[
    {"src":"dotfiles/flow/Settings/Plugins/*/Settings.json","dest":"SCOOP_PATH\\persist\\Flow\\Plugins\\*\\Settings.json"}
  ]},
  {"Id":"bat","Name":"bat","Source":"main","ManagerName":"scoop","defaultSelected":false,"configs":[
    {"src":"dotfiles/bat/skip.txt","dest":"HOME\\bat\\skip.txt"}
  ]}
]}]}
'@
    Write-Utf8 -Path (Join-Path $fixedRoot 'packages.json') -Text $fixedCatalog
    $fixedLinks = @(Get-WindotsCatalogConfigLinks -ConfigRoot $fixedRoot -ScoopRoot $fixedScoop)
    $fixedDests = @($fixedLinks | ForEach-Object { $_.Dest })
    Assert-True -Condition ($fixedDests -contains $PROFILE) -Message 'a top-level config is linked without being selected'
    $profileRoot = Split-Path -Parent $PROFILE
    Assert-True -Condition ($fixedDests -contains (Join-Path $profileRoot 'functions\abbr.ps1')) -Message 'a top-level glob config expands under the profile directory'
    Assert-True -Condition (@($fixedLinks | Where-Object { $_.Dest -like '*\persist\Flow\Plugins\One\Settings.json' }).Count -eq 1) -Message 'a selected package glob expands under the scoop root'
    Assert-True -Condition (-not ($fixedDests -join '|' -match 'skip\.txt')) -Message 'an unselected package config stays out'

    $hardRoot = Join-Path $root 'hard'
    New-Item -ItemType Directory -Path (Join-Path $hardRoot 'dotfiles') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $hardRoot 'linked') -Force | Out-Null
    Write-Utf8 -Path (Join-Path $hardRoot 'dotfiles\Profile.ps1') -Text 'profile'
    Write-Utf8 -Path (Join-Path $hardRoot 'linked\Profile.ps1') -Text 'profile'
    $hardCatalog = @'
{"groups":[{"title":"CLI","packages":[
  {"Id":"7zip","Name":"7zip","Source":"main","ManagerName":"scoop","defaultSelected":true,"configs":[
    {"src":"dotfiles/Profile.ps1","dest":"linked/Profile.ps1"}
  ]}
]}]}
'@
    Write-Utf8 -Path (Join-Path $hardRoot 'packages.json') -Text $hardCatalog
    $hardState = @{ Link_Mode = 'hardlink'; Conflict_Mode = 'overwrite' }
    Invoke-WindotsCatalogLink -ConfigRoot $hardRoot -ScoopRoot (Join-Path $hardRoot 'scoop') -State $hardState
    Assert-True -Condition (Test-SameNtfsFile -Path1 (Join-Path $hardRoot 'dotfiles\Profile.ps1') -Path2 (Join-Path $hardRoot 'linked\Profile.ps1')) -Message 'hardlink mode replaces an identical copy with a hardlink'

    $repo = Split-Path $PSScriptRoot -Parent
    $syncText = Get-Content -LiteralPath (Join-Path $repo 'lib\catalog-sync.ps1') -Raw
    Assert-True -Condition ($syncText -notmatch 'PersistDrift') -Message 'catalog sync does not copy persist between scoop scopes'
    $linkText = Get-Content -LiteralPath (Join-Path $repo 'lib\commands\link.ps1') -Raw
    $catalogAt = $linkText.IndexOf('Invoke-WindotsCatalogLink')
    $persistAt = $linkText.IndexOf('Invoke-PersistDriftSync')
    Assert-True -Condition ($catalogAt -ge 0 -and $persistAt -gt $catalogAt) -Message 'link uses the catalog path before persist drift sync'
    $harvestText = Get-Content -LiteralPath (Join-Path $repo 'lib\commands\harvest.ps1') -Raw
    Assert-True -Condition ($harvestText.Contains('Invoke-WindotsCatalogHarvest')) -Message 'harvest uses the catalog path'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'catalog-sync: ok'
exit 0
