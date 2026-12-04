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
