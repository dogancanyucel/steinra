# What a screen reader gets from a program's windows - the rows native UI Automation (the API Narrator uses) reads from
# each of them (T51). .NET Framework's System.Windows.Automation is not that API: its own old proxies showed the Win32
# list as an empty Pane while MSAA read its 45 rows, so this script talks to native UIA through an interop assembly that
# TlbImp makes from UIAutomationCore.dll's type library (once, into the repository's build\). Every top-level window of
# the process is read: Steinra has three (strip, preview, main window) with one title, and reading only the first one
# found showed the strip's "lists: 0" while the main window's list was there (2026-11-22). Buttons are listed by name;
# -Select selects the list row with that name (UIA's SelectionItem pattern); -Invoke then presses the first button whose
# name contains the text, through UIA's Invoke pattern - what Narrator does - on a worker thread, because a button that
# opens a modal dialog does not answer until the dialog closes. -Dialog presses it inside the program's open dialog (a
# task dialog, class #32770, which UIA files under its owner window) - both may hold a "Quit"; a dialog with no owner
# (Steinra's Quit question with the main window hidden, T90) is a top-level window: press it without -Dialog. -Exact presses only a button
# named exactly the text (a pill "Microsoft" beside a tile "Microsoft: 450"). Text lines are listed. A window that changes
# while it is read makes UI Automation throw (0x80040201): it is read again, up to four times; a press refused on its worker
# thread ended PowerShell without a word, and is said now (T259, 2026-12-24).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\uia-rows.ps1 -ProcessId <pid> [-Select <row>] [-Invoke <text> [-Dialog] [-Exact]]
param([Parameter(Mandatory)][int]$ProcessId, [string]$Invoke = '', [string]$Select = '', [switch]$Dialog, [switch]$Exact)
$ErrorActionPreference = 'Stop'
# Names go out as UTF-8: in the console's code page "Ekranı aydınlat" printed as "Ekrani aydinlat", and -Invoke with the
# printed name matched nothing (T82 4g, 2026-12-05).
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$interop = Join-Path $PSScriptRoot '..\..\build\Interop.UIAutomationClient.dll'
if (-not (Test-Path $interop)) {
    New-Item -ItemType Directory -Force (Split-Path $interop) | Out-Null
    $tlbimp = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft SDKs\Windows" -Recurse -Filter TlbImp.exe |
        Where-Object { $_.DirectoryName -match 'x64' } | Select-Object -First 1
    if (-not $tlbimp) { throw 'TlbImp.exe not found (it comes with the Windows SDK''s .NET tools)' }
    # TlbImp writes its marshalling warnings to stderr; they concern array helpers this script does not call.
    $ErrorActionPreference = 'Continue'
    & $tlbimp.FullName "$env:WINDIR\System32\UIAutomationCore.dll" "/out:$interop" /silence:3002 /silence:3015 2>&1 | Out-Null
    $ErrorActionPreference = 'Stop'
}
# PowerShell cannot call methods on a bare COM object through an imported interface, so a few lines of C# do the calls;
# the interop is loaded first, because a reference alone does not tell the runtime where the file is.
Add-Type -Path $interop
Add-Type -ReferencedAssemblies $interop -TypeDefinition @'
using System; using System.Text; using Interop.UIAutomationClient;
public static class UiaRows {
    public static string Read(int processId, string invoke, string select, bool dialog, bool exact) {
        var uia = new CUIAutomation();
        var windows = uia.GetRootElement().FindAll(TreeScope.TreeScope_Children, uia.CreatePropertyCondition(30002, processId));
        if (windows.Length == 0) return "no top-level window for process " + processId;
        var text = new StringBuilder();
        for (int w = 0; w < windows.Length; w++) {
            var window = windows.GetElement(w);
            for (int tries = 1; ; tries++) {
                int before = text.Length;
                try { Describe(uia, window, text); break; }
                catch (System.Runtime.InteropServices.COMException e) {
                    text.Length = before;
                    if (tries == 4) { text.Append("window not read: " + e.Message.Trim() + "\n"); break; }
                    System.Threading.Thread.Sleep(250);
                }
            }
            if (select.Length > 0) {
                var items = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, 50007));
                for (int i = 0; i < items.Length; i++) {
                    if (items.GetElement(i).CurrentName != select) continue;
                    ((IUIAutomationSelectionItemPattern)items.GetElement(i).GetCurrentPattern(10010)).Select();
                    text.Append("selected: '" + select + "'\n");
                    select = "";
                    break;
                }
            }
            if (invoke.Length == 0) continue;
            // UIA files an owned dialog under its owner window, not under the desktop: look for it inside the window.
            var scope = window;
            if (dialog) {
                var dialogs = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30012, "#32770"));
                if (dialogs.Length == 0) continue;
                scope = dialogs.GetElement(0);
            }
            var buttons = scope.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, 50000));
            for (int i = 0; i < buttons.Length; i++) {
                var button = buttons.GetElement(i);
                if (exact ? button.CurrentName != invoke : !button.CurrentName.Contains(invoke)) continue;
                var pattern = (IUIAutomationInvokePattern)button.GetCurrentPattern(10000);
                string name = button.CurrentName, refused = null;
                var worker = new System.Threading.Thread(() => { try { pattern.Invoke(); } catch (System.Runtime.InteropServices.COMException e) { refused = e.Message.Trim(); } });
                worker.Start();
                worker.Join(1500);
                text.Append("invoked: '" + name + "'" + (refused == null ? "" : ", answered with: " + refused) + "\n");
                invoke = "";
                break;
            }
        }
        if (invoke.Length > 0) text.Append("no button named like '" + invoke + "'\n");
        if (select.Length > 0) text.Append("no row named '" + select + "'\n");
        return text.ToString();
    }

    static void Describe(CUIAutomation uia, IUIAutomationElement window, StringBuilder text) {
        text.Append("window: '" + window.CurrentName + "' class=" + window.CurrentClassName + " framework=" + window.CurrentFrameworkId + "\n");
        foreach (var type in new[] { new { id = 50007, name = "ListItem" }, new { id = 50029, name = "DataItem" } }) {
            var found = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, type.id));
            if (found.Length == 0) continue;
            text.Append("  " + type.name + ": " + found.Length + "; first:");
            for (int i = 0; i < Math.Min(3, found.Length); i++) text.Append(" " + found.GetElement(i).CurrentName + ";");
            text.Append("\n");
        }
        var lists = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, 50008));
        text.Append("  lists: " + lists.Length + (lists.Length > 0 ? " (" + lists.GetElement(0).CurrentClassName + ")" : "") + "\n");
        var buttons = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, 50000));
        for (int i = 0; i < buttons.Length; i++) {
            var b = buttons.GetElement(i);
            text.Append("  button: '" + b.CurrentName + "'" + (b.CurrentIsKeyboardFocusable != 0 ? " keyboard" : "")
                        + (b.CurrentIsOffscreen != 0 ? " hidden" : "") + (b.CurrentIsEnabled != 0 ? "" : " disabled") + "\n");
        }
        var lines = window.FindAll(TreeScope.TreeScope_Descendants, uia.CreatePropertyCondition(30003, 50020));
        for (int i = 0; i < lines.Length; i++) {
            var name = lines.GetElement(i).CurrentName;
            if (!string.IsNullOrEmpty(name)) text.Append("  text: '" + (name.Length > 160 ? name.Substring(0, 160) + "..." : name) + "'\n");
        }
    }
}
'@
[UiaRows]::Read($ProcessId, $Invoke, $Select, $Dialog.IsPresent, $Exact.IsPresent)
