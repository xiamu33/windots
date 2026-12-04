# Acceptance checks for projecting a catalog selection into a temp ubundle.
# Run: pwsh -NoProfile -File tests/project-selection.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\catalog.ps1')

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

function New-FixtureRoot {
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-project-" + [guid]::NewGuid().ToString('n'))
    New-Item -ItemType Directory -Path $root | Out-Null
    return $root
}

$catalogJson = @'
{
  "groups": [
    {
      "title": "CLI",
      "description": "command line",
      "groups": [
        {
          "title": "base",
          "description": "nested",
          "packages": [
            {
              "Id": "7zip",
              "Name": "7zip",
              "Version": "26.06",
              "Source": "main",
              "ManagerName": "scoop",
              "defaultSelected": true,
              "description": "archiver",
              "scope": "user",
              "configs": [{ "src": "dotfiles/7zip", "dest": "SCOOP_PATH\\persist\\7zip" }]
            },
            {
              "Id": "bat",
              "Name": "bat",
              "Version": "0.24.0",
              "Source": "main",
              "ManagerName": "scoop",
              "defaultSelected": false,
              "description": "cat",
              "scope": "machine"
            },
            {
              "Id": "sudo",
              "Name": "sudo",
              "Version": "0.1.0",
              "Source": "main",
              "ManagerName": "scoop",
              "defaultSelected": true,
              "description": "elevation",
              "scope": "machine"
            }
          ]
        }
      ],
      "packages": []
    },
    {
      "title": "Apps",
      "packages": [
        {
          "Id": "Git.Git",
          "Name": "Git",
          "Version": "2.47.0",
          "Source": "winget",
          "ManagerName": "winget",
          "defaultSelected": true,
          "description": "git",
          "scope": "machine",
          "InstallationOptions": { "Version": "2.47.0" }
        }
      ]
    }
  ]
}
'@

$root = New-FixtureRoot
try {
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text $catalogJson
    $bundlePath = Join-Path $root 'packages.ubundle'

    $selection = @(Get-WindotsCatalogSelection -ConfigRoot $root)
    Assert-True -Condition (-not (Test-Path -LiteralPath $bundlePath)) -Message 'reading selection must not create packages.ubundle'
    Assert-Equal -Actual $selection.Count -Expected 3 -Message 'missing bundle uses only default-selected packages'
    $ids = @($selection | ForEach-Object { [string]$_.Id })
    Assert-True -Condition ($ids -contains '7zip' -and $ids -contains 'Git.Git' -and $ids -contains 'sudo' -and $ids -notcontains 'bat') -Message 'default selection skips packages that are not default-selected'
    $selectedSeven = @($selection | Where-Object { $_.Id -eq '7zip' } | Select-Object -First 1)
    Assert-Equal -Actual $selectedSeven.description -Expected 'archiver' -Message 'selection keeps the catalog candidate until handoff'

    $exported = Export-WindotsCatalogBundle -ConfigRoot $root -WhatIf
    Assert-True -Condition (-not (Test-Path -LiteralPath $bundlePath)) -Message 'WhatIf must not create packages.ubundle'
    Assert-Equal -Actual $exported.export_version -Expected 3 -Message 'projection export_version is 3'

    $written = Export-WindotsCatalogBundle -ConfigRoot $root
    Assert-True -Condition (Test-Path -LiteralPath $bundlePath) -Message 'handoff writes packages.ubundle'
    $onDisk = Get-Content -LiteralPath $bundlePath -Raw | ConvertFrom-Json
    Assert-Equal -Actual $onDisk.export_version -Expected 3 -Message 'file export_version is 3'
    Assert-Equal -Actual @($onDisk.packages).Count -Expected 3 -Message 'file contains the selected packages'

    $seven = @($onDisk.packages) | Where-Object { $_.Id -eq '7zip' } | Select-Object -First 1
    Assert-Equal -Actual $seven.Version -Expected '26.06' -Message 'record version is copied'
    Assert-Equal -Actual $seven.ManagerName -Expected 'scoop' -Message 'manager name is projected'
    Assert-Equal -Actual $seven.Source -Expected 'main' -Message 'source is projected'
    Assert-True -Condition ($null -eq $seven.PSObject.Properties['defaultSelected']) -Message 'defaultSelected stays out of the bundle'
    Assert-True -Condition ($null -eq $seven.PSObject.Properties['description']) -Message 'description stays out of the bundle'
    Assert-True -Condition ($null -eq $seven.PSObject.Properties['configs']) -Message 'config mappings stay out of the bundle'
    Assert-True -Condition ($null -eq $seven.PSObject.Properties['InstallationOptions']) -Message 'unpinned scoop package has no InstallationOptions'
    $sudo = @($onDisk.packages) | Where-Object { $_.Id -eq 'sudo' } | Select-Object -First 1
    Assert-True -Condition ($null -eq $sudo.PSObject.Properties['InstallationOptions']) -Message 'scoop stays user-scoped even if the catalog says machine'
    Assert-True -Condition ($null -eq $onDisk.PSObject.Properties['groups']) -Message 'groups stay out of the bundle'

    $git = @($onDisk.packages) | Where-Object { $_.Id -eq 'Git.Git' } | Select-Object -First 1
    Assert-Equal -Actual $git.InstallationOptions.Version -Expected '2.47.0' -Message 'explicit pin is copied'
    Assert-Equal -Actual $git.InstallationOptions.InstallationScope -Expected 'machine' -Message 'winget machine scope is projected'
    Assert-Equal -Actual $git.Version -Expected '2.47.0' -Message 'winget record version stays on Version'

    $marker = '{"export_version":3,"packages":[{"Id":"only-in-bundle","Name":"Only","Version":"1","Source":"winget","ManagerName":"winget"}]}'
    Write-Utf8 -Path $bundlePath -Text $marker
    $fromFile = @(Get-WindotsCatalogSelection -ConfigRoot $root)
    Assert-Equal -Actual $fromFile.Count -Expected 1 -Message 'existing bundle is the selection'
    Assert-Equal -Actual $fromFile[0].Id -Expected 'only-in-bundle' -Message 'selection entries come from the bundle'

    $before = Get-Content -LiteralPath $bundlePath -Raw
    $null = Export-WindotsCatalogBundle -ConfigRoot $root -WhatIf
    $after = Get-Content -LiteralPath $bundlePath -Raw
    Assert-Equal -Actual $after -Expected $before -Message 'WhatIf must not overwrite packages.ubundle'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$setup = Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1'
$tokens = $null
$parseErrors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($setup, [ref]$tokens, [ref]$parseErrors)
Assert-Equal -Actual @($parseErrors).Count -Expected 0 -Message 'setup.ps1 still parses'
$setupText = Get-Content -LiteralPath $setup -Raw
Assert-True -Condition ($setupText -match "'init'") -Message 'init command remains'
Assert-True -Condition (-not (Test-Path -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'packages.json'))) -Message 'this repo still has no catalog file'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'project-selection: ok'
exit 0
