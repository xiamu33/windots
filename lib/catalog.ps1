# =====================================================================
# Windots 清单投影 (lib/catalog.ps1)
# 清单文件 packages.json -> 临时软件包文件 packages.ubundle
# =====================================================================

function Get-WindotsNoteProperty {
    param($Object, [Parameter(Mandatory)][string] $Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Read-WindotsJsonFile {
    param([Parameter(Mandatory)][string] $Path)
    $text = [System.IO.File]::ReadAllText($Path)
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }
    return ($text | ConvertFrom-Json)
}

function ConvertTo-UbundlePackage {
    param($Package)

    $entry = [ordered]@{
        Id   = [string]$Package.Id
        Name = [string]$Package.Name
    }
    $version = [string](Get-WindotsNoteProperty -Object $Package -Name 'Version')
    if (-not [string]::IsNullOrWhiteSpace($version)) {
        $entry['Version'] = $version
    }
    $entry['Source'] = [string]$Package.Source
    $entry['ManagerName'] = [string]$Package.ManagerName

    $options = [ordered]@{}
    $installOptions = Get-WindotsNoteProperty -Object $Package -Name 'InstallationOptions'
    $pin = [string](Get-WindotsNoteProperty -Object $installOptions -Name 'Version')
    if (-not [string]::IsNullOrWhiteSpace($pin)) {
        $options['Version'] = $pin
    }

    $manager = [string]$Package.ManagerName
    $scope = [string](Get-WindotsNoteProperty -Object $Package -Name 'scope')
    if ([string]::IsNullOrWhiteSpace($scope)) {
        $scope = [string](Get-WindotsNoteProperty -Object $installOptions -Name 'InstallationScope')
    }
    if ($manager -eq 'winget' -and $scope -eq 'machine') {
        $options['InstallationScope'] = 'machine'
    }
    if ($options.Count -gt 0) {
        $entry['InstallationOptions'] = $options
    }

    return [pscustomobject]$entry
}

function Get-DefaultSelectedPackages {
    param(
        $Node,
        [bool] $InheritedDefault = $false
    )

    $found = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Node) {
        return @()
    }

    $effective = $InheritedDefault
    $nodeDefault = Get-WindotsNoteProperty -Object $Node -Name 'defaultSelected'
    if ($null -ne $nodeDefault) {
        $effective = ($nodeDefault -eq $true)
    }

    $packages = @(Get-WindotsNoteProperty -Object $Node -Name 'packages')
    foreach ($package in $packages) {
        if ($null -eq $package) { continue }
        $packageDefault = Get-WindotsNoteProperty -Object $package -Name 'defaultSelected'
        $selected = $effective
        if ($null -ne $packageDefault) {
            $selected = ($packageDefault -eq $true)
        }
        if ($selected) {
            $found.Add($package)
        }
    }

    $groups = @(Get-WindotsNoteProperty -Object $Node -Name 'groups')
    foreach ($group in $groups) {
        if ($null -eq $group) { continue }
        foreach ($nested in @(Get-DefaultSelectedPackages -Node $group -InheritedDefault:$effective)) {
            $found.Add($nested)
        }
    }

    return @($found)
}

function Get-WindotsCatalogSelection {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
    if (Test-Path -LiteralPath $bundlePath) {
        $bundle = Read-WindotsJsonFile -Path $bundlePath
        $bundlePackages = Get-WindotsNoteProperty -Object $bundle -Name 'packages'
        if ($null -eq $bundle -or $null -eq $bundlePackages) {
            return @()
        }
        return @($bundlePackages)
    }

    $catalogPath = Join-Path $ConfigRoot 'packages.json'
    $catalog = Read-WindotsJsonFile -Path $catalogPath
    return @(Get-DefaultSelectedPackages -Node $catalog)
}

function ConvertTo-WindotsBundleJson {
    param($Packages)

    $projected = [System.Collections.Generic.List[object]]::new()
    foreach ($package in @($Packages)) {
        if ($null -eq $package) { continue }
        $projected.Add((ConvertTo-UbundlePackage -Package $package))
    }
    $body = if ($projected.Count -eq 0) {
        '[]'
    }
    elseif ($projected.Count -eq 1) {
        '[' + ($projected[0] | ConvertTo-Json -Depth 8) + ']'
    }
    else {
        ($projected.ToArray() | ConvertTo-Json -Depth 8)
    }
    return "{`r`n  `"export_version`": 3,`r`n  `"packages`": $body`r`n}"
}

function Write-WindotsBundleFile {
    param(
        [Parameter(Mandatory)][string] $Path,
        $Packages
    )

    $json = ConvertTo-WindotsBundleJson -Packages $Packages
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $json, $utf8)
}

function Export-WindotsCatalogBundle {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [switch] $WhatIf
    )

    $selection = @(Get-WindotsCatalogSelection -ConfigRoot $ConfigRoot)
    $payload = [pscustomobject]@{
        export_version = 3
        packages       = @(foreach ($package in $selection) { ConvertTo-UbundlePackage -Package $package })
    }

    if (-not $WhatIf) {
        Write-WindotsBundleFile -Path (Join-Path $ConfigRoot 'packages.ubundle') -Packages $selection
    }

    return $payload
}

function Write-WindotsSelectionBundle {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        $Packages
    )

    Write-WindotsBundleFile -Path (Join-Path $ConfigRoot 'packages.ubundle') -Packages $Packages
}

function Get-CatalogPackageList {
    param($Node)

    $found = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Node) {
        return @()
    }

    foreach ($package in @(Get-WindotsNoteProperty -Object $Node -Name 'packages')) {
        if ($null -eq $package) { continue }
        $found.Add($package)
    }

    foreach ($group in @(Get-WindotsNoteProperty -Object $Node -Name 'groups')) {
        if ($null -eq $group) { continue }
        foreach ($nested in @(Get-CatalogPackageList -Node $group)) {
            $found.Add($nested)
        }
    }

    return @($found)
}

function Get-WindotsPackageIdentity {
    param($Package)
    return ('{0}|{1}|{2}' -f [string]$Package.Id, [string]$Package.Source, [string]$Package.ManagerName)
}

function Get-WindotsPinVersion {
    param($Package)
    $options = Get-WindotsNoteProperty -Object $Package -Name 'InstallationOptions'
    $pin = Get-WindotsNoteProperty -Object $options -Name 'Version'
    if ($null -eq $pin) { return '' }
    return [string]$pin
}

function Set-WindotsPinVersion {
    param($Package, [string] $Pin)
    if ($null -eq $Package.PSObject.Properties['InstallationOptions'] -or $null -eq $Package.InstallationOptions) {
        $options = [pscustomobject]@{ Version = $Pin }
        $Package | Add-Member -NotePropertyName InstallationOptions -NotePropertyValue $options -Force
        return
    }
    if ($null -eq $Package.InstallationOptions.PSObject.Properties['Version']) {
        $Package.InstallationOptions | Add-Member -NotePropertyName Version -NotePropertyValue $Pin -Force
        return
    }
    $Package.InstallationOptions.Version = $Pin
}

function New-MergedCatalogPackage {
    param($BundlePackage)

    $package = [ordered]@{
        Id          = [string]$BundlePackage.Id
        Name        = [string]$BundlePackage.Name
        Source      = [string]$BundlePackage.Source
        ManagerName = [string]$BundlePackage.ManagerName
    }
    $pin = Get-WindotsPinVersion -Package $BundlePackage
    if (-not [string]::IsNullOrWhiteSpace($pin)) {
        $package['InstallationOptions'] = [ordered]@{ Version = $pin }
    }

    return [pscustomobject]$package
}

function Merge-WindotsCatalogBundle {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $catalogPath = Join-Path $ConfigRoot 'packages.json'
    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
    $catalog = $null
    if (Test-Path -LiteralPath $catalogPath) {
        $catalog = Read-WindotsJsonFile -Path $catalogPath
    }
    $bundle = $null
    if (Test-Path -LiteralPath $bundlePath) {
        $bundle = Read-WindotsJsonFile -Path $bundlePath
    }
    if ($null -eq $catalog) {
        $catalog = [pscustomobject]@{ groups = @() }
    }
    if ($null -eq $catalog.PSObject.Properties['groups'] -or $null -eq $catalog.groups) {
        $catalog | Add-Member -NotePropertyName groups -NotePropertyValue @() -Force
    }

    $known = @{}
    foreach ($package in @(Get-CatalogPackageList -Node $catalog)) {
        $known[(Get-WindotsPackageIdentity -Package $package)] = $package
    }

    $groups = [System.Collections.Generic.List[object]]::new()
    foreach ($group in @($catalog.groups)) {
        if ($null -eq $group) { continue }
        $groups.Add($group)
    }

    $bundlePackages = @()
    $exported = Get-WindotsNoteProperty -Object $bundle -Name 'packages'
    if ($null -ne $exported) {
        $bundlePackages = @($exported)
    }
    $added = [System.Collections.Generic.List[object]]::new()
    foreach ($bundlePackage in $bundlePackages) {
        $key = Get-WindotsPackageIdentity -Package $bundlePackage
        if ($known.ContainsKey($key)) {
            $package = $known[$key]
            $pin = Get-WindotsPinVersion -Package $bundlePackage
            if (-not [string]::IsNullOrWhiteSpace($pin)) {
                Set-WindotsPinVersion -Package $package -Pin $pin
            }
            continue
        }

        $created = New-MergedCatalogPackage -BundlePackage $bundlePackage
        $added.Add($created)
        $known[$key] = $created
    }

    if ($added.Count -gt 0) {
        $unsorted = $null
        foreach ($group in $groups) {
            $title = [string](Get-WindotsNoteProperty -Object $group -Name 'title')
            if ($title -eq '未分类') {
                $unsorted = $group
                break
            }
        }
        if ($null -eq $unsorted) {
            $groups.Add([pscustomobject]@{
                    title    = '未分类'
                    packages = @($added.ToArray())
                })
        }
        else {
            $packages = [System.Collections.Generic.List[object]]::new()
            foreach ($package in @(Get-WindotsNoteProperty -Object $unsorted -Name 'packages')) {
                if ($null -ne $package) { $packages.Add($package) }
            }
            foreach ($package in $added) { $packages.Add($package) }
            if ($null -eq $unsorted.PSObject.Properties['packages']) {
                $unsorted | Add-Member -NotePropertyName packages -NotePropertyValue @($packages.ToArray()) -Force
            }
            else {
                $unsorted.packages = @($packages.ToArray())
            }
        }
    }

    $catalog.groups = @($groups.ToArray())
    $json = $catalog | ConvertTo-Json -Depth 8
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($catalogPath, $json, $utf8)
}
