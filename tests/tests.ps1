param([string]$Target = (Join-Path $PSScriptRoot '..\src\WHSTR\WHSTR.psd1'))
$ErrorActionPreference = 'Stop'
Import-Module $Target -Force
$module = Get-Module WHSTR
$moduleRoot = $module.ModuleBase
foreach ($file in 'History.ps1', 'Favorites.ps1', 'Console.ps1', 'PSReadLine.ps1') {
    . (Join-Path $moduleRoot "Private\$file")
}
function Get-WhstrConsole { return [SimulatedConsole] }
$actualTerminalEnable = ${function:Enable-WhstrVirtualTerminal}
$actualTerminalRestore = ${function:Restore-WhstrVirtualTerminal}
$script:testTerminalMode = 0
$script:terminalEnableCount = 0
$script:terminalRestoreCount = 0
function Enable-WhstrVirtualTerminal { $script:terminalEnableCount++; return $script:testTerminalMode }
function Restore-WhstrVirtualTerminal { $script:terminalRestoreCount++ }
function Test-WhstrKeyAvailable {
    if ([SimulatedConsole]::Position -ge [SimulatedConsole]::Keys.Count) { throw 'Simulated key queue exhausted.' }
    $name = [SimulatedConsole]::Keys[[SimulatedConsole]::Position]
    switch ($name) {
        'ResizeGrow' { [SimulatedConsole]::WindowWidth = 100; [SimulatedConsole]::WindowHeight = 12 }
        'ResizeShrink' { [SimulatedConsole]::WindowWidth = 35; [SimulatedConsole]::WindowHeight = 8 }
        'ResizeTiny' { [SimulatedConsole]::WindowWidth = 5; [SimulatedConsole]::WindowHeight = 4 }
        'ResizeRestore' { [SimulatedConsole]::WindowWidth = 80; [SimulatedConsole]::WindowHeight = 25 }
        default { return $true }
    }
    [SimulatedConsole]::Position++
    [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Resize'; Name=$name })
    return $false
}
$loop = {
    $favoritesPath = Join-Path (Join-Path $env:LOCALAPPDATA 'WHSTR') 'favorites.json'
    $selection = Invoke-WhstrConsole -History $history -RawHistory $rawHistory `
        -HistoryPaths @() -DisplayFolder $displayFolder -FavoritesPath $favoritesPath
    if ($null -ne $selection) {
        if ($PassThru) { $selection }
        else { Send-CommandToPrompt -Command $selection }
    }
}
class SimulatedConsole {
    static [object[]] $Keys = @()
    static [int] $Position = 0
    static [Collections.Generic.List[object]] $Events = [Collections.Generic.List[object]]::new()
    static [ConsoleColor] $ForegroundColor = [ConsoleColor]::White
    static [ConsoleColor] $BackgroundColor = [ConsoleColor]::Black
    static [bool] $CursorVisible = $true
    static [int] $WindowWidth = 80
    static [int] $WindowHeight = 25
    static [int] $WindowTop = 0
    static [bool] $ResizeOnNextCursor = $false
    static [bool] $Bold = $false
    static [string] $FailWrite = ''
    static [void] Reset([string[]]$keys) {
        [SimulatedConsole]::Keys = @($keys)
        [SimulatedConsole]::Position = 0
        [SimulatedConsole]::Events = [Collections.Generic.List[object]]::new()
        [SimulatedConsole]::ForegroundColor = [ConsoleColor]::White
        [SimulatedConsole]::BackgroundColor = [ConsoleColor]::Black
        [SimulatedConsole]::ResizeOnNextCursor = $false
        [SimulatedConsole]::Bold = $false
        [SimulatedConsole]::FailWrite = ''
    }
    static [void] Clear() { [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Clear'; Text=''; Foreground=[SimulatedConsole]::ForegroundColor; Background=[SimulatedConsole]::BackgroundColor }) }
    static [void] SetCursorPosition([int]$x, [int]$y) {
        if ([SimulatedConsole]::ResizeOnNextCursor) {
            [SimulatedConsole]::ResizeOnNextCursor = $false
            [SimulatedConsole]::WindowWidth = 35
            [SimulatedConsole]::WindowHeight = 8
            throw [ArgumentOutOfRangeException]::new('y')
        }
        [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Cursor'; X=$x; Y=$y })
    }
    static [void] Write([object]$value) {
        $text = [string]$value
        $escape = [string][char]27
        if ($text -ceq "$escape[1m" -or $text -ceq "$escape[22m") {
            [SimulatedConsole]::Bold = $text -ceq "$escape[1m"
            [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Control'; Text=$text })
            return
        }
        if ([SimulatedConsole]::FailWrite -and $text -ceq [SimulatedConsole]::FailWrite) {
            [SimulatedConsole]::FailWrite = ''
            throw [IO.IOException]::new('Simulated console write failure')
        }
        [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Write'; Text=$text; Foreground=[SimulatedConsole]::ForegroundColor; Background=[SimulatedConsole]::BackgroundColor; Bold=[SimulatedConsole]::Bold })
    }
    static [ConsoleKeyInfo] ReadKey([bool]$intercept) {
        if ([SimulatedConsole]::Position -ge [SimulatedConsole]::Keys.Count) { throw 'Simulated key queue exhausted.' }
        $name = [SimulatedConsole]::Keys[[SimulatedConsole]::Position]
        [SimulatedConsole]::Position++
        [SimulatedConsole]::Events.Add([pscustomobject]@{ Type='Read'; Key=$name })
        if ($name -eq 'ResizeDown') {
            [SimulatedConsole]::WindowWidth++
            return [ConsoleKeyInfo]::new([char]0, [ConsoleKey]::DownArrow, $false, $false, $false)
        }
        if ($name -eq 'ResizeDuringDraw') {
            [SimulatedConsole]::ResizeOnNextCursor = $true
            return [ConsoleKeyInfo]::new([char]0, [ConsoleKey]::DownArrow, $false, $false, $false)
        }
        if ($name -eq 'Ctrl+T') {
            return [ConsoleKeyInfo]::new([char]20, [ConsoleKey]::T, $false, $false, $true)
        }
        if ($name -eq 'Ctrl+M') {
            return [ConsoleKeyInfo]::new([char]13, [ConsoleKey]::M, $false, $false, $true)
        }
        if ($name -eq 'Ctrl+V') {
            return [ConsoleKeyInfo]::new([char]22, [ConsoleKey]::V, $false, $false, $true)
        }
        if ($name -match '^Ctrl\+([FSEJIYU])$') {
            $letter = $Matches[1]
            return [ConsoleKeyInfo]::new([char]([int][char]$letter - 64), [ConsoleKey]::$letter, $false, $false, $true)
        }
        if ($name -eq 'Tab') {
            return [ConsoleKeyInfo]::new([char]9, [ConsoleKey]::Tab, $false, $false, $false)
        }
        if ($name.Length -eq 1) {
            $key = if ($name -eq '*') { [ConsoleKey]::Multiply }
                   elseif ($name -cmatch '^[a-zA-Z]$') { [ConsoleKey]::$($name.ToUpperInvariant()) }
                   else { [ConsoleKey]::Oem8 }
            return [ConsoleKeyInfo]::new([char]$name, $key, $false, $false, $false)
        }
        return [ConsoleKeyInfo]::new([char]0, [ConsoleKey]::$name, $false, $false, $false)
    }
}

class SimulatedNativeTerminal {
    static [uint32] $Mode = 0
    static [bool] $Available = $true
    static [IntPtr] GetStdHandle([int]$handle) { return [IntPtr]::Zero }
    static [bool] GetConsoleMode([IntPtr]$handle, [ref]$mode) {
        $mode.Value = [SimulatedNativeTerminal]::Mode
        return [SimulatedNativeTerminal]::Available
    }
    static [bool] SetConsoleMode([IntPtr]$handle, [uint32]$mode) {
        [SimulatedNativeTerminal]::Mode = $mode
        return $true
    }
}

$historyData = @(
    [pscustomobject]@{ Command = 'first-command'; Display = 'first-command' },
    [pscustomobject]@{ Command = 'second-command'; Display = 'second-command' }
)
function Get-EventWrites { @([SimulatedConsole]::Events | Where-Object Type -eq 'Write') }
function Get-KeyUpdate([int]$Index) {
    $reads = @(for ($i = 0; $i -lt [SimulatedConsole]::Events.Count; $i++) {
        if ([SimulatedConsole]::Events[$i].Type -eq 'Read') { $i }
    })
    @([SimulatedConsole]::Events[($reads[$Index] + 1)..($reads[$Index + 1] - 1)])
}
function Get-LastFrameWrites {
    param([int]$Offset = 0)
    $frames = @(for ($i = 0; $i -lt [SimulatedConsole]::Events.Count; $i++) {
        if ([SimulatedConsole]::Events[$i].Type -eq 'Cursor' -and [SimulatedConsole]::Events[$i].Y -eq 0) { $i }
    })
    $index = $frames.Count - 1 - $Offset
    $start = $frames[$index] + 1
    $end = if ($index + 1 -lt $frames.Count) { $frames[$index + 1] - 1 } else { [SimulatedConsole]::Events.Count - 2 }
    @([SimulatedConsole]::Events[$start..$end] | Where-Object Type -eq 'Write')
}
function Get-LastInfoWrites {
    $events = [SimulatedConsole]::Events
    $starts = @(for ($i = 0; $i -lt $events.Count; $i++) {
        if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 1) { $i }
    })
    $start = $starts[-1]
    $end = @(for ($i = $start + 1; $i -lt $events.Count; $i++) {
        if ($events[$i].Type -eq 'Cursor') { $i; break }
    })[0]
    @($events[($start + 1)..($end - 1)] | Where-Object Type -eq 'Write')
}
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Remove-HistoryCommand([string]$Selected, [string[]]$HistoryPaths) { $script:deleted = $Selected }
function Read-Favorites([string]$Path) { return @($script:testFavorites) }
function Update-Favorites([string]$Path, [string]$Command, [bool]$Remove = $false, [string]$ReplaceWith) {
    $script:favoriteUpdates++
    $script:testFavorites = @($script:testFavorites | Where-Object { $_.Command -cne $Command })
    if (-not $Remove) {
        if ($PSBoundParameters.ContainsKey('ReplaceWith')) { $Command = $ReplaceWith }
        $script:testFavorites += [pscustomobject]@{ Command = $Command; Display = [regex]::Replace($Command, '[\x00-\x1f\x7f-\x9f]', ' ') }
    }
    return @($script:testFavorites)
}
function Run-ConsoleCase([string]$Name, [string[]]$Keys, [scriptblock]$Assert, [object[]]$RawHistoryData = $historyData, [switch]$PromptHandoff, [string]$DisplayPath = '%APPDATA%\Microsoft\Windows\PowerShell\PSReadLine') {
    [SimulatedConsole]::Reset($Keys)
    $script:deleted = $null
    $script:promptCommand = $null
    $script:testFavorites = @()
    $script:favoriteUpdates = 0
    function Send-CommandToPrompt([string]$Command) {
        Assert-True ([SimulatedConsole]::Events[-1].Type -eq 'Clear') 'Prompt handoff occurred before console cleanup'
        $script:promptCommand = $Command
    }
    $history = @($historyData)
    $rawHistory = @($RawHistoryData)
    $displayFolder = $DisplayPath
    $PassThru = -not $PromptHandoff
    $output = @(& $loop)
    & $Assert $output
    Write-Output "PASS $Name"
}

[SimulatedConsole]::Reset(@())
Write-InfoLine -Text 'plain CTRL tail' -Highlight @(9, 6, 8, 7, 7, -1, 100) -Width 20
$infoWrites = @(Get-EventWrites)
Assert-True (($infoWrites.Text -join '') -ceq ' plain CTRL tail    ') 'Batched info writing changed text or padding'
Assert-True ($infoWrites.Count -le 5 -and @($infoWrites | Where-Object Foreground -eq ([ConsoleColor]::DarkBlue)).Count -eq 1) 'Info writing did not batch contiguous color segments'
Assert-True (@($infoWrites | Where-Object { $_.Text -ceq 'CTRL' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Batched info writing changed highlight positions'
[SimulatedConsole]::Reset(@())
Write-InfoLine -Text 'plain CTRL tail' -Highlight @(6, 7, 8, 9) -Width 8
$infoWrites = @(Get-EventWrites)
Assert-True ($infoWrites.Count -eq 3 -and ($infoWrites.Text -join '') -ceq ' plain C' -and
    $infoWrites[2].Foreground -eq [ConsoleColor]::DarkBlue) 'Clipping split a highlight incorrectly'
Write-Output 'PASS batched info writes preserve text, colors, padding, and clipping'

[SimulatedConsole]::Reset(@())
Write-HistoryRow -Text 'first-command' -Search 'first*command' -Width 11 -Selected $true -Bold $true
$selectedWrites = @(Get-EventWrites)
Assert-True (($selectedWrites.Text -join '') -ceq ' first-com~') 'Selected row clipping changed the command'
Assert-True ($selectedWrites[0].Text -ceq ' ' -and $selectedWrites[0].Foreground -eq [ConsoleColor]::White -and $selectedWrites[0].Background -eq [ConsoleColor]::DarkBlue -and $selectedWrites[0].Bold) 'Selected row prefix did not retain selection styling'
Assert-True (@($selectedWrites | Where-Object { $_.Text -in @('first', 'com') -and $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 2) 'Selected wildcard matches were not Magenta on DarkBlue'
Assert-True (@($selectedWrites | Where-Object { $_.Text -in @('-', '~') -and $_.Foreground -eq [ConsoleColor]::White -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 2) 'Selected unmatched text or clipping marker was not white on DarkBlue'
Assert-True (@($selectedWrites | Where-Object { -not $_.Bold }).Count -eq 0 -and -not [SimulatedConsole]::Bold) 'Selected text or clipping marker was not bold, or bold leaked'
Write-HistoryRow -Text 'other' -Search '' -Width 11 -Selected $false -Bold $true
Assert-True (@(Get-EventWrites | Where-Object { $_.Text -ceq 'other' -and -not $_.Bold }).Count -eq 1) 'Bold leaked to an unselected row'
Write-Output 'PASS selected row preserves clipped bold Magenta matches'
[SimulatedConsole]::Reset(@())
[SimulatedConsole]::FailWrite = 'command'
$failed = $false
try { Write-HistoryRow -Text 'first-command' -Search 'command' -Width 20 -Selected $true -Bold $true }
catch [IO.IOException] { $failed = $true }
Assert-True ($failed -and -not [SimulatedConsole]::Bold) 'Bold was not reset after a write failure'
Write-Output 'PASS selected row resets bold after write failure'

$cjk = [string][char]0x4e2d
$accent = 'e' + [char]0x0301
$emoji = [char]::ConvertFromUtf32(0x1f600)
$joinedEmoji = [char]::ConvertFromUtf32(0x1f469) + [char]0x200d + [char]::ConvertFromUtf32(0x1f4bb)
$flag = [char]::ConvertFromUtf32(0x1f1e9) + [char]::ConvertFromUtf32(0x1f1f0)
foreach ($case in @(@($cjk, 2), @($accent, 1), @($emoji, 2), @($joinedEmoji, 2), @($flag, 2))) {
    Assert-True ((Get-WhstrTextWidth -Text $case[0]) -eq $case[1]) 'Unicode cell width was incorrect'
    Assert-True (@(Get-WhstrTextElements -Text $case[0]).Count -eq 1) 'Unicode text element was split'
}
$unicodeText = 'A' + $cjk + $emoji + $accent + 'Z'
Assert-True ((Get-WhstrTextPrefix -Text $unicodeText -Width 4) -ceq ('A' + $cjk)) 'Prefix split or exceeded a wide Unicode character'
Assert-True ((Get-WhstrTextSuffix -Text $unicodeText -Width 4) -ceq ($emoji + $accent + 'Z')) 'Suffix split or mismeasured Unicode text'
Assert-True ((Get-WhstrPreviousTextBoundary -Text $unicodeText -Position ($unicodeText.Length - 1)) -eq (1 + $cjk.Length + $emoji.Length)) 'Backspace boundary split a combining sequence'
[SimulatedConsole]::Reset(@())
Write-HistoryRow -Text $unicodeText -Search $emoji -Width 7 -Selected $true -Bold $true
$unicodeWrites = @(Get-EventWrites)
Assert-True (($unicodeWrites.Text -join '') -ceq (' A' + $cjk + $emoji + '~')) 'Unicode history clipping was incorrect'
Assert-True (@($unicodeWrites | Where-Object { $_.Text -ceq $emoji -and $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Bold }).Count -eq 1) 'Unicode match lost its highlight or bold'
Assert-True ((Get-WhstrTextWidth -Text ($unicodeWrites.Text -join '')) -eq 7) 'Unicode history row did not fill its cell width'
[SimulatedConsole]::Reset(@())
Write-HistoryRow -Text $accent -Search ([string][char]0x0301) -Width 4 -Selected $false
Assert-True (@(Get-EventWrites | Where-Object { $_.Text -ceq $accent -and $_.Foreground -eq [ConsoleColor]::Magenta }).Count -eq 1) 'A match inside a combining sequence split the grapheme'
[SimulatedConsole]::Reset(@())
Write-InfoLine -Text ($cjk + $emoji + 'X') -Highlight @() -Width 6
Assert-True ((Get-WhstrTextWidth -Text ((Get-EventWrites).Text -join '')) -eq 6) 'Unicode info line did not fit its cell width'
Write-Output 'PASS Unicode cell widths, grapheme clipping, and highlights'

$script:WhstrTerminalNative = [SimulatedNativeTerminal]
try {
    [SimulatedNativeTerminal]::Mode = 3
    Assert-True ((& $actualTerminalEnable) -eq 1 -and [SimulatedNativeTerminal]::Mode -eq 7) 'Virtual terminal mode did not preserve existing flags'
    & $actualTerminalRestore
    Assert-True ([SimulatedNativeTerminal]::Mode -eq 3) 'Virtual terminal mode restoration changed other flags'
    [SimulatedNativeTerminal]::Mode = 7
    Assert-True ((& $actualTerminalEnable) -eq 0 -and [SimulatedNativeTerminal]::Mode -eq 7) 'Already-enabled terminal mode was changed'
    [SimulatedNativeTerminal]::Available = $false
    Assert-True ((& $actualTerminalEnable) -eq -1) 'Unavailable terminal was not reported'
}
finally {
    [SimulatedNativeTerminal]::Available = $true
    $script:WhstrTerminalNative = $null
}
Write-Output 'PASS native terminal mode setup preserves flags'

$script:terminalEnableCount = 0
Run-ConsoleCase 'startup unselected' @('Escape') {
    param($output)
    Assert-True ($output.Count -eq 0) 'startup unexpectedly executed a command'
    Assert-True ($script:terminalEnableCount -eq 0) 'Bold initialization ran before a row was selected'
    $events = [SimulatedConsole]::Events
    $separator = @(for ($i = 0; $i -lt $events.Count - 1; $i++) {
        if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 3) { $events[$i + 1] }
    })
    Assert-True ($separator.Count -eq 1 -and $separator[0].Text -ceq (([string][char]0x2500) * 80) -and
        $separator[0].Foreground -eq [ConsoleColor]::Magenta -and $separator[0].Background -eq [ConsoleColor]::Black) 'Separator was not a full-width thin Magenta line'
    foreach ($y in 0..4) {
        $start = @(for ($i = 0; $i -lt $events.Count; $i++) {
            if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq $y) { $i; break }
        })[0]
        $end = @(for ($i = $start + 1; $i -lt $events.Count; $i++) {
            if ($events[$i].Type -eq 'Cursor') { $i; break }
        })[0]
        $line = (($events[($start + 1)..($end - 1)] | Where-Object Type -eq 'Write').Text -join '')
        Assert-True ($line.Length -eq 80) "Row $y did not use the full terminal width"
    }
    Assert-True (@($events | Where-Object { $_.Type -eq 'Cursor' -and $_.Y -eq 4 }).Count -eq 1) 'First history row did not follow the separator'
    $row = @(Get-LastFrameWrites | Where-Object Text -like 'first-command*' | Select-Object -First 1)
    Assert-True ($row.Count -eq 1 -and $row[0].Background -eq [ConsoleColor]::Black) 'startup first row was selected'
}
try {
    $originalHistoryData = $historyData
    $historyData = @(
        [pscustomobject]@{ Command = ('echo ' + $emoji); Display = ('echo ' + $emoji) },
        [pscustomobject]@{ Command = 'other'; Display = 'other' }
    )
    Run-ConsoleCase 'emoji search waits for complete surrogate pair' @([string]$emoji[0], [string]$emoji[1], 'Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq ('echo ' + $emoji)) 'Emoji input did not select the matching command'
        Assert-True (@(Get-EventWrites | Where-Object { $_.Text -ceq [string]$emoji[0] -or $_.Text -ceq [string]$emoji[1] }).Count -eq 0) 'An incomplete surrogate was drawn'
        Assert-True (@(Get-LastFrameWrites | Where-Object { $_.Text -ceq $emoji -and $_.Foreground -eq [ConsoleColor]::Magenta }).Count -ge 1) 'Emoji query or match was not highlighted'
    }
    Run-ConsoleCase 'emoji backspace removes the complete grapheme' @([string]$emoji[0], [string]$emoji[1], 'Backspace', 'Escape') {
        param($output)
        Assert-True ($output.Count -eq 0 -and [SimulatedConsole]::Position -eq 4) 'Backspace left part of the emoji search'
    }
    Run-ConsoleCase 'incomplete Unicode search input is reported' @([string]$emoji[1], [string]$emoji[0], 't', 'Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'other') 'Incomplete surrogate corrupted the subsequent search'
        Assert-True (@(Get-EventWrites | Where-Object { $_.Text -like '*Incomplete Unicode input*' }).Count -ge 1) 'Incomplete Unicode input was not reported'
    }
}
finally { $historyData = $originalHistoryData }
try {
    [SimulatedConsole]::WindowWidth = 30
    Run-ConsoleCase 'Unicode source path stays aligned' @('Escape') {
        param($output)
        $events = [SimulatedConsole]::Events
        $start = @(for ($i = 0; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 2) { $i; break } })[0]
        $end = @(for ($i = $start + 1; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor') { $i; break } })[0]
        $status = (($events[($start + 1)..($end - 1)] | Where-Object Type -eq 'Write').Text -join '')
        Assert-True ((Get-WhstrTextWidth -Text $status) -eq 30 -and $status.EndsWith(' Hits: 2 ')) 'Unicode source path shifted the hit count'
    } -DisplayPath ('C:\' + ($cjk * 10) + $emoji + '\history')
}
finally { [SimulatedConsole]::WindowWidth = 80 }
[SimulatedConsole]::Reset(@('Home', 'RightArrow', 'Delete', 'End', 'LeftArrow', 'Backspace', 'Delete', 'Enter'))
$editedUnicode = Edit-Favorite -Command ('a' + $emoji + $cjk + $accent + 'z')
Assert-True ($editedUnicode -ceq ('a' + $cjk)) 'Favorite editor split a surrogate pair or combining sequence'
[SimulatedConsole]::Reset(@([string]$emoji[1], [string]$emoji[0], 'x', 'Enter'))
$editedUnicode = Edit-Favorite -Command 'a'
Assert-True ($editedUnicode -ceq 'ax') 'Incomplete surrogate corrupted the favorite edit'
Assert-True (@(Get-EventWrites | Where-Object { $_.Text -like '*Incomplete Unicode input*' }).Count -ge 1) 'Incomplete favorite input was not reported'
[SimulatedConsole]::Reset(@('Escape'))
$null = Edit-Favorite -Command ('A' + $cjk + $emoji + $accent + 'Z')
Assert-True (@([SimulatedConsole]::Events | Where-Object { $_.Type -eq 'Cursor' -and $_.Y -eq 2 -and $_.X -eq 7 }).Count -eq 1) 'Favorite editor cursor did not use Unicode cell width'
Write-Output 'PASS Unicode query, source alignment, and favorite editing'
Run-ConsoleCase 'Enter/Delete no selection' @('Enter','Delete','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0 -and $null -eq $script:deleted) 'Enter/Delete without selection acted on a command'
    Assert-True ([SimulatedConsole]::Position -eq 3) 'Enter/Delete no-selection case did not consume enough keys'
}
Run-ConsoleCase 'Down selects first' @('DownArrow','Delete','Escape','Escape','Escape') {
    param($output)
    $frame = @(Get-LastFrameWrites 1)
    $row = @($frame | Where-Object Text -like 'first-command*' | Select-Object -First 1)
    Assert-True ($row.Count -eq 1 -and $row[0].Background -eq [ConsoleColor]::DarkBlue -and $row[0].Foreground -eq [ConsoleColor]::White -and $row[0].Bold) 'Down did not select the first row in bold white on DarkBlue'
}
Run-ConsoleCase 'arrows repaint only changed rows' @('DownArrow','DownArrow','UpArrow','UpArrow','Enter') {
    param($output)
    Assert-True (@([SimulatedConsole]::Events | Where-Object Type -eq 'Clear').Count -eq 2) 'Arrow navigation cleared the screen'
    $first = @(Get-KeyUpdate 0)
    $second = @(Get-KeyUpdate 1)
    $up = @(Get-KeyUpdate 2)
    $boundary = @(Get-KeyUpdate 3 | Where-Object Type -eq 'Write')
    Assert-True ((@($first | Where-Object Type -eq 'Cursor').Y -join ',') -eq '4') 'First selection repainted the wrong rows'
    Assert-True (@($first | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'first-command' -and $_.Background -eq [ConsoleColor]::DarkBlue -and $_.Foreground -eq [ConsoleColor]::White }).Count -eq 1) 'First selection was not highlighted'
    Assert-True ((@($second | Where-Object Type -eq 'Cursor').Y -join ',') -eq '4,5') 'Down did not repaint the previous and new selection'
    Assert-True (@($second | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'first-command' -and $_.Background -eq [ConsoleColor]::Black }).Count -eq 1) 'Previous selection remained highlighted'
    Assert-True (@($up | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'first-command' -and $_.Background -eq [ConsoleColor]::DarkBlue -and $_.Foreground -eq [ConsoleColor]::White }).Count -eq 1) 'Up did not highlight the previous row'
    Assert-True ($boundary.Count -eq 0 -and $output[0] -eq 'first-command') 'Arrow at boundary redrew rows or changed selection'
}
try {
    $originalHistoryData = $historyData
    $historyData = @(1..10 | ForEach-Object { [pscustomobject]@{ Command = "command-$_"; Display = "command-$_" } })
    [SimulatedConsole]::WindowHeight = 9
    Run-ConsoleCase 'page navigation and boundaries select and scroll without clearing' @('PageDown','PageDown','PageUp','Home','End','PageDown','PageUp','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'command-6') 'Page movement did not use the viewport height'
        $firstPage = @(Get-KeyUpdate 0)
        Assert-True (@($firstPage | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq 'command-4' -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Initial PageDown did not select the bottom of the first page'
        $secondPage = @(Get-KeyUpdate 1)
        Assert-True (@($secondPage | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq 'command-8' -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'PageDown did not scroll to the next page'
        Assert-True (@(Get-KeyUpdate 5 | Where-Object Type -eq 'Write').Count -eq 0) 'PageDown at the end repainted unchanged rows'
        Assert-True (@([SimulatedConsole]::Events | Where-Object Type -eq 'Clear').Count -eq 2) 'Page navigation cleared the console'
    }
}
finally {
    $historyData = $originalHistoryData
    [SimulatedConsole]::WindowHeight = 25
}
Run-ConsoleCase 'page navigation clamps short results' @('PageDown','PageDown','Home','PageUp','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Page navigation did not clamp to the result boundaries'
}
try {
    [SimulatedConsole]::WindowHeight = 6
    Run-ConsoleCase 'minimum height retains one navigable result row' @('PageDown','PageDown','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'Single-row page navigation selected the wrong command'
        Assert-True ((@(Get-KeyUpdate 1 | Where-Object Type -eq 'Cursor').Y -join ',') -ceq '4') 'Single-row scrolling repainted outside the result row'
    }
}
finally { [SimulatedConsole]::WindowHeight = 25 }
Run-ConsoleCase 'page and boundary keys do nothing with empty results' @('z','PageUp','PageDown','Home','End','Escape','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0 -and [SimulatedConsole]::Position -eq 7) 'Empty-result navigation acted on a command'
}
& {
    $actualSearch = ${function:Get-WhstrSearchResults}
    function Get-WhstrSearchResults {
        param($History, $Search, $CaseSensitive)
        $script:filterCalls++
        & $actualSearch -History $History -Search $Search -CaseSensitive $CaseSensitive
    }
    $script:filterCalls = 0
    try {
        Run-ConsoleCase 'navigation, feedback and resize reuse filtered results' @('c','DownArrow','PageDown','Home','End','Ctrl+Y','ResizeDown','Enter') {
            param($output)
            Assert-True ($script:filterCalls -eq 2) 'Navigation, feedback or resize unnecessarily repeated filtering'
            Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'Cached navigation changed selection'
        }
    }
    finally { [SimulatedConsole]::WindowWidth = 80 }
    $script:filterCalls = 0
    Run-ConsoleCase 'query, case and view changes invalidate filtering' @('F','Ctrl+T','Ctrl+T','Backspace','Ctrl+M','Ctrl+M','Escape') {
        param($output)
        Assert-True ($script:filterCalls -eq 7 -and $output.Count -eq 0) 'Query, case or view change did not invalidate filtering'
    }
    $script:filterCalls = 0
    Run-ConsoleCase 'history deletion invalidates the current filtered results' @('c','DownArrow','Delete','y','Enter') {
        param($output)
        Assert-True ($script:filterCalls -eq 3 -and $output[0] -ceq 'second-command') 'Deletion left stale cached results'
    }
    Remove-Variable -Name filterCalls -Scope Script
}
Run-ConsoleCase 'favorite removal refreshes results before reuse' @('DownArrow','Ctrl+Y','DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Delete','y','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'Favorite removal left stale cached results'
}
try {
    $originalHistoryData = $historyData
    $historyData = @(1..4 | ForEach-Object { [pscustomobject]@{ Command = "command-$_"; Display = "command-$_" } })
    [SimulatedConsole]::WindowHeight = 7
    Run-ConsoleCase 'arrow scrolling repaints visible rows' @('UpArrow','UpArrow','UpArrow','Enter') {
        param($output)
        Assert-True (@([SimulatedConsole]::Events | Where-Object Type -eq 'Clear').Count -eq 2) 'Scrolling cleared the screen'
        $jump = @(Get-KeyUpdate 0)
        $scrollUp = @(Get-KeyUpdate 2)
        Assert-True ((@($jump | Where-Object Type -eq 'Cursor').Y -join ',') -eq '4,5') 'Jump to last entry did not repaint the viewport'
        Assert-True (@($jump | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'command-4' -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Last entry was not selected'
        Assert-True (@($scrollUp | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'command-2' -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Scrolling up did not select the correct entry'
        Assert-True ($output[0] -eq 'command-2') 'Scrolling changed the selected command'
    }
}
finally {
    $historyData = $originalHistoryData
    [SimulatedConsole]::WindowHeight = 25
}
Run-ConsoleCase 'arrow clears transient feedback' @('DownArrow','Ctrl+Y','DownArrow','Escape','Escape') {
    param($output)
    $update = @(Get-KeyUpdate 2)
    Assert-True (@($update | Where-Object Type -eq 'Clear').Count -eq 0) 'Clearing transient feedback cleared the screen'
    Assert-True (@($update | Where-Object { $_.Type -eq 'Cursor' -and $_.Y -eq 0 }).Count -eq 1) 'Navigation did not refresh the header after feedback'
    Assert-True (@($update | Where-Object { $_.Type -eq 'Write' -and $_.Text -eq 'second-command' -and $_.Background -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Navigation after feedback selected the wrong row'
}
try {
    Run-ConsoleCase 'arrow redraws after resize' @('ResizeDown','Enter') {
        param($output)
        Assert-True (@(Get-KeyUpdate 0 | Where-Object Type -eq 'Clear').Count -eq 1) 'Resize did not trigger a full redraw'
        Assert-True (@(Get-KeyUpdate 0 | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq (([string][char]0x2500) * 81) -and $_.Foreground -eq [ConsoleColor]::Magenta }).Count -eq 1) 'Separator did not resize with the window'
        Assert-True ($output[0] -eq 'first-command') 'Resize changed the selected command'
    }
}
finally { [SimulatedConsole]::WindowWidth = 80 }
try {
    Run-ConsoleCase 'resize redraws without a key and retains selection' @('c','DownArrow','ResizeGrow','ResizeShrink','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Resize changed the search or selection'
        $events = [SimulatedConsole]::Events
        foreach ($size in @(@('ResizeGrow', 100), @('ResizeShrink', 35))) {
            $resize = @(for ($i = 0; $i -lt $events.Count; $i++) {
                if ($events[$i].Type -eq 'Resize' -and $events[$i].Name -eq $size[0]) { $i; break }
            })[0]
            $nextInput = @(for ($i = $resize + 1; $i -lt $events.Count; $i++) {
                if ($events[$i].Type -in @('Read', 'Resize')) { $i; break }
            })[0]
            $redraw = @($events[($resize + 1)..($nextInput - 1)])
            Assert-True (@($redraw | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq (([string][char]0x2500) * $size[1]) }).Count -eq 1) 'Resize did not redraw the full-width separator before input'
            Assert-True (@($redraw | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq 'c' -and $_.Foreground -eq [ConsoleColor]::Magenta }).Count -ge 1) 'Resize lost the search text'
        }
    }
    Run-ConsoleCase 'resize through tiny window preserves confirmation' @('DownArrow','Delete','ResizeTiny','ResizeRestore','n','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command' -and $null -eq $script:deleted) 'Resize changed or accepted the pending confirmation'
        Assert-True (@(Get-EventWrites | Where-Object Text -ceq 'Resiz').Count -eq 1) 'Tiny-window resize message was not displayed'
        Assert-True (@(Get-EventWrites | Where-Object { $_.Text -like '*Delete all copies?*' }).Count -ge 2) 'Confirmation was not redrawn after resize'
    }
    Run-ConsoleCase 'resize during redraw retries without losing selection' @('ResizeDuringDraw','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Resize during redraw lost the selection'
        Assert-True (@(Get-EventWrites | Where-Object Text -ceq (([string][char]0x2500) * 35)).Count -eq 1) 'Resize during redraw did not repaint the new width'
    }
    [SimulatedConsole]::WindowWidth = 80
    [SimulatedConsole]::WindowHeight = 25
    Run-ConsoleCase 'favorite editor preserves text through tiny resize' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+U','x','ResizeTiny','ResizeRestore','Enter','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-commandx') 'Resize lost the favorite editor contents'
    }
    Run-ConsoleCase 'favorite editor retries resize during redraw' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+U','x','ResizeDuringDraw','Enter','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-commandx') 'Resize during favorite redraw lost the edited text'
    }
}
finally {
    [SimulatedConsole]::WindowWidth = 80
    [SimulatedConsole]::WindowHeight = 25
}
Run-ConsoleCase 'Enter returns without executing' @('DownArrow','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -eq 'first-command') 'Enter did not return the selected command'
}
try {
    $originalHistoryData = $historyData
    $historyData = @([pscustomobject]@{ Command = '  command'; Display = '  command' })
    Run-ConsoleCase 'result prefix is display-only' @('DownArrow','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq '  command') 'Display prefix changed the selected command or its original whitespace'
        $row = @(Get-KeyUpdate 0 | Where-Object Type -eq 'Write')
        Assert-True (($row.Text -join '').StartsWith('   command') -and $row[0].Background -eq [ConsoleColor]::DarkBlue) 'Selected result did not display its leading space'
    }
}
finally { $historyData = $originalHistoryData }
Run-ConsoleCase 'direct launch hands selection to prompt after cleanup' @('DownArrow','Enter') {
    param($output)
    Assert-True ($output.Count -eq 0 -and $script:promptCommand -ceq 'first-command') 'Selection was printed instead of handed to the prompt'
} -PromptHandoff
Run-ConsoleCase 'Escape does not queue prompt input' @('Escape') {
    param($output)
    Assert-True ($output.Count -eq 0 -and $null -eq $script:promptCommand) 'Escape queued prompt input'
} -PromptHandoff
try {
    [SimulatedConsole]::WindowWidth = 240
    Run-ConsoleCase 'exact info/colors' @('Escape') {
    param($output)
    $writes = @(Get-EventWrites)
    $text = ($writes.Text -join '')
    Assert-True ($text.Contains('Type to filter (* = wildcard) | DELete cmd | CTRL + T case-sensitivity | CTRL + M view-modes | CTRL + Y Add to favorites')) 'Info line text was not exact'
    Assert-True (-not $text.Contains('CTRL + U edit favorite')) 'Edit hint appeared outside Favorites'
    $events = [SimulatedConsole]::Events
    $start = @(for ($i = 0; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 1) { $i; break } })[0]
    $end = @(for ($i = $start + 1; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 2) { $i; break } })[0]
    $infoWrites = @($events[($start + 1)..($end - 1)] | Where-Object Type -eq 'Write')
    Assert-True (($infoWrites.Text -join '').StartsWith(' Type to filter')) 'Info line did not start with one blank'
    $highlighted = @($infoWrites | Where-Object { $_.Foreground -eq [ConsoleColor]::DarkBlue -and $_.Background -eq [ConsoleColor]::Black })
    Assert-True (($highlighted.Text -join '') -ceq '*DELCTRLTCTRLMCTRLY') 'Shortcuts were not DarkBlue'
    Assert-True (@($infoWrites | Where-Object { $_.Foreground -notin @([ConsoleColor]::DarkBlue, [ConsoleColor]::White) }).Count -eq 0) 'Info line used an unexpected text color'
    $statusStart = @(for ($i = 0; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 2) { $i; break } })[0]
    $statusEnd = $events.Count - 1
    for ($i = $statusStart + 1; $i -lt $events.Count; $i++) {
        if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -ge 3) { $statusEnd = $i - 1; break }
    }
    $statusWrites = @($events[($statusStart + 1)..$statusEnd] | Where-Object Type -eq 'Write')
    $statusText = ($statusWrites.Text -join '')
    Assert-True ($statusText.StartsWith(' Source: %APPDATA%\Microsoft\Windows\PowerShell\PSReadLine') -and $statusText.EndsWith(' Hits: 2 ') -and $statusText.Length -eq 240) 'Status source or right-aligned hit count was incorrect'
    Assert-True (@($statusWrites | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue -and $_.Background -eq [ConsoleColor]::Black }).Count -eq 1) 'Hit count was not DarkBlue on black'
    Assert-True (@($statusWrites | Where-Object { $_.Text -eq ' Source: ' -or $_.Text -eq ' Hits: ' -or $_.Text -eq ' ' }).Count -ge 3) 'Status labels did not stay in the status line'
    Assert-True (@($statusWrites | Where-Object { $_.Text.Contains('%APPDATA%\Microsoft\Windows\PowerShell\PSReadLine') -and $_.Foreground -eq [ConsoleColor]::DarkBlue -and $_.Background -eq [ConsoleColor]::Black }).Count -eq 1) 'Source path was not DarkBlue on black'
    Assert-True (@($statusWrites | Where-Object { $_.Text -in @(' Source: ', ' Hits: ') -and $_.Foreground -eq [ConsoleColor]::White -and $_.Background -eq [ConsoleColor]::Black }).Count -eq 2) 'Status labels were not white on black'
    Assert-True (@($statusWrites | Where-Object { $_.Background -ne [ConsoleColor]::Black -or $_.Text.Contains([string][char]27) }).Count -eq 0) 'Status background was not black or contained bold control sequences'
    }
    Run-ConsoleCase 'Favorites edit hint' @('Ctrl+M','Ctrl+M','Escape') {
        param($output)
        $writes = @(Get-LastFrameWrites)
        Assert-True ($writes[1].Text -ceq ' Favorites > ' -and $writes[2].Text -ceq ' Search > ' -and $writes[2].Background -eq [ConsoleColor]::Cyan) 'Favorites header did not retain the Search block'
        $text = $writes.Text -join ''
        Assert-True ($text.Contains('Type to filter (* = wildcard) | DELete cmd | CTRL + T case-sensitivity | CTRL + M view-modes | CTRL + U edit favorite')) 'Favorites info line was incorrect'
        $highlighted = @(Get-LastInfoWrites | Where-Object { $_.Foreground -eq [ConsoleColor]::DarkBlue -and $_.Background -eq [ConsoleColor]::Black })
        Assert-True (($highlighted.Text -join '') -eq '*DELCTRLTCTRLMCTRLU') 'Favorites shortcuts were not DarkBlue'
    }
}
finally { [SimulatedConsole]::WindowWidth = 80 }
Run-ConsoleCase 'header colors and search spacing' @('c','Escape','Escape') {
    param($output)
    $writes = @(Get-LastFrameWrites 1)
    Assert-True (($writes[0..4].Text -join '').StartsWith(' WHSTR >  Ranked >  Search >  c')) 'Header search spacing was incorrect'
    Assert-True ($writes[1].Foreground -eq [ConsoleColor]::White -and $writes[1].Background -eq [ConsoleColor]::Blue) 'View banner was not white on blue'
    Assert-True ($writes[2].Text -ceq ' Search > ' -and $writes[2].Foreground -eq [ConsoleColor]::Black -and $writes[2].Background -eq [ConsoleColor]::Cyan) 'Search banner was not black on cyan'
    Assert-True (@($writes | Where-Object { $_.Text -ceq ' ' -and $_.Foreground -eq [ConsoleColor]::White -and $_.Background -eq [ConsoleColor]::Black }).Count -ge 1) 'Search leading space was not kept separate'
    Assert-True (@(Get-EventWrites | Where-Object { $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -cmatch 'c' }).Count -ge 1) 'Entered search text was not Magenta'
}
Run-ConsoleCase 'case toggle immediately refilters' @('F','Ctrl+T','Escape','Escape') {
    param($output)
    $writes = @(Get-LastFrameWrites 1)
    Assert-True (@($writes | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @($writes | Where-Object { $_.Text -eq '0' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Case toggle did not refilter the current search'
    $label = @($writes | Where-Object Text -ceq ' case-sensitive ')
    Assert-True ($label.Count -eq 1 -and $label[0].Foreground -eq [ConsoleColor]::Black -and $label[0].Background -eq [ConsoleColor]::Yellow) 'Case label colors were incorrect'
    $headerLength = 0
    foreach ($write in $writes) {
        $headerLength += $write.Text.Length
        if ($write.Text -ceq ' case-sensitive ') { break }
    }
    Assert-True ($headerLength -eq 80) 'Case label was not right aligned'
}
Run-ConsoleCase 'case toggle back restores matches and selection' @('F','Ctrl+T','Ctrl+T','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Disabling case sensitivity did not restore the result'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -ceq ' case-sensitive ').Count -eq 0) 'Case label remained after disabling'
}
Run-ConsoleCase 'case-sensitive wildcard refilters' @('F','*','c','Ctrl+T','Escape','Escape') {
    param($output)
    $frame = @(Get-LastFrameWrites 1)
    Assert-True (@($frame | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @($frame | Where-Object { $_.Text -eq '0' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Case-sensitive wildcard ignored case'
}
Run-ConsoleCase 'case-sensitive highlighting' @('Ctrl+T','c','*','m','Escape','Escape') {
    param($output)
    $magenta = @(Get-LastFrameWrites 1 | Where-Object {
        $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -in @('c', 'm', 'cm')
    })
    Assert-True (($magenta.Text -join '') -ceq 'cmcm') 'Case-sensitive wildcard highlights were incorrect'
}
$rawData = @($historyData[1], $historyData[0])
Run-ConsoleCase 'History preserves order' @('Ctrl+M','DownArrow','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'History did not select the first source entry'
    $writes = @(Get-LastFrameWrites)
    Assert-True (@($writes | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @($writes | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'History count was incorrect'
    $banner = @($writes | Where-Object Text -ceq ' History > ')
    Assert-True ($banner.Count -eq 1 -and $banner[0].Background -eq [ConsoleColor]::Blue -and $banner[0].Foreground -eq [ConsoleColor]::White) 'History banner was incorrect'
} $rawData
Run-ConsoleCase 'old view shortcut does not toggle' @('Ctrl+V','DownArrow','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Ctrl+V unexpectedly changed the view'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -ceq ' Ranked > ').Count -eq 1) 'Ctrl+V did not retain Ranked view'
} $rawData
Run-ConsoleCase 'view toggle back restores Ranked' @('Ctrl+M','Ctrl+M','Ctrl+M','DownArrow','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Switching back did not restore Ranked order'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -ceq ' Ranked > ').Count -eq 1) 'Ranked banner was missing'
} $rawData
Run-ConsoleCase 'view toggle retains active filter and case mode' @('Ctrl+T','s','Ctrl+M','Escape','Escape') {
    param($output)
    $writes = @(Get-LastFrameWrites 1)
    Assert-True (@($writes | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @($writes | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'View switch did not refilter source entries'
    Assert-True (@(Get-EventWrites | Where-Object { $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -cmatch 's' }).Count -ge 1) 'View switch lost entered search highlighting'
    Assert-True (@($writes | Where-Object Text -ceq ' case-sensitive ').Count -eq 1) 'View switch reset case mode'
} $rawData
Run-ConsoleCase 'deletion removes entries from both views' @('Ctrl+M','DownArrow','Delete','y','Ctrl+M','Ctrl+M','Escape') {
    param($output)
    Assert-True ($script:deleted -ceq 'second-command') 'History deletion selected the wrong command'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites | Where-Object { $_.Text -eq '1' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Deleted command remained in Ranked'
    Assert-True (@(Get-LastFrameWrites 2 | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites 2 | Where-Object { $_.Text -eq '1' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Deleted command remained in History'
} $rawData
Run-ConsoleCase 'favorite selected command and browse' @('Ctrl+Y','DownArrow','Ctrl+F','Ctrl+S','Ctrl+I','Tab','Ctrl+U','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+E','Ctrl+Y','Enter') {
    param($output)
    Assert-True ($script:favoriteUpdates -eq 1) 'Shortcut acted without a selection, in Favorites, or using the old shortcut'
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Favorites did not retain the selected command'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -ceq ' Favorites > ').Count -eq 1) 'Favorites banner was missing'
}
Run-ConsoleCase 'favorite shortcut explains missing selection' @('Ctrl+Y','Escape') {
    param($output)
    Assert-True ((@(Get-LastFrameWrites).Text -join '').Contains('Select a command first.')) 'Missing selection was not explained'
}
Run-ConsoleCase 'favorite shortcut confirms save and duplicate' @('DownArrow','Ctrl+Y','Ctrl+Y','Escape','Escape') {
    param($output)
    $savedFrame = @(Get-LastFrameWrites 2)
    $label = @($savedFrame | Where-Object Text -ceq ' Added to Favorites. ')
    Assert-True ($label.Count -eq 1 -and $label[0].Background -eq [ConsoleColor]::Yellow -and $label[0].Foreground -eq [ConsoleColor]::Black) 'Saving was not confirmed in a header badge'
    Assert-True (($savedFrame.Text -join '').Contains('Type to filter (* = wildcard)')) 'Save feedback replaced the usage hints'
    Assert-True ((@(Get-LastFrameWrites 1).Text -join '').Contains('Already in Favorites.')) 'Duplicate was not reported'
}
Run-ConsoleCase 'favorite badge retains case indicator' @('Ctrl+T','DownArrow','Ctrl+Y','Escape','Escape') {
    param($output)
    $writes = @(Get-LastFrameWrites 1)
    Assert-True (@($writes | Where-Object Text -ceq ' Added to Favorites. ').Count -eq 1) 'Save badge missing with case-sensitive mode'
    Assert-True (@($writes | Where-Object Text -ceq ' case-sensitive ').Count -eq 1) 'Save badge displaced the case-sensitive indicator'
    Assert-True (($writes.Text -join '').Contains('Type to filter (* = wildcard)')) 'Usage hints disappeared in case-sensitive mode'
}
Run-ConsoleCase 'favorite from History and remove without deleting history' @('Ctrl+M','DownArrow','Ctrl+Y','Ctrl+M','DownArrow','Delete','y','Ctrl+M','DownArrow','Enter') {
    param($output)
    Assert-True ($script:favoriteUpdates -eq 2 -and $script:testFavorites.Count -eq 0) 'Favorite was not added and removed'
    Assert-True ($null -eq $script:deleted -and $output[0] -ceq 'first-command') 'Removing a favorite deleted history'
} $rawData
Run-ConsoleCase 'edit favorite inline' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','Ctrl+U','DownArrow','Ctrl+U','LeftArrow','Delete','Ctrl+J','x','Enter','Enter') {
    param($output)
    Assert-True ($script:favoriteUpdates -eq 2) 'Editing without selection acted, or edit was not saved'
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq "first-comman`nx") 'Edited favorite was incorrect'
}
Run-ConsoleCase 'cancel favorite edit' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+U','x','Escape','Enter') {
    param($output)
    Assert-True ($script:favoriteUpdates -eq 1 -and $output[0] -ceq 'first-command') 'Cancelling edit changed the favorite'
}
Run-ConsoleCase 'Tab inserts text in favorite editor' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+U','Tab','Enter','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -ceq "first-command`t") 'Tab did not insert a tab in the editor'
    Assert-True (@([SimulatedConsole]::Events | Where-Object Type -eq 'Clear').Count -eq 4) 'Editor cleared the screen while typing'
}
Run-ConsoleCase 'empty favorite edit stays open' (@('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Ctrl+U','Home') + @('Delete') * 13 + @('Enter','x','Enter','Enter')) {
    param($output)
    Assert-True ($script:favoriteUpdates -eq 2 -and $output[0] -ceq 'x') 'Empty edit was saved or the editor closed'
    Assert-True ((@(Get-EventWrites).Text -join '').Contains('Favorite cannot be empty')) 'Empty edit did not show an error'
}
Run-ConsoleCase 'empty results' @('z','Escape','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0) 'empty-results case executed a command'
    Assert-True (@(Get-LastFrameWrites 1 | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites 1 | Where-Object { $_.Text -eq '0' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'empty-results status was not 0 hits'
    Assert-True (@(Get-LastFrameWrites 1 | Where-Object Text -like 'first-command*').Count -eq 0) 'empty-results rendered a history row'
    $update = @(Get-KeyUpdate 0)
    Assert-True (@($update | Where-Object Type -eq 'Clear').Count -eq 0) 'Filtering cleared the screen'
    Assert-True (@($update | Where-Object { $_.Type -eq 'Write' -and $_.Text -ceq (' ' * 80) -and $_.Background -eq [ConsoleColor]::Black }).Count -ge 2) 'Filtering left stale history rows'
}
Run-ConsoleCase 'multiple matches remain unselected' @('c','Enter','Escape','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0) 'Typing selected a result with multiple matches'
}
Run-ConsoleCase 'single match selected automatically' @('f','Enter') {
    param($output)
    Assert-True ($output.Count -eq 1 -and $output[0] -eq 'first-command') 'Single result was not selected'
    $writes = @(Get-LastFrameWrites)
    Assert-True (@($writes | Where-Object { $_.Text -ceq 'f' -and $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Background -eq [ConsoleColor]::DarkBlue -and $_.Bold }).Count -eq 1) 'Selected matching text was not bold Magenta'
    Assert-True (@($writes | Where-Object { $_.Text -ceq 'irst-command' -and $_.Foreground -eq [ConsoleColor]::White -and $_.Background -eq [ConsoleColor]::DarkBlue -and $_.Bold }).Count -eq 1) 'Selected unmatched text was not bold white on DarkBlue'
}
try {
    $script:testTerminalMode = -1
    Run-ConsoleCase 'unsupported bold retains colors and shows notice' @('f','Enter') {
        param($output)
        $writes = @(Get-LastFrameWrites)
        Assert-True (($writes.Text -join '').Contains('Selected-row bold is unavailable')) 'Unavailable bold was not reported'
        Assert-True (@($writes | Where-Object { $_.Text -ceq 'f' -and $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Background -eq [ConsoleColor]::DarkBlue -and -not $_.Bold }).Count -eq 1) 'Fallback lost selected-row colors or applied bold'
        Assert-True (@([SimulatedConsole]::Events | Where-Object Type -eq 'Control').Count -eq 0) 'Unsupported terminal received bold control sequences'
    }
    $script:testTerminalMode = 1
    $script:terminalRestoreCount = 0
    Run-ConsoleCase 'enabled terminal mode is restored' @('DownArrow','Enter') {
        param($output)
        Assert-True ($script:terminalRestoreCount -eq 1) 'Enabled virtual terminal mode was not restored'
    }
}
finally { $script:testTerminalMode = 0 }
Run-ConsoleCase 'Escape clears search and selection' @('f','Escape','Enter','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0) 'Escape left a command selected'
    Assert-True ([SimulatedConsole]::Position -eq 4) 'Escape did not clear the search before quitting'
    Assert-True (@(Get-LastFrameWrites | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Escape did not restore all results'
}
Run-ConsoleCase 'Escape deselects before closing' @('DownArrow','Escape','Enter','Escape') {
    param($output)
    Assert-True ($output.Count -eq 0 -and [SimulatedConsole]::Position -eq 4) 'Escape did not deselect before closing'
    $row = @(Get-LastFrameWrites | Where-Object Text -like 'first-command*' | Select-Object -First 1)
    Assert-True ($row.Count -eq 1 -and $row[0].Background -eq [ConsoleColor]::Black) 'Escape left the command highlighted'
}
Run-ConsoleCase 'Delete requires confirmation' @('DownArrow','Delete','y','Escape','Escape') {
    param($output)
    Assert-True ($script:deleted -eq 'first-command') 'Delete did not remove the confirmed command'
}
Run-ConsoleCase 'Delete can be cancelled' @('DownArrow','Delete','n','Escape','Escape') {
    param($output)
    Assert-True ($null -eq $script:deleted) 'Cancelled deletion removed a command'
}
Run-ConsoleCase 'F8 does not delete' @('DownArrow','F8','Escape','Escape') {
    param($output)
    Assert-True ($null -eq $script:deleted) 'F8 initiated deletion'
}
Run-ConsoleCase 'wildcard ordered matches and highlights' @('*','F','I','R','S','T','*','c','o','m','m','a','n','d','*','Escape','Escape') {
    param($output)
    $writes = @(Get-LastFrameWrites 1)
    $frame = @($writes | Where-Object { $_.Foreground -eq [ConsoleColor]::Magenta })
    Assert-True (@($frame | Where-Object Text -eq 'first').Count -gt 0) 'Wildcard first segment was not highlighted'
    Assert-True (@($frame | Where-Object Text -eq 'command').Count -gt 0) 'Wildcard second segment was not highlighted'
    Assert-True ($null -eq $script:deleted) 'Search unexpectedly deleted a command'
}
Run-ConsoleCase 'wildcard requires order' @('c','o','m','m','a','n','d','*','f','i','r','s','t','Escape','Escape') {
    param($output)
    Assert-True (@(Get-LastFrameWrites 1 | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites 1 | Where-Object { $_.Text -eq '0' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Out-of-order wildcard matched'
}
Run-ConsoleCase 'wildcard alone matches all' @('*','Escape','Escape') {
    param($output)
    Assert-True (@(Get-LastFrameWrites 1 | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
        @(Get-LastFrameWrites 1 | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Wildcard alone did not match all commands'
    Assert-True (@(Get-LastFrameWrites 1 | Where-Object {
        $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -in @('first', 'second', 'command')
    }).Count -eq 0) 'Wildcard-only search highlighted text'
}
foreach ($searchText in @('', '*', 'first*command', '*FIRST**command*', 'command*first', 'first*first')) {
    foreach ($text in @('first-command', 'FIRST-command', 'first first command', 'unrelated')) {
        foreach ($caseSensitive in @($false, $true)) {
            $expected = (Find-SearchMatch -Text $text -Search $searchText -CaseSensitive $caseSensitive).Success
            $actual = Find-SearchMatch -Text $text -Search $searchText -CaseSensitive $caseSensitive -MatchOnly -Parts $searchText.Split('*')
            Assert-True ($actual -is [bool] -and $actual -eq $expected) "Match-only filtering differs for '$searchText' against '$text'"
            $items = @([pscustomobject]@{ Command = $text; Display = $text })
            $batch = Get-WhstrSearchResults -History $items -Search $searchText -CaseSensitive $caseSensitive
            Assert-True ($batch -is [array] -and $batch.Count -eq [int]$expected) "Batch filtering differs for '$searchText' against '$text'"
        }
    }
}
Write-Output 'PASS allocation-light matching preserves ordered wildcard and case semantics'

& {
    function Update-Favorites { throw [IO.IOException]::new('Favorites file locked; try again.') }
    Run-ConsoleCase 'favorite update error keeps history browsable' @('DownArrow','Ctrl+Y','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Favorite update failure stopped command reuse'
        Assert-True ((@(Get-EventWrites).Text -join '').Contains('Favorites file locked')) 'Favorite update failure was not displayed'
    }
}
& {
    function Remove-HistoryCommand { throw [IO.IOException]::new('Deletion failed after removing 1 occurrence(s): file locked.') }
    function Get-WhstrHistory {
        [pscustomobject]@{ Ranked = @($historyData[1]); Raw = @($historyData[1]); Warnings = @() }
    }
    Run-ConsoleCase 'partial deletion reloads both history views' @('DownArrow','Delete','y','Ctrl+M','DownArrow','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'Deletion failure left stale history data'
        Assert-True ((@(Get-EventWrites).Text -join '').Contains('after removing 1 occurrence')) 'Partial deletion failure was not displayed'
    }
}
& {
    function Remove-HistoryCommand {
        $script:deleteAttempts++
        throw [IO.IOException]::new('History file locked.')
    }
    function Get-WhstrHistory {
        [pscustomobject]@{ Ranked = @($historyData[1]); Raw = @($historyData[1]); Warnings = @('History reload incomplete.') }
    }
    $script:deleteAttempts = 0
    Run-ConsoleCase 'incomplete reload disables further deletion but allows reuse' @('DownArrow','Delete','y','DownArrow','Delete','Enter') {
        param($output)
        Assert-True ($script:deleteAttempts -eq 1) 'Deletion remained enabled after incomplete reload'
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'second-command') 'Incomplete reload prevented healthy command reuse'
        Assert-True ((@(Get-EventWrites).Text -join '').Contains('deletion disabled')) 'Disabled deletion was not explained'
    }
    Remove-Variable -Name deleteAttempts -Scope Script
}
try {
    [SimulatedConsole]::WindowWidth = 11
    Run-ConsoleCase 'status fits narrow windows' @('Escape') {
        param($output)
        $status = @(Get-LastFrameWrites)
        Assert-True (@($status | Where-Object Text -eq ' Hits: ').Count -eq 1 -and
            @($status | Where-Object { $_.Text -eq '2' -and $_.Foreground -eq [ConsoleColor]::DarkBlue }).Count -eq 1) 'Narrow status did not retain the right-aligned hit count'
    }
    Run-ConsoleCase 'wildcard highlighting clips at window edge' @('f','i','r','s','t','*','c','o','m','m','a','n','d','Escape','Escape') {
        param($output)
        $magenta = @(Get-LastFrameWrites 1 | Where-Object {
            $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -in @('first', 'com', 'firstcom')
        })
        Assert-True (($magenta.Text -join '') -eq 'firstcom') 'Visible wildcard highlights were clipped incorrectly'
        Assert-True (@(Get-LastFrameWrites 1 | Where-Object Text -eq '~').Count -eq 1) 'Truncated row did not display its marker'
    }
    Run-ConsoleCase 'toggle headers fit narrow windows' @('Ctrl+T','Ctrl+M','Escape') {
        param($output)
        Assert-True ($output.Count -eq 0) 'Header toggles unexpectedly returned a command'
        $writes = @(Get-LastFrameWrites)
        Assert-True (@($writes | Where-Object Text -ceq ' case-sensi').Count -eq 1) 'Narrow case label was not clipped safely'
    }
    Run-ConsoleCase 'narrow header retains search input' @('c','Escape','Escape') {
        param($output)
        $writes = @(Get-LastFrameWrites 1)
        Assert-True ($writes[3].Text -ceq 'c' -and $writes[3].Foreground -eq [ConsoleColor]::Magenta -and $writes[3].Background -eq [ConsoleColor]::Black) 'Narrow header hid the search input'
    }
    $savedHistoryData = $historyData
    try {
        $historyData = @(1..1000 | ForEach-Object { [pscustomobject]@{ Command = "command-$_"; Display = "command-$_" } })
        Run-ConsoleCase 'large hit count fits narrow status' @('Escape') {
            param($output)
            $events = [SimulatedConsole]::Events
            $start = @(for ($i = 0; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -eq 2) { $i; break } })[0]
            $end = @(for ($i = $start + 1; $i -lt $events.Count; $i++) { if ($events[$i].Type -eq 'Cursor' -and $events[$i].Y -ge 3) { $i; break } })[0]
            $writes = @($events[($start + 1)..($end - 1)] | Where-Object Type -eq 'Write')
            $visible = ($writes.Text -join '')
            Assert-True ($visible -ceq 'Hits: 1000 ' -and $visible.Length -eq 11) 'Large count overflowed or was not right aligned'
            Assert-True (@($writes | Where-Object { $_.Text -ceq '1000' -and $_.Foreground -eq [ConsoleColor]::DarkBlue -and $_.Background -eq [ConsoleColor]::Black }).Count -eq 1) 'Large hit count was not DarkBlue on black'
        }
    }
    finally { $historyData = $savedHistoryData }
}
finally { [SimulatedConsole]::WindowWidth = 80 }

$originalHistoryData = $historyData
$global:whstrTestExecuted = $false
try {
    $historyData = @([pscustomobject]@{ Command = 'get GET get'; Display = 'get GET get' })
    Run-ConsoleCase 'case-sensitive literal highlights only exact occurrences' @('g','e','t','Ctrl+T','Escape','Escape') {
        param($output)
        $magenta = @(Get-LastFrameWrites 1 | Where-Object {
            $_.Foreground -eq [ConsoleColor]::Magenta -and $_.Text -ceq 'get'
        })
        Assert-True ($magenta.Count -ge 2 -and ($magenta.Text -join '').IndexOf('get') -ge 0) 'Case-sensitive literal highlighting included a different case or missed a repetition'
    }
    $command = "`$global:whstrTestExecuted = `$true`nWrite-Output 'unexpected'"
    $historyData = @([pscustomobject]@{ Command = $command; Display = 'test command' })
    Run-ConsoleCase 'selection preserves multiline text without execution' @('DownArrow','Enter') {
        param($output)
        Assert-True ($output.Count -eq 1 -and $output[0] -ceq $command) 'Selection did not preserve the command'
        Assert-True (-not $global:whstrTestExecuted) 'Selected command was executed'
    }
}
finally {
    $historyData = $originalHistoryData
    Remove-Variable -Name whstrTestExecuted -Scope Global
}

$testFolder = Join-Path ([IO.Path]::GetTempPath()) ('whstr-test-' + [guid]::NewGuid().ToString('N'))
try {
    $null = New-Item -ItemType Directory -Path $testFolder
    $testFile = Join-Path $testFolder 'history.txt'
    [IO.File]::WriteAllLines($testFile, [string[]]@('frequent', 'older', 'frequent', 'newest'))
    $historyFiles = @(Get-Item -LiteralPath $testFile)
    $ignoredCommands = @()
    $loaded = Get-WhstrHistory -HistoryPaths @($historyFiles.FullName)
    $ranked = @($loaded.Ranked)
    Assert-True ($ranked.Count -eq 3) 'Ranking did not deduplicate history'
    Assert-True ($ranked[0].Command -eq 'frequent') 'Frequency did not affect ranking'
    Assert-True ($ranked[1].Command -eq 'newest' -and $ranked[2].Command -eq 'older') 'Recency did not affect ranking'
    Assert-True (($loaded.Raw.Command -join ',') -ceq 'older,frequent,newest') 'History did not keep the most recent occurrence in source order'
    Write-Output 'PASS frequency and recency ranking'
    $sourceText = "older`r`nmulti```r`nline`nfrequent`rdir`nCD 'C:\synthetic'`nfrequent`nnewest`n"
    [IO.File]::WriteAllText($testFile, $sourceText, [Text.Encoding]::Unicode)
    $reader = [IO.StringReader]::new($sourceText)
    try {
        $streamed = @(ConvertFrom-WhstrHistoryText -Reader $reader -CommandsOnly)
    }
    finally { $reader.Dispose() }
    $rawRecords = @(ConvertFrom-WhstrHistoryText -Content $sourceText)
    Assert-True (($streamed -join '|') -ceq ($rawRecords.Command -join '|') -and
        @($streamed | Where-Object { $_ -isnot [string] }).Count -eq 0) 'Streaming parsing changed multiline records or emitted raw-record objects'
    $loaded = Get-WhstrHistory -HistoryPaths @($testFile)
    Assert-True (($loaded.Raw.Command -join '|') -ceq "older|multi`nline|frequent|newest") 'Streaming loading changed exclusions or chronological order'
    $frequent = $loaded.Ranked | Where-Object Command -ceq 'frequent'
    Assert-True ($loaded.Ranked[0].Command -ceq 'frequent' -and $frequent.Recency -eq 1 -and
        $frequent.Score -gt 1.0) 'Streaming loading changed frequency/recency weights'
    Write-Output 'PASS streamed commands preserve encoding, multiline parsing, exclusions, and ranking weights'

    . (Join-Path $moduleRoot 'Private\Favorites.ps1')
    $originalLocalAppData = $env:LOCALAPPDATA
    try {
        $env:LOCALAPPDATA = $testFolder
        Run-ConsoleCase 'real favorites save from Ranked' @('DownArrow','Ctrl+Y','Ctrl+M','Ctrl+M','DownArrow','Enter') {
            param($output)
            Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Actual save did not appear in Favorites'
        }
        Run-ConsoleCase 'real favorites persist across sessions' @('Ctrl+M','DownArrow','Ctrl+Y','Ctrl+M','DownArrow','Enter') {
            param($output)
            Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Actual favorites did not persist across sessions'
        } $rawData
        $actualFavorites = @(Read-Favorites -Path (Join-Path $testFolder 'WHSTR\favorites.json'))
        Assert-True (($actualFavorites.Command -join ',') -ceq 'first-command,second-command') 'Saving from History did not persist the selected command'
        $invalidFile = Join-Path $testFolder 'WHSTR\favorites.json'
        [IO.File]::WriteAllText($invalidFile, '[null]')
        Run-ConsoleCase 'invalid favorites preserve file and allow history reuse' @('DownArrow','Ctrl+Y','Enter') {
            param($output)
            Assert-True ($output.Count -eq 1 -and $output[0] -ceq 'first-command') 'Invalid favorites stopped history browsing'
            Assert-True ([IO.File]::ReadAllText($invalidFile) -ceq '[null]') 'Invalid favorites were overwritten'
            Assert-True ((@(Get-EventWrites).Text -join '').Contains('writes disabled')) 'Invalid favorites write lockout was not explained'
        }
    }
    finally {
        $env:LOCALAPPDATA = $originalLocalAppData
        $actualFavoritesFile = Join-Path $testFolder 'WHSTR\favorites.json'
        if (Test-Path -LiteralPath $actualFavoritesFile) { Remove-Item -LiteralPath $actualFavoritesFile }
        $actualFavoritesFolder = Join-Path $testFolder 'WHSTR'
        if (Test-Path -LiteralPath $actualFavoritesFolder) { Remove-Item -LiteralPath $actualFavoritesFolder }
    }
    $favoritesFile = Join-Path $testFolder 'favorites.json'
    $multiline = "Write-Output 'one'`nWrite-Output 'two'"
    $null = @(Update-Favorites -Path $favoritesFile -Command $multiline)
    $null = @(Update-Favorites -Path $favoritesFile -Command $multiline)
    $null = @(Update-Favorites -Path $favoritesFile -Command 'Second')
    $saved = @(Read-Favorites -Path $favoritesFile)
    Assert-True ($saved.Count -eq 2 -and $saved[0].Command -ceq $multiline -and $saved[1].Command -ceq 'Second') 'Favorites did not persist uniquely with multiline commands'
    $edited = "$multiline`nthird"
    $null = @(Update-Favorites -Path $favoritesFile -Command $multiline -ReplaceWith $edited)
    $saved = @(Read-Favorites -Path $favoritesFile)
    Assert-True ($saved.Count -eq 2 -and $saved[0].Command -ceq $edited -and $saved[1].Command -ceq 'Second') 'Edited favorite was not persisted in place'
    foreach ($replacement in @('Second', '')) {
        $failed = $false
        try { $null = @(Update-Favorites -Path $favoritesFile -Command $edited -ReplaceWith $replacement) }
        catch { $failed = $true }
        $saved = @(Read-Favorites -Path $favoritesFile)
        Assert-True ($failed -and $saved.Count -eq 2 -and $saved[0].Command -ceq $edited) 'Conflicting or empty edit changed favorites'
    }
    $failed = $false
    try { $null = @(Update-Favorites -Path $favoritesFile -Command 'missing' -ReplaceWith 'new') }
    catch { $failed = $true }
    Assert-True $failed 'Editing a missing favorite did not report an error'
    $null = @(Update-Favorites -Path $favoritesFile -Command $edited -Remove $true)
    $saved = @(Read-Favorites -Path $favoritesFile)
    Assert-True ($saved.Count -eq 1 -and $saved[0].Command -ceq 'Second') 'Favorite removal did not preserve the other entry'
    $null = @(Update-Favorites -Path $favoritesFile -Command 'Second' -Remove $true)
    Assert-True (@(Read-Favorites -Path $favoritesFile).Count -eq 0) 'Removing the last favorite did not leave an empty collection'
    foreach ($invalid in @('invalid', '[null]', '[""]', '{}')) {
        [IO.File]::WriteAllText($favoritesFile, $invalid)
        $failed = $false
        try { $null = @(Update-Favorites -Path $favoritesFile -Command 'new') }
        catch { $failed = $true }
        Assert-True ($failed -and [IO.File]::ReadAllText($favoritesFile) -ceq $invalid) "Invalid favorites were not protected: $invalid"
    }
    Write-Output 'PASS favorites persistence and validation'
}
finally {
    if ($favoritesFile -and (Test-Path -LiteralPath $favoritesFile)) { Remove-Item -LiteralPath $favoritesFile }
    if (Test-Path -LiteralPath $testFile) { Remove-Item -LiteralPath $testFile }
    if (Test-Path -LiteralPath $testFolder) { Remove-Item -LiteralPath $testFolder }
}
Write-Output 'PASS console and storage regression tests'
