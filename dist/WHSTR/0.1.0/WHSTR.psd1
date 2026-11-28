@{
    RootModule = 'WHSTR.psm1'
    ModuleVersion = '0.1.0'
    GUID = '58a8ba31-11df-4b80-bb47-caa4e7a9c268'
    Author = 'Florian Poeck'
    Copyright = '(c) 2026 Florian Poeck. All rights reserved.'
    Description = 'A keyboard-driven, Windows-native PowerShell history search and favorites interface.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('Show-Whstr')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('whstr')
    PrivateData = @{
        PSData = @{
            Tags = @('Windows', 'PowerShell', 'PSReadLine', 'History', 'TUI')
            # Supply public ProjectUri and LicenseUri before publication.
            ReleaseNotes = 'Initial module packaging. Preserves the standalone interface and safe prompt insertion.'
        }
    }
}
