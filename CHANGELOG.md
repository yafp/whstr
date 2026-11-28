# CHANGELOG

## ABOUT
This is the changelog for WHSTR - a powershell based helper tool which provides some basic search / filter functions for your powershell history.

## VERSION HISTORY
### 0.1.0 - (2026xxyy)
This is the first release of WHSTR - it features the following functions:
- Search with wildcard
- 3 view modes (History, ranked, favorites)
- Support for case-sensitive search
- Deleting commands from history
- Adding commands to favorite list
- Editing favorites

- Package WHSTR as a PowerShell module exporting `Show-Whstr` and the `whstr` alias.
- Preserve prompt insertion, `-PassThru`, shortcuts, ranking, and local favorites.
- Keep `src\whstr.ps1` as a compatibility launcher.
- Separate history, favorites, console, and PSReadLine responsibilities.
- Restrict history discovery and deletion to the same explicit source list.
- Share multiline parsing while preserving safe history rewrites.
- Replace source-extraction tests with direct private-function tests and a simulated console boundary.
- Add manifest, import, public command, and storage-boundary tests.
- Add MIT licensing and allowlisted local package staging; publication awaits public project and license URLs.

- Prefix result rows with a display-only space without changing selected commands.
- Improve clipping, alignment, search input, and favorite editing for common
  Unicode characters and emoji; actual terminal rendering can vary.
- Defer selected-row bold setup until selection and avoid compiling it with
  `Add-Type`.
- Show selected commands in bold white on DarkBlue when supported, retaining
  Magenta search highlights.
- Redraw automatically on terminal resize, use the full width, and keep the
  current state while the terminal is temporarily too small.
- Add one leading space to the info line.
- Separate the status line and results with a thin Magenta line.
- Add a cyan Search header and render the status line with white labels and
  DarkBlue values on black, without bold.
- Display entered search text and matched command substrings in Magenta.
- Align Ranked, History, and Favorites line-2 hints; Favorites adds only the
  dedicated favorite-edit hint.
- Add representative duplicate, multiline, mixed, and multi-host benchmark workloads.
- Reuse parsed commands from unchanged history sources during full-load refreshes.
- Narrow literal, non-wildcard queries from the prior result set when appending
  characters within the same view, case mode, and source-data revision.
- Batch info-line writes and color changes into contiguous segments, preserving
  clipping, highlights, and padding.
- Profile history read/parse, ranking, and sorting separately in benchmarks.
- Cache the last complete history load in module memory across unchanged-source
  launches; validate ordered paths, lengths, and UTC modification times.
- Reject incomplete/unstable reads from the cache, invalidate before all deletion
  attempts, and release cache references on module unload or force reimport.
- Measure cold and cached startup separately without writing a history cache file.
- Stream logical commands during history loading and sanitize displays only
  once per distinct command, preserving parsing, ranking, and source-error behavior.
- Batch literal/wildcard filtering without per-candidate pipelines or function calls.
- Cache current results during navigation, feedback, and resize; invalidate after
  query/case/view changes and source mutations.
- Add PageUp/PageDown and Home/End result navigation with viewport-aware clamping.
- Extend benchmarks with batch filtering and optional `-CompareLegacy` timings.
- Filter wildcard candidates without allocating highlight ranges; split terms
  once per filtering pass.
- Repaint searches, view switches, feedback, and favorite editor lines without
  clearing the console on each key; erase stale rows explicitly.
- Continue browsing after storage-operation errors with visible feedback and
  refreshed state after partial history deletion.
- Allow missing-history and favorites-only startup with explicit warnings.
- Preserve invalid favorites and disable writes until repaired and reopened.
- Disable history deletion when loading or recovery is incomplete.
- Add synthetic startup/filtering benchmarks for 1k, 10k, and 100k records.