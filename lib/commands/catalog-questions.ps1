# =====================================================================
# Windots 清单初始化提问 (lib/commands/catalog-questions.ps1)
# 只询问引导和配置同步需要的字段。选择来自 packages.json。
# =====================================================================

function Invoke-WindotsCatalogQuestions {
    param([Parameter(Mandatory)] $Ctx)

    $set = $Ctx.Settings
    $useScoopMirror = Read-YesNo -Prompt (msg 'interactive.mirror.prompt') -Default ([bool]$set.Scoop.UseMirror)

    $useChezmoi = Read-YesNo -Prompt (msg 'interactive.chezmoi.prompt') -Default ([bool]$set.Chezmoi.Enabled)
    $chezmoiUser = ''
    $chezmoiApply = $false
    if ($useChezmoi) {
        $chezmoiUser = Read-Text -Prompt (msg 'interactive.chezmoi.user.prompt') -Default ([string]$set.Chezmoi.Username)
        $chezmoiApply = Read-YesNo -Prompt (msg 'interactive.chezmoi.apply.prompt') -Default ([bool]$set.Chezmoi.ApplyOnInit)
    }

    $conflictChoice = Select-One -Title (msg 'interactive.conflict.title') -Items @(
        (msg 'interactive.conflict.overwrite'),
        (msg 'interactive.conflict.backup'),
        (msg 'interactive.conflict.keep')
    ) -DefaultIdx 0
    $conflictMode = if ($conflictChoice -eq (msg 'interactive.conflict.backup')) { 'backup' }
        elseif ($conflictChoice -eq (msg 'interactive.conflict.keep')) { 'keep' }
        else { 'overwrite' }

    $linkChoice = Select-One -Title (msg 'interactive.linkmode.title') -Items @(
        (msg 'interactive.linkmode.hardlink'),
        (msg 'interactive.linkmode.symlink'),
        (msg 'interactive.linkmode.copy')
    ) -DefaultIdx 0
    $linkMode = if ($linkChoice -eq (msg 'interactive.linkmode.copy')) { 'copy' }
        elseif ($linkChoice -eq (msg 'interactive.linkmode.symlink')) { 'symlink' }
        else { 'hardlink' }

    return @{
        Chezmoi_Use   = [bool]$useChezmoi
        Chezmoi_User  = [string]$chezmoiUser
        Chezmoi_Apply = [bool]$chezmoiApply
        Conflict_Mode = [string]$conflictMode
        Link_Mode     = [string]$linkMode
        Scoop_Mirror  = [bool]$useScoopMirror
    }
}
