function Send-CommandToPrompt {
    param([string]$Command)

    # Insert must run inside PSReadLine, after the next editable prompt is active.
    if (-not ('Whstr.ConsoleInput' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace Whstr {
    public static class ConsoleInput {
        [StructLayout(LayoutKind.Explicit, Size = 20)]
        private struct InputRecord {
            [FieldOffset(0)] public ushort EventType;
            [FieldOffset(4)] public int KeyDown;
            [FieldOffset(8)] public ushort RepeatCount;
            [FieldOffset(10)] public ushort VirtualKey;
            [FieldOffset(16)] public uint ControlKeyState;
        }
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GetStdHandle(int handle);
        [DllImport("kernel32.dll", EntryPoint = "WriteConsoleInputW", SetLastError = true)]
        private static extern bool WriteConsoleInput(
            IntPtr handle, InputRecord[] records, uint length, out uint written);
        public static void QueueKey(ushort virtualKey) {
            var down = new InputRecord {
                EventType = 1, KeyDown = 1, RepeatCount = 1,
                VirtualKey = virtualKey, ControlKeyState = 26
            };
            var up = down;
            up.KeyDown = 0;
            uint written;
            if (!WriteConsoleInput(GetStdHandle(-10), new[] { down, up }, 2, out written))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (written != 2)
                throw new InvalidOperationException("Unable to queue the WHSTR prompt handoff.");
        }
    }
}
'@ -ErrorAction Stop
    }

    $chord = $null
    foreach ($number in 24..13) {
        $candidate = "Ctrl+Alt+Shift+F$number"
        if (-not (Get-PSReadLineKeyHandler -Chord $candidate -ErrorAction Stop)) {
            $chord = $candidate
            break
        }
    }
    if ($null -eq $chord) {
        throw 'No unused PSReadLine shortcut is available for the WHSTR prompt handoff. Use -PassThru from a PSReadLine key handler.'
    }
    $handler = {
        Remove-PSReadLineKeyHandler -Chord $chord -ErrorAction Stop
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert($Command)
    }.GetNewClosure()
    Set-PSReadLineKeyHandler -Chord $chord -ScriptBlock $handler -ErrorAction Stop
    try {
        [Whstr.ConsoleInput]::QueueKey([ushort](111 + $number))
    }
    catch {
        Remove-PSReadLineKeyHandler -Chord $chord -ErrorAction Stop
        throw
    }
}
