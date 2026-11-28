# AGENTS.md

## Project Overview

This project is a Windows-focused command history TUI inspired by HSTR and is called WHSTR.
Its purpose is to make PowerShell command history easier and faster to:

- View
- Search
- Filter
- Navigate
- Reuse
- Edit
- Copy
- Favorite
- Delete
- Organize

The application should provide a fast, keyboard-driven experience similar to HSTR while integrating naturally with PowerShell and Windows.
The project is inspired by HSTR but is not required to reproduce HSTR exactly.

Windows-native and PowerShell-specific improvements are encouraged where they provide clear value without making the application unnecessarily complex.


## Core Principles

### 1. Keyboard First
- The application is a terminal application.
- All important functionality must be usable without a mouse.

Prefer:
- Arrow keys
- Enter
- Escape
- Tab
- Ctrl-based shortcuts
- Function keys where appropriate

Mouse support may be added, but must never be required.

### 2. Fast Startup
- Command history tools are used frequently and for short periods.
- Startup should therefore feel immediate.

Avoid:
- Expensive initialization
- Unnecessary module loading
- Network calls during startup
- Reprocessing unchanged history files
- Loading unnecessary UI components

### 3. Local First
Command history may contain:
- Usernames
- Hostnames
- Internal URLs
- File paths
- API endpoints
- Tokens
- Passwords
- Administrative commands
- Other sensitive information

History data must remain local unless a feature explicitly requires otherwise.

Do not introduce:
- Cloud synchronization
- Telemetry
- Analytics
- External API calls
- AI services
without making their behavior explicit and optional.

### 4. Safe by Default
- Viewing or searching history must never execute commands.
- Execution must always require an explicit user action.
- Potentially destructive operations such as deleting history entries must be intentional and predictable.

### 5. Preserve User Data
- History files are user data.
- Never corrupt, unexpectedly truncate, reorder, or silently overwrite a history file.

When modifying a history file:
1. Read the current state.
2. Validate the requested change.
3. Preserve unrelated entries.
4. Write changes safely.
5. Handle concurrent modifications where practical.

### 6. Stay Focused
This project is a command history tool.

Do not turn it into:
- A terminal emulator
- A shell
- An IDE
- A PowerShell replacement
- A general-purpose file manager
- A command execution framework

New functionality should directly improve command discovery, reuse, organization, or history management.

### 7. User Interface

Row1: 				Input-line		black background - white text
					this is where we show the SCRIPTNAME (darkblue), view (blue), Search (cyan), and magenta search input

Row2: 				Info-line		black background - white text
					This is where we give tips and tricks or show CONFIRM dialogs (Y/N)
					The line starts with one blank

Row3: 				Status-line		black background - white text
					This is where we show the amount of search hits
					The source path and hit count are dark blue, without bold

Row4:				A thin magenta line separates the status from the search hits

Row5 and following	History records	black background - white text
					The entered search text and matched substrings in commands should be displayed in magenta
					The selected record uses a dark blue background and bold white text, with matches in magenta

### 8. Colors
- Black = for general background
- white = default font
- magenta = for highlights
- darkblue = for shortcuts / other focus points
- yellow = for special cases

### 9. Primary Data Sources
The primary source of history on Windows is PowerShell PSReadLine history.

Typical history files include:

```text
%APPDATA%\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt
```

and host-specific history files such as:

```text
Visual Studio Code Host_history.txt
```

Do not assume that:
- %APPDATA% resolves to a fixed path
- the username is known
- only one history file exists
- ConsoleHost is the only PowerShell host
- the history file is always available
- every history entry is a single physical line

Discover applicable history sources dynamically where possible.


## Ignore-List
We do not use
* Python

therefor do not consider using those tools
