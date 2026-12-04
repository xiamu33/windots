# Acceptance checks for merging an exported ubundle back into the catalog.
# Run: pwsh -NoProfile -File tests/merge-export.ps1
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
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-merge-" + [guid]::NewGuid().ToString('n'))
    New-Item -ItemType Directory -Path $root | Out-Null
    return $root
}

$catalogJson = @'
{
  "groups": [
    {
      "title": "CLI",
      "description": "command line",
      "packages": [
        {
          "Id": "7zip",
          "Name": "7zip",
          "Version": "1.0",
          "Source": "main",
          "ManagerName": "scoop",
          "defaultSelected": true,
          "description": "archiver",
          "configs": [{ "src": "dotfiles/7zip", "dest": "SCOOP_PATH\\persist\\7zip" }]
        },
        {
          "Id": "keep",
          "Name": "Keep",
          "Version": "1",
          "Source": "main",
          "ManagerName": "scoop",
          "defaultSelected": true,
          "InstallationOptions": { "Version": "1.0.0" },
          "configs": [{ "src": "dotfiles/keep", "dest": "HOME\\keep" }]
        },
        {
          "Id": "nopin",
          "Name": "NoPin",
          "Version": "2",
          "Source": "winget",
          "ManagerName": "winget",
          "defaultSelected": false,
          "description": "stays"
        }
      ]
    }
  ]
}
'@

$bundleJson = @'
{
  "export_version": 3,
  "packages": [
    {
      "Id": "7zip",
      "Name": "7zip",
      "Version": "26.06",
      "Source": "main",
      "ManagerName": "scoop"
    },
    {
      "Id": "7zip",
      "Name": "7zip extras",
      "Version": "9",
      "Source": "extras",
      "ManagerName": "scoop"
    },
    {
      "Id": "nopin",
      "Name": "NoPin",
      "Version": "3",
      "Source": "winget",
      "ManagerName": "winget",
      "InstallationOptions": { "Version": "" }
    },
    {
      "Id": "Git.Git",
      "Name": "Git",
      "Version": "2.47.0",
      "Source": "winget",
      "ManagerName": "winget",
      "InstallationOptions": { "Version": "2.47.0" }
    }
  ]
}
'@

$root = New-FixtureRoot
try {
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text $catalogJson
    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text $bundleJson

    Merge-WindotsCatalogBundle -ConfigRoot $root
    $catalog = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    $groups = @($catalog.groups)
    Assert-Equal -Actual $groups.Count -Expected 2 -Message 'new software shares one unsorted group'
    Assert-Equal -Actual $groups[0].title -Expected 'CLI' -Message 'existing group stays in place'
    Assert-Equal -Actual $groups[0].description -Expected 'command line' -Message 'existing group description stays'

    $cli = @($groups[0].packages)
    $seven = @($cli | Where-Object { $_.Id -eq '7zip' -and $_.Source -eq 'main' } | Select-Object -First 1)
    Assert-Equal -Actual $seven.Version -Expected '1.0' -Message 'export version is not written back onto the catalog package'
    Assert-Equal -Actual $seven.description -Expected 'archiver' -Message 'existing description stays'
    Assert-Equal -Actual @($seven.configs).Count -Expected 1 -Message 'existing config mapping stays'
    Assert-True -Condition ($null -eq $seven.PSObject.Properties['InstallationOptions']) -Message 'export without a pin does not invent one'
    Assert-True -Condition ($seven.defaultSelected -eq $true) -Message 'existing default-selected mark stays'

    $keep = @($cli | Where-Object { $_.Id -eq 'keep' } | Select-Object -First 1)
    Assert-Equal -Actual $keep.Version -Expected '1' -Message 'candidate removed from the bundle stays'
    Assert-Equal -Actual $keep.InstallationOptions.Version -Expected '1.0.0' -Message 'existing pin stays when the bundle omits the package'
    Assert-Equal -Actual @($keep.configs)[0].src -Expected 'dotfiles/keep' -Message 'config mapping of a removed bundle entry stays'

    $nopin = @($cli | Where-Object { $_.Id -eq 'nopin' } | Select-Object -First 1)
    Assert-Equal -Actual $nopin.Version -Expected '2' -Message 'empty pin does not change the catalog package'
    Assert-True -Condition ($null -eq $nopin.PSObject.Properties['InstallationOptions']) -Message 'empty InstallationOptions.Version is not stored as a pin'

    Assert-Equal -Actual $groups[1].title -Expected '未分类' -Message 'new software is placed in the unsorted group'
    $unsorted = @($groups[1].packages)
    Assert-Equal -Actual $unsorted.Count -Expected 2 -Message 'new software shares the unsorted group'
    $extras = @($unsorted | Where-Object { $_.Id -eq '7zip' -and $_.Source -eq 'extras' } | Select-Object -First 1)
    Assert-Equal -Actual $extras.Source -Expected 'extras' -Message 'identity includes Source'
    Assert-Equal -Actual $extras.ManagerName -Expected 'scoop' -Message 'identity includes ManagerName'
    Assert-True -Condition ($null -eq $extras.PSObject.Properties['Version']) -Message 'a new package omits the record version'
    Assert-True -Condition ($null -eq $extras.PSObject.Properties['defaultSelected']) -Message 'a new package omits the default-selected mark'

    $git = @($unsorted | Where-Object { $_.Id -eq 'Git.Git' } | Select-Object -First 1)
    Assert-Equal -Actual $git.Id -Expected 'Git.Git' -Message 'new package id is kept'
    Assert-True -Condition ($null -eq $git.PSObject.Properties['Version']) -Message 'a pin is not copied to the record version'
    Assert-Equal -Actual $git.InstallationOptions.Version -Expected '2.47.0' -Message 'non-empty pin is stored'
    Assert-True -Condition ($null -eq $git.PSObject.Properties['defaultSelected']) -Message 'a new package omits the default-selected mark'
    Assert-True -Condition ($null -eq $git.PSObject.Properties['configs']) -Message 'new package has no config mappings'
    Assert-True -Condition ($null -eq $git.PSObject.Properties['selected'] -and $null -eq $git.PSObject.Properties['checked']) -Message 'merge does not record the current check'

    Merge-WindotsCatalogBundle -ConfigRoot $root
    $again = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    Assert-Equal -Actual @($again.groups).Count -Expected 2 -Message 'merging the same bundle does not append twice'
    Assert-Equal -Actual @(@($again.groups)[1].packages).Count -Expected 2 -Message 'the unsorted group does not gain duplicates'

    $moreJson = @'
{"export_version":3,"packages":[
  {"Id":"bat","Name":"bat","Version":"1","Source":"main","ManagerName":"scoop"}
]}
'@
    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text $moreJson
    Merge-WindotsCatalogBundle -ConfigRoot $root
    $withBat = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    Assert-Equal -Actual @($withBat.groups).Count -Expected 2 -Message 'a later export reuses the unsorted group'
    Assert-Equal -Actual @(@($withBat.groups)[1].packages).Count -Expected 3 -Message 'the later package joins the unsorted group'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'merge-export: ok'
exit 0
