[CmdletBinding()]
param(
    [string]$Target = (Join-Path $PSScriptRoot '..\src\WHSTR\WHSTR.psd1'),
    [ValidateRange(1, 20)][int]$Samples = 3,
    [ValidateRange(1, 1000000)][int[]]$Sizes = @(1000, 10000, 100000),
    [switch]$CompareLegacy,
    [ValidateSet('distinct', 'duplicate', 'multiline', 'mixed')][string]$Workload = 'distinct',
    [ValidateRange(1, 16)][int]$HostFiles = 1
)

$ErrorActionPreference = 'Stop'
$Target = (Resolve-Path -LiteralPath $Target).ProviderPath
function Get-MedianMilliseconds([double[]]$Values) {
    $times = @($Values | Sort-Object)
    $middle = [int][Math]::Floor($times.Count / 2)
    $median = if ($times.Count % 2) { $times[$middle] }
              else { ($times[$middle - 1] + $times[$middle]) / 2 }
    return [Math]::Round($median, 2)
}

function Measure-MedianMilliseconds([scriptblock]$Action) {
    $times = @(for ($sample = 0; $sample -lt $Samples; $sample++) {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $null = & $Action
        $timer.Stop()
        $timer.Elapsed.TotalMilliseconds
    })
    Get-MedianMilliseconds -Values $times
}

class WhstrBenchmarkConsole {
    static [bool] $IsInputRedirected = $false
    static [bool] $IsOutputRedirected = $false
    static [ConsoleColor] $ForegroundColor = [ConsoleColor]::White
    static [ConsoleColor] $BackgroundColor = [ConsoleColor]::Black
    static [bool] $CursorVisible = $true
    static [int] $WindowWidth = 80
    static [int] $WindowHeight = 25
    static [int] $WindowTop = 0
    static [void] Clear() {}
    static [void] SetCursorPosition([int]$x, [int]$y) {}
    static [void] Write([object]$value) {}
    static [ConsoleKeyInfo] ReadKey([bool]$intercept) {
        return [ConsoleKeyInfo]::new([char]0, [ConsoleKey]::Escape, $false, $false, $false)
    }
}

Import-Module $Target -Force
$importMs = Measure-MedianMilliseconds { Import-Module $Target -Force }
$module = Get-Module WHSTR
Import-Module PSReadLine
$folder = Join-Path ([IO.Path]::GetTempPath()) ('whstr-benchmark-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $folder
$fixture = Join-Path $folder 'ConsoleHost_history.txt'
$originalLocalAppData = $env:LOCALAPPDATA
$env:LOCALAPPDATA = $folder
try {
    foreach ($size in $Sizes) {
        $commands = [Collections.Generic.List[string]]::new()
        $logicalCount = 0
        for ($i = 0; $i -lt $size; $i++) {
            $logicalCount++
            if ($i % 5 -eq 0) {
                $unique = if ($Workload -eq 'duplicate') { $i % 20 } elseif ($Workload -eq 'mixed') { $i % 100 } else { $i }
                $commands.Add("Get-Item -LiteralPath 'C:\synthetic\item-$unique'")
            }
            elseif ($Workload -in @('multiline', 'mixed') -and $i % 20 -eq 1) {
                $commands.Add("Write-Output 'synthetic first " + ($i % 40).ToString() + "'``")
                $commands.Add("Write-Output 'synthetic second " + ($i % 40).ToString() + "'")
            }
            else {
                $unique = if ($Workload -eq 'duplicate') { $i % 40 } elseif ($Workload -eq 'mixed') { $i % 200 } else { $i }
                $commands.Add("Write-Output 'synthetic record $unique'")
            }
        }
        [IO.File]::WriteAllLines($fixture, [string[]]$commands, [Text.UTF8Encoding]::new($false))
        for ($hostIndex = 2; $hostIndex -le $HostFiles; $hostIndex++) {
            $hostPath = Join-Path $folder ("Host$hostIndex`_history.txt")
            $hostCommands = @(
                "Get-Item -LiteralPath 'C:\synthetic\host-$hostIndex-item'"
                "Write-Output 'synthetic host $hostIndex'"
                "Get-Location"
            )
            [IO.File]::WriteAllLines($hostPath, [string[]]$hostCommands, [Text.UTF8Encoding]::new($false))
        }
        & $module {
            param($path, $size, $samples, $importMs, $measure, $median, $compareLegacy, $workload, $hostFiles)
            Set-Item -Path Function:\Measure-MedianMilliseconds -Value $measure
            Set-Item -Path Function:\Get-MedianMilliseconds -Value $median
            function Get-WhstrConsole { return [WhstrBenchmarkConsole] }
            function Test-WhstrKeyAvailable { return $true }
            function Enable-WhstrVirtualTerminal { return 0 }
            function Get-PSReadLineOption { [pscustomobject]@{ HistorySavePath = $path } }
            $sources = @(Get-WhstrHistorySource -HistoryPath $path)
            $paths = @($sources.FullName)
            $loaded = Get-WhstrHistory -HistoryPaths $paths
            $items = @($loaded.Ranked)
            $search = 'get*item*synthetic'
            $parts = $search.Split('*')
            $expected = @(foreach ($item in $items) {
                if ($item.Command.StartsWith('Get-Item ', [StringComparison]::Ordinal)) { $item }
            })
            $optimized = Get-WhstrSearchResults -History $items -Search $search
            if (($expected.Command -join "`n") -cne ($optimized.Command -join "`n")) {
                throw 'Synthetic benchmark result validation failed.'
            }
            $phases = [Collections.Generic.List[object]]::new()
            $loadMs = Measure-MedianMilliseconds {
                $sources = @(Get-WhstrHistorySource -HistoryPath $path)
                $profile = $null
                $null = Get-WhstrHistory -HistoryPaths @($sources.FullName) -Timings ([ref]$profile)
                $phases.Add($profile)
            }
            $frameMs = Measure-MedianMilliseconds {
                Invoke-WhstrConsole -History $loaded.Ranked -RawHistory $loaded.Raw -HistoryPaths $paths `
                    -DisplayFolder 'synthetic' -FavoritesPath (Join-Path (Split-Path $path -Parent) 'favorites.json')
            }
            $startupMs = Measure-MedianMilliseconds {
                Clear-WhstrHistoryCache
                Show-Whstr -PassThru
            }
            $cachedStartupMs = Measure-MedianMilliseconds { Show-Whstr -PassThru }
            $cachedLoadMs = Measure-MedianMilliseconds {
                $sources = @(Get-WhstrHistorySource -HistoryPath $path)
                Get-WhstrCachedHistory -Sources $sources
            }
            $literalMs = Measure-MedianMilliseconds {
                Get-WhstrSearchResults -History $items -Search 'synthetic'
            }
            $batchMs = Measure-MedianMilliseconds {
                Get-WhstrSearchResults -History $items -Search $search
            }
            $withRangesMs = $null
            $matchOnlyMs = $null
            if ($compareLegacy) {
                $baseline = @($items | Where-Object { (Find-SearchMatch -Text $_.Display -Search $search).Success })
                if (($baseline.Command -join "`n") -cne ($optimized.Command -join "`n")) {
                    throw 'Legacy filtering differs from batch filtering.'
                }
                $withRangesMs = Measure-MedianMilliseconds {
                    @($items | Where-Object { (Find-SearchMatch -Text $_.Display -Search $search).Success })
                }
                $matchOnlyMs = Measure-MedianMilliseconds {
                    @($items | Where-Object { Find-SearchMatch -Text $_.Display -Search $search -MatchOnly -Parts $parts })
                }
            }
            [pscustomobject]@{
                PowerShell = $PSVersionTable.PSVersion.ToString()
                Records = $size
                Samples = $samples
                Workload = $workload
                HostFiles = $hostFiles
                ImportMs = $importMs
                LoadRankMs = $loadMs
                ReadParseMs = Get-MedianMilliseconds -Values @($phases.ReadParseMs)
                RankingMs = Get-MedianMilliseconds -Values @($phases.RankingMs)
                SortMs = Get-MedianMilliseconds -Values @($phases.SortMs)
                SimulatedFirstFrameMs = $frameMs
                SimulatedStartupMs = $startupMs
                CachedStartupMs = $cachedStartupMs
                CachedLoadMs = $cachedLoadMs
                LiteralFilterMs = $literalMs
                WildcardWithRangesMs = $withRangesMs
                WildcardMatchOnlyMs = $matchOnlyMs
                BatchWildcardFilterMs = $batchMs
                WildcardHits = $optimized.Count
            }
        } $fixture $size $Samples $importMs ${function:Measure-MedianMilliseconds} ${function:Get-MedianMilliseconds} $CompareLegacy $Workload $HostFiles
    }
}
finally {
    $env:LOCALAPPDATA = $originalLocalAppData
    & $module { Clear-WhstrHistoryCache }
    if ([IO.File]::Exists($fixture)) { [IO.File]::Delete($fixture) }
    foreach ($extraHost in @(Get-ChildItem -LiteralPath $folder -Filter '*_history.txt' -File -ErrorAction SilentlyContinue)) {
        [IO.File]::Delete($extraHost.FullName)
    }
    $favoritesFixture = Join-Path $folder 'favorites.json'
    if ([IO.File]::Exists($favoritesFixture)) { [IO.File]::Delete($favoritesFixture) }
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder, $false) }
}
