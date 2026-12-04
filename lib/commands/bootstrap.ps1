# =====================================================================
# Windots 引导软件 (lib/commands/bootstrap.ps1)
# 新初始化只装 PowerShell 7、git、UniGetUI 和 scoop。
# =====================================================================

$Script:WindotsBootstrapWingetIds = @(
    'Microsoft.PowerShell',
    'Git.Git',
    'MartiCliment.UniGetUI'
)

function Get-WindotsStateValue {
    param($State, [string] $Name, $Default = $null)
    if ($State -is [System.Collections.IDictionary]) {
        if ($State.Contains($Name)) { return $State[$Name] }
        return $Default
    }
    $property = $State.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $Default
}

function ConvertTo-WindotsBootstrapState {
    param($State)
    return @{
        Chezmoi_Use   = [bool](Get-WindotsStateValue -State $State -Name 'Chezmoi_Use' -Default $false)
        Chezmoi_User  = [string](Get-WindotsStateValue -State $State -Name 'Chezmoi_User' -Default '')
        Chezmoi_Apply = [bool](Get-WindotsStateValue -State $State -Name 'Chezmoi_Apply' -Default $false)
        Conflict_Mode = [string](Get-WindotsStateValue -State $State -Name 'Conflict_Mode' -Default 'backup')
        Link_Mode     = [string](Get-WindotsStateValue -State $State -Name 'Link_Mode' -Default 'hardlink')
        Scoop_Mirror  = [bool](Get-WindotsStateValue -State $State -Name 'Scoop_Mirror' -Default $false)
    }
}

function Invoke-WindotsBootstrap {
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $State,
        [scriptblock] $WingetInstall,
        [scriptblock] $ScoopInstall
    )

    if ($Ctx.WhatIf) {
        return
    }

    foreach ($id in $Script:WindotsBootstrapWingetIds) {
        if ($WingetInstall) {
            & $WingetInstall $id
        }
        else {
            & winget install --id $id --source winget --accept-package-agreements --accept-source-agreements
        }
    }

    $useMirror = [bool](Get-WindotsStateValue -State $State -Name 'Scoop_Mirror' -Default $false)
    if ($ScoopInstall) {
        & $ScoopInstall $useMirror
    }
    else {
        Install-Scoop -ScoopConfig $Ctx.Settings.Scoop -UseMirror:$useMirror
        if ($useMirror) {
            Switch-ScoopMirror -ScoopConfig $Ctx.Settings.Scoop
        }
    }

    Save-WindotsState -Path $Ctx.StatePath -State (ConvertTo-WindotsBootstrapState -State $State)
}
