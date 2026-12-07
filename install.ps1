# Install the 1VALET orchestrator on a new Windows machine: Git for Windows, SSH access to Azure DevOps, a clone of
# this repo, Start menu and Desktop shortcuts, then start.ps1. macOS/Linux/WSL: install.sh. A copy is published in
# the public GitHub repo 1valet/OneValet.Orchestrator.Installer, so it runs without git or an Azure DevOps sign-in:
#
#   irm https://raw.githubusercontent.com/1valet/OneValet.Orchestrator.Installer/main/install.ps1 | iex
#
# Run again, it updates the clone (fast-forward only) and runs start. $env:ONEVALET_DIR sets the folder.
# Native commands report failure through $LASTEXITCODE; ErrorActionPreference stays at Continue (see start.ps1).

& {
$RepoUrl = 'onevalet@vs-ssh.visualstudio.com:v3/onevalet/1Valet-BAS/OneValet.Orchestrator'
$VstsKey = Join-Path $HOME '.ssh\onevalet_vsts_rsa'
$VstsKeysUrl = 'https://dev.azure.com/onevalet/_usersSettings/keys'
$AppName = '1VALET Orchestrator'

function Die($message) { Write-Host "error: $message" -ForegroundColor Red; throw $message }
function Info($message) { Set-OrcaTitle "installing: $message"; Write-Host "==> $message" }
# The window's title follows the steps; every question (Read-Host, shadowed here) starts with "Orca needs you:" in its
# own colour and the bell once, as start.ps1 (Set-OrcaTitle, Show-NeedsYou). Redirected: plain text, no title.
function Set-OrcaTitle($what) { if (-not [Console]::IsOutputRedirected) { try { $Host.UI.RawUI.WindowTitle = "Orca $([char]0x00B7) $what" } catch { } } }
function Read-Host {
    if ([Console]::IsOutputRedirected) { Write-Host 'Orca needs you: ' -NoNewline }
    else { Set-OrcaTitle 'needs you'; Write-Host "$([char]7)Orca needs you: " -NoNewline -ForegroundColor Yellow }
    Microsoft.PowerShell.Utility\Read-Host @args
}
function Update-Path {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
}

function Install-Git {
    if (Get-Command git -ErrorAction SilentlyContinue) { return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Die 'git is missing and so is winget: install Git for Windows (https://git-scm.com/download/win), then run this again'
    }
    Info 'Installing Git for Windows with winget (a few minutes; Windows may ask for permission, check the taskbar)'
    winget install --id Git.Git -e --accept-source-agreements --accept-package-agreements
    Update-Path
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'git installed but not found; open a new terminal and run this again' }
}

# The same order as start.ps1: the user's own SSH setup, then $VstsKey, created and registered if needed.
function Get-SshCommand($mode) {
    if ($mode -eq 'key') { return "ssh -i '$($VstsKey -replace '\\', '/')' -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" }
    return 'ssh -o StrictHostKeyChecking=accept-new'
}
function Test-Access($mode) {
    $env:GIT_SSH_COMMAND = "$(Get-SshCommand $mode) -o BatchMode=yes"
    git ls-remote $RepoUrl HEAD 2>&1 | Out-Null
    $ok = $LASTEXITCODE -eq 0
    Remove-Item Env:GIT_SSH_COMMAND
    return $ok
}
function Find-SshKeygen {
    $cmd = Get-Command ssh-keygen -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidate = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'usr\bin\ssh-keygen.exe'
    if (Test-Path $candidate) { return $candidate }
    Die 'ssh-keygen not found; install OpenSSH Client (Settings > Optional features)'
}
function Confirm-Access {
    if (Test-Access 'default') { return 'default' }
    while (-not ((Test-Path $VstsKey) -and (Test-Access 'key'))) {
        if (-not (Test-Path $VstsKey)) {
            New-Item -ItemType Directory -Force (Split-Path $VstsKey) | Out-Null
            Info "Creating an SSH key for Azure DevOps: $VstsKey"
            # One argument string, passed verbatim, so the empty passphrase survives every PowerShell version.
            $keygenArgs = "-q -t rsa -b 4096 -N `"`" -C `"$env:USERNAME@$env:COMPUTERNAME 1VALET Azure DevOps`" -f `"$VstsKey`""
            $p = Start-Process -FilePath (Find-SshKeygen) -ArgumentList $keygenArgs -NoNewWindow -Wait -PassThru
            if ($p.ExitCode -ne 0) { Die 'ssh-keygen failed' }
        } else {
            Write-Host "Azure DevOps doesn't accept $VstsKey yet."
        }
        $pub = (Get-Content -Raw "$VstsKey.pub").Trim()
        Write-Host ''
        Write-Host 'Add this public key to Azure DevOps (VSTS):'
        Write-Host "  1. Open $VstsKeysUrl"
        Write-Host '  2. New Key, any name, paste the key below, Add'
        Write-Host ''
        Write-Host $pub
        Write-Host ''
        try { Set-Clipboard -Value $pub; Write-Host '(also copied to the clipboard)' } catch { }
        Start-Process $VstsKeysUrl
        Read-Host 'Press Enter once the key is added (Ctrl+C to stop)' | Out-Null
    }
    return 'key'
}

function Sync-Clone($dir) {
    if (Test-Path (Join-Path $dir '.git')) {
        Info "Updating $dir"
        if (-not (git -C $dir status --porcelain --untracked-files=no)) {
            git -C $dir pull --ff-only -q
            if ($LASTEXITCODE -ne 0) { Write-Host "     (couldn't fast-forward; left as is)" }
        } else {
            Write-Host '     (local changes; left as is)'
        }
        return
    }
    if ((Test-Path $dir) -and (Get-ChildItem -Force $dir)) { Die "$dir exists and isn't a clone of the orchestrator" }
    $mode = Confirm-Access
    Info "Cloning the orchestrator into $dir (a minute or so)"
    # Only when it's missing: New-Item can't create a drive root (D:\ for D:\orca).
    $parent = Split-Path $dir
    if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force $parent | Out-Null }
    $env:GIT_SSH_COMMAND = Get-SshCommand $mode
    git clone $RepoUrl $dir
    $ok = $LASTEXITCODE -eq 0
    Remove-Item Env:GIT_SSH_COMMAND
    if (-not $ok) { Die 'git clone failed' }
    # Like start.ps1: a clone made with the key keeps using it, without an ssh config.
    if ($mode -eq 'key') { git -C $dir config core.sshCommand "ssh -i '$($VstsKey -replace '\\', '/')' -o IdentitiesOnly=yes" }
}

# Start menu (searchable) and Desktop shortcuts that open PowerShell running start.ps1: in Windows Terminal's profile
# "Orca" (the Mac's look, which start adds) when Windows Terminal is installed, maximized, as start.ps1 rewires them;
# -Launcher: a second click brings the open Orca to the front (start.ps1). Named Orca (2026-11-23); start.ps1 renames
# older "1VALET Orchestrator" ones, so none is added beside one.
function Add-Shortcuts($dir) {
    $shell = New-Object -ComObject WScript.Shell
    $wt = (Get-Command wt.exe -ErrorAction SilentlyContinue).Source
    # The app execution alias, never the versioned Store folder a Terminal update removes (like start.ps1).
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\wt.exe'
    if (Test-Path $alias) { $wt = $alias } elseif ($wt -like '*\Program Files\WindowsApps\*') { $wt = $null }
    foreach ($folder in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
        $path = Join-Path $folder 'Orca.lnk'
        if ((Test-Path $path) -or (Test-Path (Join-Path $folder "$AppName.lnk"))) { continue }
        $link = $shell.CreateShortcut($path)
        $link.TargetPath = (Get-Command powershell).Source
        $link.Arguments = "-NoExit -ExecutionPolicy Bypass -File `"$(Join-Path $dir 'start.ps1')`" -Launcher"
        if ($wt) { $link.Arguments = "-M -p `"Orca`" powershell.exe $($link.Arguments)"; $link.TargetPath = $wt }
        $link.WorkingDirectory = $dir
        $link.IconLocation = "$(Join-Path $dir 'icon\orca-icon.ico'),0"
        $link.Save()
    }
    Info "Added `"Orca`" to the Start menu and the Desktop"
}

Write-Host "Installing the $AppName"
Install-Git
$dir = $env:ONEVALET_DIR
# IT's Microsoft Defender exclusions cover Orca's build output only in the default folder and the Dev Drive's D:\1valet\OneValet.Orchestrator
# (the developer, 2026-12-07; -contains ignores case, a trailing \ ignored): another one is confirmed (default No: the
# default), ONEVALET_DIR's only warned about. The D: one named only when there's a D: drive.
$default = Join-Path $HOME '1valet\OneValet.Orchestrator'
$covered = @($default, 'D:\1valet\OneValet.Orchestrator')
$keep = if (Test-Path 'D:\') { "Keep the default folder, or D:\1valet\OneValet.Orchestrator on a Dev Drive: IT's Microsoft Defender exclusions cover Orca's build output in those two" } else { "Keep the default folder: IT's Microsoft Defender exclusions cover Orca's build output there" }
if ($dir -and $covered -notcontains ($dir -replace '/', '\').TrimEnd('\')) {
    Write-Host "warning: ONEVALET_DIR is ${dir}. ${keep}; another folder builds much slower."
}
if (-not $dir) {
    $dir = $default
    if (-not (Test-Path (Join-Path $dir '.git'))) {
        # Keys pressed earlier (say, during the git install) mustn't become the answer: drop them, strip control
        # characters, and ask again when nothing usable is left.
        Write-Host "${keep}; another folder builds much slower."
        while ($true) {
            try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
            $raw = Read-Host "Install into ${dir}? (Enter, or type another folder)"
            $reply = ($raw -replace '\x1b\[[0-9;?]*[A-Za-z~]', '' -replace '[\x00-\x1f\x7f]', '').Trim()
            if (-not $raw) { break }
            if ($reply -match '^([A-Za-z]:\\|\\\\|~)') {
                $reply = $reply -replace '^~', $HOME
                if ($covered -contains $reply.TrimEnd('\', '/')) { $dir = $reply }
                else {
                    $yes = (Read-Host "Install into $reply anyway, outside IT's Defender exclusions? [y/N]") -replace '[\x00-\x1f\x7f]', ''
                    if ($yes.Trim() -match '^[yY]') { $dir = $reply }
                }
                break
            }
            Write-Host 'Type a full path (like C:\Users\you\1valet), or just press Enter.'
        }
        Info "Folder: $dir"
    }
}
Sync-Clone $dir
# Windows Terminal, which Orca's shortcuts open (the developer, 2026-11-23), installed with winget when missing; start.ps1
# does the same and warns when it can't (the shortcuts then open the plain console).
if (-not (Get-Command wt.exe -ErrorAction SilentlyContinue) -and (Get-Command winget -ErrorAction SilentlyContinue) -and
    -not @(Get-AppxPackage -Name 'Microsoft.WindowsTerminal*' -ErrorAction SilentlyContinue).Count) {
    Info 'Installing Windows Terminal with winget (Orca opens in it; Windows may ask for permission, check the taskbar)'
    winget install --id Microsoft.WindowsTerminal -e --accept-source-agreements --accept-package-agreements
    Update-Path
}
try { Add-Shortcuts $dir } catch { Write-Host "     (no shortcuts: $_)" }
Info "Starting (next time: open `"Orca`" from the Start menu, or run start.ps1 in $dir)"
Set-Location $dir
powershell -ExecutionPolicy Bypass -File (Join-Path $dir 'start.ps1')
}
