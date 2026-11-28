function Get-WhstrHistorySource {
    [CmdletBinding()]
    param([string]$HistoryPath)

    if ([string]::IsNullOrWhiteSpace($HistoryPath)) {
        Write-Warning 'PSReadLine history path is unavailable; browsing Favorites only.'
        return
    }
    try {
        $folder = [IO.Path]::GetDirectoryName($HistoryPath)
        $active = @()
        if (Test-Path -LiteralPath $HistoryPath -PathType Leaf -ErrorAction Stop) {
            $active = @(Get-Item -LiteralPath $HistoryPath -ErrorAction Stop)
        }
        else {
            Write-Warning 'Active PSReadLine history file is missing; browsing other host histories and Favorites.'
        }
        if (-not (Test-Path -LiteralPath $folder -PathType Container -ErrorAction Stop)) {
            Write-Warning 'PSReadLine history folder is missing; browsing Favorites only.'
            return
        }
        $files = @(Get-ChildItem -LiteralPath $folder -Filter '*_history.txt' -File -Force -ErrorAction Stop)
        @($files + $active | Sort-Object -Property FullName -Unique |
            Sort-Object -Property LastWriteTimeUtc, FullName)
    }
    catch {
        throw [IO.IOException]::new("Unable to list the PSReadLine history folder: $($_.Exception.Message)", $_.Exception)
    }
}

function Get-WhstrDisplayPath {
    param([string]$Path)

    $displayPath = $Path
    foreach ($name in 'APPDATA', 'LOCALAPPDATA', 'USERPROFILE') {
        $basePath = [Environment]::GetEnvironmentVariable($name)
        if ([string]::IsNullOrWhiteSpace($basePath)) { continue }
        $basePath = $basePath.TrimEnd([char[]]'\/')
        if ($Path.Equals($basePath, [StringComparison]::OrdinalIgnoreCase) -or
            $Path.StartsWith($basePath + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $shortPath = '%' + $name + '%' + $Path.Substring($basePath.Length)
            if ($shortPath.Length -lt $displayPath.Length) { $displayPath = $shortPath }
        }
    }
    return $displayPath
}

function ConvertFrom-WhstrHistoryText {
    [CmdletBinding(DefaultParameterSetName = 'Text')]
    param(
        [Parameter(ParameterSetName = 'Text')][string]$Content,
        [Parameter(Mandatory, ParameterSetName = 'Reader')][IO.TextReader]$Reader,
        [switch]$CommandsOnly
    )

    $readingLines = $PSCmdlet.ParameterSetName -eq 'Reader'
    $command = [Text.StringBuilder]::new()
    if ($readingLines -and -not $CommandsOnly) {
        throw [ArgumentException]::new('Reader input requires CommandsOnly; raw newline preservation requires text input.')
    }
    if (-not $CommandsOnly) { $rawRecord = [Text.StringBuilder]::new() }
    if (-not $readingLines) {
        $lines = [regex]::Matches($Content, '[^\r\n]*(?:\r\n|\r|\n|$)').GetEnumerator()
    }
    while ($true) {
        if ($readingLines) {
            $line = $Reader.ReadLine()
            if ($null -eq $line) { break }
        }
        else {
            if (-not $lines.MoveNext()) { break }
            $raw = $lines.Current.Value
            if ($raw.Length -eq 0) { continue }
            $line = $raw.TrimEnd([char[]]"`r`n")
            if (-not $CommandsOnly) { [void]$rawRecord.Append($raw) }
        }
        if ($line.EndsWith('`', [StringComparison]::Ordinal)) {
            [void]$command.Append($line.Substring(0, $line.Length - 1))
            [void]$command.Append("`n")
            continue
        }
        [void]$command.Append($line)
        if ($CommandsOnly) { $command.ToString() }
        else { [pscustomobject]@{ Command = $command.ToString(); Raw = $rawRecord.ToString() } }
        [void]$command.Clear()
        if (-not $CommandsOnly) { [void]$rawRecord.Clear() }
    }
    if ($command.Length -gt 0) {
        throw [IO.InvalidDataException]::new('The file ends with an incomplete multiline command.')
    }
}

function Get-WhstrHistory {
    param([string[]]$HistoryPaths, [switch]$AllowPartial, [ref]$Timings)

    $profiling = $PSBoundParameters.ContainsKey('Timings')
    if ($profiling) { $timer = [Diagnostics.Stopwatch]::StartNew() }
    $ignoredCommands = @('dir', 'cd ..', 'cd ~', 'exit')
    $warnings = [Collections.Generic.List[string]]::new()
    $commands = [Collections.Generic.List[string]]::new()
    $directoryCommand = [regex]::new('^\s*cd\s+(?:"(?:[^"`]|`.)*"|''(?:[^'']|'''')*''|[^\s;|&]+)\s*$', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    foreach ($path in $HistoryPaths) {
        $reader = $null
        try {
            $sourceStamp = $null
            $sourceCacheEntry = $null
            $sourceInfo = [IO.FileInfo]::new($path)
            $sourceInfo.Refresh()
            $sourceStamp = @(Get-WhstrHistoryStamp -Sources @($sourceInfo))
            $cacheKey = $sourceInfo.FullName.ToUpperInvariant()
            if ($script:whstrSourceCache -and $script:whstrSourceCache.ContainsKey($cacheKey)) {
                $sourceCacheEntry = $script:whstrSourceCache[$cacheKey]
                if (Test-WhstrHistoryStamp -First $sourceStamp -Second $sourceCacheEntry.Stamp) {
                    foreach ($text in $sourceCacheEntry.Commands) { $commands.Add($text) }
                    continue
                }
            }
            $reader = [IO.StreamReader]::new($path, [Text.Encoding]::UTF8, $true)
            $fileCommands = @(ConvertFrom-WhstrHistoryText -Reader $reader -CommandsOnly)
            $filteredSourceCommands = [Collections.Generic.List[string]]::new()
            # An incomplete source must not contribute even its valid prefix.
            foreach ($text in $fileCommands) {
                if (-not [string]::IsNullOrWhiteSpace($text) -and
                    $ignoredCommands -notcontains $text.Trim() -and
                    -not $directoryCommand.IsMatch($text)) {
                    $commands.Add($text)
                    $filteredSourceCommands.Add($text)
                }
            }
            $afterStamp = @(Get-WhstrHistoryStamp -Sources @($sourceInfo))
            if (Test-WhstrHistoryStamp -First $sourceStamp -Second $afterStamp) {
                if (-not $script:whstrSourceCache) {
                    $script:whstrSourceCache = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
                }
                $script:whstrSourceCache[$cacheKey] = [pscustomobject]@{
                    Stamp = $afterStamp
                    Commands = @($filteredSourceCommands.ToArray())
                }
            }
        }
        catch [IO.IOException], [UnauthorizedAccessException], [IO.InvalidDataException] {
            $message = "Unable to read history file '$path': $($_.Exception.Message)"
            if (-not $AllowPartial) { throw [IO.IOException]::new($message, $_.Exception) }
            $warnings.Add($message)
            continue
        }
        finally {
            if ($reader) { $reader.Dispose() }
        }
    }
    if ($profiling) { $readTicks = $timer.ElapsedTicks }
    $commands.Reverse()
    $rankedHistory = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $recentHistory = [Collections.Generic.List[object]]::new()
    [object]$rankedItem = $null
    for ($i = 0; $i -lt $commands.Count; $i++) {
        $text = $commands[$i]
        if (-not $rankedHistory.TryGetValue($text, [ref]$rankedItem)) {
            $display = $text
            for ($c = 0; $c -lt $text.Length; $c++) {
                $character = [int]$text[$c]
                if (($character -le 31) -or ($character -ge 127 -and $character -le 159)) {
                    $display = [regex]::Replace($text, '[\x00-\x1f\x7f-\x9f]', ' ')
                    break
                }
            }
            $recentHistory.Add([pscustomobject]@{ Command = $text; Display = $display })
            $rankedItem = [pscustomobject]@{
                Command = $text
                Display = $display
                Score = 0.0
                Recency = $i
            }
            $rankedHistory.Add($text, $rankedItem)
        }
        $rankedItem.Score += 1.0 / (1.0 + $i / 100.0)
    }
    $recentHistory.Reverse()
    if ($profiling) { $rankTicks = $timer.ElapsedTicks }
    $ranked = @($rankedHistory.Values | Sort-Object -Property @{ Expression = 'Score'; Descending = $true }, 'Recency')
    if ($profiling) {
        $timer.Stop()
        $millisecondsPerTick = 1000.0 / [Diagnostics.Stopwatch]::Frequency
        $Timings.Value = [pscustomobject]@{
            ReadParseMs = $readTicks * $millisecondsPerTick
            RankingMs = ($rankTicks - $readTicks) * $millisecondsPerTick
            SortMs = ($timer.ElapsedTicks - $rankTicks) * $millisecondsPerTick
        }
    }
    [pscustomobject]@{
        Ranked = $ranked
        Raw = @($recentHistory.ToArray())
        Warnings = @($warnings.ToArray())
    }
}

function Clear-WhstrHistoryCache {
    $script:whstrHistoryCache = $null
}

function Clear-WhstrSourceCache {
    $script:whstrSourceCache = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
}

function Get-WhstrHistoryStamp {
    param([IO.FileInfo[]]$Sources)

    $stamp = [Collections.Generic.List[object]]::new()
    foreach ($source in $Sources) {
        try {
            $file = [IO.FileInfo]::new($source.FullName)
            $file.Refresh()
            if (-not $file.Exists) { throw [IO.IOException]::new('The history source is missing or inaccessible.') }
            $stamp.Add([pscustomobject]@{
                Path = $file.FullName
                Length = $file.Length
                WriteTicks = $file.LastWriteTimeUtc.Ticks
            })
        }
        catch [IO.IOException], [UnauthorizedAccessException], [Security.SecurityException] {
            throw [IO.IOException]::new("Unable to validate history source '$($source.FullName)': $($_.Exception.Message)", $_.Exception)
        }
    }
    return ,$stamp.ToArray()
}

function Test-WhstrHistoryStamp {
    param([object[]]$First, [object[]]$Second)

    if ($First.Count -ne $Second.Count) { return $false }
    for ($i = 0; $i -lt $First.Count; $i++) {
        if (-not [string]::Equals($First[$i].Path, $Second[$i].Path, [StringComparison]::OrdinalIgnoreCase) -or
            $First[$i].Length -ne $Second[$i].Length -or $First[$i].WriteTicks -ne $Second[$i].WriteTicks) {
            return $false
        }
    }
    return $true
}

function Get-WhstrCachedHistory {
    param([IO.FileInfo[]]$Sources, [switch]$AllowPartial)

    $paths = @(foreach ($source in $Sources) { $source.FullName })
    $before = $null
    $validationError = $null
    try { $before = Get-WhstrHistoryStamp -Sources $Sources }
    catch [IO.IOException] {
        Clear-WhstrHistoryCache
        if (-not $AllowPartial) { throw }
        $validationError = $_.Exception.Message
    }
    if ($null -ne $before -and $null -ne $script:whstrHistoryCache -and
        (Test-WhstrHistoryStamp -First $before -Second $script:whstrHistoryCache.Stamp)) {
        return $script:whstrHistoryCache.History
    }

    Clear-WhstrHistoryCache
    $loaded = Get-WhstrHistory -HistoryPaths $paths -AllowPartial:$AllowPartial
    if ($validationError) {
        $loaded.Warnings = @($loaded.Warnings) + $validationError
        return $loaded
    }
    if ($loaded.Warnings.Count -gt 0) { return $loaded }
    try { $after = Get-WhstrHistoryStamp -Sources $Sources }
    catch [IO.IOException] {
        if (-not $AllowPartial) { throw }
        $loaded.Warnings = @($_.Exception.Message)
        return $loaded
    }
    if (-not (Test-WhstrHistoryStamp -First $before -Second $after)) {
        $loaded.Warnings = @('History changed while loading; results may be outdated and were not cached. Reopen WHSTR to refresh.')
        return $loaded
    }
    $script:whstrHistoryCache = [pscustomobject]@{ Stamp = $after; History = $loaded }
    return $loaded
}

function Remove-HistoryCommand {
    param([string]$Selected, [string[]]$HistoryPaths)

    Clear-WhstrHistoryCache
    Clear-WhstrSourceCache
    $removed = 0
    foreach ($path in $HistoryPaths) {
        $mutex = $null
        $locked = $false
        $stream = $null
        $tempPath = $null
        try {
            $file = Get-Item -LiteralPath $path -ErrorAction Stop
            # PSReadLine uses this per-path mutex when it reads or writes its history.
            [uint64]$hash = 2166136261
            foreach ($char in $file.FullName.ToLower().ToCharArray()) {
                $value = [int]$char
                $hash = (($hash -bxor ($value -band 255)) * 16777619) -band 4294967295L
                $hash = (($hash -bxor ($value -shr 8)) * 16777619) -band 4294967295L
            }
            $mutex = [Threading.Mutex]::new($false, "PSReadLineHistoryFile_$hash")
            try {
                $locked = $mutex.WaitOne(1000)
            }
            catch [Threading.AbandonedMutexException] {
                $locked = $true
            }
            if (-not $locked) { throw 'Timed out waiting for the history file lock.' }

            $share = [IO.FileShare]::Read -bor [IO.FileShare]::Delete
            $stream = [IO.File]::Open($file.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
            $memory = [IO.MemoryStream]::new()
            try {
                $stream.CopyTo($memory)
                $original = $memory.ToArray()
                $memory.Position = 0
                $reader = [IO.StreamReader]::new($memory, [Text.Encoding]::UTF8, $true)
                try {
                    $content = $reader.ReadToEnd()
                    $encoding = $reader.CurrentEncoding
                }
                finally { $reader.Dispose() }
            }
            finally { $memory.Dispose() }

            $preamble = $encoding.GetPreamble()
            $hasPreamble = $preamble.Length -gt 0 -and $original.Length -ge $preamble.Length
            for ($i = 0; $hasPreamble -and $i -lt $preamble.Length; $i++) {
                if ($original[$i] -ne $preamble[$i]) { $hasPreamble = $false }
            }
            $originalTextBytes = $encoding.GetBytes($content)
            $roundTrip = [IO.MemoryStream]::new()
            try {
                if ($hasPreamble) { $roundTrip.Write($preamble, 0, $preamble.Length) }
                $roundTrip.Write($originalTextBytes, 0, $originalTextBytes.Length)
                if ([Convert]::ToBase64String($original) -ne [Convert]::ToBase64String($roundTrip.ToArray())) {
                    throw 'The file encoding cannot be preserved safely.'
                }
            }
            finally { $roundTrip.Dispose() }

            $result = [Text.StringBuilder]::new()
            $fileRemoved = 0
            foreach ($record in @(ConvertFrom-WhstrHistoryText -Content $content)) {
                if ([string]::Equals($record.Command, $Selected, [StringComparison]::Ordinal)) {
                    $fileRemoved++
                }
                else {
                    [void]$result.Append($record.Raw)
                }
            }
            if ($fileRemoved -gt 0) {
                $tempPath = Join-Path $file.DirectoryName ('.whstr-' + [guid]::NewGuid().ToString('N') + '.tmp')
                $temp = [IO.File]::Open($tempPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
                $temp.Dispose()
                $tempFile = [IO.FileInfo]::new($tempPath)
                if ($PSVersionTable.PSEdition -eq 'Desktop') {
                    $tempFile.SetAccessControl($file.GetAccessControl())
                }
                else {
                    $acl = [IO.FileSystemAclExtensions]::GetAccessControl($file)
                    [IO.FileSystemAclExtensions]::SetAccessControl($tempFile, $acl)
                }
                $temp = [IO.File]::Open($tempPath, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
                try {
                    if ($hasPreamble) { $temp.Write($preamble, 0, $preamble.Length) }
                    $bytes = $encoding.GetBytes($result.ToString())
                    $temp.Write($bytes, 0, $bytes.Length)
                    $temp.Flush($true)
                }
                finally { $temp.Dispose() }
                $stream.Dispose()
                $stream = $null
                [IO.File]::Replace($tempPath, $file.FullName, [System.Management.Automation.Language.NullString]::Value)
                $tempPath = $null
                $removed += $fileRemoved
            }
        }
        catch {
            throw [IO.IOException]::new("Deletion failed for '$path' after removing $removed occurrence(s) from earlier files: $($_.Exception.Message)", $_.Exception)
        }
        finally {
            if ($stream) { $stream.Dispose() }
            if ($tempPath -and [IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) }
            if ($locked) { $mutex.ReleaseMutex() }
            if ($mutex) { $mutex.Dispose() }
        }
    }
    if ($removed -eq 0) {
        throw [IO.IOException]::new('The selected command was no longer found in the history files.')
    }
}
