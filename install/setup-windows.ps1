<#
.SYNOPSIS
  Install Muster on this Windows PC for the current user only ("Just for me"), or remove it again.

.DESCRIPTION
  A Windows PC is only a CALLER: Muster is a bash script that needs ssh and flock on the machine it runs on, so here it
  runs on a Linux node of the cluster (the gateway) over ssh. This installs the small part that makes that work:
    muster.cmd        the `muster` command (runs `muster ...` on the gateway)
    muster_client.py  the Python client (set MUSTER_GATEWAY, or use the gateway file, and import it)
  into  %LOCALAPPDATA%\Programs\Muster  (private to your account; no administrator rights), adds that folder to your
  user PATH, and registers an entry in Settings > Apps so it can be uninstalled there. Nothing outside your account is
  touched. `muster update` afterwards brings the cluster (through the gateway) and these files up to date.

  It ASKS what it needs: which Linux machine is the gateway (type user@host, or paste the GitHub repository or the file
  that holds the cluster's nodes.conf and pick a machine from its list), then shows the plan and asks before doing
  anything. After installing it tests the login to the gateway and, if the gateway does not accept this PC's key yet,
  offers to put it there (you type that machine's password once). -Preview only shows the plan; -Apply skips the question.

  Optionally it also lets the gateway log in to THIS PC (it asks first; Windows then asks for administrator permission).
  That installs Windows' OpenSSH Server, adds the gateway's key and allows SSH from the gateway's address only.

.PARAMETER Apply       Do it without asking for confirmation (scripts).
.PARAMETER Preview     Only say what would be done; change nothing.
.PARAMETER NoPrompt    Never ask a question (use with -Gateway, or an already saved gateway).
.PARAMETER Uninstall   Remove it again (PATH entry, Apps entry, installed files, and the gateway's login). Combine with -Apply.
.PARAMETER Native      Run Muster on this PC itself, under MSYS2, instead of on the gateway (asked for if MSYS2 is found).
.PARAMETER NoNative    Go back to running it on the gateway.
.PARAMETER Msys        MSYS2's folder (default C:\msys64).
.PARAMETER AllowGateway  Let the gateway log in to this PC, without asking first.
.PARAMETER DenyGateway   Undo that (or -Worker), and change nothing else. Also -NoWorker.
.PARAMETER Worker      Make this PC a worker that the cluster can claim (needs native mode, and administrator permission).
.PARAMETER Gateway     user@host of the Linux node that runs Muster for this PC; saved in %USERPROFILE%\.muster\gateway.
                 Without it the saved one is offered, or you are asked.
.PARAMETER RemoveData  With -Uninstall: also delete the saved gateway file.
.PARAMETER InstallDir  Default %LOCALAPPDATA%\Programs\Muster.
.PARAMETER AppId       Name of the Apps entry (default Muster; only changed by tests).

.EXAMPLE
  .\setup-windows.ps1                                         # asks, shows the plan, asks again, installs
  .\setup-windows.ps1 -Gateway user@192.168.1.100 -Apply    # no questions
  .\setup-windows.ps1 -Uninstall -Apply                       # remove (also: Settings > Apps > Muster)
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Preview,
    [switch]$NoPrompt,
    [switch]$Uninstall,
    [switch]$AllowGateway,
    [Alias("NoWorker")][switch]$DenyGateway,
    [switch]$Worker,
    [switch]$Native,
    [switch]$NoNative,
    [string]$Msys = "C:\msys64",
    [string]$NativeFile = (Join-Path $env:USERPROFILE ".muster\native"),
    [string]$Gateway = "",
    [switch]$RemoveData,
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA "Programs\Muster"),
    [string]$AppId = "Muster",
    [string]$GatewayFile = (Join-Path $env:USERPROFILE ".muster\gateway")
)
$ErrorActionPreference = "Stop"
$scripted = [bool]($Apply -or $NoPrompt)   # then nothing optional is asked
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$uninstKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$AppId"
$gatewayFile = $GatewayFile
$files = @("muster.cmd", "muster-doctor.ps1", "muster-update.ps1", "muster_client.py", "setup-windows.ps1")

function Say($t) { Write-Host $t }
function Fail($t) { Write-Host "muster setup: $t" -ForegroundColor Red; exit 1 }   # a plain message, no stack trace
function Step($t) { if ($Apply) { Say "  $t" } else { Say "  would: $t" } }
function Ask($q) {   # one line from the person (console or redirected input); empty if there is none
    Write-Host -NoNewline $q
    $a = [Console]::ReadLine()
    if ($null -eq $a) { return "" } else { return $a.Trim() }
}
function Read-Nodes([string]$src) {   # machines of a nodes.conf: a file, or a GitHub repository (OWNER/REPO[:path] or URL) holding one
    $text = $null
    if (Test-Path -LiteralPath $src -PathType Leaf) { $text = Get-Content -LiteralPath $src -Raw }
    else {
        $spec = $src -replace '^https?://github\.com/', '' -replace '^github\.com/', '' -replace '\.git$', '' -replace '/$', ''
        $repo = $spec; $file = "nodes.conf"
        if ($spec -match '^([^:]+):(.+)$') { $repo = $Matches[1]; $file = $Matches[2] }
        if ($repo -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' -or $file -match '\.\.' -or $file -notmatch '^[A-Za-z0-9._/-]+$') { throw "that is not a file, nor a GitHub repository like OWNER/REPO" }
        if (Get-Command gh.exe -ErrorAction SilentlyContinue) {   # works for a private repository once `gh auth login` was done
            $ErrorActionPreference = "Continue"   # as in Test-Gateway: gh's error text must not end the script
            $b64 = & gh.exe api "repos/$repo/contents/$file" --jq .content 2>$null
            $ErrorActionPreference = "Stop"
            if ($LASTEXITCODE -eq 0 -and $b64) { $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($b64 -join ""))) }
        }
        if (-not $text) {
            try { $text = (Invoke-WebRequest -UseBasicParsing -Uri "https://raw.githubusercontent.com/$repo/HEAD/$file").Content } catch { }
        }
        if (-not $text) { throw "could not read $file from GitHub repository $repo (a private one needs the GitHub CLI: gh auth login)" }
    }
    $nodes = @()
    foreach ($line in ($text -split "`r?`n")) {
        $f = @($line.Trim() -split '\s+')
        if ($line.Trim() -eq "" -or $line.Trim().StartsWith("#") -or $f.Count -lt 3) { continue }
        if ($f -contains "down") { continue }   # out of service
        $user = if ($f.Count -ge 4 -and $f[3] -notmatch '=') { $f[3] } else { $env:USERNAME }
        $nodes += [pscustomobject]@{ Name = $f[0]; User = $user; Host = $f[2] }
    }
    if ($nodes.Count -eq 0) { throw "no machines found in it" }
    return $nodes
}
function Pick-Gateway([string]$answer) {   # user@host, or a source of nodes.conf to choose a machine from
    if ($answer -match '^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+$') { return $answer }
    $nodes = @(Read-Nodes $answer)
    Say "  Machines in that list:"
    for ($i = 0; $i -lt $nodes.Count; $i++) { Say ("    {0}) {1,-14} {2}@{3}" -f ($i + 1), $nodes[$i].Name, $nodes[$i].User, $nodes[$i].Host) }
    Say "  The gateway runs Muster for this PC, so pick a Linux machine that is usually on and has Muster installed."
    $n = Ask "  Number of the gateway: "
    if ($n -notmatch '^\d+$' -or [int]$n -lt 1 -or [int]$n -gt $nodes.Count) { throw "no machine chosen" }
    $c = $nodes[[int]$n - 1]
    return "$($c.User)@$($c.Host)"
}
function Test-Gateway([string]$gw) {   # "ok", "no-muster", "denied" or "unreachable"
    $ErrorActionPreference = "Continue"   # PowerShell 5.1: with "Stop", anything ssh writes to stderr ends the script
    $out = (& ssh.exe -n -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new $gw 'test -x ~/muster/muster && echo MUSTER_OK || echo NO_MUSTER' 2>&1) -join " "
    if ($out -match "MUSTER_OK") { return "ok" }
    if ($out -match "NO_MUSTER") { return "no-muster" }
    if ($out -match "Permission denied") { return "denied" }
    return "unreachable"
}

function Find-Source($name) {   # next to this script (repository install\ or an installed copy), or the repository root
    foreach ($d in @($here, (Split-Path -Parent $here))) {
        $p = Join-Path $d $name
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}
function Get-UserPath {
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment")
    try { return [string]$k.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } finally { $k.Close() }
}
function Set-UserPath([string]$value) {   # keeps %VARIABLES% unexpanded, as Windows itself does
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
    try { $k.SetValue("Path", $value, [Microsoft.Win32.RegistryValueKind]::ExpandString) } finally { $k.Close() }
    try {   # tell running programs (Explorer) that the environment changed; new prompts then see it
        Add-Type -Namespace MusterSetup -Name Native -MemberDefinition '[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);' -ErrorAction SilentlyContinue
        $r = [UIntPtr]::Zero
        [void][MusterSetup.Native]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, "Environment", 2, 5000, [ref]$r)
    } catch { }
}
function Same-Dir($a, $b) { return ($a.TrimEnd('\') -ieq $b.TrimEnd('\')) }
function Invoke-GatewayScript([string]$script, [string]$arguments) {   # runs allow-gateway.ps1 as administrator; $true if it worked
    $log = Join-Path $env:TEMP "muster-gateway-ssh-$PID.log"
    Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue
    Say "  Windows will now ask for administrator permission."
    try {
        $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$script`" $arguments -Log `"$log`""
    } catch { Say "  Permission was not given, so nothing was changed."; return $false }
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Encoding UTF8 | ForEach-Object { Say $_ }; Remove-Item -LiteralPath $log -Force }
    return ($p.ExitCode -eq 0)
}
function Enable-GatewayLogin([string]$gw) {
    $ErrorActionPreference = "Continue"   # as in Test-Gateway
    $script = Find-Source "allow-gateway.ps1"
    if (-not $script) { Say "  allow-gateway.ps1 is missing: run setup-windows from a newer copy of Muster."; return }
    # SSH_CONNECTION's third word is the address the gateway was reached at, even when it was named by host name
    $out = @(& ssh.exe -n -o BatchMode=yes -o ConnectTimeout=8 $gw 'echo $SSH_CONNECTION; cat ~/.ssh/id_ed25519.pub' 2>$null)
    if ($LASTEXITCODE -ne 0 -or $out.Count -lt 2) { Say "  Could not get the key of $gw. If it has none yet, run  muster keys --apply  on it first."; return }
    $from = (@($out[0] -split ' ')[2] -split '%')[0]
    $key = (@($out[1] -split '\s+')[0..1] -join ' ') + " muster-gateway"
    $a = "-Key `"$key`" -From $from -UserProfileDir `"$env:USERPROFILE`""
    # whoami lists the Administrators group even when this prompt is not elevated
    if ((& "$env:SystemRoot\System32\whoami.exe" /groups) -match "S-1-5-32-544") { $a += " -AdminAccount" }
    if (Invoke-GatewayScript $script $a) { Say "  From the gateway:  ssh $env:USERNAME@<this PC's address>    Undo:  setup-windows.ps1 -DenyGateway" }
    else { Say "  The gateway was NOT fully let in." }
}

function Enable-Worker {
    $ErrorActionPreference = "Continue"
    $allow = Find-Source "allow-gateway.ps1"
    $shell = Join-Path $InstallDir "native\muster-shell.sh"
    $list = Join-Path $env:USERPROFILE ".muster\nodes.conf"
    if (-not $allow -or -not (Test-Path -LiteralPath $shell)) { Fail "worker mode needs native mode: run setup-windows.ps1 -Native first" }
    if (-not (Test-Path -LiteralPath $list)) { Fail "no machine list yet ($list): run  muster doctor  once, or  muster init" }
    $gw = if (Test-Path -LiteralPath $gatewayFile) { [string](Get-Content -LiteralPath $gatewayFile -TotalCount 1) } else { "" }
    $sshOpts = @("-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new")
    $mine = @(Get-NetIPAddress -AddressFamily IPv4 | ForEach-Object { $_.IPAddress })
    $trusted = @(); if ($gw) { $trusted = @(& ssh.exe @sshOpts $gw 'cat ~/.ssh/authorized_keys' 2>$null) }
    $keys = @{}; $from = @()
    Say "  Collecting the cluster's keys:"
    foreach ($n in @(Read-Nodes $list)) {
        $ip = @([Net.Dns]::GetHostAddresses($n.Host) | Where-Object { $_.AddressFamily -eq "InterNetwork" })[0]
        if (-not $ip -or $mine -contains $ip.ToString()) { continue }
        $line = [string](@(& ssh.exe @sshOpts "$($n.User)@$($n.Host)" 'cat ~/.ssh/id_ed25519.pub' 2>$null)[0])
        # a machine that is off: the gateway already trusts its key, under its name
        if (-not $line) { $line = [string](@($trusted | Where-Object { $_ -match "(muster:$($n.Name)|@$($n.Name)-muster)\s*$" })[0]) }
        $f = @($line -split '\s+')
        if ($f.Count -ge 2 -and $f[0] -match '^(ssh-|ecdsa-)') {
            $keys[$f[1]] = "$($f[0]) $($f[1]) muster:$($n.Name)"; $from += $ip.ToString(); Say "    $($n.Name): ok"
        } else { Say "    $($n.Name): no key found, so it cannot use this PC yet (run -Worker again when it is on)" }
    }
    if (-not $keys.Count) { Fail "no keys found, so nothing was changed" }
    $keysFile = Join-Path $env:TEMP "muster-keys-$PID.pub"
    Set-Content -LiteralPath $keysFile -Value @($keys.Values) -Encoding Ascii
    $msysRoot = if (Test-Path -LiteralPath $NativeFile) { [string](Get-Content -LiteralPath $NativeFile -TotalCount 1) } else { $Msys }
    $command = "$msysRoot\usr\bin\bash.exe --noprofile --norc `"$shell`""
    $a = "-KeysFile `"$keysFile`" -From $($from -join ',') -ForcedCommand `"$($command.Replace('"', '\"'))`" -UserProfileDir `"$env:USERPROFILE`""
    if ((& "$env:SystemRoot\System32\whoami.exe" /groups) -match "S-1-5-32-544") { $a += " -AdminAccount" }
    $ok = Invoke-GatewayScript $allow $a
    Remove-Item -LiteralPath $keysFile -Force -ErrorAction SilentlyContinue
    if (-not $ok) { Fail "this PC was NOT fully set up as a worker" }
    $net = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq "Up" })[0]
    Say ""
    Say "This PC accepts the cluster. Its line for nodes.conf:"
    Say ("  {0}  {1}  {2}  {3}  prio=1 wol=no os=windows" -f $env:COMPUTERNAME.ToLower(), $net.NetAdapter.MacAddress.Replace('-', ':').ToLower(), $net.IPv4Address[0].IPAddress, $env:USERNAME)
    Say "Also: stop Windows sleeping while plugged in, and give this PC a fixed address in the router."
}

if ($Worker) {
    if ($Preview) { Say "  would: let every machine in nodes.conf log in to this PC and run Muster's shell (needs administrator permission)"; return }
    Enable-Worker
    return
}

if ($DenyGateway) {
    $script = Find-Source "allow-gateway.ps1"
    if (-not $script) { Fail "allow-gateway.ps1 is missing" }
    if ($Preview) { & $script -Remove -Preview; exit $LASTEXITCODE }
    if (Invoke-GatewayScript $script "-Remove") { exit 0 } else { exit 1 }
}

if (-not $Uninstall) {
    # ---------------------------------------------------------------- install
    Say "Muster for this Windows user (a caller: it runs Muster on a Linux gateway over ssh)"
    Say "  folder:  $InstallDir"
    if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
        Say "  NOTE: ssh.exe was not found. Turn on  Settings > Apps > Optional features > OpenSSH Client  first."
    }
    foreach ($f in $files) {
        if (-not (Find-Source $f)) { Fail "cannot find $f next to this script or in the Muster folder above it" }
    }
    # which machine runs Muster for this PC?
    $saved = ""
    if (Test-Path -LiteralPath $gatewayFile) { $saved = [string](Get-Content -LiteralPath $gatewayFile -TotalCount 1) }
    $gw = $Gateway
    if (-not $gw -and $saved -and ($NoPrompt -or $Apply)) { $gw = $saved }
    if (-not $gw -and -not $NoPrompt) {
        Say ""
        if ($saved) { Say "  Gateway saved earlier: $saved" }
        Say "  Which Linux machine should run Muster for this PC (the gateway)? Type user@host, or paste the GitHub"
        Say "  repository (OWNER/REPO or its address) or the nodes.conf file that lists your cluster, and pick from it."
        $a = Ask $(if ($saved) { "  Gateway [Enter keeps $saved]: " } else { "  Gateway: " })
        if (-not $a) { $a = $saved }
        if ($a) { try { $gw = Pick-Gateway $a } catch { Fail "gateway: $($_.Exception.Message)" } }
    }
    if ($gw -and $gw -notmatch '^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+$') { Fail "the gateway must look like user@host (for example user@192.168.1.100)" }
    $useNative = [bool]$Native -or ((Test-Path -LiteralPath $NativeFile) -and -not $NoNative)
    $hasMsys = Test-Path -LiteralPath (Join-Path $Msys "usr\bin\flock.exe")
    if ($Native -and -not $hasMsys) { Fail "native mode needs MSYS2 (https://www.msys2.org); flock.exe was not found under $Msys" }
    if ($hasMsys -and -not $useNative -and -not $NoNative -and -not $scripted) {
        Say ""
        Say "  MSYS2 is on this PC, so Muster can run here itself instead of on the gateway."
        $useNative = (Ask "  Run Muster on this PC? [yes/no]: ") -eq "yes"
    }
    Say ""
    if ($useNative) { Step "run Muster on this PC itself (MSYS2 in $Msys)" }
    Step "copy $($files -join ', ') to $InstallDir"
    $path = Get-UserPath
    $has = @($path -split ";" | Where-Object { $_ -and (Same-Dir $_ $InstallDir) }).Count -gt 0
    if ($has) { Say "  your user PATH already has the folder" }
    else { Step "add the folder to your user PATH (new command prompts see it; open ones do not)" }
    if ($gw) { Step "save the gateway $gw in $gatewayFile" }
    else { Say "  no gateway chosen: nothing is saved (run again, or put user@host in $gatewayFile)" }
    Step "register 'Muster' in Settings > Apps (Uninstall runs this script with -Uninstall)"
    if ($gw) { Step "test the login to $gw and, if needed, offer to let this PC's key in" }
    if ($gw -and $AllowGateway) { Step "let $gw log in to this PC over SSH (needs administrator permission)" }
    if (-not $Apply) {
        if ($Preview -or $NoPrompt) { Say "That was a preview. Add -Apply to do it."; return }
        $go = Ask "Type yes to do this now, anything else to stop: "
        if ($go -ne "yes") { Say "Nothing was changed."; return }
        $Apply = [switch]$true
    }
    Say ""
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    foreach ($f in $files) {
        $src = Find-Source $f; $dst = Join-Path $InstallDir $f
        if ((Resolve-Path -LiteralPath $src).Path -ne $dst) { Copy-Item -LiteralPath $src -Destination $dst -Force }
    }
    # the native files: not in $files either, for the same reason
    $nativeDir = Join-Path $InstallDir "native"
    foreach ($f in "muster", "muster-native.sh", "muster-node.sh", "muster-shell.sh") {
        $src = @((Join-Path $here "native\$f"), (Join-Path $here $f), (Join-Path (Split-Path -Parent $here) $f)) |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (-not $src) { if ($useNative) { Fail "cannot find $f, which native mode needs" }; continue }
        New-Item -ItemType Directory -Force -Path $nativeDir | Out-Null
        $dst = Join-Path $nativeDir $f
        if ((Resolve-Path -LiteralPath $src).Path -ne $dst) {   # bash needs Unix line endings
            [IO.File]::WriteAllText($dst, ([IO.File]::ReadAllText((Resolve-Path -LiteralPath $src).Path) -replace "`r`n", "`n"))
        }
    }
    if ($useNative) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $NativeFile) | Out-Null
        if ($Native -or -not (Test-Path -LiteralPath $NativeFile)) { [IO.File]::WriteAllText($NativeFile, "$Msys`r`n") }
        Say "  Muster now runs on this PC"
    } elseif ($NoNative -and (Test-Path -LiteralPath $NativeFile)) { Remove-Item -LiteralPath $NativeFile -Force; Say "  Muster runs on the gateway again" }
    # not in $files: an older muster-update.ps1 does not fetch it, and must still be able to run this installer
    $src = Find-Source "allow-gateway.ps1"; $dst = Join-Path $InstallDir "allow-gateway.ps1"
    if ($src -and (Resolve-Path -LiteralPath $src).Path -ne $dst) { Copy-Item -LiteralPath $src -Destination $dst -Force }
    Say "  copied the files"
    if (-not $has) { Set-UserPath ($(if ($path) { $path.TrimEnd(';') + ";" } else { "" }) + $InstallDir); Say "  added the folder to your user PATH" }
    if ($gw) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $gatewayFile) | Out-Null
        [IO.File]::WriteAllText($gatewayFile, "$gw`n")
        Say "  saved the gateway $gw"
    }
    $script = Join-Path $InstallDir "setup-windows.ps1"
    $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$script`" -Uninstall -Apply -AppId $AppId -InstallDir `"$InstallDir`""
    New-Item -Path $uninstKey -Force | Out-Null
    $p = @{
        DisplayName = "Muster (cluster caller)"; DisplayVersion = (Get-Date -Format "yyyy.MM.dd"); Publisher = "Muster"
        InstallLocation = $InstallDir; InstallDate = (Get-Date -Format "yyyyMMdd")
        UninstallString = $cmd; QuietUninstallString = $cmd
    }
    foreach ($n in $p.Keys) { New-ItemProperty -Path $uninstKey -Name $n -Value $p[$n] -PropertyType String -Force | Out-Null }
    New-ItemProperty -Path $uninstKey -Name NoModify -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $uninstKey -Name NoRepair -Value 1 -PropertyType DWord -Force | Out-Null
    $kb = [int]((Get-ChildItem -LiteralPath $InstallDir -File | Measure-Object Length -Sum).Sum / 1KB)
    New-ItemProperty -Path $uninstKey -Name EstimatedSize -Value $kb -PropertyType DWord -Force | Out-Null
    Say "  listed in Settings > Apps"
    if ($gw -and (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
        Say ""
        Say "Testing the login to $gw ..."
        $t = Test-Gateway $gw
        if ($t -eq "denied" -and -not $NoPrompt) {
            Say "  $gw does not accept this PC's key yet."
            if ((Ask "  Put this PC's key there now? You will type that machine's password once. [yes/no]: ") -eq "yes") {
                $key = Join-Path $env:USERPROFILE ".ssh\id_ed25519"
                if (-not (Test-Path -LiteralPath "$key.pub")) {
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $key) | Out-Null
                    & ssh-keygen.exe -q -t ed25519 -N '""' -f $key
                    Say "  made a new key: $key.pub"
                }
                Get-Content -LiteralPath "$key.pub" | & ssh.exe -o StrictHostKeyChecking=accept-new $gw 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
                $t = Test-Gateway $gw
            }
        }
        switch ($t) {
            "ok"          { Say "  Login works and Muster is on the gateway." }
            "no-muster"   { Say "  Login works, but Muster is not installed on the gateway (~/muster/muster). Install it there first." }
            "denied"      { Say "  The gateway still refuses this PC's key. Let it in with:  type %USERPROFILE%\.ssh\id_ed25519.pub | ssh $gw ""cat >> ~/.ssh/authorized_keys""" }
            default       { Say "  Could not reach $gw (is it on, and is the address right?)." }
        }
    }
    $already = Test-Path "HKLM:\SOFTWARE\Muster\GatewaySsh"
    if ($gw -and ($AllowGateway -or (-not $scripted -and -not $already))) {
        Say ""
        $go = [bool]$AllowGateway
        if (-not $go) {
            Say "Optional: let $gw log in to this PC over SSH, for work that has to run on Windows. Whoever holds the gateway's"
            Say "key then has a shell here, with administrator rights if your account is an administrator."
            $go = (Ask "Let the gateway in? [yes/no]: ") -eq "yes"
        }
        if ($go) { Enable-GatewayLogin $gw }
    }
    Say ""
    Say "Done. Open a NEW command prompt and try:  muster doctor"
    return
}

# -------------------------------------------------------------------- uninstall
if ($Apply -and (Same-Dir $here $InstallDir)) {   # running from the folder we are about to delete: carry on from a temporary copy
    $tmp = Join-Path $env:TEMP "muster-uninstall.ps1"
    Copy-Item -LiteralPath $MyInvocation.MyCommand.Path -Destination $tmp -Force
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $tmp, "-Uninstall", "-Apply", "-AppId", $AppId, "-InstallDir", $InstallDir)
    if ($RemoveData) { $a += "-RemoveData" }
    & powershell.exe @a
    exit $LASTEXITCODE
}
Say "Removing Muster for this Windows user"
Say "  folder:  $InstallDir"
if (Test-Path "HKLM:\SOFTWARE\Muster\GatewaySsh") {
    $script = Join-Path $InstallDir "allow-gateway.ps1"
    if (-not (Test-Path -LiteralPath $script)) { $script = Find-Source "allow-gateway.ps1" }
    Step "take away the gateway's login to this PC (needs administrator permission)"
    if ($Apply -and -not ($script -and (Invoke-GatewayScript $script "-Remove"))) { Fail "the gateway can still log in to this PC, so nothing was removed" }
}
$path = Get-UserPath
$keep = @($path -split ";" | Where-Object { $_ -and -not (Same-Dir $_ $InstallDir) })
if ($keep.Count -ne @($path -split ";" | Where-Object { $_ }).Count) {
    Step "take the folder out of your user PATH"
    if ($Apply) { Set-UserPath ($keep -join ";") }
} else { Say "  the folder is not in your user PATH" }
if (Test-Path -LiteralPath $uninstKey) {
    Step "remove the Settings > Apps entry"
    if ($Apply) { Remove-Item -LiteralPath $uninstKey -Recurse -Force }
}
foreach ($f in $files) {
    $p = Join-Path $InstallDir $f
    if (Test-Path -LiteralPath $p) { Step "delete $p"; if ($Apply) { Remove-Item -LiteralPath $p -Force } }
}
$nativeDir = Join-Path $InstallDir "native"
foreach ($p in @((Join-Path $nativeDir "muster"), (Join-Path $nativeDir "muster-native.sh"), (Join-Path $nativeDir "muster-node.sh"), (Join-Path $nativeDir "muster-shell.sh"), (Join-Path $InstallDir "allow-gateway.ps1"), $NativeFile)) {
    if (Test-Path -LiteralPath $p) { Step "delete $p"; if ($Apply) { Remove-Item -LiteralPath $p -Force } }
}
if ($Apply -and (Test-Path -LiteralPath $nativeDir) -and -not (Get-ChildItem -LiteralPath $nativeDir -Force)) { Remove-Item -LiteralPath $nativeDir -Force }
if ((Test-Path -LiteralPath $InstallDir) -and $Apply) {   # only if now empty: never delete anything that is not ours
    if (-not (Get-ChildItem -LiteralPath $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir -Force }
    else { Say "  $InstallDir still holds other files, so the folder was left" }
}
if ($RemoveData -and (Test-Path -LiteralPath $gatewayFile)) { Step "delete the saved gateway file"; if ($Apply) { Remove-Item -LiteralPath $gatewayFile -Force } }
elseif (Test-Path -LiteralPath $gatewayFile) { Say "  kept $gatewayFile (add -RemoveData to delete it)" }
if ($Apply) { Say "Muster is removed from this Windows user. The Linux machines are untouched." } else { Say "That was a preview. Add -Apply to do it." }
if ($Apply -and ($MyInvocation.MyCommand.Path -ieq (Join-Path $env:TEMP "muster-uninstall.ps1"))) {   # the temporary copy made above removes itself
    Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
}
