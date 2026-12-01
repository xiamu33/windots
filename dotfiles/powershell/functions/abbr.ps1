# Fish-like abbr: expand on Space/Enter only in command position.
# Command position matches the parser's CommandName flag: start of a statement,
# or after | ; && || & . and inside () $() {}. Arguments (a space before the
# word is not enough) do not expand. Tab lists abbr names in that same position.
if (-not $global:ProfileAbbr) { $global:ProfileAbbr = @{} }

function global:Set-Abbr {
  param(
    [Parameter(Mandatory)]
    [string]$Name,
    [Parameter(Mandatory)]
    [string]$Value,
    [string]$Description
  )
  if (-not $Description) { $Description = $Value }
  $global:ProfileAbbr[$Name] = @{
    Value       = $Value
    Description = $Description
  }
}

function script:Get-AbbrExpandText {
  param([string]$Name)
  $entry = $global:ProfileAbbr[$Name]
  if ($entry -is [hashtable]) { return $entry.Value }
  return [string]$entry
}

function script:Test-AbbrCommandName {
  param($Token)
  if (-not $Token) { return $false }
  $flag = [System.Management.Automation.Language.TokenFlags]::CommandName
  return [bool]([int]$Token.TokenFlags -band [int]$flag)
}

# Token the cursor is inside, or the token that ends exactly at the cursor.
function script:Get-AbbrTokenAtCursor {
  param(
    [string]$Line,
    [int]$Cursor
  )
  if ($null -eq $Line) { $Line = '' }
  if ($Cursor -lt 0) { $Cursor = 0 }
  if ($Cursor -gt $Line.Length) { $Cursor = $Line.Length }

  $tokens = $null
  $errors = $null
  try {
    $null = [System.Management.Automation.Language.Parser]::ParseInput($Line, [ref]$tokens, [ref]$errors)
  }
  catch {
    return $null
  }

  $inside = $null
  $justAfter = $null
  foreach ($t in $tokens) {
    if ($t.Kind -eq 'EndOfInput' -or $t.Kind -eq 'NewLine') { continue }
    $start = $t.Extent.StartOffset
    $end = $t.Extent.EndOffset
    if ($start -le $Cursor -and $Cursor -lt $end) {
      $inside = $t
    }
    elseif ($end -eq $Cursor -and $start -lt $end) {
      $justAfter = $t
    }
  }
  # Cursor on the boundary between `g` and `)` in `(g)` is both just-after `g`
  # and at the start of `)`. Expand the token that just finished.
  if ($justAfter -and $inside -and $inside.Extent.StartOffset -eq $Cursor) {
    return $justAfter
  }
  if ($inside) { return $inside }
  return $justAfter
}

# True when a word typed at the cursor would be a new command, not an argument.
function script:Test-AbbrFreshCommandSlot {
  param(
    [string]$Line,
    [int]$Cursor
  )
  if ($null -eq $Line) { $Line = '' }
  if ($Cursor -lt 0) { $Cursor = 0 }
  if ($Cursor -gt $Line.Length) { $Cursor = $Line.Length }

  $probe = 'WindotsAbbrProbe'
  $probeLine = $Line.Substring(0, $Cursor) + ' ' + $probe + ' ' + $Line.Substring($Cursor)
  $tokens = $null
  $errors = $null
  try {
    $null = [System.Management.Automation.Language.Parser]::ParseInput($probeLine, [ref]$tokens, [ref]$errors)
  }
  catch {
    return $false
  }
  $probeAt = $Cursor + 1
  $probeToken = $null
  foreach ($t in $tokens) {
    if ($t.Text -eq $probe -and $t.Extent.StartOffset -eq $probeAt) {
      $probeToken = $t
    }
  }
  return (Test-AbbrCommandName $probeToken)
}

# Space/Enter replacement for the command-position abbr under the cursor.
# Returns $null when the word should be left alone.
function script:Get-AbbrReplace {
  param(
    [string]$Line,
    [int]$Cursor,
    [switch]$WithSpace
  )
  $token = Get-AbbrTokenAtCursor $Line $Cursor
  if (-not (Test-AbbrCommandName $token)) { return $null }
  $word = $token.Text
  if (-not $word -or -not $global:ProfileAbbr.ContainsKey($word)) { return $null }
  $expand = Get-AbbrExpandText $word
  if ($WithSpace) { $expand = "$expand " }
  return [pscustomobject]@{
    Start  = $token.Extent.StartOffset
    Length = $token.Extent.EndOffset - $token.Extent.StartOffset
    Text   = $expand
  }
}

# Tab span for abbr names. $null means fall through to normal completion.
function script:Get-AbbrCompletionSpan {
  param(
    [string]$Line,
    [int]$Cursor
  )
  if ($null -eq $Line) { $Line = '' }
  if ($Cursor -lt 0) { $Cursor = 0 }
  if ($Cursor -gt $Line.Length) { $Cursor = $Line.Length }

  $token = Get-AbbrTokenAtCursor $Line $Cursor
  if ($token -and (Test-AbbrCommandName $token)) {
    $start = $token.Extent.StartOffset
    $end = $token.Extent.EndOffset
    if ($Cursor -gt $start) {
      $cut = [Math]::Min($Cursor, $end)
      return [pscustomobject]@{
        Prefix = $Line.Substring($start, $cut - $start)
        Index  = $start
        Length = $cut - $start
      }
    }
  }

  $wordKinds = @(
    'Identifier', 'Generic', 'StringLiteral', 'StringExpandable',
    'Variable', 'Number', 'Parameter', 'HereStringLiteral', 'HereStringExpandable',
    'Comment'
  )
  if ($token -and ($wordKinds -contains $token.Kind)) { return $null }

  if (Test-AbbrFreshCommandSlot $Line $Cursor) {
    return [pscustomobject]@{
      Prefix = ''
      Index  = $Cursor
      Length = 0
    }
  }
  return $null
}

function script:Register-AbbrCompletion {
  if ($script:AbbrTabExpansion2) { return }
  $script:AbbrTabExpansion2 = $function:global:TabExpansion2
  function global:TabExpansion2 {
    param(
      [Parameter(Mandatory)]
      [string]$inputScript,
      [Parameter(Mandatory)]
      [int]$cursorColumn,
      $ast = $null,
      $tokens = $null,
      $positionOfCursor = $null,
      $options = $null
    )
    $span = Get-AbbrCompletionSpan $inputScript $cursorColumn
    if ($span) {
      $prefix = $span.Prefix
      $abbrMatches = @(
        $global:ProfileAbbr.GetEnumerator() |
          Where-Object { $_.Key -like "${prefix}*" } |
          Sort-Object Key
      )
      if ($abbrMatches.Count -gt 0) {
        $results = [System.Collections.ObjectModel.Collection[System.Management.Automation.CompletionResult]]::new()
        foreach ($item in $abbrMatches) {
          $desc = if ($item.Value -is [hashtable]) { $item.Value.Description } else { [string]$item.Value }
          $null = $results.Add([System.Management.Automation.CompletionResult]::new(
              $item.Key,
              $item.Key,
              [System.Management.Automation.CompletionResultType]::Command,
              $desc
            ))
        }
        return [System.Management.Automation.CommandCompletion]::new(
          $results, -1, $span.Index, $span.Length)
      }
    }
    & $script:AbbrTabExpansion2 @PSBoundParameters
  }
}

if (-not $global:AbbrHandlerRegistered) {
  if (-not (Get-Module PSReadLine -ErrorAction SilentlyContinue)) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
  }
  if (Get-Module PSReadLine -ErrorAction SilentlyContinue) {
    Set-PSReadLineKeyHandler -Chord 'Spacebar' -BriefDescription 'Expand-Abbr' -ScriptBlock {
      param($key, $arg)
      $line = $null
      $cursor = $null
      [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
      $repl = Get-AbbrReplace $line $cursor -WithSpace
      if ($repl) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Replace($repl.Start, $repl.Length, $repl.Text)
        return
      }
      [Microsoft.PowerShell.PSConsoleReadLine]::SelfInsert($key, $arg)
    }
    Set-PSReadLineKeyHandler -Chord 'Enter' -BriefDescription 'Expand-Abbr-Enter' -ScriptBlock {
      $line = $null
      $cursor = $null
      [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
      $repl = Get-AbbrReplace $line $cursor
      if ($repl) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Replace($repl.Start, $repl.Length, $repl.Text)
      }
      [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine()
    }
    $global:AbbrHandlerRegistered = $true
  }
  Register-AbbrCompletion
}
