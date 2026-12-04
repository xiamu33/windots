# Acceptance checks for the windots merge command.
# Run: pwsh -NoProfile -File tests/merge-command.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '..\lib\catalog.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\merge.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-merge-cmd-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'bundle-missing' -Message 'merge requires packages.ubundle'
    Assert-True -Condition (-not (Test-Path -LiteralPath (Join-Path $root 'packages.json'))) -Message 'a missing bundle does not create a catalog'

    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text '{"export_version":3,"packages":[{"Id":"bat","Name":"bat","Version":"0.24","Source":"main","ManagerName":"scoop"}]}'
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root -WhatIf) -Expected 'planned' -Message 'WhatIf reports the plan without a catalog'
    Assert-True -Condition (-not (Test-Path -LiteralPath (Join-Path $root 'packages.json'))) -Message 'WhatIf does not create packages.json'
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'ok' -Message 'merge creates a missing catalog'
    $created = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    Assert-Equal -Actual @($created.groups).Count -Expected 1 -Message 'the created catalog contains the exported package'
    Assert-Equal -Actual @($created.groups)[0].title -Expected '未分类' -Message 'new software is placed in the unsorted group'
    Assert-Equal -Actual @(@($created.groups)[0].packages)[0].Id -Expected 'bat' -Message 'the unsorted group contains the exported package'

    Remove-Item -LiteralPath (Join-Path $root 'packages.ubundle') -Force
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text ''
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'bundle-missing' -Message 'an empty catalog still requires the export'
    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text '{"export_version":3,"packages":[{"Id":"bat","Name":"bat","Version":"0.24","Source":"main","ManagerName":"scoop"}]}'
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'ok' -Message 'an empty catalog is merged'
    $filled = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    Assert-Equal -Actual @($filled.groups)[0].title -Expected '未分类' -Message 'an empty catalog receives the unsorted group'

    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text '{"groups":[{"title":"CLI","packages":[{"Id":"7zip","Name":"7zip","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true}]}]}'
    Remove-Item -LiteralPath (Join-Path $root 'packages.ubundle') -Force
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'bundle-missing' -Message 'merge requires packages.ubundle'

    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text '{"export_version":3,"packages":[{"Id":"bat","Name":"bat","Version":"0.24","Source":"main","ManagerName":"scoop"}]}'
    $before = [System.IO.File]::ReadAllBytes((Join-Path $root 'packages.json'))
    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root -WhatIf) -Expected 'planned' -Message 'WhatIf reports the plan'
    $after = [System.IO.File]::ReadAllBytes((Join-Path $root 'packages.json'))
    Assert-True -Condition ([Convert]::ToBase64String($before) -eq [Convert]::ToBase64String($after)) -Message 'WhatIf does not write the catalog'

    Assert-Equal -Actual (Invoke-WindotsMerge -ConfigRoot $root) -Expected 'ok' -Message 'merge writes the catalog'
    $catalog = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    Assert-Equal -Actual @($catalog.groups).Count -Expected 2 -Message 'the exported package is appended'
    Assert-Equal -Actual @($catalog.groups)[1].title -Expected '未分类' -Message 'the exported package joins the unsorted group'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$setup = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
Assert-True -Condition ($setup.Contains("'merge'")) -Message 'setup dispatches windots merge'
Assert-True -Condition ($setup.Contains('Invoke-WindotsMerge')) -Message 'the command merges the personal catalog'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'merge-command: ok'
exit 0
