# =====================================================================
# Windots 个人配置目录 (lib/personal-config.ps1)
# 固定位置：$UserHome/.local/share/windots
# =====================================================================

function Get-WindotsPersonalConfigPath {
    param([Parameter(Mandatory)][string] $UserHome)
    return Join-Path (Join-Path (Join-Path $UserHome '.local') 'share') 'windots'
}

function Resolve-WindotsGitRemote {
    param([Parameter(Mandatory)][string] $Address)

    $trimmed = $Address.Trim()
    if ($trimmed -match '^(https?://|ssh://|git@)') {
        return $trimmed
    }
    if ([System.IO.Path]::IsPathRooted($trimmed)) {
        return $trimmed
    }
    if ($trimmed -match '^([^/\s]+)/([^/\s]+)$') {
        $repo = $Matches[2]
        if ($repo -notlike '*.git') { $repo = "$repo.git" }
        return "https://github.com/$($Matches[1])/$repo"
    }
    if ($trimmed -match '^[^/\s]+$') {
        return "https://github.com/$trimmed/windots.git"
    }
    return $trimmed
}

function Resolve-WindotsPersonalConfig {
    param(
        [Parameter(Mandatory)][string] $UserHome,
        [string] $GitAddress,
        [string] $LocalPath,
        [scriptblock] $Ask
    )

    $dest = Get-WindotsPersonalConfigPath -UserHome $UserHome
    if (Test-Path -LiteralPath $dest) {
        return $dest
    }

    if ($Ask -and [string]::IsNullOrWhiteSpace($GitAddress) -and [string]::IsNullOrWhiteSpace($LocalPath)) {
        $choice = & $Ask
        if ($null -ne $choice) {
            if ($choice.Mode -eq 'link') {
                $LocalPath = [string]$choice.LocalPath
            }
            else {
                $GitAddress = [string]$choice.GitAddress
            }
        }
    }

    $parent = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    if (-not [string]::IsNullOrWhiteSpace($GitAddress)) {
        $remote = Resolve-WindotsGitRemote -Address $GitAddress
        & git clone -- $remote $dest
        if ($LASTEXITCODE -ne 0) {
            throw (msg 'personal.git.clone.fail' $LASTEXITCODE $remote)
        }
        return $dest
    }

    if (-not [string]::IsNullOrWhiteSpace($LocalPath)) {
        $target = (Resolve-Path -LiteralPath $LocalPath).Path
        New-Item -ItemType SymbolicLink -Path $dest -Target $target | Out-Null
        return $dest
    }

    throw (msg 'personal.dir.missing' $dest)
}

function Import-WindotsPersonalCatalog {
    param([Parameter(Mandatory)][string] $PersonalRoot)

    $catalogPath = Join-Path $PersonalRoot 'packages.json'
    if (-not (Test-Path -LiteralPath $catalogPath)) {
        return $null
    }
    return ,@(Get-WindotsCatalogSelection -ConfigRoot $PersonalRoot)
}
