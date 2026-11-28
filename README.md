# WHSTR

## ABOUT
whstr is a rather basic search-interface for your powershell history.
The code is located at: https://github.com/yafp/whstr
Insprired by: https://github.com/dvorka/hstr

## FEATURES
- Search the active PSReadLine history file and host `*_history.txt` files in its folder, ignoring case by default. Ctrl+T toggles case sensitivity; a yellow label marks case-sensitive mode. Use `*` to match any text between search terms (for example, `get*item`).
- Start in the Ranked view: distinct commands ranked by frequency and recency; more recent occurrences contribute more to the score. Ctrl+M cycles through Ranked, History, and Favorites, retaining the search. History keeps the most recent occurrence of each command in source-file order (files are read by modification time, then path), with the same basic-command exclusions as Ranked. The current view appears beside WHSTR.
- A cyan Search block precedes the search input. The status line uses white labels and DarkBlue values on black. A thin Magenta line separates the status from the results.
- Result rows have a leading display-only space; selected commands retain their original text.
- The selected result uses bold white text on DarkBlue, with matching search text in Magenta. Bold appearance depends on the terminal and font; if virtual-terminal output cannot be enabled, WHSTR reports this and uses the same colors without bold.
- Ctrl+Y adds the selected command to Favorites from Ranked or History and shows confirmation in the header. Favorites persist in `%LOCALAPPDATA%\WHSTR\favorites.json`, including multiline commands. In Favorites, Ctrl+U edits the selected entry inline: Enter saves, Escape cancels, and Ctrl+J inserts a newline (shown as `\n`). Del and confirmation remove the favorite without deleting history.
- Select a command to place it at the prompt for editing, without executing it.
- Delete all copies of a selected entry from the history files (Del + confirm).
- Ignores some basic commands like "cd" or "dir"

## DEPENDENCIES
- Windows PowerShell 5.1 or PowerShell 7 on Windows.
- PSReadLine 2.0.0 or newer, loaded in the interactive session. It is a runtime
  dependency, not an import-time manifest dependency: importing WHSTR must not
  initialize PSReadLine or read history.
- An interactive console with input and output attached. ISE and redirected
  input/output are not supported.

## INSTALLATION

Until the first Gallery release, import the module from this checkout:

```powershell
Import-Module '.\src\WHSTR\WHSTR.psd1'
Show-Whstr
```

Once published, install for the current user:

```powershell
Install-Module WHSTR -Scope CurrentUser
Import-Module WHSTR
Show-Whstr
```

`whstr` is an alias for `Show-Whstr`. Importing the module only defines commands;
it does not read history, compile native code, change the console, or register
shortcuts. Commands and favorites remain local; WHSTR makes no network calls.

## SETUP
Import WHSTR in your PowerShell profile and add a key binding:

```powershell
Import-Module WHSTR
Set-PSReadLineKeyHandler -Chord Ctrl+r -ScriptBlock {
    $command = Show-Whstr -PassThru
    if ($null -ne $command) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert($command)
    }
}
```

Press Ctrl+R to open WHSTR. Enter inserts the selected command into the existing edit buffer; review or edit it and press Enter again to execute. Escape clears a search and deselects the result, or deselects a command if there is no search. With neither a search nor a selection, Escape closes WHSTR.

You can also run `Show-Whstr` directly in an interactive Windows PowerShell
console. After selection, WHSTR closes and places the command at the next
editable prompt, without executing it or changing the clipboard. This uses a
temporary, unused PSReadLine shortcut which removes itself after insertion.
Use `-PassThru` to return one selected command string instead; cancellation
produces no output. `Get-Help Show-Whstr -Full` describes the public command.

Existing path-based profile bindings still work through `src\whstr.ps1`, now
a compatibility launcher for the module. The launcher is not part of the Gallery
package.

## ARCHITECTURE

```text
src\
  whstr.ps1                 Compatibility launcher
  WHSTR\
    WHSTR.psd1              Version and Gallery metadata
    WHSTR.psm1              Definition-only module loader
    Public\
      Show-Whstr.ps1        Public orchestration and validation
    Private\
      History.ps1          Source discovery, parsing, ranking, safe deletion
      Favorites.ps1        Local JSON storage and atomic updates
      Console.ps1          Rendering, keyboard input, invocation-local state
      PSReadLine.ps1       Lazy Windows-native prompt handoff
tests\                      Regression and package-boundary tests
build\Stage-Package.ps1      Allowlisted local package staging
```

History sources are the active PSReadLine `HistorySavePath` plus
`*_history.txt` files in its directory, ordered by modification time and path.
The active file can have a custom name. Deletion uses that same discovered
source list, never arbitrary files or temporary files in the directory.
Loading and deletion share multiline parsing; deletion preserves unrelated
bytes, newline styles, encoding, and ACLs with per-file locking and atomic
replacement. Across files, deletion is not a transaction: an error reports how
many occurrences were already removed. Other live PSReadLine sessions can still
retain commands in memory.

Favorites remain in `%LOCALAPPDATA%\WHSTR\favorites.json`, outside the module
installation. Updating or uninstalling WHSTR does not relocate or delete them.

## RESPONSIVENESS AND RECOVERY

- Literal and wildcard filtering run in one batch loop, without a pipeline or
  PowerShell function call for each candidate. Wildcard terms are split once per
  filtering pass. Highlight ranges are calculated only when rendering visible
  rows; matching order and case sensitivity are unchanged.
- The current filtered results are reused during navigation, feedback, and
  resizing. Query/case/view changes and mutations of the displayed history or
  favorites invalidate them. This filtered-result cache lasts only for the open
  TUI session.
- A separate module-local history cache reuses the last complete load across
  launches in the same PowerShell process. Sources are rediscovered every launch;
  their ordered full paths, lengths, and UTC modification times must match.
  Source changes trigger a fresh load. Incomplete, inaccessible, or concurrently
  changing reads are not cached; history changes during loading show a warning.
  Every deletion attempt clears the cache before touching files, including failed
  attempts and partial deletions.
- Cached commands remain in process memory until replaced, the module is unloaded
  or force-reimported, or PowerShell exits. No cache file is written. Unloading
  drops the module's cache references; this is not secure memory erasure.
  Metadata validation cannot detect an external same-size rewrite that deliberately
  preserves the modification time. Use `Import-Module WHSTR -Force` (or the local
  manifest path) to force a reload in that case.
- History loading streams logical command strings without materializing raw
  record objects or the entire file text. Display text is sanitized once per
  distinct command. Each source is committed only after a complete successful
  read, preserving whole-source exclusion on malformed or interrupted reads.
- Home/End select the first/last result. PageUp/PageDown move by the number of
  visible history rows, clamping at either end. With no selection, PageUp selects
  the first result and PageDown selects the bottom of the first page. These keys
  do nothing when there are no results; favorite-editor Home/End still move the
  text cursor.
- Search, view changes, and feedback repaint the viewport without clearing the
  console. Empty rows are explicitly erased. Arrow navigation still updates only
  affected rows. Full clears remain at startup, resize, editor transitions, and
  exit; the previous terminal screen is not restored.
- Resizing redraws the layout automatically across the terminal width. If the
  terminal becomes too small, enlarge it to resume or press Escape to exit.
- Layout and favorite editing account for common wide characters, combining
  marks, and emoji sequences. Cell widths and grapheme handling are approximate:
  unusual sequences and terminal or font differences can still affect alignment.
- Bold terminal setup is deferred until a result is selected.
- Favorite editing repaints padded editor lines rather than clearing on every key.
- Info-line text is written in contiguous color segments rather than character
  by character, preserving clipping, highlights, and padding with fewer console
  writes and color changes.
- Missing active history files do not prevent browsing other host histories.
  A missing history folder or unavailable path allows favorites-only browsing.
- Unreadable or incomplete history sources are reported while healthy sources
  remain browsable. Deletion is disabled when history loading is incomplete.
- Invalid or unreadable favorites show a warning and disable favorite writes
  without replacing the file. History browsing and command reuse remain available.
  Repair the file and reopen WHSTR to enable Favorites again.
- Storage-operation failures are displayed in the info line instead of closing
  the TUI. Failed favorite updates reread the stored state. Failed history
  deletions reload both history views, reflecting any earlier files already
  changed. If that reload is incomplete, further deletion is disabled.
- Long notices are clipped from the left with `~` so the error reason remains
  visible. Fatal console/platform errors still terminate with cleanup.

## VALIDATION AND RELEASE

No additional test framework is required. Run these in clean processes:

```powershell
powershell.exe -NoProfile -File .\tests\tests.ps1
powershell.exe -NoProfile -File .\tests\module.tests.ps1
pwsh.exe -NoProfile -File .\tests\tests.ps1
pwsh.exe -NoProfile -File .\tests\module.tests.ps1
```

The UI tests use a simulated console through a small private boundary, not
source extraction or text replacement. Storage tests use temporary fixtures,
not your real history or favorites.

### Synthetic performance measurements

```powershell
.\tests\benchmark.ps1 | Format-Table -AutoSize
# Or export structured results:
.\tests\benchmark.ps1 | Export-Csv .\benchmark.csv -NoTypeInformation
```

The benchmark uses 1k, 10k, and 100k generated, distinct commands and reports
median timings over three samples. `-Sizes` and `-Samples` allow smaller runs.
Use `-Workload duplicate`, `-Workload multiline`, or `-Workload mixed` for
representative duplicate-heavy, continuation-line, and combined histories.
`-HostFiles 3` adds synthetic host history sources. The benchmark retains
`distinct` as the worst-case distinct-command baseline.
It validates wildcard hit counts and exact agreement with the synthetic expected
commands before timing them. Add `-CompareLegacy` to validate and time the older
per-candidate highlight and match-only paths alongside the current batch filter.
Legacy timing columns are empty unless this switch is supplied.

Results cover warm module import, history discovery/loading/ranking, a simulated
first frame, actual `Show-Whstr -PassThru` startup with a simulated console,
batch literal filtering, and batch wildcard filtering. Optional legacy timings
measure wildcard filtering with/without highlight allocations.
`ReadParseMs` covers reading, decoding, multiline parsing, and exclusions;
`RankingMs` covers deduplication, display sanitization, and frequency/recency
scoring; `SortMs` covers ranked sorting. These phases are instrumented only when
requested by the benchmark, not during ordinary WHSTR use.
`SimulatedStartupMs` clears the history cache before each sample;
`CachedStartupMs` reuses it. `CachedLoadMs` measures source discovery and validated
cache lookup without rendering. Phase medians need not sum exactly to the total,
which also includes discovery and wrapper overhead.
PSReadLine is loaded before startup measurements. Terminal I/O, cold process
startup, profile loading, and native prompt handoff are not measured.
`SimulatedStartupMs` starts with WHSTR already imported; module import is measured
separately. Filesystem
cache and other activity affect results; compare measurements on the same
machine/runtime rather than treating them as universal latency guarantees.

Only synthetic temporary files are used. The benchmark temporarily redirects
its process's `LOCALAPPDATA` and restores it on completion; it does not access
your history or favorites. Its synthetic history cache is cleared on completion.

Baseline measurements before streamed loading and batch filtering, on
2026-11-21, PowerShell 7.6.10, three samples (milliseconds):

| Records | Simulated startup | Literal filter | Wildcard with ranges | Wildcard match-only |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 385.65 | 23.24 | 180.73 | 99.56 |
| 10,000 | 2,666.82 | 199.27 | 1,460.65 | 586.83 |
| 100,000 | 42,921.56 | 3,855.97 | 35,080.05 | 10,723.30 |

After streamed loading, batch filtering, and reader-loop tuning, a focused
100k-record run on the same runtime measured the following (milliseconds,
one sample rather than a three-sample median):

| Records | Load/rank | Simulated startup | Batch literal filter | Batch wildcard filter |
| ---: | ---: | ---: | ---: | ---: |
| 100,000 | 13,691.44 | 15,443.81 | 1,607.95 | 934.46 |

Large distinct histories still have noticeable startup cost; these measurements
are not a guarantee of interactive latency. Navigation now avoids filtering
entirely while the query and displayed data are unchanged.

These baseline timings are retained for comparison; they do not describe the
current batch filter or module-local history cache.
A full 100k benchmark can take several minutes, especially with `-CompareLegacy`;
use `-Sizes 1000,10000` for a shorter comparison.

With phase profiling and history caching enabled, another 100k-record run on
PowerShell 7.6.10 measured the following (milliseconds, one sample):

| Read/parse | Ranking | Sorting | Cold simulated startup | Cached simulated startup | Cached discovery/load |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 3,947.97 | 9,427.22 | 907.77 | 15,612.90 | 12.22 | 3.67 |

Ranking, not sorting, was the largest cold-load cost in this run. Repeated opens
of unchanged history avoid all three phases; changed history still needs a full
load. Cached timings exclude real terminal I/O and remain environment-dependent.

### Package preparation

Stage a local installable module folder:

```powershell
.\build\Stage-Package.ps1
# Output: dist\WHSTR\0.1.0
```

Only the manifest, loader, public/private implementation, README, and MIT license
are included. Tests, development instructions, and the launcher are excluded.
Staging refuses to overwrite an existing version folder; use another
`-OutputPath` when rebuilding. To verify a staged package, pass its manifest
to both test scripts using `-Target`, and test name-based import in a clean
process with `dist` temporarily added to that process's `PSModulePath`.

Before publication:

1. Supply public HTTPS `ProjectUri` and `LicenseUri` in `src\WHSTR\WHSTR.psd1`.
   The license is MIT; the author is Florian Poeck.
2. Recheck Gallery name availability. The WHSTR package page returned 404 during
   preparation on 2026-11-21; this does not reserve the name.
3. Update the manifest version/release notes and `CHANGELOG.md`; keep the GUID.
4. Run the tests on both supported runtimes, plus a manual Ctrl+R/direct-launch
   smoke test in Windows Terminal and the VS Code terminal. Automated tests do
   not verify real Windows input queuing.
5. Stage using `-ForPublication`; this blocks missing project/license URLs.
6. Review the staged files, then explicitly publish with `Publish-Module -Path`
   and a Gallery API key supplied securely outside source control.

The build script never publishes, changes repository trust, or installs globally.

## IDEAS
### Search & filtering
-regular expression search for mode advanced matching
- case insensitive by default
- Case-sensitive search can be enabled on demand
- Fuzzy-style interactive filtering - makes it unnecessary to rememver the examt commands- 
- REsults update dynnamically while entering the search expression

### Intelligen command ranking
- Ranks history commands according to relevance - instead of simply displaying  them chronologically
- Takes command usage frequence into account
- takes recency into account
- Frequently / recently used commands therefor move toward the top
- Reduces duplicate/noisy history compared with simply reading the raw history file

### History browsing
- Browse the complete command history interactively
- Navigates entries using the keyboard/arrwo keys
- Provides a ranked history view
- Provides a deduplicated history view for traditional chronological history
- Provides a separate favorites view
- Switch between the different views without leaving WHSTR

### Reuse commands
- Select a previous command from search results
- Optionally execute the selected command
- Return a selected command to the shell prompt instead of immediately executing it
- Edit the command before execution
- Particulary useful for long commands where only a hostname, filename, parameter, etc needs changing

### Favorites / bookmarks
- Mark commands as favorites
- Maintain a persistent collection of frequently used commands
- Browse favorites seprately from normal history
- Quickly retrieve commands that may not have been used recently
- Remove commands from favorites again
- USeful as a lightweight replacement for remembering compley commands or creating aliases for everything

### History management
- Delete individual commands from history directly from the ZUI
- Remove outdated / unwanted commands
- Remove accidently stored sensitive commands
- Curate the shell history instead of treating the history file as read-only
- Manag favorites sepratly from ordinary history

### Keyboard driven TUI
- DEsigned to operate entierly from the keyboard
- CTRL + M 		switches views
- CTRL + Y		adds a commands to favorites
- CTRL + T 		toggles case sensitivity
- CTRL + U		edits a selected favorite
- Delete		DEletes a command from history


