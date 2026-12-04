# =====================================================================
# Windots chezmoi (lib/commands/chezmoi.ps1)
# 初始化单独接入 chezmoi。源由使用者给出，不从个人配置仓库推断。
# windots 不克隆、不拥有这份源仓库。
# =====================================================================

function Invoke-WindotsChezmoi {
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $State,
        [string] $PersonalRemote = '',
        [scriptblock] $Chezmoi
    )

    # 个人仓库地址只用于对照，不能拿来代替使用者给出的 chezmoi 源。
    $null = $PersonalRemote

    if ([bool]$Ctx.WhatIf) { return }

    Save-WindotsState -Path $Ctx.StatePath -State (ConvertTo-WindotsBootstrapState -State $State)

    $use = [bool](Get-WindotsStateValue -State $State -Name 'Chezmoi_Use' -Default $false)
    $source = [string](Get-WindotsStateValue -State $State -Name 'Chezmoi_User' -Default '')
    $apply = [bool](Get-WindotsStateValue -State $State -Name 'Chezmoi_Apply' -Default $false)
    if (-not $use -or [string]::IsNullOrWhiteSpace($source)) { return }

    $chezmoiArgs = [System.Collections.Generic.List[string]]::new()
    $chezmoiArgs.Add('init')
    if ($apply) { $chezmoiArgs.Add('--apply') }
    $chezmoiArgs.Add($source)
    $argArray = $chezmoiArgs.ToArray()
    if ($Chezmoi) {
        & $Chezmoi @argArray
    }
    else {
        & chezmoi @argArray
    }
}
