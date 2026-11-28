param([switch]$PassThru)

Import-Module (Join-Path $PSScriptRoot 'WHSTR\WHSTR.psd1') -Force -ErrorAction Stop
Show-Whstr -PassThru:$PassThru
