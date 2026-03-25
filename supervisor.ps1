<#
.SYNOPSIS
    Advanced Supervisord Manager for Windows.
.DESCRIPTION
    A production-grade PowerShell orchestrator for supervisor-win. 
    Handles dynamic environment shims, log rotation, and robust process lifecycle management.

    DEVELOPER NOTE: This script acts as a wrapper around 'supervisord' and 'supervisorctl',
    abstracting away environmental complexities (like UTF-8 encoding and the lack of a native 'env' on Windows).
#>
[CmdletBinding()]
param(
    # The primary action to perform (e.g., start, stop, status)
    [Parameter(Position=0, Mandatory=$false)]
    [ValidateSet("start", "stop", "restart", "reload", "status", "list", "logs", "trace", "watch", "setup", "install", "help")]
    [string]$Action = "help",

    # The specific process name to target (optional, defaults to 'all' for some actions)
    [Parameter(Position=1, Mandatory=$false)]
    [string]$ProcessName = "",

    # Force the action (e.g., kill process at OS level)
    [Parameter(Mandatory=$false)]
    [switch]$Force
)

# --- 0. GLOBAL CONFIGURATION ---

# General configuration for the supervisord instance
$script:Version = "2.3.0"
$script:Config  = @{
    # Absolute path to the config file (defaults to the script's directory)
    ConfPath        = Join-Path $PSScriptRoot "supervisord.conf"
    # Name of the core process
    ProcessName     = "supervisord"
    LogPrefix       = "⚙️ "
    Encoding        = [System.Text.Encoding]::UTF8
    RetrySeconds    = 2
}

# Cross-platform environment detection (PowerShell 5.1 vs Core compatibility)
$script:HostWindows = ($env:OS -match "Windows_NT") -or ($PSVersionTable.Platform -match "Win32NT") -or ($PSVersionTable.PSVersion.Major -lt 6)
$script:HostLinux   = ($PSVersionTable.OS -match "Linux") -or (-not $script:HostWindows -and -not ($env:HOME -match "^/Users/"))
$script:HostMacOS   = ($PSVersionTable.OS -match "Darwin") -or ($env:HOME -match "^/Users/")

# Ensure the console and Python processes use UTF-8 to avoid encoding issues with logs and characters
[Console]::OutputEncoding = $script:Config.Encoding
$env:PYTHONIOENCODING = "utf-8"
$env:PYTHONUTF8 = "1"

# --- 1. CORE HELPERS ---

# Writes a formatted log message to the terminal with colors and timestamps
function Write-Log {
    param(
        [Parameter(Mandatory=$true)] [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "SUCCESS", "DEBUG")] [string]$Level = "INFO"
    )
    $color = switch($Level) {
        "INFO"    { "Gray" }
        "WARN"    { "Yellow" }
        "ERROR"   { "Red" }
        "SUCCESS" { "Green" }
        "DEBUG"   { "DarkGray" }
    }
    $timestamp = Get-Date -Format "HH:mm:ss"
    $prefix = switch($Level) {
        "INFO"    { "ℹ️ " }
        "WARN"    { "⚠️ " }
        "ERROR"   { "❌ " }
        "SUCCESS" { "✅ " }
        "DEBUG"   { "🔍 " }
    }
    Write-Host "[$timestamp] $prefix $Message" -ForegroundColor $color
}

# Warns if the script isn't running with elevated privileges (needed for some system-level process interactions)
function Assert-Administrator {
    if ($script:HostWindows) {
        $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            Write-Log "Administrative privileges highly recommended for process management." "WARN"
        }
    } else {
        if ((& id -u) -ne 0) {
            Write-Log "Root privileges (sudo) recommended for process management." "WARN"
        }
    }
}

# Verifies that Python, supervisor-win, and the required executables are available in the PATH
function Assert-Dependencies {
    # 1. Identify which Python executable to use
    $py = if (Get-Command python -ErrorAction SilentlyContinue) { "python" }
          elseif (Get-Command python3 -ErrorAction SilentlyContinue) { "python3" }
          else { $null }

    if (-not $py) {
        Write-Log "Python not found in system PATH." "ERROR"
        exit 1
    }

    # 2. Check if 'supervisor-win' package is installed via pip
    try {
        $packages = & $py -m pip list --format json | ConvertFrom-Json
        $hasSvcWin = $packages | Where-Object { $_.name -eq "supervisor-win" }
        if (-not $hasSvcWin) {
            Write-Log "Package 'supervisor-win' not found. Run 'svc setup' to install." "WARN"
        }
    } catch {
        Write-Log "Failed to verify Python packages." "WARN"
    }

    # 3. Ensure core supervisor executables are mapped in PATH
    foreach ($cmd in "supervisord", "supervisorctl") {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
            Write-Log "Executable '$cmd' not found. Ensure Python scripts folder is in PATH." "ERROR"
            exit 1
        }
    }
    return $py
}

# Verifies that the supervisor configuration file exists
function Assert-Config {
    if (-not (Test-Path $script:Config.ConfPath)) {
        Write-Log "Configuration not found: $($script:Config.ConfPath)" "ERROR"
        exit 1
    }
}

# Compiles a native C# 'env.exe' shim for Windows.
# This mimics the behavior of the Unix 'env' command, allowing shell scripts 
# (like .sh scripts used in programs) to execute transparently on Windows.
function Initialize-EnvWrapper {
    if (-not $script:HostWindows) { return } # Native 'env' already exists on Unix-like systems
    $envExePath = Join-Path $PSScriptRoot "env.exe"
    
    if (-not (Test-Path -LiteralPath $envExePath)) {
        Write-Log "Building native 'env' shim for cross-platform compatibility..." "INFO"
        
        # The C# source simply takes arguments, launches the first one as a process,
        # and forwards the output. It also strips ANSI escape codes for cleaner logs.
        $source = @'
using System;
using System.Diagnostics;
using System.Linq;
using System.Text.RegularExpressions;

class EnvRunner {
    static int Main(string[] args) {
        if (args.Length == 0) return 0;
        Console.OutputEncoding = System.Text.Encoding.UTF8;
        var p = new Process();
        p.StartInfo.FileName = args[0];
        p.StartInfo.Arguments = string.Join(" ", args.Skip(1).Select(a => (a.Contains(" ") || a.Contains("\"")) ? "\"" + a.Replace("\"", "\\\"") + "\"" : a));
        p.StartInfo.UseShellExecute = false;
        p.StartInfo.CreateNoWindow = true;
        p.StartInfo.RedirectStandardOutput = true;
        p.StartInfo.RedirectStandardError = true;
        p.StartInfo.StandardOutputEncoding = System.Text.Encoding.UTF8;
        p.StartInfo.StandardErrorEncoding = System.Text.Encoding.UTF8;
        var ansiRegex = new Regex(@"\x1B\[[0-9;]*[a-zA-Z]");
        p.OutputDataReceived += (s, e) => { if (e.Data != null) { Console.Out.WriteLine(ansiRegex.Replace(e.Data, "")); Console.Out.Flush(); } };
        p.ErrorDataReceived += (s, e) => { if (e.Data != null) { Console.Error.WriteLine(ansiRegex.Replace(e.Data, "")); Console.Error.Flush(); } };
        try {
            p.Start();
            p.BeginOutputReadLine();
            p.BeginErrorReadLine();
            p.WaitForExit();
            return p.ExitCode;
        } catch (Exception ex) {
            Console.Error.WriteLine("Error: " + ex.Message);
            return 1;
        }
    }
}
'@
        # Locate the C# compiler (csc.exe) within the .NET Framework installation
        $csc = Get-ChildItem "C:\Windows\Microsoft.NET\Framework64\v*\csc.exe" `
               | Sort-Object -Property { [version]($_.Directory.Name -replace '^v','') } -Descending `
               | Select-Object -ExpandProperty FullName -First 1

        if ($csc -and (Test-Path $csc)) {
            $sourceFile = Join-Path $env:TEMP "env_build_$(Get-Random).cs"
            $source | Out-File -FilePath $sourceFile -Encoding UTF8
            & $csc /out:$envExePath $sourceFile /nologo /optimize | Out-Null
            Remove-Item $sourceFile -ErrorAction SilentlyContinue
            Write-Log "Shim successfully compiled." "SUCCESS"
        } else {
            # Fallback to a simple batch script if no C# compiler is available
            Write-Log "C# Compiler not found. Falling back to env.bat wrapper." "WARN"
            "@echo off`r`ncall %*" | Out-File -FilePath (Join-Path $PSScriptRoot "env.bat") -Encoding ASCII
        }
    }
    
    # Temporarily add current directory to PATH so 'env' can be invoked by subprocesses
    if ($env:PATH -notmatch [regex]::Escape($PSScriptRoot)) {
        $env:PATH = "$PSScriptRoot;$env:PATH"
    }
}

# Creates necessary subdirectories (like log folders) if they don't exist
function Initialize-Directories {
    Write-Log "Initializing local environment..." "DEBUG"
    $dirs = @("conf.d", "tmp")
    foreach ($d in $dirs) {
        $path = Join-Path $PSScriptRoot $d
        if (-not (Test-Path $path)) {
            Write-Log "Creating missing directory: $d" "INFO"
            New-Item -ItemType Directory -Path $path -Force | Out-Null
        }
    }
    # Security Cleanup: Remove literal '%(here)s' directory created by previous bugs in path resolution
    $badPath = Join-Path $PSScriptRoot "%(here)s"
    if (Test-Path -LiteralPath $badPath) {
        Write-Log "Cleaning up incorrectly created versioning directory..." "WARN"
        Remove-Item -LiteralPath $badPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Scans configuration files, resolves paths, and ensures log directories exist before start.
# This prevents supervisor from failing due to missing log folders.
function Invoke-LogRotation {
    Write-Log "Verifying log environment..." "DEBUG"
    try {
        $confDir = Split-Path -Path $script:Config.ConfPath -Parent
        $files = @($script:Config.ConfPath)
        $files += Get-ChildItem -Path (Join-Path $confDir "conf.d\*.conf") -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName

        foreach ($file in $files) {
            $currentFileDir = Split-Path $file -Parent
            Get-Content $file | ForEach-Object {
                if ($_ -match "^\s*(?:stdout_logfile|stderr_logfile|logfile)\s*=\s*(.*?)\s*(?:;.*)?$") {
                    $rawPath = $Matches[1].Trim(' "''')
                    # Expand Supervisor variables like %(here)s before resolving the path
                    $expandedPath = $rawPath -replace "%\(here\)s", $currentFileDir
                    
                    if ($expandedPath -and $expandedPath -notmatch "^(AUTO|NONE|syslog)$") {
                        $fullPath = [System.IO.Path]::GetFullPath($expandedPath)
                        $dir = Split-Path $fullPath -Parent
                        if (-not (Test-Path $dir)) {
                            Write-Log "Creating log directory: $dir" "INFO"
                            New-Item -ItemType Directory -Path $dir -Force | Out-Null
                        }
                    }
                }
            }
        }
    } catch {
        Write-Log "Log rotation check failed: $($_.Exception.Message)" "WARN"
    }
}

# Reads the supervisord.conf to find the configured PID file path
function Get-PidPath {
    try {
        $conf = Get-Content $script:Config.ConfPath
        $line = $conf | Where-Object { $_ -match "^\s*pidfile\s*=\s*(.*?)\s*(?:;.*)?$" }
        if ($line -match "pidfile\s*=\s*(.*?)\s*(?:;.*)?$") {
            $raw = $Matches[1].Trim(' "''')
            $here = Split-Path $script:Config.ConfPath -Parent
            $expanded = $raw -replace "%\(here\)s", $here
            return [System.IO.Path]::GetFullPath($expanded)
        }
    } catch { }
    return $null
}

# Checks if the supervisord process is currently running
function Get-SupervisorStatus {
    $isRunning = Get-Process -Name $script:Config.ProcessName -ErrorAction SilentlyContinue
    if (-not $isRunning) { return $null }
    return $isRunning
}

# --- 2. COMMAND ACTIONS ---

# Displays alphabetical help and command descriptions
function Show-HelpMenu {
    Write-Host "`n--- 🛰️  Supervisord Orchestrator v2.3 ---" -ForegroundColor Cyan
    Write-Host "Usage: " -NoNewline; Write-Host "svc <action> [ProcessName] [-Force]`n" -ForegroundColor Yellow
    $commands = @(
        @{Cmd="start";   Desc="Check dependencies and boot engine/nodes"},
        @{Cmd="stop";    Desc="Gracefully (or forced) shutdown services"},
        @{Cmd="restart"; Desc="Restart target service or 'all'"},
        @{Cmd="reload";  Desc="Full hot-reload of the supervisor daemon"},
        @{Cmd="status";  Desc="Quick view of process health"},
        @{Cmd="list";    Desc="Detailed process inventory"},
        @{Cmd="watch";   Desc="Real-time dashboard (Ctrl+C to stop)"},
        @{Cmd="logs";    Desc="Tail live logger stream"},
        @{Cmd="setup";   Desc="Verify system and dependency state"},
        @{Cmd="install"; Desc="Register 'svc' globally in your Profile"}
    )
    $commands | ForEach-Object {
        Write-Host "  $($_.Cmd.PadRight(10))" -NoNewline -ForegroundColor White
        Write-Host "- $($_.Desc)" -ForegroundColor Gray
    }
    Write-Host "`n  Version: v$($script:Version) (Windows & Linux Compatible)" -ForegroundColor DarkGray
    Write-Host ""
}

# Performs initial installation and setup of system dependencies
function Invoke-Setup {
    Write-Log "Initializing System Setup..." "INFO"
    Initialize-Directories
    $py = Assert-Dependencies
    Initialize-EnvWrapper
    Write-Log "Verifying Python dependencies..." "DEBUG"
    # Ensure supervisor-win and legacy tools are available for process management
    & $py -m pip install supervisor-win "setuptools<70.0.0" pyasyncore pyasynchat | Out-Null
    Write-Log "System stands ready." "SUCCESS"
}

# Registers the 'svc' command globally by adding a function to the user's PowerShell profile.
# This allows running 'svc' from any directory.
function Invoke-Install {
    Write-Log "Automating global 'svc' registration..." "INFO"
    
    # Check if 'svc' already exists to avoid duplicate definitions
    $existing = Get-Command svc -ErrorAction SilentlyContinue
    if ($existing) {
        $isOurs = ($existing.Definition -match [regex]::Escape($PSCommandPath)) -or ($existing.Source -match [regex]::Escape($PSCommandPath))
        if (-not $isOurs) {
            Write-Log "Conflict: 'svc' is already registered as a $($existing.CommandType) by another tool." "WARN"
            Write-Log "Source: $($existing.Source)" "DEBUG"
            Write-Log "Proceeding will update your profile, but the current session remains unchanged." "INFO"
        } else {
            Write-Log "'svc' is already active in the current session." "DEBUG"
        }
    }

    # Resolve profile paths - CurrentUserAllHosts is preferred for persistence
    $genericPath = if ($PROFILE.CurrentUserAllHosts) { $PROFILE.CurrentUserAllHosts } else { Join-Path (Split-Path $PROFILE -Parent) "profile.ps1" }
    $hostPath    = if ($PROFILE.CurrentUserCurrentHost) { $PROFILE.CurrentUserCurrentHost } else { $PROFILE }

    $profileDir = Split-Path $genericPath -Parent
    if (-not (Test-Path $profileDir)) {
        New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
    }

    $markerStart = "# [svc-start]"
    $markerEnd   = "# [svc-end]"
    $functionDef = @"
$markerStart
function svc {
    & "$PSCommandPath" @args
}
$markerEnd
"@

    # Remove old/host-specific versions of the 'svc' function
    if (Test-Path $hostPath) {
        $hostContent = Get-Content $hostPath -Raw
        if ($hostContent -match "function svc") {
            Write-Log "Cleaning up host-specific profile..." "DEBUG"
            $cleaned = $hostContent -replace "(?s)$([regex]::Escape($markerStart)).*?$([regex]::Escape($markerEnd))", ""
            $cleaned = $cleaned -replace "(?s)function svc\s*\{.*?\}", "" # Legacy cleanup
            $cleaned.Trim() | Out-File -FilePath $hostPath -Encoding UTF8
        }
    }

    # Inject the function definition into the profile
    try {
        if (Test-Path $genericPath) {
            $genericContent = Get-Content $genericPath -Raw
            if ($genericContent -match [regex]::Escape($markerStart)) {
                Write-Log "Updating service path in profile.ps1..." "DEBUG"
                $updated = $genericContent -replace "(?s)$([regex]::Escape($markerStart)).*?$([regex]::Escape($markerEnd))", $functionDef
                $updated.Trim() | Out-File -FilePath $genericPath -Encoding UTF8
            } else {
                Write-Log "Registering 'svc' in profile.ps1..." "DEBUG"
                $functionDef | Out-File -FilePath $genericPath -Append -Encoding UTF8
            }
        } else {
            Write-Log "Creating and registering 'svc' in profile.ps1..." "DEBUG"
            $functionDef | Out-File -FilePath $genericPath -Encoding UTF8
        }
        Write-Log "Global 'svc' successfully registered at: $genericPath" "SUCCESS"
        Write-Log "Please restart your PowerShell session to use 'svc' from any directory." "INFO"
    } catch {
        Write-Log "Registration failed: $($_.Exception.Message)" "ERROR"
    }
}

# Queries the supervisor daemon and presents a pretty-printed table of managed processes
function Show-ProcessList {
    param([switch]$Raw)
    $proc = Get-SupervisorStatus
    if (-not $proc) { Write-Log "Engine Offline. Run 'svc start'." "WARN"; return }

    if ($Raw) { supervisorctl -c $script:Config.ConfPath status; return }

    $data = supervisorctl -c $script:Config.ConfPath status
    if (-not $data) { Write-Log "No processes registered." "INFO"; return }

    Write-Host "`n--- Managed Process Inventory ---" -ForegroundColor Cyan
    $format = "{0,-40} {1,-12} {2}"
    Write-Host ([string]::Format($format, "IDENTIFIER", "STATE", "UPTIME/DETAILS")) -ForegroundColor White
    Write-Host ("-" * 80) -ForegroundColor DarkGray

    $data | ForEach-Object {
        if ($_ -match '^(\S+)\s+(\S+)\s+(.+)$') {
            $name = $Matches[1]; $status = $Matches[2]; $details = $Matches[3].Trim()
            $color = switch($status) { "RUNNING" {"Green"}; "STARTING" {"Yellow"}; "STOPPED" {"Red"}; "EXITED" {"DarkRed"}; Default {"Gray"} }
            Write-Host ([string]::Format($format, $name, $status, $details)) -ForegroundColor $color
        }
    }
    Write-Host ""
}

# --- 3. MAIN EXECUTION ---

$currentProcess = Get-SupervisorStatus

# Routing logic based on the $Action parameter
switch ($Action) {
    "help" { Show-HelpMenu }
    
    "setup" { Invoke-Setup }

    "install" { Invoke-Install }

    # Boots the engine and starts nodes
    "start" {
        Assert-Administrator
        Initialize-Directories
        Assert-Config
        Assert-Dependencies | Out-Null
        Initialize-EnvWrapper
        Invoke-LogRotation

        if ($currentProcess) {
            Write-Log "Engine already active (PID: $($currentProcess.Id))." "WARN"
        } else {
            Write-Log "Booting Supervisord Core..." "INFO"
            # Start supervisord in the background without a window
            Start-Process supervisord -ArgumentList "-c `"$($script:Config.ConfPath)`"" -WindowStyle Hidden
            Start-Sleep -Seconds $script:Config.RetrySeconds
        }

        # If a process name is provided, start it explicitly. Otherwise, supervisor relies on autostart flags.
        if ($ProcessName) {
            Write-Log "Engaging managed node(s): $ProcessName..." "INFO"
            supervisorctl -c $script:Config.ConfPath start $ProcessName | Out-Null
        }

        Show-ProcessList | Out-Null
    }

    # Stops managed nodes or the entire engine
    "stop" {
        if (-not $currentProcess) { Write-Log "Engine is already offline." "SUCCESS"; return }
        $target = if ($ProcessName) { $ProcessName } else { "all" }

        if ($Force) {
            # Brutal shutdown: Query PID from supervisorctl and kill them directly via OS
            Write-Log "BRUTAL: Force killing $target at OS level..." "ERROR"
            $status = supervisorctl -c $script:Config.ConfPath status $target
            $status | ForEach-Object { if ($_ -match "pid\s+(\d+)") { Stop-Process -Id $Matches[1] -Force -ErrorAction SilentlyContinue } }
            if ($target -ne "all") { supervisorctl -c $script:Config.ConfPath stop $target | Out-Null }
        } else {
            # Graceful shutdown via supervisorctl protocols
            Write-Log "Gracefully stopping $target..." "WARN"
            if ($target -eq "all") { supervisorctl -c $script:Config.ConfPath shutdown }
            else { supervisorctl -c $script:Config.ConfPath stop $target }
        }

        # If 'all' was stopped, ensure the core supervisord process is also dead and cleanup PID
        if ($target -eq "all") {
            Start-Sleep -Seconds 2
            if (Get-SupervisorStatus) { 
                Write-Log "Ensuring core termination..." "DEBUG"
                Stop-Process -Name $script:Config.ProcessName -Force -ErrorAction SilentlyContinue 
            }
            # Clean up PID file to prevent "stale PID" errors on next boot
            $pidPath = Get-PidPath
            if ($pidPath -and (Test-Path $pidPath)) {
                Write-Log "Removing stale PID file: $(Split-Path $pidPath -Leaf)" "DEBUG"
                Remove-Item $pidPath -Force -ErrorAction SilentlyContinue
            }
            Write-Log "Engine offline." "SUCCESS"
        }
    }

    "restart" {
        if (-not $currentProcess) { Write-Log "Start engine first." "ERROR"; return }
        $target = if ($ProcessName) { $ProcessName } else { "all" }
        Write-Log "Restarting target: $target" "INFO"
        supervisorctl -c $script:Config.ConfPath restart $target
    }

    # Hot-reload: stops everything and starts it back up
    "reload" {
        Write-Log "Performing atomic engine reload..." "INFO"
        & $PSCommandPath stop
        & $PSCommandPath start
    }

    "status" { Show-ProcessList -Raw }
    "list"   { Show-ProcessList }

    # Tail command for real-time log monitoring
    "logs" {
        if (-not $ProcessName) { Write-Log "Usage: svc logs <name>" "ERROR"; return }
        supervisorctl -c $script:Config.ConfPath tail -f $ProcessName
    }

    # Last 100 lines trace
    "trace" {
        if (-not $ProcessName) { Write-Log "Usage: svc trace <name>" "ERROR"; return }
        supervisorctl -c $script:Config.ConfPath tail -100 $ProcessName
    }

    # Auto-refreshing dashboard
    "watch" {
        if (-not $currentProcess) { Write-Log "Engine Offline." "ERROR"; return }
        try {
            while ($true) {
                Clear-Host
                Write-Host "🕒 Last Refresh: $(Get-Date -Format 'HH:mm:ss')" -ForegroundColor Gray
                Show-ProcessList
                Write-Host "Press Ctrl+C to exit dashboard..." -ForegroundColor DarkGray
                Start-Sleep -Seconds 5
            }
        } catch { }
    }
}