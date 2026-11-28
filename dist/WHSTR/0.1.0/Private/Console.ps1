function Get-WhstrConsole { return [Console] }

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
        [bool]$CaseSensitive = $false
    )

    $console = Get-WhstrConsole

    $match = Find-SearchMatch -Text $Text -Search $Search -CaseSensitive $CaseSensitive
    $visibleLength = if ($Text.Length -gt $Width) { $Width - 1 } else { $Text.Length }
    $console::BackgroundColor = if ($Selected) { 'DarkGray' } else { 'Black' }
    $position = 0
    foreach ($range in $match.Ranges) {
        if ($range.Start -ge $visibleLength) { break }
        $console::ForegroundColor = 'White'
        $console::Write($Text.Substring($position, $range.Start - $position))
        $console::ForegroundColor = [ConsoleColor]::Magenta
        $length = [Math]::Min($range.Length, $visibleLength - $range.Start)
        $console::Write($Text.Substring($range.Start, $length))
        $position = $range.Start + $length
    }
    $console::ForegroundColor = 'White'
    $console::Write($Text.Substring($position, $visibleLength - $position))
    if ($Text.Length -gt $Width) { $console::Write('~') }
    else { $console::Write(' ' * ($Width - $visibleLength)) }
}

function Edit-Favorite {
    param([string]$Command)

    $console = Get-WhstrConsole

    $text = $Command
    $cursor = $text.Length
    $offset = 0
    $errorMessage = ''
    $lastWidth = 0
    $lastHeight = 0
    $lastTop = -1
    try {
        $console::CursorVisible = $true
        while ($true) {
            $width = $console::WindowWidth - 1
            if ($width -lt 11 -or $console::WindowHeight - 1 -lt 4) {
                throw 'The console window is too small for WHSTR.'
            }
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
            if ($cursorColumn -ge $offset + $width) { $offset = $cursorColumn - $width + 1 }
            $visible = $rendered.ToString().Substring($offset)
            if ($visible.Length -gt $width) { $visible = $visible.Substring(0, $width) }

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
            $hint = if ($errorMessage) { $errorMessage } else { 'Enter: save | Esc: cancel | Ctrl+J: newline' }
            $console::Write($hint.Substring(0, [Math]::Min($hint.Length, $width)).PadRight($width))
            $console::SetCursorPosition(0, $top + 2)
            $console::Write($visible.PadRight($width))
            $console::SetCursorPosition($cursorColumn - $offset, $top + 2)
            $key = $console::ReadKey($true)
            $errorMessage = ''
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
                'LeftArrow' { if ($cursor -gt 0) { $cursor-- } }
                'RightArrow' { if ($cursor -lt $text.Length) { $cursor++ } }
                'Home' { $cursor = 0 }
                'End' { $cursor = $text.Length }
                'Backspace' {
                    if ($cursor -gt 0) { $text = $text.Remove($cursor - 1, 1); $cursor-- }
                }
                'Delete' { if ($cursor -lt $text.Length) { $text = $text.Remove($cursor, 1) } }
                'Tab' { $text = $text.Insert($cursor, "`t"); $cursor++ }
                default {
                    if (-not [char]::IsControl($key.KeyChar) -and -not ($key.Modifiers -band [ConsoleModifiers]::Alt)) {
                        $text = $text.Insert($cursor, [string]$key.KeyChar)
                        $cursor++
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

    try {
        $console::CursorVisible = $false
        while ($true) {
            $width = $console::WindowWidth - 1
            $height = $console::WindowHeight - 1
            if ($width -lt 11 -or $height -lt 4) {
                throw 'The console window is too small for WHSTR.'
            }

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
            $visibleRows = $height - 3
            if ($matches.Count -eq 0) {
                $selectedIndex = -1
                $scroll = 0
            }
            else {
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

            $top = $console::WindowTop
            if ($navigationOnly -and $width -eq $lastWidth -and $height -eq $lastHeight -and $top -eq $lastTop) {
                $rowsToDraw = if ($scroll -ne $lastScroll) {
                    @(0..($height - 4))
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
                    $console::SetCursorPosition(0, $top + 3 + $row)
                    Write-HistoryRow -Text $matches[$index].Display -Search $search -Width $width -Selected ($index -eq $selectedIndex) -CaseSensitive $caseSensitive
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
                $caseLabel = if ($caseSensitive) { ' case-sensitive ' } else { '' }
                $caseLabel = $caseLabel.Substring(0, [Math]::Min($caseLabel.Length, $width))
                $messageLabel = if ($infoMessage) { " $infoMessage " } else { '' }
                $messageLabel = $messageLabel.Substring(0, [Math]::Min($messageLabel.Length, $width - $caseLabel.Length))
                $headerWidth = $width - $caseLabel.Length - $messageLabel.Length
                $banner = $banner.Substring(0, [Math]::Min($banner.Length, $headerWidth))
                $viewBanner = $viewBanner.Substring(0, [Math]::Min($viewBanner.Length, $headerWidth - $banner.Length))
                $inputWidth = $headerWidth - $banner.Length - $viewBanner.Length
                $inputText = ' ' + $search
                if ($inputText.Length -gt $inputWidth) {
                    $inputText = $inputText.Substring($inputText.Length - $inputWidth)
                }
                $console::SetCursorPosition(0, $top)
                $console::BackgroundColor = 'DarkBlue'
                $console::Write($banner)
                $console::BackgroundColor = 'Blue'
                $console::ForegroundColor = 'White'
                $console::Write($viewBanner)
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
                $console::Write(' ' * [Math]::Max(0, $inputWidth - $inputText.Length))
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
                    if ($notice.Length -gt $width) {
                        $notice = '~' + $notice.Substring($notice.Length - $width + 1)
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
                $console::BackgroundColor = 'White'
                $console::ForegroundColor = 'Black'
                $countText = [string]$matches.Count
                $status = " Hits: $countText "
                $sourceWidth = $width - $status.Length
                $sourceLabel = ' Source: '
                $pathWidth = $sourceWidth - $sourceLabel.Length
                $displayPath = $displayFolder
                if ($pathWidth -le 0) {
                    $displayPath = ''
                }
                elseif ($displayPath.Length -gt $pathWidth) {
                    $displayPath = '~' + $displayPath.Substring($displayPath.Length - $pathWidth + 1)
                }
                $console::ForegroundColor = 'Black'
                if ($sourceWidth -gt 0) {
                    if ($sourceWidth -lt $sourceLabel.Length) {
                        $console::Write($sourceLabel.Substring(0, $sourceWidth))
                    }
                    else {
                        $console::Write($sourceLabel)
                        $console::ForegroundColor = 'Magenta'
                        $console::Write($displayPath.PadRight([Math]::Max(0, $sourceWidth - $sourceLabel.Length)))
                    }
                }
                $console::ForegroundColor = 'Black'
                $console::Write(" Hits: ")
                $console::ForegroundColor = 'Magenta'
                $console::Write($countText)
                $console::ForegroundColor = 'Black'
                $console::Write(' ')

                for ($row = 0; $row -lt $height - 3; $row++) {
                    $index = $scroll + $row
                    $console::SetCursorPosition(0, $top + 3 + $row)
                    if ($index -lt $matches.Count) {
                        Write-HistoryRow -Text $matches[$index].Display -Search $search -Width $width -Selected ($index -eq $selectedIndex) -CaseSensitive $caseSensitive
                    }
                    else {
                        $console::BackgroundColor = 'Black'
                        $console::ForegroundColor = 'White'
                        $console::Write(' ' * $width)
                    }
                }
            }

            $lastWidth = $width
            $lastHeight = $height
            $lastTop = $top
            $lastSelectedIndex = $selectedIndex
            $lastScroll = $scroll
            $navigationOnly = $false
            $key = $console::ReadKey($true)
            $hadInfoMessage = [bool]$infoMessage -or [bool]$operationError
            $infoMessage = $null
            $operationError = $null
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
                        $search = $search.Substring(0, $search.Length - 1)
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
                        $search += $key.KeyChar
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
        $console::ForegroundColor = $oldForeground
        $console::BackgroundColor = $oldBackground
        $console::CursorVisible = $oldCursorVisible
        $console::Clear()
    }
    if ($null -ne $selectedCommand) { return $selectedCommand }
}
