# =====================================================================
# Windots Setup  (setup.ps1)
# 需要 PowerShell 7+（pwsh）；首次安装请使用 install.ps1
# 编码：UTF-8 无 BOM
#
# 用法：
#   .\setup.ps1              # 智能默认：无 state → init；有 state → install
#   .\setup.ps1 init         # 全量交互初始化
#   .\setup.ps1 install      # 增选包并安装（别名 i）
#   .\setup.ps1 uninstall    # 取消选包并从 scoop 卸载（别名 rm）
#   .\setup.ps1 update       # scoop update * + chezmoi（别名 up）
#   .\setup.ps1 migrate      # 单包 user↔global scope 迁移
#   .\setup.ps1 clean        # 清理 logs；backup 保留最近一份；-All 清除全部 backup 与 state
#   .\setup.ps1 link         # 重新应用配置文件链接
#   .\setup.ps1 harvest      # 反向回收：把运行态 Dest 配置复制回 dotfiles Src（别名 hv）
#   .\setup.ps1 doctor       # 环境健康检查
#   .\setup.ps1 cd           # 进入 windots 项目目录
# 参数：
#   -WhatIf       预演模式
#   -Reconfigure  忽略已保存的 state，强制重跑 init 交互（仅 init 有效）
#   -All          清理时同时删除 state（仅 clean 有效）
# =====================================================================

[CmdletBinding()]
param(
    [string] $Command = '',
    [string[]] $PackageNames = @(),
    [switch] $WhatIf,
    [switch] $Reconfigure,
    [switch] $All
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion.Major -lt 7) {
    try {
        $null = & chcp 65001
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    }
    catch { }
    $root = $PSScriptRoot
    . (Join-Path $root 'lib\i18n.ps1')
    $lang = ''
    $settingsPath = Join-Path $root 'settings.psd1'
    if (Test-Path $settingsPath) {
        try {
            $settings = Import-PowerShellDataFile -Path $settingsPath
            if ($settings.Language -and -not [string]::IsNullOrWhiteSpace([string]$settings.Language)) {
                $lang = [string]$settings.Language
            }
        }
        catch { }
    }
    Initialize-I18n -Root $root -Language $lang
    Write-Error (msg 'setup.ps7.required')
    exit 1
}

try {
    $null = & chcp 65001
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
}
catch { }

$Script:Root = $PSScriptRoot

# 加载所有库函数
. (Join-Path $Script:Root 'lib\_load.ps1')

# 早期初始化上下文与 i18n（PS5.1 和 PS7 均需要）
$ctx = Get-Context
Initialize-I18n -Root $ctx.Root -Language ([string]$ctx.Settings.Language)
$state = Get-State -StatePath $ctx.StatePath

# 注册 windots shim（幂等）
Register-WindotsShim -RepoRoot $Script:Root -WhatIf:$ctx.WhatIf

# 设置 WINDOTS_ROOT 用户环境变量
if (-not $ctx.WhatIf) {
    $currentRoot = [System.Environment]::GetEnvironmentVariable('WINDOTS_ROOT', 'User')
    if ($currentRoot -ne $Script:Root) {
        [System.Environment]::SetEnvironmentVariable('WINDOTS_ROOT', $Script:Root, 'User')
    }
    $env:WINDOTS_ROOT = $Script:Root
}


# =====================================================================
# 子命令派发（空参数智能默认：无 state / -Reconfigure → init，否则 → install）
# =====================================================================
$cmd = $Command.ToLowerInvariant().Trim()

$cmdAliases = @{
    'i'  = 'install'
    'up' = 'update'
    'rm' = 'uninstall'
    'hv' = 'harvest'
}
if ($cmdAliases.ContainsKey($cmd)) {
    $cmd = $cmdAliases[$cmd]
}

if ($cmd -eq '') {
    if ($Reconfigure -or -not $state) { $cmd = 'init' }
    else { $cmd = 'install' }
}

switch ($cmd) {
    'update' {
        $personal = Get-WindotsPersonalConfigPath -UserHome $HOME
        if (Test-Path -LiteralPath (Join-Path $personal 'packages.json')) {
            Invoke-WindotsPersonalUpdate -ConfigRoot $personal -Ctx $ctx
            exit 0
        }
        Invoke-Update -Ctx $ctx
        exit 0
    }
    'doctor' {
        Invoke-Doctor -RepoRoot $Script:Root
        exit 0
    }
    'cd' {
        Invoke-Cd -Root $Script:Root
        exit 0
    }
    'link' {
        if (-not $state) {
            Write-Err (msg 'setup.state.missing.err')
            exit 1
        }
        Invoke-Link -Ctx $ctx -State $state
        exit 0
    }
    'harvest' {
        if (-not $state) {
            Write-Err (msg 'setup.state.missing.err')
            exit 1
        }
        Invoke-Harvest -Ctx $ctx -State $state -PackageNames $PackageNames
        exit 0
    }
    'install' {
        if ($Reconfigure) {
            Write-Warn (msg 'setup.reconfigure.init.hint')
        }
        if (-not $state) {
            Write-Err (msg 'install.state.missing.err')
            exit 1
        }
        $personal = Get-WindotsPersonalConfigPath -UserHome $HOME
        if (Test-Path -LiteralPath (Join-Path $personal 'packages.json')) {
            Invoke-WindotsCatalogInstall -ConfigRoot $personal -ScoopRoot (Get-ScoopUserRoot) -State $state -Ctx $ctx
            exit 0
        }
        $plan = Invoke-InteractivePackages -Ctx $ctx -State $state
        if ($null -eq $plan) { exit 0 }
        Invoke-Install -Ctx $ctx -Plan $plan
        exit 0
    }
    'uninstall' {
        if (-not $state) {
            Write-Err (msg 'uninstall.state.missing.err')
            exit 1
        }
        Invoke-Uninstall -Ctx $ctx -State $state
        exit 0
    }
    'migrate' {
        if (-not $state) {
            Write-Err (msg 'migrate.state.missing.err')
            exit 1
        }
        Invoke-Migrate -Ctx $ctx -State $state
        exit 0
    }
    'clean' {
        Invoke-Clean -Ctx $ctx -All:$All
        exit 0
    }
    'init' {
        $personalRoot = Resolve-WindotsPersonalConfig -UserHome $HOME -Ask {
            $useGit = Read-YesNo -Prompt (msg 'personal.mode.prompt') -Default $true
            if ($useGit) {
                return [pscustomobject]@{
                    Mode       = 'git'
                    GitAddress = Read-Text -Prompt (msg 'personal.git.prompt')
                }
            }
            return [pscustomobject]@{
                Mode      = 'link'
                LocalPath = Read-Text -Prompt (msg 'personal.link.prompt')
            }
        }
        $ctx | Add-Member -NotePropertyName PersonalRoot -NotePropertyValue $personalRoot -Force
        $personalCatalog = Import-WindotsPersonalCatalog -PersonalRoot $personalRoot
        $ctx | Add-Member -NotePropertyName PersonalCatalog -NotePropertyValue $personalCatalog -Force
        if (-not $state -or $Reconfigure) {
            $state = Invoke-Interactive -Ctx $ctx
            if ($null -eq $state) { exit 0 }
        }
        else {
            Clear-Host
            Write-Step (msg 'setup.state.title')
            Write-Plan (msg 'setup.state.timestamp' $state['Timestamp'])
            Write-Plan (msg 'setup.state.proxy'     $(if ($state['Proxy_Enabled']) { $state['Proxy_Url'] } else { msg 'interactive.plan.proxy.none' }))
            Write-ScoopSetConfigPlan -ScoopConfig $ctx.Settings.Scoop -UseMirror ([bool]$state['Scoop_Mirror'])
            $savedSelected = @()
            if ($state.Contains('Selected_Packages') -and $null -ne $state['Selected_Packages']) {
                $savedSelected = @($state['Selected_Packages'] | ForEach-Object { [string]$_ })
            }
            Write-PackageList -TitleKey 'setup.state.packages' `
                -SelectedNames $savedSelected `
                -ScoopApps     @($state['Scoop_Apps'] | ForEach-Object { [string]$_ }) `
                -PackagesDef   $ctx.Packages `
                -State         $state
            Write-Plan (msg 'setup.state.chezmoi'   $(if ($state['Chezmoi_Use']) { $state['Chezmoi_User'] } else { msg 'interactive.plan.chezmoi.skip' }))
            Write-Plan (msg 'setup.state.conflict'  $state['Conflict_Mode'])
            Write-Plan (msg 'setup.state.linkmode'  $state['Link_Mode'])
            Write-Info ''
            $useSaved = Read-YesNo -Prompt (msg 'setup.state.use.prompt') -Default $true
            if (-not $useSaved) {
                $state = Invoke-Interactive -Ctx $ctx
                if ($null -eq $state) { exit 0 }
            }
        }
        if (Test-Path -LiteralPath (Join-Path $personalRoot 'packages.json')) {
            Invoke-WindotsBootstrap -Ctx $ctx -State $state
            Invoke-WindotsCatalogInstall -ConfigRoot $personalRoot -ScoopRoot (Get-ScoopUserRoot) -State $state -Ctx $ctx -Elevate
            Invoke-WindotsChezmoi -Ctx $ctx -State $state
        }
        else {
            Invoke-Init -Ctx $ctx -State $state
        }
        exit 0
    }
    default {
        Write-Err  (msg 'setup.cmd.unknown' $Command)
        Write-Info (msg 'setup.cmd.hint')
        exit 1
    }
}
