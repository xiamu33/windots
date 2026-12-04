# Acceptance checks for the install package prompt.
# Run: pwsh -NoProfile -File tests/catalog-prompt.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '..\lib\catalog.ps1')
. (Join-Path $PSScriptRoot '..\lib\commands\catalog-prompt.ps1')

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

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-prompt-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $catalogJson = @'
{"groups":[
  {"title":"CLI","groups":[{"title":"Fonts","packages":[
    {"Id":"JetBrainsMono-NF","Name":"JetBrainsMono NF","Version":"3","Source":"nerd-fonts","ManagerName":"scoop","defaultSelected":false,"description":"font"}
  ]}],"packages":[
    {"Id":"7zip","Name":"7zip","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":true,"description":"archiver"},
    {"Id":"bat","Name":"bat","Version":"1","Source":"main","ManagerName":"scoop","defaultSelected":false}
  ]}
]}
'@
    Write-Utf8 -Path (Join-Path $root 'packages.json') -Text $catalogJson
    $catalog = Get-Content -LiteralPath (Join-Path $root 'packages.json') -Raw | ConvertFrom-Json
    $rows = @(Get-WindotsCatalogMenuRows -Catalog $catalog)
    $packages = @($rows | Where-Object { $_.Kind -eq 'package' })
    Assert-Equal -Actual $packages.Count -Expected 3 -Message 'the menu lists every catalog package'
    Assert-Equal -Actual @($rows | Where-Object { $_.Kind -eq 'group' }).Count -Expected 2 -Message 'nested groups stay in the menu'
    Assert-Equal -Actual $packages[0].Label -Expected 'JetBrainsMono NF' -Message 'a nested package keeps its name'
    Assert-Equal -Actual $packages[1].Label -Expected '7zip' -Message 'a top-level package keeps its name'

    $defaults = @(Get-WindotsCatalogCheckedIdentities -ConfigRoot $root)
    Assert-Equal -Actual $defaults.Count -Expected 1 -Message 'without a bundle the default-selected package is checked'
    Assert-Equal -Actual $defaults[0] -Expected '7zip|main|scoop' -Message 'the checked package is the default-selected one'

    Write-Utf8 -Path (Join-Path $root 'packages.ubundle') -Text '{"export_version":3,"packages":[{"Id":"bat","Name":"bat","Version":"1","Source":"main","ManagerName":"scoop"}]}'
    $fromBundle = @(Get-WindotsCatalogCheckedIdentities -ConfigRoot $root)
    Assert-Equal -Actual ($fromBundle -join ',') -Expected 'bat|main|scoop' -Message 'an existing bundle checks its own packages'

    $chosen = @($packages | Where-Object { $_.Label -eq 'bat' -or $_.Label -eq '7zip' } | ForEach-Object { $_.Package })
    Write-WindotsSelectionBundle -ConfigRoot $root -Packages $chosen
    $written = Get-Content -LiteralPath (Join-Path $root 'packages.ubundle') -Raw | ConvertFrom-Json
    $writtenIds = @($written.packages | ForEach-Object { $_.Id })
    Assert-Equal -Actual ($writtenIds -join ',') -Expected '7zip,bat' -Message 'confirming a selection replaces the bundle'
    Assert-True -Condition ($written.packages[0].PSObject.Properties.Name -notcontains 'description') -Message 'the bundle does not keep catalog descriptions'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

$inheritRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("windots-prompt-inherit-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $inheritRoot | Out-Null
try {
    $inheritJson = @'
{"groups":[{"title":"base","defaultSelected":true,"packages":[
  {"Id":"7zip","Name":"7zip","Source":"main","ManagerName":"scoop","description":"archiver"},
  {"Id":"aria2","Name":"aria2","Source":"main","ManagerName":"scoop","defaultSelected":false}
]}]}
'@
    Write-Utf8 -Path (Join-Path $inheritRoot 'packages.json') -Text $inheritJson
    $inherited = @(Get-WindotsCatalogCheckedIdentities -ConfigRoot $inheritRoot)
    Assert-Equal -Actual ($inherited -join ',') -Expected '7zip|main|scoop' -Message 'a group default checks its packages unless one opts out'

    $bare = [pscustomobject]@{ Id = '7zip'; Name = '7zip'; Source = 'main'; ManagerName = 'scoop' }
    $projected = ConvertTo-UbundlePackage -Package $bare
    Assert-True -Condition ($null -eq $projected.PSObject.Properties['Version']) -Message 'a catalog package without a record version projects without Version'
}
finally {
    Remove-Item -LiteralPath $inheritRoot -Recurse -Force -ErrorAction SilentlyContinue
}

$setup = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'setup.ps1') -Raw
$installAt = $setup.LastIndexOf("'install'")
$initAt = $setup.LastIndexOf("'init'")
$installBlock = $setup.Substring($installAt, $initAt - $installAt)
$promptAt = $installBlock.IndexOf('Invoke-WindotsCatalogPackagePrompt')
$installCallAt = $installBlock.IndexOf('Invoke-WindotsCatalogInstall')
Assert-True -Condition ($promptAt -ge 0 -and $installCallAt -gt $promptAt) -Message 'install prompts before handing the selection to UniGetUI'

if ($script:Failed -gt 0) {
    Write-Host "$($script:Failed) assertion(s) failed"
    exit 1
}
Write-Host 'catalog-prompt: ok'
exit 0
