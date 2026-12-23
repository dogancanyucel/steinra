# Run by Setup before it replaces files (packaging\windows\jobs.iss): is an agent's `steinra run` alive in the folder Setup
# writes to? Windows' Restart Manager closes whoever holds those files, and the client's Ctrl+C is its job's too: an
# upgrade by winget ended a running render (T202, G4-2). `steinra mcp` holds no job and is not counted.
# Exit 3 = a job waits or runs, 0 = none. When Windows gives no command lines (WMI does not answer), any steinra.exe of that
# folder counts as a job: "unknown" read as "none" let Setup close a running one (T205).
param([Parameter(Mandatory)][string]$Folder)
try { $all = @(Get-CimInstance Win32_Process -Filter "Name='steinra.exe'" -ErrorAction Stop) } catch {
    $inFolder = @(Get-Process -Name steinra -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Folder.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) })
    if ($inFolder.Count) { exit 3 }
    exit 0
}
$jobs = @($all | Where-Object {
    $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Folder.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -and
    $_.CommandLine -match '^\s*("[^"]*"|\S+)\s+run(\s|$)' })
if ($jobs.Count) { exit 3 }
exit 0
