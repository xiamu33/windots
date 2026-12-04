# =====================================================================
# Windots 清单勾选 (lib/commands/catalog-prompt.ps1)
# 每次安装都从清单里勾选。已有 packages.ubundle 时勾上其中的软件，
# 否则勾上默认选中项。确认后由调用方写入 packages.ubundle。
# =====================================================================

function Get-WindotsCatalogCheckedIdentities {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($item in @(Get-WindotsCatalogSelection -ConfigRoot $ConfigRoot)) {
        if ($null -eq $item) { continue }
        $found.Add((Get-WindotsPackageIdentity -Package $item))
    }
    return @($found.ToArray())
}

function Add-WindotsCatalogMenuGroup {
    param(
        $Group,
        $Rows,
        $GroupStack
    )

    $title = [string](Get-WindotsNoteProperty -Object $Group -Name 'title')
    if ([string]::IsNullOrWhiteSpace($title)) { $title = 'group' }
    $row = [pscustomobject]@{
        Kind                    = 'group'
        Label                   = $title
        RowIdx                  = $Rows.Count
        Depth                   = $GroupStack.Count
        AncestorGroupRowIndices = @($GroupStack | ForEach-Object { [int]$_.RowIdx })
        PackageIndices          = [System.Collections.Generic.List[int]]::new()
    }
    [void]$Rows.Add($row)
    [void]$GroupStack.Add($row)

    foreach ($child in @(Get-WindotsNoteProperty -Object $Group -Name 'groups')) {
        if ($null -eq $child) { continue }
        Add-WindotsCatalogMenuGroup -Group $child -Rows $Rows -GroupStack $GroupStack
    }
    foreach ($package in @(Get-WindotsNoteProperty -Object $Group -Name 'packages')) {
        if ($null -eq $package) { continue }
        $name = [string](Get-WindotsNoteProperty -Object $package -Name 'Name')
        if ([string]::IsNullOrWhiteSpace($name)) {
            $name = [string](Get-WindotsNoteProperty -Object $package -Name 'Id')
        }
        $index = $Rows.Count
        [void]$Rows.Add([pscustomobject]@{
                Kind                    = 'package'
                Label                   = $name
                Package                 = $package
                RowIdx                  = $index
                Depth                   = $GroupStack.Count
                AncestorGroupRowIndices = @($GroupStack | ForEach-Object { [int]$_.RowIdx })
            })
        foreach ($ancestor in $GroupStack) {
            [void]$ancestor.PackageIndices.Add($index)
        }
    }

    [void]$GroupStack.RemoveAt($GroupStack.Count - 1)
}

function Get-WindotsCatalogMenuRows {
    param($Catalog)

    $rows = [System.Collections.Generic.List[object]]::new()
    $stack = [System.Collections.Generic.List[object]]::new()
    foreach ($group in @(Get-WindotsNoteProperty -Object $Catalog -Name 'groups')) {
        if ($null -eq $group) { continue }
        Add-WindotsCatalogMenuGroup -Group $group -Rows $rows -GroupStack $stack
    }
    return @($rows.ToArray())
}

function Invoke-WindotsCatalogPackagePrompt {
    param([Parameter(Mandatory)][string] $ConfigRoot)

    $catalog = Read-WindotsJsonFile -Path (Join-Path $ConfigRoot 'packages.json')
    $rows = @(Get-WindotsCatalogMenuRows -Catalog $catalog)
    $checked = @{}
    foreach ($identity in @(Get-WindotsCatalogCheckedIdentities -ConfigRoot $ConfigRoot)) {
        if (-not [string]::IsNullOrWhiteSpace($identity)) { $checked[$identity] = $true }
    }

    $selected = Select-Items -Title (msg 'interactive.packages.title') -Items $rows -Grouped -GlobalReadOnly `
        -Labeler { param($row) [string]$row.Label } `
        -SuffixLabeler {
            param($row)
            $description = [string](Get-WindotsNoteProperty -Object $row.Package -Name 'description')
            if ([string]::IsNullOrWhiteSpace($description)) { return '' }
            return " ($description)"
        } `
        -DefaultSet {
            param($row)
            $checked.ContainsKey((Get-WindotsPackageIdentity -Package $row.Package))
        }
    if ($null -eq $selected) { return $null }
    return @($selected)
}
