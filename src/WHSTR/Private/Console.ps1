function Get-WhstrConsole { return [Console] }

function Enable-WhstrVirtualTerminal {
    if (-not $script:WhstrTerminalNative) {
        foreach ($loadedAssembly in [AppDomain]::CurrentDomain.GetAssemblies()) {
            if ($loadedAssembly.IsDynamic -and $loadedAssembly.GetName().Name -eq 'Whstr.TerminalNative') {
                $script:WhstrTerminalNative = $loadedAssembly.GetType('Whstr.TerminalNative', $false)
                if ($script:WhstrTerminalNative) { break }
            }
        }
        if (-not $script:WhstrTerminalNative) {
            $name = [Reflection.AssemblyName]::new('Whstr.TerminalNative')
            $assembly = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name, [Reflection.Emit.AssemblyBuilderAccess]::Run)
            $module = $assembly.DefineDynamicModule('Whstr.TerminalNative')
            $type = $module.DefineType('Whstr.TerminalNative', [Reflection.TypeAttributes]'Public, Abstract, Sealed')
            $attributes = [Reflection.MethodAttributes]'Public, Static, PinvokeImpl'
            $methods = @(
                @{ Name = 'GetStdHandle'; Return = [IntPtr]; Parameters = [type[]]@([int]) }
                @{ Name = 'GetConsoleMode'; Return = [bool]; Parameters = [type[]]@([IntPtr], [uint32].MakeByRefType()) }
                @{ Name = 'SetConsoleMode'; Return = [bool]; Parameters = [type[]]@([IntPtr], [uint32]) }
            )
            foreach ($definition in $methods) {
                $method = $type.DefinePInvokeMethod($definition.Name, 'kernel32.dll', $attributes,
                    [Reflection.CallingConventions]::Standard, $definition.Return, $definition.Parameters,
                    [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Auto)
                $method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor [Reflection.MethodImplAttributes]::PreserveSig)
            }
            $script:WhstrTerminalNative = $type.CreateType()
        }
    }
    $native = $script:WhstrTerminalNative
    $handle = $native::GetStdHandle(-11)
    [uint32]$mode = 0
    if (-not $native::GetConsoleMode($handle, [ref]$mode)) { return -1 }
    if ($mode -band 4) { return 0 }
    if ($native::SetConsoleMode($handle, ($mode -bor 4))) { return 1 }
    return -1
}

function Restore-WhstrVirtualTerminal {
    $native = $script:WhstrTerminalNative
    $handle = $native::GetStdHandle(-11)
    [uint32]$mode = 0
    if (-not $native::GetConsoleMode($handle, [ref]$mode) -or
        -not $native::SetConsoleMode($handle, ($mode -band (-bnot [uint32]4)))) {
        Write-Warning 'WHSTR could not restore the console virtual terminal mode.'
    }
}

function Test-WhstrKeyAvailable {
    $console = Get-WhstrConsole
    return $console::KeyAvailable
}

function Wait-WhstrInput {
    param([int]$Width, [int]$Height, [int]$Top)

    $console = Get-WhstrConsole
    while ($true) {
        if ($console::WindowWidth -ne $Width -or $console::WindowHeight -ne $Height -or $console::WindowTop -ne $Top) {
            return $null
        }
        if (Test-WhstrKeyAvailable) { return $console::ReadKey($true) }
        Start-Sleep -Milliseconds 50
    }
}

function Write-WhstrTooSmall {
    param([int]$Width, [int]$Height)

    $console = Get-WhstrConsole
    $console::BackgroundColor = 'Black'
    $console::ForegroundColor = 'White'
    $console::Clear()
    $console::SetCursorPosition(0, $console::WindowTop)
    $message = 'Resize terminal; Esc to exit.'
    $available = if ($Height -le 1) { [Math]::Max(0, $Width - 1) } else { $Width }
    $console::Write($message.Substring(0, [Math]::Min($message.Length, $available)))
}

function Get-WhstrTextElements {
    param([string]$Text)

    $elements = [Collections.Generic.List[object]]::new()
    $start = 0
    $length = 0
    $cells = 0
    $previous = -1
    $regionalCount = 0
    for ($i = 0; $i -lt $Text.Length;) {
        $unitLength = if ([char]::IsHighSurrogate($Text[$i]) -and $i + 1 -lt $Text.Length -and
            [char]::IsLowSurrogate($Text[$i + 1])) { 2 } else { 1 }
        $code = if ($unitLength -eq 2) { [char]::ConvertToUtf32($Text, $i) } else { [int]$Text[$i] }
        $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($Text, $i)
        $mark = $category -in @([Globalization.UnicodeCategory]::NonSpacingMark,
            [Globalization.UnicodeCategory]::SpacingCombiningMark, [Globalization.UnicodeCategory]::EnclosingMark)
        $regional = $code -ge 0x1f1e6 -and $code -le 0x1f1ff
        $extend = $mark -or $code -eq 0x200d -or ($code -ge 0x1f3fb -and $code -le 0x1f3ff) -or
            ($code -ge 0xe0020 -and $code -le 0xe007f)
        $join = $length -gt 0 -and ($extend -or $previous -eq 0x200d -or
            ($regional -and $regionalCount -eq 1))
        if (-not $join -and $length -gt 0) {
            $elements.Add([pscustomobject]@{ Start = $start; Length = $length; Cells = $cells })
            $start = $i
            $length = 0
            $cells = 0
            $regionalCount = 0
        }
        $wide = ($code -ge 0x1100 -and $code -le 0x115f) -or $code -in @(0x2329, 0x232a) -or
            ($code -ge 0x2e80 -and $code -le 0xa4cf -and $code -ne 0x303f) -or
            ($code -ge 0xac00 -and $code -le 0xd7a3) -or ($code -ge 0xf900 -and $code -le 0xfaff) -or
            ($code -ge 0xfe10 -and $code -le 0xfe19) -or ($code -ge 0xfe30 -and $code -le 0xfe6f) -or
            ($code -ge 0xff00 -and $code -le 0xff60) -or ($code -ge 0xffe0 -and $code -le 0xffe6) -or
            ($code -ge 0x1b000 -and $code -le 0x1b2ff) -or ($code -ge 0x1f000 -and $code -le 0x1faff) -or
            ($code -ge 0x20000 -and $code -le 0x3fffd)
        if ($wide -or $code -in @(0xfe0f, 0x20e3)) { $cells = [Math]::Max($cells, 2) }
        elseif (-not $extend) { $cells = [Math]::Max($cells, 1) }
        $length += $unitLength
        if ($regional) { $regionalCount++ } elseif (-not $extend) { $regionalCount = 0 }
        $previous = $code
        $i += $unitLength
    }
    if ($length -gt 0) {
        $elements.Add([pscustomobject]@{ Start = $start; Length = $length; Cells = $cells })
    }
    return ,$elements.ToArray()
}

function Get-WhstrTextWidth {
    param([string]$Text)

    if ($Text -notmatch '[^\x20-\x7e]') { return $Text.Length }
    $width = 0
    foreach ($element in (Get-WhstrTextElements -Text $Text)) { $width += $element.Cells }
    return $width
}

function Get-WhstrTextPrefix {
    param([string]$Text, [int]$Width)

    if ($Width -le 0) { return '' }
    if ($Text -notmatch '[^\x20-\x7e]') { return $Text.Substring(0, [Math]::Min($Text.Length, $Width)) }
    $used = 0
    $end = 0
    foreach ($element in (Get-WhstrTextElements -Text $Text)) {
        if ($used + $element.Cells -gt $Width) { break }
        $used += $element.Cells
        $end = $element.Start + $element.Length
    }
    return $Text.Substring(0, $end)
}

function Get-WhstrTextSuffix {
    param([string]$Text, [int]$Width)

    if ($Width -le 0) { return '' }
    if ($Text -notmatch '[^\x20-\x7e]') { return $Text.Substring([Math]::Max(0, $Text.Length - $Width)) }
    $elements = Get-WhstrTextElements -Text $Text
    $used = 0
    $start = $Text.Length
    for ($i = $elements.Count - 1; $i -ge 0; $i--) {
        if ($used + $elements[$i].Cells -gt $Width) { break }
        $used += $elements[$i].Cells
        $start = $elements[$i].Start
    }
    return $Text.Substring($start)
}

function Get-WhstrPreviousTextBoundary {
    param([string]$Text, [int]$Position)

    if ($Position -le 0) { return 0 }
    if ($Text -notmatch '[^\x20-\x7e]') { return $Position - 1 }
    foreach ($element in (Get-WhstrTextElements -Text $Text)) {
        if ($element.Start + $element.Length -ge $Position) { return $element.Start }
    }
    return $Text.Length
}

function Get-WhstrNextTextBoundary {
    param([string]$Text, [int]$Position)

    if ($Position -ge $Text.Length) { return $Text.Length }
    if ($Text -notmatch '[^\x20-\x7e]') { return $Position + 1 }
    foreach ($element in (Get-WhstrTextElements -Text $Text)) {
        if ($element.Start + $element.Length -gt $Position) { return ($element.Start + $element.Length) }
    }
    return $Text.Length
}

function Get-WhstrSearchResults {
    param([object[]]$History, [string]$Search, [bool]$CaseSensitive = $false)

    if ($Search.Length -eq 0) { return ,$History }
    $comparison = if ($CaseSensitive) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
    $results = [Collections.Generic.List[object]]::new()
    if (-not $Search.Contains('*')) {
        foreach ($item in $History) {
            if ($item.Display.IndexOf($Search, $comparison) -ge 0) { $results.Add($item) }
        }
    }
    else {
        $parts = [Collections.Generic.List[string]]::new()
        foreach ($part in $Search.Split('*')) {
            if ($part.Length -gt 0) { $parts.Add($part) }
        }
        if ($parts.Count -eq 0) { return ,$History }
        # Keep matching inline to avoid a PowerShell call for each candidate.
        foreach ($item in $History) {
            $position = 0
            $found = $true
            foreach ($part in $parts) {
                $index = $item.Display.IndexOf($part, $position, $comparison)
                if ($index -lt 0) {
                    $found = $false
                    break
                }
                $position = $index + $part.Length
            }
            if ($found) { $results.Add($item) }
        }
    }
    return ,$results.ToArray()
}

function Find-SearchMatch {
    param(
        [string]$Text,
        [string]$Search,
        [bool]$CaseSensitive = $false,
        [switch]$MatchOnly,
        [string[]]$Parts
    )

    $comparison = if ($CaseSensitive) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
    $position = 0
    if (-not $MatchOnly) { $ranges = [Collections.Generic.List[object]]::new() }
    if (-not $PSBoundParameters.ContainsKey('Parts')) { $Parts = $Search.Split('*') }
    foreach ($part in $Parts) {
        if ($part.Length -eq 0) { continue }
        $index = $Text.IndexOf($part, $position, $comparison)
        if ($index -lt 0) {
            if ($MatchOnly) { return $false }
            return [pscustomobject]@{ Success = $false; Ranges = @() }
        }
        if (-not $MatchOnly) {
            $ranges.Add([pscustomobject]@{ Start = $index; Length = $part.Length })
        }
        $position = $index + $part.Length
    }
    if ($MatchOnly) { return $true }
    if ($Search.Length -gt 0 -and -not $Search.Contains('*')) {
        while (($index = $Text.IndexOf($Search, $position, $comparison)) -ge 0) {
            $ranges.Add([pscustomobject]@{ Start = $index; Length = $Search.Length })
            $position = $index + $Search.Length
        }
    }
    return [pscustomobject]@{ Success = $true; Ranges = @($ranges.ToArray()) }
}

function Write-InfoLine {
    param([string]$Text, [int[]]$Highlight, [int]$Width)

    $console = Get-WhstrConsole

    $console::ForegroundColor = 'White'
    $console::Write(' ')
    $Width--
    if ($Text -match '[^\x20-\x7e]' -and $Highlight.Count -eq 0) {
        $visible = Get-WhstrTextPrefix -Text $Text -Width $Width
        $console::Write($visible)
        $console::Write(' ' * ($Width - (Get-WhstrTextWidth -Text $visible)))
        return
    }
    $length = [Math]::Min($Text.Length, $Width)
    $position = 0
    while ($position -lt $length) {
        $highlighted = $Highlight -contains $position
        $end = $position + 1
        while ($end -lt $length -and ($Highlight -contains $end) -eq $highlighted) { $end++ }
        $console::ForegroundColor = if ($highlighted) { 'DarkBlue' } else { 'White' }
        $console::Write($Text.Substring($position, $end - $position))
        $position = $end
    }
    $console::ForegroundColor = 'White'
    if ($Width -gt $length) { $console::Write((' ' * ($Width - $length))) }
}

function Write-HistoryRow {
    param(
        [string]$Text,
        [string]$Search,
        [int]$Width,
        [bool]$Selected,
        [bool]$CaseSensitive = $false,
        [bool]$Bold = $false
    )

    $console = Get-WhstrConsole
    if ($Width -le 0) { return }
    $Width--

    $match = Find-SearchMatch -Text $Text -Search $Search -CaseSensitive $CaseSensitive
    $ranges = $match.Ranges
    $visibleLength = if ($Text.Length -gt $Width) { $Width - 1 } else { $Text.Length }
    $visibleCells = $visibleLength
    $truncated = $Text.Length -gt $Width
    if ($Text -match '[^\x20-\x7e]') {
        $elements = Get-WhstrTextElements -Text $Text
        $totalCells = 0
        foreach ($element in $elements) { $totalCells += $element.Cells }
        $truncated = $totalCells -gt $Width
        $limit = if ($truncated) { $Width - 1 } else { $Width }
        $visibleLength = 0
        $visibleCells = 0
        $adjustedRanges = [Collections.Generic.List[object]]::new()
        foreach ($element in $elements) {
            if ($visibleCells + $element.Cells -gt $limit) { break }
            $visibleCells += $element.Cells
            $visibleLength = $element.Start + $element.Length
            $highlighted = $false
            foreach ($range in $match.Ranges) {
                if ($range.Start -lt $visibleLength -and $range.Start + $range.Length -gt $element.Start) {
                    $highlighted = $true
                    break
                }
            }
            if ($highlighted) {
                if ($adjustedRanges.Count -gt 0 -and
                    $adjustedRanges[$adjustedRanges.Count - 1].Start + $adjustedRanges[$adjustedRanges.Count - 1].Length -eq $element.Start) {
                    $adjustedRanges[$adjustedRanges.Count - 1].Length += $element.Length
                }
                else {
                    $adjustedRanges.Add([pscustomobject]@{ Start = $element.Start; Length = $element.Length })
                }
            }
        }
        $ranges = $adjustedRanges.ToArray()
    }
    $console::BackgroundColor = if ($Selected) { 'DarkBlue' } else { 'Black' }
    $boldRow = $Selected -and $Bold
    $boldOn = "$([char]27)[1m"
    $position = 0
    try {
        $console::ForegroundColor = 'White'
        if ($boldRow) { $console::Write($boldOn) }
        $console::Write(' ')
        foreach ($range in $ranges) {
            if ($range.Start -ge $visibleLength) { break }
            $console::ForegroundColor = 'White'
            if ($boldRow) { $console::Write($boldOn) }
            $console::Write($Text.Substring($position, $range.Start - $position))
            $console::ForegroundColor = [ConsoleColor]::Magenta
            if ($boldRow) { $console::Write($boldOn) }
            $length = [Math]::Min($range.Length, $visibleLength - $range.Start)
            $console::Write($Text.Substring($range.Start, $length))
            $position = $range.Start + $length
        }
        $console::ForegroundColor = 'White'
        if ($boldRow) { $console::Write($boldOn) }
        $console::Write($Text.Substring($position, $visibleLength - $position))
        if ($truncated) { $console::Write('~') }
        $console::Write(' ' * [Math]::Max(0, $Width - $visibleCells - [int]$truncated))
    }
    finally {
        if ($boldRow) { $console::Write("$([char]27)[22m") }
    }
}

function Edit-Favorite {
    param([string]$Command)

    $console = Get-WhstrConsole

    $text = $Command
    $cursor = $text.Length
    $offset = 0
    $errorMessage = ''
    $pendingSurrogate = ''
    $lastWidth = 0
    $lastHeight = 0
    $lastTop = -1
    try {
        $console::CursorVisible = $true
        while ($true) {
            $width = $console::WindowWidth
            if ($width -lt 11 -or $console::WindowHeight - 1 -lt 4) {
                $height = $console::WindowHeight
                $top = $console::WindowTop
                Write-WhstrTooSmall -Width $width -Height $height
                $key = Wait-WhstrInput -Width $width -Height $height -Top $top
                if ($null -ne $key -and $key.Key -eq [ConsoleKey]::Escape) { return $null }
                $lastWidth = 0
                continue
            }
            $height = $console::WindowHeight
            $top = $console::WindowTop
            try {
                $rendered = [Text.StringBuilder]::new()
                $cursorColumn = 0
                for ($i = 0; $i -lt $text.Length; $i++) {
                    if ($i -eq $cursor) { $cursorColumn = $rendered.Length }
                    $character = $text[$i]
                    if ($character -eq "`n") { [void]$rendered.Append('\n') }
                    elseif ($character -eq "`r") { [void]$rendered.Append('\r') }
                    elseif ($character -eq "`t") { [void]$rendered.Append('\t') }
                    elseif ([char]::IsControl($character)) { [void]$rendered.Append('?') }
                    else { [void]$rendered.Append($character) }
                }
                if ($cursor -eq $text.Length) { $cursorColumn = $rendered.Length }
                if ($cursorColumn -lt $offset) { $offset = $cursorColumn }
                $renderedText = $rendered.ToString()
                $cursorCells = Get-WhstrTextWidth -Text $renderedText.Substring($offset, $cursorColumn - $offset)
                while ($cursorCells -ge $width) {
                    $nextOffset = Get-WhstrNextTextBoundary -Text $renderedText -Position $offset
                    $cursorCells -= Get-WhstrTextWidth -Text $renderedText.Substring($offset, $nextOffset - $offset)
                    $offset = $nextOffset
                }
                $visible = Get-WhstrTextPrefix -Text $renderedText.Substring($offset) -Width $width
    
                $console::BackgroundColor = 'Black'
                $console::ForegroundColor = 'White'
                $top = $console::WindowTop
                if ($width -ne $lastWidth -or $console::WindowHeight -ne $lastHeight -or $top -ne $lastTop) {
                    $console::Clear()
                    $top = $console::WindowTop
                }
                $lastWidth = $width
                $lastHeight = $console::WindowHeight
                $lastTop = $top
                $console::SetCursorPosition(0, $top)
                $title = 'Edit favorite'
                $console::Write($title.Substring(0, [Math]::Min($title.Length, $width)).PadRight($width))
                $console::SetCursorPosition(0, $top + 1)
                $hint = if ($errorMessage) { " $errorMessage" } else { ' Enter: save | Esc: cancel | Ctrl+J: newline' }
                $console::Write($hint.Substring(0, [Math]::Min($hint.Length, $width)).PadRight($width))
                $console::SetCursorPosition(0, $top + 2)
                $console::Write($visible + (' ' * ($width - (Get-WhstrTextWidth -Text $visible))))
                $console::SetCursorPosition($cursorCells, $top + 2)
            }
            catch [System.Management.Automation.MethodInvocationException], [ArgumentOutOfRangeException], [IO.IOException] {
                $cause = $_.Exception.GetBaseException()
                if (($cause -is [ArgumentOutOfRangeException] -or $cause -is [IO.IOException]) -and
                    ($console::WindowWidth -ne $width -or $console::WindowHeight -ne $height -or $console::WindowTop -ne $top)) {
                    $lastWidth = 0
                    continue
                }
                throw
            }
            $key = Wait-WhstrInput -Width $width -Height $lastHeight -Top $lastTop
            if ($null -eq $key) { continue }
            $errorMessage = ''
            if ($pendingSurrogate -and -not [char]::IsLowSurrogate($key.KeyChar)) {
                $pendingSurrogate = ''
                if ($key.Key -eq [ConsoleKey]::Backspace) { continue }
                $errorMessage = 'Incomplete Unicode input'
            }
            if (($key.Modifiers -band [ConsoleModifiers]::Control) -and
                -not ($key.Modifiers -band [ConsoleModifiers]::Alt)) {
                if ($key.Key -eq [ConsoleKey]::J) {
                    $text = $text.Insert($cursor, "`n")
                    $cursor++
                }
                continue
            }
            switch ($key.Key) {
                'Escape' { return $null }
                'Enter' {
                    if ([string]::IsNullOrWhiteSpace($text)) {
                        $errorMessage = 'Favorite cannot be empty'
                    }
                    else { return $text }
                }
                'LeftArrow' { if ($cursor -gt 0) { $cursor = Get-WhstrPreviousTextBoundary -Text $text -Position $cursor } }
                'RightArrow' { if ($cursor -lt $text.Length) { $cursor = Get-WhstrNextTextBoundary -Text $text -Position $cursor } }
                'Home' { $cursor = 0 }
                'End' { $cursor = $text.Length }
                'Backspace' {
                    if ($cursor -gt 0) {
                        $previous = Get-WhstrPreviousTextBoundary -Text $text -Position $cursor
                        $text = $text.Remove($previous, $cursor - $previous)
                        $cursor = $previous
                    }
                }
                'Delete' {
                    if ($cursor -lt $text.Length) {
                        $next = Get-WhstrNextTextBoundary -Text $text -Position $cursor
                        $text = $text.Remove($cursor, $next - $cursor)
                    }
                }
                'Tab' { $text = $text.Insert($cursor, "`t"); $cursor++ }
                default {
                    if (-not [char]::IsControl($key.KeyChar) -and -not ($key.Modifiers -band [ConsoleModifiers]::Alt)) {
                        if ([char]::IsHighSurrogate($key.KeyChar)) {
                            $pendingSurrogate = [string]$key.KeyChar
                            continue
                        }
                        if ([char]::IsLowSurrogate($key.KeyChar)) {
                            if (-not $pendingSurrogate) { $errorMessage = 'Incomplete Unicode input'; continue }
                            $insert = $pendingSurrogate + [string]$key.KeyChar
                            $pendingSurrogate = ''
                        }
                        else { $insert = [string]$key.KeyChar }
                        $text = $text.Insert($cursor, $insert)
                        $cursor += $insert.Length
                    }
                }
            }
        }
    }
    finally { $console::CursorVisible = $false }
}

function Invoke-WhstrConsole {
    param(
        [object[]]$History,
        [object[]]$RawHistory,
        [string[]]$HistoryPaths,
        [string]$DisplayFolder,
        [string]$FavoritesPath,
        [string[]]$Warnings = @(),
        [bool]$HistoryWritable = $true
    )

    $console = Get-WhstrConsole
    $oldForeground = $console::ForegroundColor
    $oldBackground = $console::BackgroundColor
    $oldCursorVisible = $console::CursorVisible
    $search = ''
    $pendingSurrogate = ''
    $selectedIndex = -1
    $scroll = 0
    $selectedCommand = $null
    $confirmDelete = $false
    $infoMessage = $null
    $operationError = $null
    $selectSingleMatch = $false
    $caseSensitive = $false
    $viewMode = 'Ranked'
    $navigationOnly = $false
    $favoriteState = Get-WhstrFavoritesState -Path $favoritesPath
    $favorites = @($favoriteState.Items)
    $lastWidth = 0
    $lastHeight = 0
    $lastTop = -1
    $needsClear = $true
    $matchesDirty = $true
    $matches = @()
    $filterNarrowMatches = $null
    $filterNarrowSearch = $null
    $filterNarrowView = $null
    $filterNarrowCase = $null
    $filterNarrowVersion = -1
    $filterSourceVersion = 0
    $terminalMode = -2
    $boldRows = $false

    try {
        $console::CursorVisible = $false
        while ($true) {
            $width = $console::WindowWidth
            $height = $console::WindowHeight - 1
            if ($width -lt 11 -or $height -lt 5) {
                $top = $console::WindowTop
                Write-WhstrTooSmall -Width $width -Height ($height + 1)
                $key = Wait-WhstrInput -Width $width -Height ($height + 1) -Top $top
                if ($null -ne $key -and $key.Key -eq [ConsoleKey]::Escape) { break }
                $needsClear = $true
                continue
            }

            $top = $console::WindowTop
            try {
                if ($matchesDirty) {
                    switch ($viewMode) {
                        'Ranked' { $sourceHistory = $history }
                        'History' { $sourceHistory = $rawHistory }
                        'Favorites' { $sourceHistory = $favorites }
                    }
                    $narrowComparison = if ($caseSensitive) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
                    $canNarrow = $null -ne $filterNarrowMatches -and
                        $search.Length -gt $filterNarrowSearch.Length -and
                        $search.StartsWith($filterNarrowSearch, $narrowComparison) -and
                        -not $search.Contains('*') -and
                        -not $filterNarrowSearch.Contains('*') -and
                        $viewMode -eq $filterNarrowView -and
                        $caseSensitive -eq $filterNarrowCase -and
                        $filterSourceVersion -eq $filterNarrowVersion
                    if ($canNarrow) {
                        $matches = Get-WhstrSearchResults -History $filterNarrowMatches -Search $search -CaseSensitive $caseSensitive
                    }
                    else {
                        $matches = Get-WhstrSearchResults -History $sourceHistory -Search $search -CaseSensitive $caseSensitive
                    }
                    $matchesDirty = $false
                    $filterNarrowMatches = $matches
                    $filterNarrowSearch = $search
                    $filterNarrowView = $viewMode
                    $filterNarrowCase = $caseSensitive
                    $filterNarrowVersion = $filterSourceVersion
                }
                $visibleRows = $height - 4
                if ($matches.Count -eq 0) {
                    $selectedIndex = -1
                    $scroll = 0
                }
                else {
                    $scroll = [Math]::Min($scroll, [Math]::Max(0, $matches.Count - $visibleRows))
                    if ($selectSingleMatch -and $search.Length -gt 0 -and $matches.Count -eq 1) {
                        $selectedIndex = 0
                    }
                    $selectedIndex = [Math]::Min($selectedIndex, $matches.Count - 1)
                    if ($selectedIndex -ge 0 -and $selectedIndex -lt $scroll) { $scroll = $selectedIndex }
                    if ($selectedIndex -ge $scroll + $visibleRows) {
                        $scroll = $selectedIndex - $visibleRows + 1
                    }
                    $selectSingleMatch = $false
                }
                if ($selectedIndex -ge 0 -and $terminalMode -eq -2) {
                    $terminalMode = Enable-WhstrVirtualTerminal
                    $boldRows = $terminalMode -ge 0
                    if (-not $boldRows) {
                        $Warnings = @($Warnings) + 'Selected-row bold is unavailable in this console.'
                        $navigationOnly = $false
                    }
                }
    
                $top = $console::WindowTop
                if ($navigationOnly -and $width -eq $lastWidth -and $height -eq $lastHeight -and $top -eq $lastTop) {
                    $rowsToDraw = if ($scroll -ne $lastScroll) {
                        @(0..($visibleRows - 1))
                    }
                    elseif ($selectedIndex -eq $lastSelectedIndex) {
                        @()
                    }
                    else {
                        @($lastSelectedIndex, $selectedIndex | Where-Object { $_ -ge $scroll -and $_ -lt $scroll + $visibleRows } | Select-Object -Unique | ForEach-Object { $_ - $scroll })
                    }
                    foreach ($row in $rowsToDraw) {
                        $index = $scroll + $row
                        if ($index -ge $matches.Count) { break }
                        $console::SetCursorPosition(0, $top + 4 + $row)
                        Write-HistoryRow -Text $matches[$index].Display -Search $search -Width $width -Selected ($index -eq $selectedIndex) -CaseSensitive $caseSensitive -Bold $boldRows
                    }
                }
                else {
                    $console::BackgroundColor = 'Black'
                    $console::ForegroundColor = 'White'
                    if ($needsClear -or $width -ne $lastWidth -or $height -ne $lastHeight -or $top -ne $lastTop) {
                        $console::Clear()
                    }
                    $needsClear = $false
                    $top = $console::WindowTop
                    $banner = ' WHSTR > '
                    $viewBanner = " $viewMode > "
                    $searchBanner = ' Search > '
                    $caseLabel = if ($caseSensitive) { ' case-sensitive ' } else { '' }
                    $caseLabel = $caseLabel.Substring(0, [Math]::Min($caseLabel.Length, $width))
                    $messageLabel = if ($infoMessage) { " $infoMessage " } else { '' }
                    $messageLabel = $messageLabel.Substring(0, [Math]::Min($messageLabel.Length, $width - $caseLabel.Length))
                    $headerWidth = $width - $caseLabel.Length - $messageLabel.Length
                    $bannerSpace = [Math]::Max(0, $headerWidth - 1)
                    $banner = $banner.Substring(0, [Math]::Min($banner.Length, $bannerSpace))
                    $viewBanner = $viewBanner.Substring(0, [Math]::Min($viewBanner.Length, $bannerSpace - $banner.Length))
                    $searchBanner = $searchBanner.Substring(0, [Math]::Min($searchBanner.Length, $bannerSpace - $banner.Length - $viewBanner.Length))
                    $inputWidth = $headerWidth - $banner.Length - $viewBanner.Length - $searchBanner.Length
                    $inputText = ' ' + $search
                    if ((Get-WhstrTextWidth -Text $inputText) -gt $inputWidth) {
                        $inputText = Get-WhstrTextSuffix -Text $inputText -Width $inputWidth
                    }
                    $console::SetCursorPosition(0, $top)
                    $console::BackgroundColor = 'DarkBlue'
                    $console::Write($banner)
                    $console::BackgroundColor = 'Blue'
                    $console::ForegroundColor = 'White'
                    $console::Write($viewBanner)
                    $console::BackgroundColor = 'Cyan'
                    $console::ForegroundColor = 'Black'
                    $console::Write($searchBanner)
                    $console::BackgroundColor = 'Black'
                    $console::ForegroundColor = [ConsoleColor]::White
                    $searchVisible = $inputText
                    if ($searchVisible.StartsWith(' ') -and $searchVisible.Length -gt 1) {
                        $console::Write(' ')
                        $searchVisible = $searchVisible.Substring(1)
                    }
                    elseif ($searchVisible.Length -eq 1 -and $searchVisible.StartsWith(' ')) {
                        $console::Write(' ')
                        $searchVisible = ''
                    }
                    if ($searchVisible.Length -gt 0) {
                        $console::ForegroundColor = [ConsoleColor]::Magenta
                        $console::Write($searchVisible)
                    }
                    $console::ForegroundColor = [ConsoleColor]::White
                    $console::Write(' ' * [Math]::Max(0, $inputWidth - (Get-WhstrTextWidth -Text $inputText)))
                    if ($messageLabel.Length -gt 0) {
                        $console::BackgroundColor = 'Yellow'
                        $console::ForegroundColor = 'Black'
                        $console::Write($messageLabel)
                    }
                    if ($caseLabel.Length -gt 0) {
                        $console::BackgroundColor = 'Yellow'
                        $console::ForegroundColor = 'Black'
                        $console::Write($caseLabel)
                    }
                    $console::BackgroundColor = 'Black'
                    $console::ForegroundColor = 'White'
                    $console::SetCursorPosition(0, $top + 1)
                    if ($confirmDelete) {
                        $info = if ($viewMode -eq 'Favorites') { 'Remove favorite? (y/N)' }
                                elseif ($width -ge 24) { 'Delete all copies? (y/N)' }
                                else { 'Delete(y/N)' }
                        Write-InfoLine -Text $info -Highlight @($info.IndexOf('y'), $info.IndexOf('N')) -Width $width
                    }
                    elseif ($operationError -or $Warnings.Count -gt 0 -or -not $favoriteState.Available) {
                        $notices = if ($operationError) { @($operationError) }
                                   else { @($favoriteState.Error) + @($Warnings) }
                        $notice = @($notices | Where-Object { $_ }) -join ' | '
                        if ((Get-WhstrTextWidth -Text $notice) -gt $width - 1) {
                            $notice = '~' + (Get-WhstrTextSuffix -Text $notice -Width ($width - 2))
                        }
                        Write-InfoLine -Text $notice -Highlight @() -Width $width
                    }
                    else {
                        $baseInfo = 'Type to filter (* = wildcard) | DELete cmd | CTRL + T case-sensitivity | CTRL + M view-modes'
                        $info = if ($viewMode -eq 'Favorites') {
                            "$baseInfo | CTRL + U edit favorite"
                        }
                        else {
                            "$baseInfo | CTRL + Y Add to favorites"
                        }
                        $highlights = @(foreach ($shortcut in [regex]::Matches($info, '\*|DEL|CTRL|T(?= case-sensitivity)|M(?= view-modes)|Y(?= Add to favorites)|U(?= edit favorite)')) {
                            for ($i = $shortcut.Index; $i -lt $shortcut.Index + $shortcut.Length; $i++) { $i }
                        })
                        Write-InfoLine -Text $info -Highlight $highlights -Width $width
                    }
                    $console::SetCursorPosition(0, $top + 2)
                    $console::BackgroundColor = 'Black'
                    $console::ForegroundColor = 'White'
                    $countText = [string]$matches.Count
                    $statusPrefix = ' Hits: '
                    $statusSuffix = ' '
                    $status = $statusPrefix + $countText + $statusSuffix
                    if ($status.Length -gt $width) {
                        $statusOffset = $status.Length - $width
                        if ($statusOffset -lt $statusPrefix.Length) {
                            $statusPrefix = $statusPrefix.Substring($statusOffset)
                        }
                        else {
                            $countText = $countText.Substring([Math]::Min($countText.Length, $statusOffset - $statusPrefix.Length))
                            $statusPrefix = ''
                        }
                        $status = $statusPrefix + $countText + $statusSuffix
                    }
                    $sourceWidth = $width - $status.Length
                    $sourceLabel = ' Source: '
                    $pathWidth = $sourceWidth - $sourceLabel.Length
                    $displayPath = $displayFolder
                    if ($pathWidth -le 0) {
                        $displayPath = ''
                    }
                    elseif ((Get-WhstrTextWidth -Text $displayPath) -gt $pathWidth) {
                        $displayPath = '~' + (Get-WhstrTextSuffix -Text $displayPath -Width ($pathWidth - 1))
                    }
                    $console::ForegroundColor = 'White'
                    if ($sourceWidth -gt 0) {
                        if ($sourceWidth -lt $sourceLabel.Length) {
                            $console::Write($sourceLabel.Substring(0, $sourceWidth))
                        }
                        else {
                            $console::Write($sourceLabel)
                            $console::ForegroundColor = 'DarkBlue'
                            $console::Write($displayPath)
                            $console::ForegroundColor = 'White'
                            $console::Write(' ' * [Math]::Max(0, $pathWidth - (Get-WhstrTextWidth -Text $displayPath)))
                        }
                    }
                    $console::ForegroundColor = 'White'
                    $console::Write($statusPrefix)
                    $console::ForegroundColor = 'DarkBlue'
                    $console::Write($countText)
                    $console::ForegroundColor = 'White'
                    $console::Write($statusSuffix)
    
                    $console::SetCursorPosition(0, $top + 3)
                    $console::BackgroundColor = 'Black'
                    $console::ForegroundColor = 'Magenta'
                    $console::Write(([string][char]0x2500) * $width)
    
                    for ($row = 0; $row -lt $visibleRows; $row++) {
                        $index = $scroll + $row
                        $console::SetCursorPosition(0, $top + 4 + $row)
                        if ($index -lt $matches.Count) {
                            Write-HistoryRow -Text $matches[$index].Display -Search $search -Width $width -Selected ($index -eq $selectedIndex) -CaseSensitive $caseSensitive -Bold $boldRows
                        }
                        else {
                            $console::BackgroundColor = 'Black'
                            $console::ForegroundColor = 'White'
                            $console::Write(' ' * $width)
                        }
                    }
                }
            }
            catch [System.Management.Automation.MethodInvocationException], [ArgumentOutOfRangeException], [IO.IOException] {
                $cause = $_.Exception.GetBaseException()
                if (($cause -is [ArgumentOutOfRangeException] -or $cause -is [IO.IOException]) -and
                    ($console::WindowWidth -ne $width -or $console::WindowHeight -ne ($height + 1) -or $console::WindowTop -ne $top)) {
                    $needsClear = $true
                    continue
                }
                throw
            }

            $lastWidth = $width
            $lastHeight = $height
            $lastTop = $top
            $lastSelectedIndex = $selectedIndex
            $lastScroll = $scroll
            $navigationOnly = $false
            $key = Wait-WhstrInput -Width $width -Height ($height + 1) -Top $lastTop
            if ($null -eq $key) { continue }
            $hadInfoMessage = [bool]$infoMessage -or [bool]$operationError
            $infoMessage = $null
            $operationError = $null
            if ($pendingSurrogate -and -not [char]::IsLowSurrogate($key.KeyChar)) {
                $pendingSurrogate = ''
                if ($key.Key -eq [ConsoleKey]::Backspace) { continue }
                $infoMessage = 'Incomplete Unicode input'
            }
            if ($confirmDelete) {
                $confirmDelete = $false
                if ($key.Key -eq [ConsoleKey]::Y -and
                    -not ($key.Modifiers -band ([ConsoleModifiers]::Control -bor [ConsoleModifiers]::Alt))) {
                    $deletedCommand = $matches[$selectedIndex].Command
                    $matchesDirty = $true
                    if ($viewMode -eq 'Favorites') {
                        $favoriteState = Invoke-WhstrFavoriteUpdate -Path $favoritesPath -Command $deletedCommand -Remove $true
                        $favorites = @($favoriteState.Items)
                        $operationError = $favoriteState.Error
                        $filterSourceVersion++
                        $filterNarrowMatches = $null
                    }
                    else {
                        try {
                            Remove-HistoryCommand -Selected $deletedCommand -HistoryPaths $HistoryPaths
                            $history = @($history | Where-Object {
                                -not [string]::Equals($_.Command, $deletedCommand, [StringComparison]::Ordinal)
                            })
                            $rawHistory = @($rawHistory | Where-Object {
                                -not [string]::Equals($_.Command, $deletedCommand, [StringComparison]::Ordinal)
                            })
                        }
                        catch [IO.IOException] {
                            $operationError = $_.Exception.Message
                            $reloaded = Get-WhstrHistory -HistoryPaths $HistoryPaths -AllowPartial
                            $history = @($reloaded.Ranked)
                            $rawHistory = @($reloaded.Raw)
                            $historyWritable = $reloaded.Warnings.Count -eq 0
                            $Warnings = @($reloaded.Warnings)
                            $selectedIndex = -1
                            $scroll = 0
                            $filterSourceVersion++
                            $filterNarrowMatches = $null
                        }
                    }
                }
                continue
            }
            if (($key.Modifiers -band [ConsoleModifiers]::Control) -and
                -not ($key.Modifiers -band [ConsoleModifiers]::Alt) -and $key.Key -eq [ConsoleKey]::Y) {
                if ($viewMode -eq 'Favorites') {
                    $infoMessage = 'Use Ranked or History.'
                }
                elseif ($selectedIndex -lt 0 -or $matches.Count -eq 0) {
                    $infoMessage = 'Select a command first.'
                }
                else {
                    $command = $matches[$selectedIndex].Command
                    if (-not $favoriteState.Available) {
                        $operationError = 'Favorites are unavailable; writes disabled. Fix the favorites file and reopen WHSTR.'
                    }
                    else {
                        $alreadyFavorite = @($favorites | Where-Object { [string]::Equals($_.Command, $command, [StringComparison]::Ordinal) }).Count -gt 0
                        $favoriteState = Invoke-WhstrFavoriteUpdate -Path $favoritesPath -Command $command
                        $favorites = @($favoriteState.Items)
                        $operationError = $favoriteState.Error
                        if (-not $operationError) {
                            $infoMessage = if ($alreadyFavorite) { 'Already in Favorites.' } else { 'Added to Favorites.' }
                            $filterSourceVersion++
                            $filterNarrowMatches = $null
                        }
                    }
                }
                continue
            }
            if (($key.Modifiers -band [ConsoleModifiers]::Control) -and
                -not ($key.Modifiers -band [ConsoleModifiers]::Alt)) {
                if ($key.Key -eq [ConsoleKey]::T) {
                    $caseSensitive = -not $caseSensitive
                    $filterNarrowMatches = $null
                }
                elseif ($key.Key -eq [ConsoleKey]::M) {
                    $viewMode = switch ($viewMode) {
                        'Ranked' { 'History' }
                        'History' { 'Favorites' }
                        'Favorites' { 'Ranked' }
                    }
                    $filterNarrowMatches = $null
                }
                elseif ($key.Key -eq [ConsoleKey]::U) {
                    if ($viewMode -eq 'Favorites' -and $selectedIndex -ge 0 -and $matches.Count -gt 0) {
                        $original = $matches[$selectedIndex].Command
                        $edited = Edit-Favorite -Command $original
                        $needsClear = $true
                        if ($null -ne $edited) {
                            $favoriteState = Invoke-WhstrFavoriteUpdate -Path $favoritesPath -Command $original -ReplaceWith $edited
                            $favorites = @($favoriteState.Items)
                            $operationError = $favoriteState.Error
                            $matchesDirty = $true
                            $filterSourceVersion++
                            $filterNarrowMatches = $null
                        }
                    }
                    continue
                }
                else { continue }
                $selectedIndex = -1
                $selectSingleMatch = $true
                $scroll = 0
                $matchesDirty = $true
                continue
            }
            $exitRequested = $false
            switch ($key.Key) {
                'Escape' {
                    if ($search.Length -gt 0) {
                        $search = ''
                        $selectedIndex = -1
                        $scroll = 0
                        $matchesDirty = $true
                        $filterNarrowMatches = $null
                    }
                    elseif ($selectedIndex -ge 0) {
                        $selectedIndex = -1
                    }
                    else { $exitRequested = $true }
                }
                'Delete' {
                    if ($selectedIndex -ge 0 -and $matches.Count -gt 0) {
                        if ($viewMode -ne 'Favorites' -and -not $historyWritable) {
                            $operationError = 'History reload was incomplete; deletion disabled. Fix the history files and reopen WHSTR.'
                        }
                        else { $confirmDelete = $true }
                    }
                }
                'Enter' {
                    if ($selectedIndex -ge 0 -and $matches.Count -gt 0) { $selectedCommand = $matches[$selectedIndex].Command }
                    break
                }
                'UpArrow' {
                    if ($selectedIndex -lt 0 -and $matches.Count -gt 0) { $selectedIndex = $matches.Count - 1 }
                    elseif ($selectedIndex -gt 0) { $selectedIndex-- }
                    $navigationOnly = -not $hadInfoMessage
                }
                'DownArrow' {
                    if ($selectedIndex -lt $matches.Count - 1) { $selectedIndex++ }
                    $navigationOnly = -not $hadInfoMessage
                }
                'PageUp' {
                    if ($matches.Count -gt 0) { $selectedIndex = [Math]::Max(0, $selectedIndex - $visibleRows) }
                    $navigationOnly = -not $hadInfoMessage
                }
                'PageDown' {
                    if ($matches.Count -gt 0) { $selectedIndex = [Math]::Min($matches.Count - 1, $selectedIndex + $visibleRows) }
                    $navigationOnly = -not $hadInfoMessage
                }
                'Home' {
                    if ($matches.Count -gt 0) { $selectedIndex = 0 }
                    $navigationOnly = -not $hadInfoMessage
                }
                'End' {
                    if ($matches.Count -gt 0) { $selectedIndex = $matches.Count - 1 }
                    $navigationOnly = -not $hadInfoMessage
                }
                'Backspace' {
                    if ($search.Length -gt 0) {
                        $search = $search.Substring(0, (Get-WhstrPreviousTextBoundary -Text $search -Position $search.Length))
                        $selectedIndex = -1
                        $selectSingleMatch = $true
                        $scroll = 0
                        $matchesDirty = $true
                        $filterNarrowMatches = $null
                        $filterNarrowMatches = $null
                    }
                }
                default {
                    if (-not [char]::IsControl($key.KeyChar) -and
                        -not ($key.Modifiers -band [ConsoleModifiers]::Control) -and
                        -not ($key.Modifiers -band [ConsoleModifiers]::Alt)) {
                        if ([char]::IsHighSurrogate($key.KeyChar)) {
                            $pendingSurrogate = [string]$key.KeyChar
                            continue
                        }
                        if ([char]::IsLowSurrogate($key.KeyChar)) {
                            if (-not $pendingSurrogate) { $infoMessage = 'Incomplete Unicode input'; continue }
                            $search += $pendingSurrogate + [string]$key.KeyChar
                            $pendingSurrogate = ''
                        }
                        else { $search += $key.KeyChar }
                        $selectedIndex = -1
                        $selectSingleMatch = $true
                        $scroll = 0
                        $matchesDirty = $true
                    }
                }
            }
            if ($exitRequested -or
                ($key.Key -eq [ConsoleKey]::Enter -and $null -ne $selectedCommand)) {
                break
            }
        }
    }
    finally {
        try {
            $console::ForegroundColor = $oldForeground
            $console::BackgroundColor = $oldBackground
            $console::CursorVisible = $oldCursorVisible
            $console::Clear()
        }
        finally {
            if ($terminalMode -eq 1) { Restore-WhstrVirtualTerminal }
        }
    }
    if ($null -ne $selectedCommand) { return $selectedCommand }
}
