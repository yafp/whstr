param([string]$Target = (Join-Path $PSScriptRoot '..\src\WHSTR\WHSTR.psd1'))
$ErrorActionPreference = 'Stop'
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$targetPath = (Resolve-Path -LiteralPath $Target).ProviderPath
$moduleRoot = Split-Path $targetPath -Parent
foreach ($file in @(Get-ChildItem -LiteralPath $moduleRoot -Recurse -File |
        Where-Object Extension -in '.ps1', '.psm1', '.psd1')) {
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    Assert-True ($errors.Count -eq 0) "Parse failed: $($file.FullName)"
}
$null = Test-ModuleManifest -Path $targetPath
$beforeModules = @(Get-Module | Select-Object -ExpandProperty Name)
$beforeBindings = if (Get-Module PSReadLine) { @(Get-PSReadLineKeyHandler | Out-String) } else { @() }
$foreground = [Console]::ForegroundColor
$background = [Console]::BackgroundColor
$cursor = if (-not [Console]::IsOutputRedirected) { [Console]::CursorVisible }
$output = @(Import-Module $targetPath -Force)
$module = Get-Module WHSTR
Assert-True ($output.Count -eq 0) 'Import produced output.'
Assert-True (($module.ExportedCommands.Keys | Sort-Object) -join ',' -ceq 'Show-Whstr,whstr') 'Unexpected exports.'
Assert-True (-not (Get-Command Remove-HistoryCommand -ErrorAction SilentlyContinue)) 'Private command leaked.'
Assert-True ((@(Get-Module | Where-Object { $_.Name -ne 'WHSTR' -and $_.Name -notin $beforeModules })).Count -eq 0) 'Import loaded an unnecessary module.'
Assert-True ([Console]::ForegroundColor -eq $foreground -and [Console]::BackgroundColor -eq $background) 'Import changed console colors.'
if (-not [Console]::IsOutputRedirected) {
    Assert-True ([Console]::CursorVisible -eq $cursor) 'Import changed cursor visibility.'
}
Assert-True (-not ('Whstr.ConsoleInput' -as [type])) 'Import compiled native code.'
if (Get-Module PSReadLine) {
    Assert-True ((@(Get-PSReadLineKeyHandler | Out-String) -join '') -ceq ($beforeBindings -join '')) 'Import changed key bindings.'
}
Write-Output 'PASS manifest, parsing, exports, and side-effect-free import'

$testFolder = Join-Path ([IO.Path]::GetTempPath()) ('whstr-module-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testFolder
$createdFiles = [Collections.Generic.List[string]]::new()
try {
    $active = Join-Path $testFolder 'custom.txt'
    $other = Join-Path $testFolder 'Visual Studio Code Host_history.txt'
    $unrelated = Join-Path $testFolder 'notes.txt'
    $temporary = Join-Path $testFolder '.whstr-fixture.tmp'
    foreach ($path in $active, $other, $unrelated, $temporary) {
        [IO.File]::WriteAllText($path, "delete-me`r`nkeep-me`n")
        $createdFiles.Add($path)
    }
    [IO.File]::SetLastWriteTimeUtc($active, [datetime]'2020-01-01')
    [IO.File]::SetLastWriteTimeUtc($other, [datetime]'2020-01-02')
    $sources = @(& $module { param($path) Get-WhstrHistorySource -HistoryPath $path } $active)
    Assert-True ($sources.Count -eq 2 -and $sources[0].FullName -eq $active -and $sources[1].FullName -eq $other) 'Discovery did not restrict, deduplicate, or sort sources.'
    & $module { param($paths) Remove-HistoryCommand -Selected 'delete-me' -HistoryPaths $paths } @($sources.FullName)
    Assert-True ([IO.File]::ReadAllText($active) -ceq "keep-me`n" -and [IO.File]::ReadAllText($other) -ceq "keep-me`n") 'Deletion did not update the explicit sources.'
    Assert-True ([IO.File]::ReadAllText($unrelated) -ceq "delete-me`r`nkeep-me`n" -and
        [IO.File]::ReadAllText($temporary) -ceq "delete-me`r`nkeep-me`n") 'Deletion touched unrelated or temporary files.'
    Write-Output 'PASS discovery and deletion share an explicit source boundary'
    $missing = Join-Path $testFolder 'missing_history.txt'
    $missingResult = & $module {
        param($path)
        $warnings = @()
        $sources = @(Get-WhstrHistorySource -HistoryPath $path -WarningVariable warnings -WarningAction SilentlyContinue)
        [pscustomobject]@{ Sources = $sources; Warnings = @($warnings) }
    } $missing
    Assert-True ($missingResult.Sources.Count -eq 1 -and $missingResult.Sources[0].FullName -eq $other -and
        $missingResult.Warnings.Count -gt 0) 'Missing active history prevented other host discovery or hid the warning.'
    $emptyResult = & $module {
        param($path)
        $warnings = @()
        $sources = @(Get-WhstrHistorySource -HistoryPath $path -WarningVariable warnings -WarningAction SilentlyContinue)
        [pscustomobject]@{ Sources = $sources; Warnings = @($warnings) }
    } (Join-Path $testFolder 'missing\ConsoleHost_history.txt')
    Assert-True ($emptyResult.Sources.Count -eq 0 -and $emptyResult.Warnings.Count -gt 0) 'Missing history folder did not support favorites-only startup with a warning.'
    Write-Output 'PASS missing active history and missing folder recovery'

    $fixture = Join-Path $testFolder 'encoding_history.txt'
    $createdFiles.Add($fixture)
    $selected = "multi`nline"
    foreach ($encoding in @([Text.UTF8Encoding]::new($false), [Text.UTF8Encoding]::new($true), [Text.Encoding]::Unicode)) {
        $content = "before`r`nmulti```r`nline`n`r`nmulti```nline`r`nafter"
        $expected = "before`r`n`r`nafter"
        [IO.File]::WriteAllText($fixture, $content, $encoding)
        $acl = (Get-Acl -LiteralPath $fixture).Sddl
        & $module { param($path, $command) Remove-HistoryCommand -Selected $command -HistoryPaths @($path) } $fixture $selected
        $expectedBytes = [byte[]]@($encoding.GetPreamble() + $encoding.GetBytes($expected))
        Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($fixture)) -ceq
            [Convert]::ToBase64String($expectedBytes)) 'Multiline deletion changed unrelated bytes or encoding.'
        Assert-True ((Get-Acl -LiteralPath $fixture).Sddl -ceq $acl) 'Deletion changed the ACL.'
    }
    [IO.File]::WriteAllText($fixture, "keep`nunfinished" + '`')
    $original = [IO.File]::ReadAllBytes($fixture)
    $failed = $false
    try { & $module { param($path) Remove-HistoryCommand -Selected 'keep' -HistoryPaths @($path) } $fixture }
    catch { $failed = $_.Exception.Message -like '*incomplete multiline*' }
    Assert-True ($failed -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($fixture)) -ceq
        [Convert]::ToBase64String($original)) 'Incomplete history was not rejected without writing.'
    $failed = $false
    try { & $module { param($path) Get-WhstrHistory -HistoryPaths @($path) } $fixture }
    catch { $failed = $_.Exception.Message -like '*incomplete multiline*' }
    Assert-True $failed 'Loader accepted an incomplete record.'
    $partial = & $module {
        param($paths)
        Get-WhstrHistory -HistoryPaths $paths -AllowPartial
    } @($active, $fixture)
    Assert-True ($partial.Ranked.Count -eq 1 -and $partial.Ranked[0].Command -ceq 'keep-me' -and
        $partial.Warnings.Count -eq 1) 'Partial loading did not preserve healthy history and report the unreadable source.'
    [IO.File]::WriteAllText($active, "keep-me`ndelete-me`n")
    $failed = $false
    try {
        & $module { param($paths) Remove-HistoryCommand -Selected 'delete-me' -HistoryPaths $paths } @($active, $fixture)
    }
    catch {
        $failed = $_.Exception -is [IO.IOException] -and $_.Exception.Message -like '*after removing 1 occurrence*'
    }
    Assert-True ($failed -and [IO.File]::ReadAllText($active) -ceq "keep-me`n" -and
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($fixture)) -ceq [Convert]::ToBase64String($original)) 'Partial deletion did not report progress or preserve the malformed source.'
    Write-Output 'PASS shared multiline parser, encoding, ACL, and incomplete-record protection'
    [IO.File]::WriteAllText($fixture, 'valid')

    $cacheFile = Join-Path $testFolder 'cache_history.txt'
    $createdFiles.Add($cacheFile)
    [IO.File]::WriteAllText($cacheFile, 'cache-one')
    & $module {
        param($active, $cacheFile)
        function Assert-Cache([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
        $actualLoader = ${function:Get-WhstrHistory}
        $script:cacheReads = 0
        $script:changeDuringRead = $false
        function Get-WhstrHistory {
            param($HistoryPaths, [switch]$AllowPartial)
            $script:cacheReads++
            $result = & $actualLoader -HistoryPaths $HistoryPaths -AllowPartial:$AllowPartial
            if ($script:changeDuringRead) {
                [IO.File]::AppendAllText($cacheFile, "`nconcurrent-command")
                $script:changeDuringRead = $false
            }
            return $result
        }
        Clear-WhstrHistoryCache
        try {
            $sources = @([IO.FileInfo]::new($active), [IO.FileInfo]::new($cacheFile))
            $first = Get-WhstrCachedHistory -Sources $sources
            $second = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($script:cacheReads -eq 1 -and [object]::ReferenceEquals($first, $second)) 'Unchanged sources were reread or reranked.'

            [IO.File]::WriteAllText($cacheFile, 'cache-longer')
            $changed = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($script:cacheReads -eq 2 -and $changed.Raw.Command -contains 'cache-longer') 'Length change did not invalidate history.'
            $time = [IO.File]::GetLastWriteTimeUtc($cacheFile)
            [IO.File]::WriteAllText($cacheFile, 'cache-change')
            [IO.File]::SetLastWriteTimeUtc($cacheFile, $time.AddSeconds(2))
            $changed = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($script:cacheReads -eq 3 -and $changed.Raw.Command -contains 'cache-change') 'Same-length rewrite with a changed timestamp was not refreshed.'

            $reordered = Get-WhstrCachedHistory -Sources @($sources[1], $sources[0])
            Assert-Cache ($script:cacheReads -eq 4 -and $reordered.Ranked[0].Command -ceq 'keep-me') 'Source ordering did not invalidate recency ranking.'
            $removed = Get-WhstrCachedHistory -Sources @($sources[1])
            Assert-Cache ($script:cacheReads -eq 5 -and $removed.Raw.Count -eq 1) 'Removed source entries remained cached.'
            $added = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($script:cacheReads -eq 6 -and $added.Raw.Count -eq 2) 'An added source did not invalidate history.'

            [IO.File]::WriteAllText($cacheFile, "valid-prefix`nunfinished" + '`')
            $incomplete = Get-WhstrCachedHistory -Sources $sources -AllowPartial
            $again = Get-WhstrCachedHistory -Sources $sources -AllowPartial
            Assert-Cache ($script:cacheReads -eq 8 -and $incomplete.Warnings.Count -gt 0 -and
                $again.Raw.Count -eq 1 -and $null -eq $script:whstrHistoryCache) 'Incomplete reads were cached or contributed their valid prefix.'

            [IO.File]::WriteAllText($cacheFile, 'cache-repaired')
            $script:changeDuringRead = $true
            $unstable = Get-WhstrCachedHistory -Sources $sources -AllowPartial
            Assert-Cache ($unstable.Warnings.Count -gt 0 -and $null -eq $script:whstrHistoryCache) 'A source changed during loading was cached without warning.'
            $stable = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($stable.Raw.Command -contains 'concurrent-command' -and $null -ne $script:whstrHistoryCache) 'A repaired stable source did not become cacheable.'
            [IO.File]::Delete($cacheFile)
            $missing = Get-WhstrCachedHistory -Sources $sources -AllowPartial
            Assert-Cache ($missing.Warnings.Count -gt 0 -and $missing.Raw.Count -eq 1 -and
                $missing.Raw[0].Command -ceq 'keep-me' -and $null -eq $script:whstrHistoryCache) 'An inaccessible or disappeared source reused cached commands.'
            [IO.File]::WriteAllText($cacheFile, "cache-repaired`nconcurrent-command")
            $null = Get-WhstrCachedHistory -Sources $sources

            Remove-HistoryCommand -Selected 'cache-repaired' -HistoryPaths @($cacheFile)
            Assert-Cache ($null -eq $script:whstrHistoryCache) 'Deletion did not clear cached history.'
            $afterDelete = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($afterDelete.Raw.Command -notcontains 'cache-repaired') 'Deleted commands reappeared from cache.'
            $reads = $script:cacheReads
            $failed = $false
            try {
                Remove-HistoryCommand -Selected 'anything' -HistoryPaths @((Join-Path (Split-Path $cacheFile -Parent) 'missing.txt'))
            }
            catch [IO.IOException] { $failed = $true }
            Assert-Cache ($failed -and $null -eq $script:whstrHistoryCache) 'A failed deletion attempt retained cached history.'
            $null = Get-WhstrCachedHistory -Sources $sources
            Assert-Cache ($script:cacheReads -eq $reads + 1) 'Unchanged metadata incorrectly reused the cache after failed deletion.'
        }
        finally {
            Clear-WhstrHistoryCache
            Remove-Variable -Name cacheReads, changeDuringRead -Scope Script
        }
    } $active $cacheFile
    Write-Output 'PASS cache reuse, metadata/source changes, incomplete/unstable reads, and deletion invalidation'

    $profiled = & $module {
        param($path)
        $timings = $null
        $history = Get-WhstrHistory -HistoryPaths @($path) -Timings ([ref]$timings)
        [pscustomobject]@{ History = $history; Timings = $timings }
    } $cacheFile
    Assert-True (($profiled.History.Raw.Command -join ',') -ceq 'concurrent-command' -and
        ($profiled.Timings.PSObject.Properties.Name -join ',') -ceq 'ReadParseMs,RankingMs,SortMs' -and
        $profiled.Timings.ReadParseMs -ge 0 -and $profiled.Timings.RankingMs -ge 0 -and $profiled.Timings.SortMs -ge 0) 'Profiling changed history output or failed to report separate phases.'
    $null = & $module { param($path) Get-WhstrCachedHistory -Sources @([IO.FileInfo]::new($path)) } $cacheFile
    Assert-True ($null -ne $module.SessionState.PSVariable.GetValue('whstrHistoryCache')) 'Unload test did not populate the module cache.'
    Remove-Module WHSTR
    Assert-True ($null -eq $module.SessionState.PSVariable.GetValue('whstrHistoryCache')) 'Unloading the module retained cached commands.'
    Import-Module $targetPath -Force
    $module = Get-Module WHSTR
    Write-Output 'PASS separate phase timings and cache release on module unload'

    Import-Module PSReadLine
    class WhstrTestConsole {
        static [bool] $IsInputRedirected = $false
        static [bool] $IsOutputRedirected = $false
    }
    & $module {
        param($path)
        function Get-WhstrConsole { return [WhstrTestConsole] }
        function Get-PSReadLineOption { [pscustomobject]@{ HistorySavePath = $path } }
        function Invoke-WhstrConsole {
            param($History, $RawHistory, $HistoryPaths, $DisplayFolder, $FavoritesPath, $Warnings, $HistoryWritable)
            if ($script:missingTest) {
                if ($History.Count -ne 0 -or $HistoryPaths.Count -ne 0 -or $Warnings.Count -eq 0) {
                    throw 'Missing history did not reach the TUI with an explicit warning.'
                }
            }
            elseif ($History.Count -eq 0 -or $HistoryPaths.Count -eq 0) { throw 'Public command did not load history.' }
            if ($script:cancelTest) { return }
            return "Write-Output 'one'`nWrite-Output 'two'"
        }
        function Send-CommandToPrompt { param($Command) $script:handoffTest = $Command }
        $script:cancelTest = $false
        $script:handoffTest = $null
        $script:missingTest = $false
        try {
            $selection = @(Show-Whstr -PassThru)
            if ($selection.Count -ne 1 -or $selection[0] -cne "Write-Output 'one'`nWrite-Output 'two'" -or
                $null -ne $script:handoffTest) { throw 'Public PassThru contract failed.' }
            $output = @(Show-Whstr)
            if ($output.Count -ne 0 -or $script:handoffTest -cne $selection[0]) { throw 'Public prompt handoff contract failed.' }
            $script:cancelTest = $true
            $script:handoffTest = $null
            if (@(Show-Whstr).Count -ne 0 -or $null -ne $script:handoffTest) { throw 'Cancellation queued input.' }
            [WhstrTestConsole]::IsInputRedirected = $true
            $failed = $false
            try { Show-Whstr -PassThru }
            catch { $failed = $_.Exception.Message -like '*interactive console*' }
            if (-not $failed) { throw 'Redirected input was accepted.' }
            [WhstrTestConsole]::IsInputRedirected = $false
            $path = Join-Path (Split-Path $path -Parent) 'missing\ConsoleHost_history.txt'
            $script:missingTest = $true
            $script:cancelTest = $false
            if (@(Show-Whstr -PassThru).Count -ne 1) { throw 'Favorites-only startup was prevented.' }
        }
        finally {
            [WhstrTestConsole]::IsInputRedirected = $false
            Remove-Variable -Name cancelTest, handoffTest, missingTest -Scope Script
        }
    } $active
    Write-Output 'PASS public selection, prompt handoff, cancellation, repeated invocation, and console guard'
}
finally {
    foreach ($path in $createdFiles) {
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    Remove-Item -LiteralPath $testFolder
}
