# muster-doctor.ps1 - `muster doctor` from Windows (run by muster.cmd, which has set the gateway). First the gateway's own
# report, then what only this PC can tell: whether its ssh key logs in to each machine. Changes nothing.
$ErrorActionPreference = "Continue"   # PowerShell 5.1: with "Stop", anything ssh writes to stderr would end the script
$gw = $env:MUSTER_GATEWAY
$bin = if ($env:MUSTER_GATEWAY_BIN) { $env:MUSTER_GATEWAY_BIN } else { "~/muster/muster" }
$opts = @("-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new")
& ssh.exe @opts $gw "MUSTER_CALLER=$env:COMPUTERNAME $bin $($args -join ' ')"
$rc = $LASTEXITCODE
if ($rc -eq 255 -or $args -contains "--json") { exit $rc }   # no gateway, or a program is reading: one JSON object only

$json = (& ssh.exe @opts $gw "$bin list --json" 2>$null) -join ""
try { $nodes = @((ConvertFrom-Json $json).nodes | Where-Object { -not $_.down }) } catch { $nodes = @() }
if ($nodes.Count -eq 0) { Write-Host "`nCould not get the machine list, so this PC's own logins were not tested."; exit 1 }
$names = @($args | Select-Object -Skip 1 | Where-Object { $_ -notlike "-*" })
if ($names.Count) { $nodes = @($nodes | Where-Object { $names -contains $_.name }) }

Write-Host "`nLogins from this PC ($env:COMPUTERNAME) with its own key:"
$denied = @()
foreach ($n in $nodes) {
    $out = (& ssh.exe @opts "$($n.user)@$($n.host)" true 2>&1 | Out-String)
    if ($LASTEXITCODE -eq 0) { $state = "ok" }
    elseif ($out -match "Permission denied") { $state = "DENIED"; $denied += $n.name }
    elseif ($out -match "HOST IDENTIFICATION HAS CHANGED|Host key verification failed") {
        $state = "host key changed (if it was reinstalled: ssh-keygen -R $($n.host))"; $rc = 1 }
    else { $state = "not reachable from here (off, or another network)" }
    Write-Host ("  {0,-20} {1}" -f $n.name, $state)
}
if ($denied.Count) {
    $pub = Join-Path $env:USERPROFILE ".ssh\id_ed25519.pub"
    Write-Host "`nTo let this PC in to $($denied -join ', '):"
    if (Test-Path -LiteralPath $pub) {
        $key = @((Get-Content -LiteralPath $pub -TotalCount 1) -split '\s+')
        Write-Host "  muster authorize $($key[0]) $($key[1]) --only $($denied -join ',') --apply"
    } else { Write-Host "  this PC has no key yet: run  ssh-keygen -t ed25519  and then muster doctor again" }
    $rc = 1
}
exit $rc
