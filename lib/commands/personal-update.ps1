# =====================================================================
# Windots 个人配置更新 (lib/commands/personal-update.ps1)
# 只拉取个人配置目录。保留本机运行时状态。
# 不升级已安装软件，也不替换 windots 命令。
# =====================================================================

function Invoke-WindotsPersonalUpdate {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [Parameter(Mandatory)] $Ctx,
        [scriptblock] $Git
    )

    if ([bool]$Ctx.WhatIf) { return }

    $statePath = Join-Path $ConfigRoot '.windots-state.psd1'
    $stateBytes = $null
    if (Test-Path -LiteralPath $statePath) {
        $stateBytes = [System.IO.File]::ReadAllBytes($statePath)
    }

    $pullError = $null
    try {
        if ($Git) {
            & $Git $ConfigRoot
        }
        else {
            & git -C $ConfigRoot pull
            if ($LASTEXITCODE -ne 0) {
                $pullError = "git pull failed with exit $LASTEXITCODE"
            }
        }
    }
    catch {
        $pullError = $_.Exception.Message
    }
    finally {
        if ($null -ne $stateBytes) {
            [System.IO.File]::WriteAllBytes($statePath, $stateBytes)
        }
    }

    if ($null -ne $pullError) { throw $pullError }
}
