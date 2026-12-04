# =====================================================================
# Windots 清单配置同步 (lib/catalog-sync.ps1)
# 软件上的 configs 只随当前选择链接。清单顶层的 configs 每次都链接。
# SCOOP_PATH 展开到调用方给出的 scoop 根；其余占位符与 glob 与 packages.psd1 相同。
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

    if ($expanded -eq 'PROFILE') { return $PROFILE }
    if ($expanded -eq 'PROFILE_CurrentUserAllHosts') { return $PROFILE.CurrentUserAllHosts }
    foreach ($entry in @(
            @{ Key = 'PROFILE_ROOT'; Root = (Split-Path -Parent $PROFILE) }
            @{ Key = 'HOME'; Root = $HOME }
            @{ Key = 'APPDATA'; Root = $env:APPDATA }
            @{ Key = 'LOCAL_APPDATA'; Root = $env:LOCALAPPDATA }
            @{ Key = 'HOMEPATH'; Root = $env:HOMEPATH }
        )) {
        $key = [string]$entry.Key
        $slash = "$key\"
        $fwd = "$key/"
        if ($expanded -eq $key) { return [string]$entry.Root }
        if ($expanded.StartsWith($slash) -or $expanded.StartsWith($fwd)) {
            $rest = $expanded.Substring($key.Length).TrimStart('\', '/')
            return (Join-Path ([string]$entry.Root) $rest)
        }
    }

    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path $ConfigRoot ($expanded -replace '/', '\')
    }
    return $expanded
}

function Add-WindotsCatalogResolvedLinks {
    param(
        $Links,
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot,
        [string] $Src,
        [string] $Dest,
        [string] $Id
    )

    if ([string]::IsNullOrWhiteSpace($Src) -or [string]::IsNullOrWhiteSpace($Dest)) { return }
    $destExpanded = Expand-WindotsCatalogPath -Path $Dest -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot
    $hasGlob = ($Src.IndexOf('*') -ge 0) -or ($Src.IndexOf('?') -ge 0) -or ($destExpanded.IndexOf('*') -ge 0) -or ($destExpanded.IndexOf('?') -ge 0)
    if (-not $hasGlob) {
        $srcPath = $Src
        if (-not [System.IO.Path]::IsPathRooted($srcPath)) {
            $srcPath = Join-Path $ConfigRoot ($srcPath -replace '/', '\')
        }
        $Links.Add([pscustomobject]@{
                Src  = $srcPath
                Dest = $destExpanded
                Id   = $Id
            })
        return
    }

    foreach ($pair in @(Expand-DotfilesGlobEntry -SrcPattern $Src -DestPattern $destExpanded -RepoRoot $ConfigRoot)) {
        if ($null -eq $pair) { continue }
        $Links.Add([pscustomobject]@{
                Src  = [string]$pair.Src
                Dest = [string]$pair.Dest
                Id   = $Id
            })
    }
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
    foreach ($config in @(Get-WindotsNoteProperty -Object $catalog -Name 'configs')) {
        if ($null -eq $config) { continue }
        Add-WindotsCatalogResolvedLinks -Links $links -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot `
            -Src ([string](Get-WindotsNoteProperty -Object $config -Name 'src')) `
            -Dest ([string](Get-WindotsNoteProperty -Object $config -Name 'dest')) `
            -Id ''
    }
    foreach ($package in @(Get-CatalogPackageList -Node $catalog)) {
        if ($null -eq $package) { continue }
        $key = Get-WindotsPackageIdentity -Package $package
        if (-not $wanted.ContainsKey($key)) { continue }
        foreach ($config in @(Get-WindotsNoteProperty -Object $package -Name 'configs')) {
            if ($null -eq $config) { continue }
            Add-WindotsCatalogResolvedLinks -Links $links -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot `
                -Src ([string](Get-WindotsNoteProperty -Object $config -Name 'src')) `
                -Dest ([string](Get-WindotsNoteProperty -Object $config -Name 'dest')) `
                -Id ([string]$package.Id)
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
            $applied = switch ($mode) {
                'hardlink' { Test-SameNtfsFile -Path1 $link.Src -Path2 $link.Dest }
                'symlink' { Test-CatalogLinkIntact -Src $link.Src -Dest $link.Dest }
                default { Test-CatalogFileSame -Left $link.Src -Right $link.Dest }
            }
            if ($applied) { continue }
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
        if ((Get-Command Write-Success -ErrorAction SilentlyContinue) -and (Get-Command msg -ErrorAction SilentlyContinue)) {
            $key = switch ($mode) {
                'hardlink' { 'links.hardlink.ok' }
                'symlink' { 'links.symlink.ok' }
                default { 'links.copy.ok' }
            }
            Write-Success (msg $key $link.Dest $link.Src)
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
