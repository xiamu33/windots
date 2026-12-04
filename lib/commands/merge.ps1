# =====================================================================
# Windots 合并导出 (lib/commands/merge.ps1)
# 把个人配置目录里的 packages.ubundle 合并回 packages.json。
# =====================================================================

function Invoke-WindotsMerge {
    param(
        [Parameter(Mandatory)][string] $ConfigRoot,
        [switch] $WhatIf
    )

    $bundlePath = Join-Path $ConfigRoot 'packages.ubundle'
    if (-not (Test-Path -LiteralPath $bundlePath)) { return 'bundle-missing' }
    if ($WhatIf) { return 'planned' }

    Merge-WindotsCatalogBundle -ConfigRoot $ConfigRoot
    return 'ok'
}
