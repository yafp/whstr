function Read-Favorites {
    param([string]$Path)

    try {
        try { $json = [IO.File]::ReadAllText($Path) }
        catch [IO.FileNotFoundException] { return }
        catch [IO.DirectoryNotFoundException] { return }
        if (-not $json.TrimStart().StartsWith('[')) { throw 'Expected a JSON array.' }
        $jsonOptions = @{ InputObject = $json; ErrorAction = 'Stop' }
        if ($PSVersionTable.PSVersion.Major -ge 6) { $jsonOptions.NoEnumerate = $true }
        $commands = ConvertFrom-Json @jsonOptions
        foreach ($command in $commands) {
            if ($command -isnot [string] -or [string]::IsNullOrWhiteSpace($command)) {
                throw 'Each favorite must be a non-empty string.'
            }
            [pscustomobject]@{
                Command = $command
                Display = [regex]::Replace($command, '[\x00-\x1f\x7f-\x9f]', ' ')
            }
        }
    }
    catch {
        throw [IO.IOException]::new("Unable to read favorites file '$Path': $($_.Exception.Message)", $_.Exception)
    }
}

function Update-Favorites {
    param([string]$Path, [string]$Command, [bool]$Remove = $false, [string]$ReplaceWith)

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Path.ToLowerInvariant()))).Replace('-', '')
    }
    finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, "WHSTRFavorites_$hash")
    $locked = $false
    $tempPath = $null
    try {
        try { $locked = $mutex.WaitOne(5000) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Timed out waiting for the favorites file lock.' }
        $items = @(Read-Favorites -Path $Path)
        $exists = @($items | Where-Object { [string]::Equals($_.Command, $Command, [StringComparison]::Ordinal) }).Count -gt 0
        $editing = $PSBoundParameters.ContainsKey('ReplaceWith')
        if ($editing) {
            if (-not $exists) { throw 'The favorite no longer exists.' }
            if ([string]::IsNullOrWhiteSpace($ReplaceWith)) { throw 'A favorite cannot be empty.' }
            if (-not [string]::Equals($Command, $ReplaceWith, [StringComparison]::Ordinal) -and
                @($items | Where-Object { [string]::Equals($_.Command, $ReplaceWith, [StringComparison]::Ordinal) }).Count -gt 0) {
                throw 'A favorite with the edited command already exists.'
            }
        }
        if (($editing -and -not [string]::Equals($Command, $ReplaceWith, [StringComparison]::Ordinal)) -or
            (-not $editing -and (($Remove -and $exists) -or (-not $Remove -and -not $exists)))) {
            $commands = @(foreach ($item in $items) {
                if ([string]::Equals($item.Command, $Command, [StringComparison]::Ordinal)) {
                    if ($editing) { $ReplaceWith }
                }
                else { $item.Command }
            })
            if (-not $editing -and -not $Remove) { $commands += $Command }
            $folder = [IO.Path]::GetDirectoryName($Path)
            [IO.Directory]::CreateDirectory($folder) | Out-Null
            $tempPath = Join-Path $folder ('.favorites-' + [guid]::NewGuid().ToString('N') + '.tmp')
            $json = ConvertTo-Json -InputObject $commands
            [IO.File]::WriteAllText($tempPath, $json, [Text.UTF8Encoding]::new($false))
            if ([IO.File]::Exists($Path)) {
                [IO.File]::Replace($tempPath, $Path, [System.Management.Automation.Language.NullString]::Value)
            }
            else { [IO.File]::Move($tempPath, $Path) }
            $tempPath = $null
            $items = @(Read-Favorites -Path $Path)
        }
        return $items
    }
    catch {
        throw [IO.IOException]::new("Unable to update favorites file '$Path': $($_.Exception.Message)", $_.Exception)
    }
    finally {
        if ($tempPath -and [IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) }
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Get-WhstrFavoritesState {
    param([string]$Path)

    try {
        [pscustomobject]@{ Items = @(Read-Favorites -Path $Path); Available = $true; Error = $null }
    }
    catch [IO.IOException] {
        [pscustomobject]@{ Items = @(); Available = $false; Error = $_.Exception.Message }
    }
}

function Invoke-WhstrFavoriteUpdate {
    param([string]$Path, [string]$Command, [bool]$Remove = $false, [string]$ReplaceWith)

    $parameters = @{ Path = $Path; Command = $Command; Remove = $Remove }
    if ($PSBoundParameters.ContainsKey('ReplaceWith')) { $parameters.ReplaceWith = $ReplaceWith }
    try {
        $items = @(Update-Favorites @parameters)
        $expected = if ($PSBoundParameters.ContainsKey('ReplaceWith')) { $ReplaceWith } else { $Command }
        $found = @($items | Where-Object { [string]::Equals($_.Command, $expected, [StringComparison]::Ordinal) }).Count -gt 0
        if ($found -eq $Remove) {
            throw [IO.IOException]::new('The requested favorites change was not persisted.')
        }
        [pscustomobject]@{ Items = $items; Available = $true; Error = $null }
    }
    catch [IO.IOException] {
        $failure = $_.Exception.Message
        $state = Get-WhstrFavoritesState -Path $Path
        $state.Error = @($failure, $state.Error | Where-Object { $_ }) -join ' | '
        return $state
    }
}
