# Install the 1VALET orchestrator on a new Windows machine: Git for Windows, SSH access to Azure DevOps, a clone of
# this repo, Start menu and Desktop shortcuts, then start.ps1. macOS/Linux/WSL: install.sh. A copy is published in
# the public GitHub repo 1valet/OneValet.Orchestrator.Installer, so it runs without git or an Azure DevOps sign-in:
#
#   irm https://raw.githubusercontent.com/1valet/OneValet.Orchestrator.Installer/main/install.ps1 | iex
#
# Run again, it updates the clone (fast-forward only) and runs start. $env:ONEVALET_DIR sets the folder; else the
# question's default is the Dev Drive's when there is one (2026-12-08).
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

# The Dev Drive a new install defaults to (the developer, 2026-12-08): O: first, then D: (New-DevDrive's letters, in
# its order), then V:, then the first other one; by what the drive is, so a D: that's another disk isn't one;
# none, Windows 10, Windows Server, or a check that fails: $null (the profile folder). No administrator needed: a Dev
# Drive is a fixed ReFS volume, which client Windows 11 makes only as a Dev Drive; fsutil devdrv query, when it answers
# unelevated, rules out one that isn't. Each check is time-limited (CIM 10 s, fsutil 5 s).
function Find-DevDrive {
    if ([Environment]::OSVersion.Version.Build -lt 22621) { return $null }
    try {
        if ((Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 10 -ErrorAction Stop).ProductType -ne 1) { return $null }
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3 AND FileSystem='ReFS'" -OperationTimeoutSec 10 -ErrorAction Stop)
    } catch { return $null }
    $letters = @($disks | ForEach-Object { $_.DeviceID } | Sort-Object { if ($_ -eq 'O:') { 0 } elseif ($_ -eq 'D:') { 1 } elseif ($_ -eq 'V:') { 2 } else { 3 } }, { $_ })
    foreach ($letter in $letters) {
        $answer = ''
        try {
            $info = New-Object System.Diagnostics.ProcessStartInfo 'fsutil.exe', "devdrv query $letter"
            $info.UseShellExecute = $false; $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($info)
            $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
            if ($p.WaitForExit(5000)) { $answer = $out.Result + $err.Result } else { try { $p.Kill() } catch { } }
        } catch { }
        if ($answer -notmatch 'not a (dev|developer) (drive|volume)') { return $letter }
    }
    return $null
}

# No Dev Drive on a new install: one is made (the developer, 2026-12-08), asked first ([Y/n]), through one
# administrator prompt (UAC), as Settings' "Create dev drive" does with a new VHD: a VHDX in the profile's 1valet
# folder that takes space only as it fills (at most half of the system drive's free space or 250 GB; under 100 GB
# free: none), formatted as a Dev Drive named "Orca Drive" (trusted from then on; nothing goes by the name) on O:, or
# on D: when the developer types D at the question (their order: O first, D second) or O: is anything else (a disk, a
# DVD or USB drive, a network drive, a remembered one too), then on the next free letter: a drive that has its letter
# is never touched. Windows doesn't attach a scripted VHD again after a restart, so a startup task ("Orca Dev Drive",
# as SYSTEM) does; a VHDX left from before is only attached. Declined or failed (the elevated step's error shown, what
# it made removed), Windows 10 or Windows Server (Find-DevDrive's limits): $null, the profile folder.
# docs/windows.md, "The installer makes the Dev Drive".
function New-DevDrive {
    $format = Get-Command Format-Volume -ErrorAction SilentlyContinue
    if (-not $format -or -not $format.Parameters.ContainsKey('DevDrive')) { return $null }
    if ((Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 10 -ErrorAction SilentlyContinue).ProductType -ne 1) { return $null }
    $vhd = Join-Path $HOME '1valet\DevDrive.vhdx'
    $free = [math]::Floor((Get-Volume -DriveLetter $env:SystemDrive.Substring(0, 1)).SizeRemaining / 1GB)
    $taken = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1) }) +
        @(Get-ChildItem HKCU:\Network -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName.ToUpper() })
    $letters = @(@('O', 'D') + @(69..90 | ForEach-Object { [string][char]$_ }) | Where-Object { $taken -notcontains $_ } | Select-Object -Unique)
    $letter = $letters[0]
    $other = $null
    if (-not (Test-Path $vhd)) {
        if (-not $letter) { return $null }
        if ($free -lt 100) { Write-Host "     (no Dev Drive: it wants 100 GB free on $env:SystemDrive, there are $free)"; return $null }
        if ($letter -eq 'O' -and $letters -contains 'D') { $other = 'D' }
    }
    $size = [math]::Min(250, [math]::Floor($free / 2))
    $what = if (Test-Path $vhd) { "Attach the one in $vhd" } else { "Create one as ${letter}: (a virtual disk, $vhd, that takes space only as it fills, $size GB at most)" }
    Write-Host "Orca runs fastest from a Dev Drive, and this PC has none$(if ($letter -ne 'O') { ' (O: is another drive: left as it is)' })."
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
    $reply = (Read-Host "${what}? Windows asks to run it as administrator. [Y/n$(if ($other) { ", or $other for ${other}:" })]") -replace '[\x00-\x1f\x7f]', ''
    if ($reply.Trim() -match '^[nN]') { return $null }
    # Only the letter itself (D or D:): anything else but an n is a yes for O:.
    if ($other -and $reply.Trim() -match "^${other}:?$") { $letter = $other }
    $log = Join-Path $env:TEMP 'orca-devdrive.log'
    Remove-Item $log -ErrorAction SilentlyContinue
    # Its folder made here, not by the administrator, whose folders stay theirs (start.ps1, "Administrator").
    New-Item -ItemType Directory -Force (Split-Path $vhd) | Out-Null
    $quote = { param($text) "'" + ($text -replace "'", "''") + "'" }
    $mount = "-NoProfile -WindowStyle Hidden -Command `"Mount-DiskImage -ImagePath $(& $quote $vhd)`""
    $elevated = @'
$ErrorActionPreference = 'Stop'
$vhd = __VHD__
try {
    if (-not (Test-Path $vhd)) {
        $steps = Join-Path $env:TEMP 'orca-devdrive.txt'
        Set-Content $steps "create vdisk file=`"$vhd`" maximum=__MB__ type=expandable"
        try { diskpart /s $steps | Out-Null } finally { Remove-Item $steps }
        if (-not (Test-Path $vhd)) { throw 'diskpart created no virtual disk' }
        $made = $true
        Mount-DiskImage -ImagePath $vhd | Out-Null
        $disk = Get-DiskImage -ImagePath $vhd | Get-Disk
        Initialize-Disk -Number $disk.Number -PartitionStyle GPT
        $part = New-Partition -DiskNumber $disk.Number -UseMaximumSize
        $part | Format-Volume -DevDrive -NewFileSystemLabel 'Orca Drive' -Confirm:$false | Out-Null
        $part | Set-Partition -NewDriveLetter __LETTER__
    } elseif (-not (Get-DiskImage -ImagePath $vhd).Attached) { Mount-DiskImage -ImagePath $vhd | Out-Null }
    Register-ScheduledTask -TaskName 'Orca Dev Drive' -Force -User SYSTEM -RunLevel Highest -Trigger (New-ScheduledTaskTrigger -AtStartup) -Action (New-ScheduledTaskAction -Execute powershell.exe -Argument __MOUNT__) | Out-Null
} catch {
    Set-Content __LOG__ $_.Exception.Message
    if ($made) { Dismount-DiskImage -ImagePath $vhd -ErrorAction SilentlyContinue | Out-Null; Start-Sleep 2; Remove-Item $vhd -Force -ErrorAction SilentlyContinue }
}
'@
    $elevated = $elevated.Replace('__VHD__', (& $quote $vhd)).Replace('__MB__', [string]($size * 1024)).Replace('__LETTER__', "'$letter'").Replace('__MOUNT__', (& $quote $mount)).Replace('__LOG__', (& $quote $log))
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elevated))
    Write-Host "     answer Windows' administrator prompt (it may be behind this window: check the taskbar)"
    try { Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" }
    catch { Write-Host "     Windows' administrator prompt was declined or failed: $($_.Exception.Message)" }
    $dev = Find-DevDrive
    if ($dev) { Info "Dev Drive $dev ($vhd)"; return $dev }
    $why = if (Test-Path $log) { ": $(@(Get-Content $log)[0])" } else { '' }
    Remove-Item $log -ErrorAction SilentlyContinue
    Write-Host "     (no Dev Drive$why. Settings > System > Storage > Advanced storage settings > Disks & volumes > Create dev drive makes one; then tell Orca `"move Orca to my Dev Drive`")"
    return $null
}

Write-Host "Installing the $AppName"
Install-Git
$dir = $env:ONEVALET_DIR
if (-not $dir) {
    $dir = Join-Path $HOME '1valet\OneValet.Orchestrator'
    # A clone in the profile folder stays; else the Dev Drive's folder is the default (a clone there: no question),
    # the drive made on the developer's yes when there's none (New-DevDrive).
    $devDrive = $null
    if (-not (Test-Path (Join-Path $dir '.git'))) { $devDrive = Find-DevDrive; if (-not $devDrive) { $devDrive = New-DevDrive } }
    if ($devDrive) { $dir = "$devDrive\1valet\OneValet.Orchestrator" }
    if (-not (Test-Path (Join-Path $dir '.git'))) {
        # Keys pressed earlier (say, during the git install) mustn't become the answer: drop them, strip control
        # characters, and ask again when nothing usable is left.
        while ($true) {
            try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
            $raw = Read-Host "Install into ${dir}$(if ($devDrive) { ' (your Dev Drive)' })? (Enter, or type another folder)"
            $reply = ($raw -replace '\x1b\[[0-9;?]*[A-Za-z~]', '' -replace '[\x00-\x1f\x7f]', '').Trim()
            if (-not $raw) { break }
            if ($reply -match '^([A-Za-z]:\\|\\\\|~)') { $dir = $reply -replace '^~', $HOME; break }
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
