$script:whstrHistoryCache = $null
$script:whstrSourceCache = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
$ExecutionContext.SessionState.Module.OnRemove = {
    $script:whstrHistoryCache = $null
    $script:whstrSourceCache = $null
}

foreach ($file in @(
    'Private\History.ps1'
    'Private\Favorites.ps1'
    'Private\Console.ps1'
    'Private\PSReadLine.ps1'
    'Public\Show-Whstr.ps1'
)) {
    . (Join-Path $PSScriptRoot $file)
}

Set-Alias -Name whstr -Value Show-Whstr
Export-ModuleMember -Function Show-Whstr -Alias whstr
