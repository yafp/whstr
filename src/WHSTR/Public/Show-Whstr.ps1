function Show-Whstr {
    <#
    .SYNOPSIS
    Search PowerShell history in an interactive Windows console.
    .DESCRIPTION
    Browse ranked history, chronological history, and local favorites.
    Selection never executes a command. By default the selection is inserted
    at the next editable prompt. Use PassThru inside a PSReadLine key handler.
    Unchanged history is cached in module memory across launches. Source metadata
    changes and deletion invalidate it; unloading or force-reimporting the module
    clears it. No disk cache is created.
    .PARAMETER PassThru
    Return the selected command as a string instead of inserting it at the prompt.
    Cancellation produces no output.
    .EXAMPLE
    Show-Whstr
    .EXAMPLE
    Set-PSReadLineKeyHandler -Chord Ctrl+r -ScriptBlock {
        $command = Show-Whstr -PassThru
        if ($null -ne $command) {
            [Microsoft.PowerShell.PSConsoleReadLine]::Insert($command)
        }
    }
    #>
    [CmdletBinding()]
    param([switch]$PassThru)

    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        throw 'WHSTR supports Windows only.'
    }
    $psReadLine = Get-Command Get-PSReadLineOption -Module PSReadLine -ErrorAction SilentlyContinue
    if (-not $psReadLine -or $psReadLine.Module.Version -lt [version]'2.0.0') {
        throw 'PSReadLine is not available. Run WHSTR in an interactive PowerShell console with PSReadLine loaded.'
    }
    $console = Get-WhstrConsole
    if ($console::IsInputRedirected -or $console::IsOutputRedirected) {
        throw 'WHSTR requires an interactive console with input and output attached.'
    }
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        throw 'LOCALAPPDATA is not set; the favorites file location is unavailable.'
    }

    $historyPath = (Get-PSReadLineOption).HistorySavePath
    $sourceWarnings = @()
    try {
        $sources = @(Get-WhstrHistorySource -HistoryPath $historyPath -WarningVariable sourceWarnings -WarningAction SilentlyContinue)
    }
    catch [IO.IOException] {
        $sources = @()
        $sourceWarnings += $_.Exception.Message
    }
    $historyPaths = @($sources | ForEach-Object FullName)
    $loaded = Get-WhstrCachedHistory -Sources $sources -AllowPartial
    $displayFolder = if ([string]::IsNullOrWhiteSpace($historyPath)) { '(history unavailable)' }
                     else { Get-WhstrDisplayPath -Path ([IO.Path]::GetDirectoryName($historyPath)) }
    $favoritesPath = Join-Path (Join-Path $env:LOCALAPPDATA 'WHSTR') 'favorites.json'
    $selectedCommand = Invoke-WhstrConsole -History $loaded.Ranked -RawHistory $loaded.Raw `
        -HistoryPaths $historyPaths -DisplayFolder $displayFolder -FavoritesPath $favoritesPath `
        -Warnings (@($sourceWarnings | ForEach-Object { [string]$_ }) + @($loaded.Warnings)) `
        -HistoryWritable ($loaded.Warnings.Count -eq 0)

    if ($null -ne $selectedCommand) {
        if ($PassThru) { $selectedCommand }
        else { Send-CommandToPrompt -Command $selectedCommand }
    }
}
