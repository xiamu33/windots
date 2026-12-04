# =====================================================================
# Windots 清单安装 (lib/commands/catalog-install.ps1)
# 把当前选择写成临时软件包文件，交给 UniGetUI 安装，再同步配置。
# 清单里的软件不经过 scoop 或 winget。
# =====================================================================

function Resolve-WindotsUniGetExecutable {
    param(
        [Parameter(Mandatory)][string] $Name,
        [string[]] $SearchPaths
    )

    $dirs = [System.Collections.Generic.List[string]]::new()
    if ($PSBoundParameters.ContainsKey('SearchPaths')) {
        foreach ($dir in @($SearchPaths)) {
            if (-not [string]::IsNullOrWhiteSpace($dir)) { $dirs.Add($dir.Trim()) }
        }
    }
    else {
        $cmd = Get-Command -Name $Name -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
            return [string]$cmd.Source
        }
        foreach ($scope in @('User', 'Machine')) {
            $raw = [Environment]::GetEnvironmentVariable('Path', $scope)
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            foreach ($dir in ($raw -split ';')) {
                if (-not [string]::IsNullOrWhiteSpace($dir)) { $dirs.Add($dir.Trim()) }
            }
        }
    }

    foreach ($dir in $dirs) {
        $candidate = Join-Path $dir $Name
        if (Test-Path -LiteralPath $candidate) {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }
    return $null
}

function Start-WindotsUniGetSession {
    param([switch] $Elevate)

    $exe = Resolve-WindotsUniGetExecutable -Name 'UniGetUI.exe'
    if (-not $exe) { throw '找不到 UniGetUI.exe。当前会话的 PATH 里没有它，用户和系统 PATH 里也没有。' }
    $startArgs = @{
        FilePath     = $exe
        ArgumentList = '--headless'
        WindowStyle  = 'Hidden'
    }
    if ($Elevate) { $startArgs['Verb'] = 'RunAs' }
    Start-Process @startArgs | Out-Null
}

function Test-WindotsUniGetSession {
    $exe = Resolve-WindotsUniGetExecutable -Name 'uniget.exe'
    if (-not $exe) { throw '找不到 uniget.exe。当前会话的 PATH 里没有它，用户和系统 PATH 里也没有。' }
    $output = & $exe status 2>&1 | Out-String
    if ($LASTEXITCODE -eq 3) { return $false }
    try {
        $status = $output | ConvertFrom-Json
        if ($status.PSObject.Properties.Name -contains 'running') {
            return [bool]$status.running
        }
    }
    catch { }
    return ($LASTEXITCODE -eq 0)
}

function Invoke-WindotsUniGet {
    param([Parameter(Mandatory)][string[]] $ArgumentList)

    $exe = Resolve-WindotsUniGetExecutable -Name 'uniget.exe'
    if (-not $exe) { throw '找不到 uniget.exe。当前会话的 PATH 里没有它，用户和系统 PATH 里也没有。' }
    & $exe @ArgumentList
    if ($LASTEXITCODE -ne 0) {
        throw "uniget $($ArgumentList -join ' ') failed with exit $LASTEXITCODE"
    }
}

function Invoke-WindotsCatalogInstall {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)][string] $ScoopRoot,
        [Parameter(Mandatory)] $State,
        [Parameter(Mandatory)] $Ctx,
        [switch] $Elevate,
        [scriptblock] $SessionStart,
        [scriptblock] $SessionProbe,
        [scriptblock] $BundleImport,
        [scriptblock] $BundleInstall
    )

    if ([bool]$Ctx.WhatIf) { return }

    $null = Export-WindotsCatalogBundle -ConfigRoot $ConfigRoot
    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'

    if ($SessionStart) { & $SessionStart ([bool]$Elevate) }
    else { Start-WindotsUniGetSession -Elevate:$Elevate }

    $running = $false
    if ($SessionProbe) { $running = [bool](& $SessionProbe) }
    else { $running = [bool](Test-WindotsUniGetSession) }
    if (-not $running) {
        throw 'UniGetUI session is not running'
    }

    if ($BundleImport) { & $BundleImport $bundlePath }
    else { Invoke-WindotsUniGet -ArgumentList @('bundle', 'import', '--path', $bundlePath) }

    if ($BundleInstall) { & $BundleInstall }
    else { Invoke-WindotsUniGet -ArgumentList @('bundle', 'install') }

    Invoke-WindotsCatalogLink -ConfigRoot $ConfigRoot -ScoopRoot $ScoopRoot -State $State
}
