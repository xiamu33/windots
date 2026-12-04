# Acceptance checks for locating the personal config directory.
# Run: pwsh -NoProfile -File tests/personal-config.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\personal-config.ps1')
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
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-personal-" + [guid]::NewGuid().ToString('n'))
    New-Item -ItemType Directory -Path $root | Out-Null
    return $root
}

Assert-Equal -Actual (Resolve-WindotsGitRemote -Address 'xiamu33') -Expected 'https://github.com/xiamu33/windots.git' -Message 'username alone uses the windots repo'
Assert-Equal -Actual (Resolve-WindotsGitRemote -Address 'xiamu33/dotfiles') -Expected 'https://github.com/xiamu33/dotfiles.git' -Message 'username and repo name are kept'
Assert-Equal -Actual (Resolve-WindotsGitRemote -Address 'https://github.com/xiamu33/windots.git') -Expected 'https://github.com/xiamu33/windots.git' -Message 'full git address is unchanged'

$fixtureHome = New-FixtureRoot
try {
    $personal = Get-WindotsPersonalConfigPath -UserHome $fixtureHome
    $program = Join-Path $fixtureHome 'program'
    New-Item -ItemType Directory -Path $program | Out-Null
    New-Item -ItemType Directory -Path $personal -Force | Out-Null
    Write-Utf8 -Path (Join-Path $program 'packages.json') -Text '{"groups":[{"title":"Program","packages":[{"Id":"from-program","Name":"Program","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true}]}]}'
    Write-Utf8 -Path (Join-Path $personal 'packages.json') -Text '{"groups":[{"title":"Personal","packages":[{"Id":"from-personal","Name":"Personal","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true}]}]}'

    $asked = $false
    $resolved = Resolve-WindotsPersonalConfig -UserHome $fixtureHome -Ask { $script:asked = $true; throw 'should not ask' }
    Assert-True -Condition (-not $asked) -Message 'existing directory does not ask for an address'
    Assert-Equal -Actual $resolved -Expected $personal -Message 'existing directory is the personal config path'
    $selection = @(Import-WindotsPersonalCatalog -PersonalRoot $resolved)
    Assert-Equal -Actual $selection[0].Id -Expected 'from-personal' -Message 'catalog is read from the personal directory'
    Assert-True -Condition ($selection[0].Id -ne 'from-program') -Message 'catalog is not read from the program directory'

    $emptyHome = New-FixtureRoot
    $emptyPersonal = Get-WindotsPersonalConfigPath -UserHome $emptyHome
    New-Item -ItemType Directory -Path $emptyPersonal -Force | Out-Null
    $emptyCatalog = Import-WindotsPersonalCatalog -PersonalRoot $emptyPersonal
    Assert-True -Condition ($null -eq $emptyCatalog) -Message 'missing packages.json does not fall back to another directory'
    Write-Utf8 -Path (Join-Path $emptyPersonal 'packages.json') -Text '{"groups":[]}'
    $emptySelection = Import-WindotsPersonalCatalog -PersonalRoot $emptyPersonal
    Assert-True -Condition ($null -ne $emptySelection) -Message 'an empty catalog is still a catalog'
    Assert-Equal -Actual @($emptySelection).Count -Expected 0 -Message 'an empty catalog has no selected packages'
    Remove-Item -LiteralPath $emptyHome -Recurse -Force -ErrorAction SilentlyContinue
}
finally {
    Remove-Item -LiteralPath $fixtureHome -Recurse -Force -ErrorAction SilentlyContinue
}

$cloneHome = New-FixtureRoot
$source = Join-Path $cloneHome 'source'
try {
    New-Item -ItemType Directory -Path $source | Out-Null
    Write-Utf8 -Path (Join-Path $source 'marker.txt') -Text 'cloned'
    & git -C $source init -q
    & git -C $source config user.email 'windots@example.com'
    & git -C $source config user.name 'windots'
    & git -C $source add -- marker.txt
    & git -C $source commit -q -m 'marker'
    $cloned = Resolve-WindotsPersonalConfig -UserHome $cloneHome -GitAddress $source
    $expected = Get-WindotsPersonalConfigPath -UserHome $cloneHome
    Assert-Equal -Actual $cloned -Expected $expected -Message 'git address is cloned into the personal config path'
    Assert-Equal -Actual (Get-Content -LiteralPath (Join-Path $expected 'marker.txt') -Raw).Trim() -Expected 'cloned' -Message 'cloned repository content is present'
}
finally {
    Remove-Item -LiteralPath $cloneHome -Recurse -Force -ErrorAction SilentlyContinue
}

$linkHome = New-FixtureRoot
$localRepo = Join-Path $linkHome 'local-repo'
try {
    New-Item -ItemType Directory -Path $localRepo | Out-Null
    Write-Utf8 -Path (Join-Path $localRepo 'marker.txt') -Text 'linked'
    $linked = Resolve-WindotsPersonalConfig -UserHome $linkHome -LocalPath $localRepo
    $linkPath = Get-WindotsPersonalConfigPath -UserHome $linkHome
    Assert-Equal -Actual $linked -Expected $linkPath -Message 'local repository is placed at the personal config path'
    $item = Get-Item -LiteralPath $linkPath -Force
    Assert-True -Condition ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -Message 'personal config path is a symlink'
    Assert-Equal -Actual (Get-Content -LiteralPath (Join-Path $linkPath 'marker.txt') -Raw).Trim() -Expected 'linked' -Message 'symlink exposes the local repository'
}
finally {
    Remove-Item -LiteralPath $linkHome -Recurse -Force -ErrorAction SilentlyContinue
}

$setup = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
Assert-True -Condition ($setup -match 'Import-WindotsPersonalCatalog') -Message 'init reads the catalog from the personal directory'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'personal-config: ok'
exit 0
