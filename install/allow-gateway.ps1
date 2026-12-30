# allow-gateway.ps1 - let the Muster gateway log in to this Windows PC over ssh, or undo that (-Remove). Needs an
# administrator; setup-windows.ps1 starts it that way after asking (-AllowGateway / -DenyGateway). What was there before
# is remembered in HKLM:\SOFTWARE\Muster\GatewaySsh, so that -Remove puts it back. This does NOT make the PC a Muster
# worker by itself.
# With -KeysFile and -ForcedCommand (setup-windows.ps1 -Worker) it lets in every machine of the cluster, and their logins
# run Muster's shell, which is what makes the PC a worker.
param(
    [string]$Key = "",              # the gateway's public key line
    [string]$KeysFile = "",         # or a file of public key lines
    [string]$ForcedCommand = "",    # what a login with these keys runs
    [string]$From = "",             # IP addresses (comma separated): the only ones the firewall rule lets in
    [string]$UserProfileDir = "",   # profile folder of the account to be logged in to
    [switch]$AdminAccount,          # that account is an administrator (sshd then reads another key file)
    [switch]$Remove,
    [switch]$Preview,
    [string]$Log = ""               # copy of the output, for the caller (this script's window closes by itself)
)
$ErrorActionPreference = "Stop"
$state = "HKLM:\SOFTWARE\Muster\GatewaySsh"
$rule = "Muster-SSH-Gateway"
$defaultRule = "OpenSSH-Server-In-TCP"
$capability = "OpenSSH.Server~~~~0.0.1.0"

function Say($t) { Write-Host $t; if ($Log) { Add-Content -LiteralPath $Log -Value $t -Encoding UTF8 } }
function Get-State { if (Test-Path -LiteralPath $state) { Get-ItemProperty -LiteralPath $state } else { $null } }
function Remove-KeyLine([string]$file, [string]$blobs) {   # drops the lines holding these keys; every other line is kept
    $b = @($blobs -split ' ' | Where-Object { $_ })
    if (-not $file -or -not $b.Count -or -not (Test-Path -LiteralPath $file)) { return }
    $keep = @(Get-Content -LiteralPath $file | Where-Object { -not @($_ -split '\s+' | Where-Object { $b -contains $_ }).Count })
    Set-Content -LiteralPath $file -Value $keep -Encoding Ascii
}

try {
    $old = Get-State
    if (-not $Remove) {
        $keys = @(if ($KeysFile) { Get-Content -LiteralPath $KeysFile | Where-Object { $_.Trim() } } else { $Key })
        if (-not $keys.Count) { throw "no public key given" }
        foreach ($k in $keys) { if ($k -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+) [A-Za-z0-9+/=]+( [^\r\n"]+)?$') { throw "that is not a public key" } }
        $addresses = @($From -split ',')
        foreach ($x in $addresses) { $ip = $null; if (-not [Net.IPAddress]::TryParse($x, [ref]$ip)) { throw "-From must be IP addresses" } }
        if (-not $UserProfileDir) { throw "-UserProfileDir is missing" }
        $blobs = @($keys | ForEach-Object { ($_ -split ' ')[1] })
        # inside command="..." a quote is written \"
        $prefix = if ($ForcedCommand) { 'command="' + $ForcedCommand.Replace('"', '\"') + '" ' } else { "" }
        $newLines = @($keys | ForEach-Object { $prefix + $_ })
        $keyFile = if ($AdminAccount) { Join-Path $env:ProgramData "ssh\administrators_authorized_keys" }
                   else { Join-Path $UserProfileDir ".ssh\authorized_keys" }
    }
    if ($Preview) {
        if ($Remove) { Say "  would: remove the gateway's key and firewall rule, and put the SSH server back as it was" }
        else {
            Say "  would: install Windows' OpenSSH Server if it is missing, start it, and have it start with Windows"
            Say "  would: add $($keys.Count) key(s) to $keyFile"
            Say "  would: allow TCP 22 from $From (rule $rule)"
            if ($ForcedCommand) { Say "  would: have those keys run: $ForcedCommand" }
        }
        exit 0
    }
    $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw "this needs an administrator" }

    if ($Remove) {
        if (-not $old) { Say "  nothing to undo: this script has not let a gateway in"; exit 0 }
        Remove-KeyLine $old.KeyFile $old.KeyBlob
        Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        Say "  removed the gateway's key and firewall rule"
        $svc = Get-Service sshd -ErrorAction SilentlyContinue
        if ($old.InstalledByUs) {
            if ($svc) { Stop-Service sshd -Force }
            Remove-WindowsCapability -Online -Name $capability | Out-Null
            Say "  removed the OpenSSH Server that was installed for this"
        } elseif ($svc) {
            Set-Service sshd -StartupType $old.StartType
            if (-not $old.WasRunning) { Stop-Service sshd -Force }
            Say "  put the SSH server back as it was (start type $($old.StartType))"
        }
        Remove-Item -LiteralPath $state -Recurse -Force
        exit 0
    }

    if (-not $old) {   # remember how things were before the first change, so -Remove can put them back
        $svc = Get-CimInstance Win32_Service -Filter "Name='sshd'"
        New-Item -Path $state -Force | Out-Null
        $start = if (-not $svc) { "Manual" } elseif ($svc.StartMode -eq "Auto") { "Automatic" } else { $svc.StartMode }
        Set-ItemProperty -LiteralPath $state -Name InstalledByUs -Value ([int](-not $svc))
        Set-ItemProperty -LiteralPath $state -Name StartType -Value $start
        Set-ItemProperty -LiteralPath $state -Name WasRunning -Value ([int]($svc -and $svc.State -eq "Running"))
        $old = Get-State
    } else { Remove-KeyLine $old.KeyFile $old.KeyBlob }   # an earlier gateway's key goes first

    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        Say "  installing Windows' OpenSSH Server (this can take a few minutes) ..."
        Add-WindowsCapability -Online -Name $capability | Out-Null
    }
    Set-Service sshd -StartupType Automatic
    Start-Service sshd
    Say "  the SSH server is running and starts with Windows"

    Set-ItemProperty -LiteralPath $state -Name KeyFile -Value $keyFile
    Set-ItemProperty -LiteralPath $state -Name KeyBlob -Value ($blobs -join ' ')
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $keyFile) | Out-Null
    $lines = @()
    if (Test-Path -LiteralPath $keyFile) { $lines = @(Get-Content -LiteralPath $keyFile | Where-Object { -not @($_ -split '\s+' | Where-Object { $blobs -contains $_ }).Count }) }
    Set-Content -LiteralPath $keyFile -Value ($lines + $newLines) -Encoding Ascii
    if ($AdminAccount) {   # sshd ignores this file unless only administrators and SYSTEM can write it
        & icacls.exe $keyFile /inheritance:r /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "could not set the permissions of $keyFile" }
    }
    Say "  added $($keys.Count) key(s) to $keyFile"

    Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -Name $rule -DisplayName "SSH from the Muster gateway" -Direction Inbound -Protocol TCP -LocalPort 22 -RemoteAddress $addresses -Action Allow | Out-Null
    if ($old.InstalledByUs) {
        Get-NetFirewallRule -Name $defaultRule -ErrorAction SilentlyContinue | Disable-NetFirewallRule
        Say "  firewall: SSH is allowed from $From (Windows' allow-everyone rule for it is turned off)"
    } else {
        Say "  firewall: SSH is allowed from $From. The SSH server was already here, so its other rules were left alone."
    }
    exit 0
} catch {
    Say "  FAILED: $($_.Exception.Message)"
    exit 1
}
