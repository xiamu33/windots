# =====================================================================
# Windots 清单配置同步 (lib/catalog-sync.ps1)
# 只处理当前选择里带配置映射的软件。SCOOP_PATH 展开到用户级 scoop 根。
# =====================================================================

function Expand-WindotsCatalogPath {
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot
    )

    $scoop = $ScoopRoot.TrimEnd('\', '/')
    $expanded = $Path
    foreach ($key in @('SCOOP_PATH', 'SCOOP_ROOT')) {
        $slash = "$key\"
        $fwd = "$key/"
        if ($expanded -eq $key) {
            $expanded = $scoop
            break
        }
        if ($expanded.StartsWith($slash) -or $expanded.StartsWith($fwd)) {
            $rest = $expanded.Substring($key.Length).TrimStart('\', '/')
            $expanded = Join-Path $scoop $rest
            break
        }
    }

    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path $ConfigRoot ($expanded -replace '/', '\')
    }
    return $expanded
}

function Test-CatalogLinkIntact {
    param(
        [Parameter(Mandatory)][string] $Src,
        [Parameter(Mandatory)][string] $Dest
    )

    $item = Get-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    $isSymlink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
    if (-not $isSymlink) { return $false }
    $target = $item.Target
    if ($target -is [array]) { $target = $target[0] }
    try {
        return ([IO.Path]::GetFullPath($target) -eq [IO.Path]::GetFullPath($Src))
    }
    catch {
        return $false
    }
}

function Test-CatalogFileSame {
    param(
        [Parameter(Mandatory)][string] $Left,
        [Parameter(Mandatory)][string] $Right
    )

    try {
        $leftHash = (Get-FileHash -LiteralPath $Left -Algorithm SHA256).Hash
        $rightHash = (Get-FileHash -LiteralPath $Right -Algorithm SHA256).Hash
        return ($leftHash -eq $rightHash)
    }
    catch {
        return $false
    }
}

function Get-WindotsCatalogConfigLinks {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot
    )

    $wanted = @{}
    foreach ($item in @(Get-WindotsCatalogSelection -ConfigRoot $ConfigRoot)) {
        if ($null -eq $item) { continue }
        $wanted[(Get-WindotsPackageIdentity -Package $item)] = $true
    }

    $catalog = Read-WindotsJsonFile -Path (Join-Path $ConfigRoot 'packages.json')
    $links = [System.Collections.Generic.List[object]]::new()
    foreach ($package in @(Get-CatalogPackageList -Node $catalog)) {
        if ($null -eq $package) { continue }
        $key = Get-WindotsPackageIdentity -Package $package
        if (-not $wanted.ContainsKey($key)) { continue }
        $configs = @(Get-WindotsNoteProperty -Object $package -Name 'configs')
        foreach ($config in $configs) {
            if ($null -eq $config) { continue }
            $src = [string](Get-WindotsNoteProperty -Object $config -Name 'src')
            $dest = [string](Get-WindotsNoteProperty -Object $config -Name 'dest')
            if ([string]::IsNullOrWhiteSpace($src) -or [string]::IsNullOrWhiteSpace($dest)) { continue }
            $links.Add([pscustomobject]@{
                    Src  = (Expand-WindotsCatalogPath -Path $src -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot)
                    Dest = (Expand-WindotsCatalogPath -Path $dest -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot)
                    Id   = [string]$package.Id
                })
        }
    }

    return @($links.ToArray())
}

function Invoke-WindotsCatalogLink {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot,
        $State,
        [switch] $WhatIf
    )

    $mode = 'hardlink'
    $conflict = 'overwrite'
    if ($null -ne $State) {
        if (-not [string]::IsNullOrWhiteSpace([string]$State.Link_Mode)) { $mode = [string]$State.Link_Mode }
        if (-not [string]::IsNullOrWhiteSpace([string]$State.Conflict_Mode)) { $conflict = [string]$State.Conflict_Mode }
    }

    foreach ($link in @(Get-WindotsCatalogConfigLinks -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot)) {
        if (-not (Test-Path -LiteralPath $link.Src)) {
            Write-Warning "config source missing: $($link.Src)"
            continue
        }
        $srcItem = Get-Item -LiteralPath $link.Src -Force
        if ($srcItem.PSIsContainer) {
            Write-Warning "config source is a directory: $($link.Src)"
            continue
        }
        if (Test-Path -LiteralPath $link.Dest) {
            $destItem = Get-Item -LiteralPath $link.Dest -Force
            if ($destItem.PSIsContainer) {
                Write-Warning "config destination is a directory: $($link.Dest)"
                continue
            }
            if (Test-CatalogLinkIntact -Src $link.Src -Dest $link.Dest) { continue }
            if (Test-CatalogFileSame -Left $link.Src -Right $link.Dest) { continue }
            if ($conflict -eq 'keep' -or $WhatIf) { continue }
            if ($conflict -eq 'backup') {
                Copy-Item -LiteralPath $link.Dest -Destination ($link.Dest + '.bak') -Force
            }
            Remove-Item -LiteralPath $link.Dest -Force
        }
        elseif ($WhatIf) {
            continue
        }

        $parent = Split-Path -Parent $link.Dest
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        switch ($mode) {
            'symlink' { New-Item -ItemType SymbolicLink -Path $link.Dest -Target $link.Src | Out-Null }
            'hardlink' { New-Item -ItemType HardLink -Path $link.Dest -Target $link.Src | Out-Null }
            default { Copy-Item -LiteralPath $link.Src -Destination $link.Dest -Force }
        }
    }
}

function Invoke-WindotsCatalogHarvest {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot,
        $State,
        [switch] $WhatIf
    )

    foreach ($link in @(Get-WindotsCatalogConfigLinks -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot)) {
        if (-not (Test-Path -LiteralPath $link.Src)) {
            Write-Warning "config source missing: $($link.Src)"
            continue
        }
        $srcItem = Get-Item -LiteralPath $link.Src -Force
        if ($srcItem.PSIsContainer) {
            Write-Warning "config source is a directory: $($link.Src)"
            continue
        }
        if (-not (Test-Path -LiteralPath $link.Dest)) {
            Write-Warning "config destination missing: $($link.Dest)"
            continue
        }
        $destItem = Get-Item -LiteralPath $link.Dest -Force
        if ($destItem.PSIsContainer) {
            Write-Warning "config destination is a directory: $($link.Dest)"
            continue
        }
        if (Test-CatalogLinkIntact -Src $link.Src -Dest $link.Dest) { continue }
        if (Test-CatalogFileSame -Left $link.Src -Right $link.Dest) { continue }
        if ($WhatIf) { continue }
        Copy-Item -LiteralPath $link.Dest -Destination $link.Src -Force
    }
}
