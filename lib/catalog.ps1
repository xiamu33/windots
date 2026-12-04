# =====================================================================
# Windots 清单投影 (lib/catalog.ps1)
# 清单文件 packages.json -> 临时软件包文件 packages.ubundle
# =====================================================================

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
        Id          = [string]$Package.Id
        Name        = [string]$Package.Name
        Version     = [string]$Package.Version
        Source      = [string]$Package.Source
        ManagerName = [string]$Package.ManagerName
    }

    $options = [ordered]@{}
    $pin = ''
    if ($null -ne $Package.InstallationOptions -and $null -ne $Package.InstallationOptions.Version) {
        $pin = [string]$Package.InstallationOptions.Version
    }
    if (-not [string]::IsNullOrWhiteSpace($pin)) {
        $options['Version'] = $pin
    }

    $manager = [string]$Package.ManagerName
    $scope = [string]$Package.scope
    if ([string]::IsNullOrWhiteSpace($scope) -and $null -ne $Package.InstallationOptions) {
        $scope = [string]$Package.InstallationOptions.InstallationScope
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
    param($Node)

    $found = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Node) {
        return @()
    }

    if ($null -ne $Node.packages) {
        foreach ($package in @($Node.packages)) {
            if ($package.defaultSelected -eq $true) {
                $found.Add($package)
            }
        }
    }

    if ($null -ne $Node.groups) {
        foreach ($group in @($Node.groups)) {
            foreach ($nested in @(Get-DefaultSelectedPackages -Node $group)) {
                $found.Add($nested)
            }
        }
    }

    return @($found)
}

function Get-WindotsCatalogSelection {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
    if (Test-Path -LiteralPath $bundlePath) {
        $bundle = Read-WindotsJsonFile -Path $bundlePath
        if ($null -eq $bundle -or $null -eq $bundle.packages) {
            return @()
        }
        return @($bundle.packages)
    }

    $catalogPath = Join-Path $ConfigRoot 'packages.json'
    $catalog = Read-WindotsJsonFile -Path $catalogPath
    return @(Get-DefaultSelectedPackages -Node $catalog)
}

function Export-WindotsCatalogBundle {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [switch] $WhatIf
    )

    $selection = @(Get-WindotsCatalogSelection -ConfigRoot $ConfigRoot)
    $projected = @(foreach ($package in $selection) { ConvertTo-UbundlePackage -Package $package })
    $payload = [ordered]@{
        export_version = 3
        packages       = $projected
    }

    if (-not $WhatIf) {
        $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
        $json = ($payload | ConvertTo-Json -Depth 8)
        $utf8 = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($bundlePath, $json, $utf8)
    }

    return [pscustomobject]$payload
}

function Get-CatalogPackageList {
    param($Node)

    $found = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Node) {
        return @()
    }

    if ($null -ne $Node.packages) {
        foreach ($package in @($Node.packages)) {
            $found.Add($package)
        }
    }

    if ($null -ne $Node.groups) {
        foreach ($group in @($Node.groups)) {
            foreach ($nested in @(Get-CatalogPackageList -Node $group)) {
                $found.Add($nested)
            }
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
    if ($null -eq $Package.InstallationOptions -or $null -eq $Package.InstallationOptions.Version) {
        return ''
    }
    return [string]$Package.InstallationOptions.Version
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

function New-MergedCatalogGroup {
    param($BundlePackage)

    $package = [ordered]@{
        Id              = [string]$BundlePackage.Id
        Name            = [string]$BundlePackage.Name
        Version         = [string]$BundlePackage.Version
        Source          = [string]$BundlePackage.Source
        ManagerName     = [string]$BundlePackage.ManagerName
        defaultSelected = $false
    }
    $pin = Get-WindotsPinVersion -Package $BundlePackage
    if (-not [string]::IsNullOrWhiteSpace($pin)) {
        $package['InstallationOptions'] = [ordered]@{ Version = $pin }
    }

    return [pscustomobject]@{
        title    = [string]$BundlePackage.Name
        packages = @([pscustomobject]$package)
    }
}

function Merge-WindotsCatalogBundle {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $catalogPath = Join-Path $ConfigRoot 'packages.json'
    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
    $catalog = Read-WindotsJsonFile -Path $catalogPath
    $bundle = Read-WindotsJsonFile -Path $bundlePath
    if ($null -eq $catalog) {
        throw "catalog missing: $catalogPath"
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
        $groups.Add($group)
    }

    $bundlePackages = @()
    if ($null -ne $bundle -and $null -ne $bundle.packages) {
        $bundlePackages = @($bundle.packages)
    }
    foreach ($bundlePackage in $bundlePackages) {
        $key = Get-WindotsPackageIdentity -Package $bundlePackage
        if ($known.ContainsKey($key)) {
            $package = $known[$key]
            $package.Version = [string]$bundlePackage.Version
            $pin = Get-WindotsPinVersion -Package $bundlePackage
            if (-not [string]::IsNullOrWhiteSpace($pin)) {
                Set-WindotsPinVersion -Package $package -Pin $pin
            }
            continue
        }

        $created = New-MergedCatalogGroup -BundlePackage $bundlePackage
        $groups.Add($created)
        $known[$key] = @($created.packages)[0]
    }

    $catalog.groups = @($groups.ToArray())
    $json = $catalog | ConvertTo-Json -Depth 8
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($catalogPath, $json, $utf8)
}
