# muster-update.ps1 - `muster update` from Windows (run by muster.cmd, which has set the gateway). The gateway fetches the
# newest Muster from GitHub and passes it to the cluster; then this PC's installed files are taken from the gateway.
$ErrorActionPreference = "Continue"   # PowerShell 5.1: with "Stop", anything ssh writes to stderr would end the script
$gw = $env:MUSTER_GATEWAY
$bin = if ($env:MUSTER_GATEWAY_BIN) { $env:MUSTER_GATEWAY_BIN } else { "~/muster/muster" }
$opts = @("-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "StrictHostKeyChecking=accept-new")
& ssh.exe @opts $gw "MUSTER_CALLER=$env:COMPUTERNAME $bin $($args -join ' ')"
$rc = $LASTEXITCODE
if ($rc -eq 255 -or $rc -eq 2) { exit $rc }   # no gateway, or it did not understand: leave this PC as it is

$mine = Join-Path $env:LOCALAPPDATA "Programs\Muster"
if ($PSScriptRoot.TrimEnd('\') -ine $mine) { Write-Host "this PC: not the installed copy ($PSScriptRoot), so its files are left alone"; exit $rc }
$dir = if ($bin -match '^(.*)/[^/]+$') { $Matches[1] -replace '^~/', '' } else { "." }   # the gateway's Muster folder
$tmp = Join-Path $env:TEMP "muster-update-$PID"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
try {
    $names = @("install/muster.cmd", "install/muster-doctor.ps1", "install/muster-update.ps1", "install/setup-windows.ps1", "install/allow-gateway.ps1", "install/muster-native.sh", "install/muster-node.sh", "install/muster-shell.sh", "muster", "muster_client.py", "muster.version")
    & scp.exe -q @opts @($names | ForEach-Object { "${gw}:$dir/$_" }) $tmp
    if ($LASTEXITCODE -ne 0) { Write-Host "this PC: NOT updated (could not fetch the files from $gw)"; exit 1 }
    $new = [long]0; $old = [long]0
    $stamp = Join-Path $env:USERPROFILE ".muster\installed.version"
    [void][long]::TryParse(((Get-Content -LiteralPath (Join-Path $tmp "muster.version") -TotalCount 1) -split ' ')[0], [ref]$new)
    if (Test-Path -LiteralPath $stamp) { [void][long]::TryParse((Get-Content -LiteralPath $stamp -TotalCount 1), [ref]$old) }
    if ($new -lt $old) { Write-Host "this PC: kept (its files are newer than the gateway's)"; exit $rc }
    foreach ($f in (Get-ChildItem -LiteralPath $tmp -File | Where-Object { $_.Extension -in ".cmd", ".ps1" })) {   # Windows line endings
        $text = [IO.File]::ReadAllText($f.FullName) -replace "`r?`n", "`r`n"
        [IO.File]::WriteAllText($f.FullName, $text)
    }
    $log = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tmp "setup-windows.ps1") -Apply -NoPrompt -InstallDir $mine
    if ($LASTEXITCODE -ne 0) { $log | Write-Host; Write-Host "this PC: NOT updated"; exit 1 }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $stamp) | Out-Null
    [IO.File]::WriteAllText($stamp, "$new`n")
    Write-Host "this PC: updated"
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
exit $rc
