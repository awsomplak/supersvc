# 🛰️ SuperSvc: Advanced Supervisord Orchestrator for Windows
**Version: v2.3.0**

**SuperSvc** is a production-grade PowerShell orchestrator designed to bridge the architectural gaps when running [supervisor-win](https://github.com/alex9704/supervisor-win) on Windows. It provides a robust command-line interface (`svc`), environmental shims, and lifecycle management for complex service topologies.

---

## 🚀 Key Features

- **Environmental Shims**: Includes a native C# `env.exe` compiler to handle Unix-standard command execution transparently on Windows.
- **Automated Lifecycle**: Handles engine boot, node engagement, and graceful/forced service termination.
- **Log Management**: Scans configuration files to pre-verify and create required log directories, preventing startup failures.
- **Live Monitoring**: Real-time status dashboard and high-performance log tailing.
- **Native Encoding**: Enforces UTF-8 across the entire stack (Console, Python, and Engine) to support emojis and international characters.
- **Zero-Config Profile Integration**: Seamlessly registers a global `svc` command in your PowerShell profile.

---

## 🛠️ Bug Fixes & Improvements

SuperSvc specifically addresses several critical limitations and bugs found in the standard `supervisor-win` distribution:

### 1. Robust Environment Variable Support
In standard `supervisor-win`, using environment variables like `%(ENV_PHP_BINARY)s` inside a `command` definition often fails unless the absolute path is hardcoded.
- **Fix**: SuperSvc uses a native `env.exe` shim that correctly resolves and expands environment variables at execution time, allowing for portable Unix-style configurations.

### 2. Missing Log Directory Resolution
A common "silent failure" in `supervisor-win` occurs when a defined `stdout_logfile` or `stderr_logfile` points to a directory that doesn't yet exist. The engine will simply fail to start the process.
- **Fix**: SuperSvc performs a recursive configuration scan during the `start` sequence. It automatically creates any missing directories defined in your `.conf` files before the supervisor engine boots.

---

## 🏗️ Architecture

SuperSvc acts as a high-level wrapper around `supervisord` and `supervisorctl`. 

1. **Shim Layer**: Compiles a C# runner to mimic the Unix `env` command.
2. **Pre-flight Check**: Validates dependencies (Python, package binaries) and pre-allocates filesystem resources (log folders).
3. **Engine Core**: Manages the hidden `supervisord` process in the background.
4. **Command CLI**: Maps complex supervisor commands to intuitive, short PowerShell operations.

---

## 📦 Getting Started

### Prerequisites
- [Python 3.x](https://www.python.org/)
- PowerShell 5.1 or PowerShell Core

### Installation
1. Clone this repository into your project structure.
2. Run the initialization:
   ```powershell
   .\supervisor.ps1 setup
   ```
3. Register the global command (optional but recommended):
   ```powershell
   .\supervisor.ps1 install
   ```

---

## 🕹️ Usage & Commands

Once installed, use the `svc` command from anywhere:

| Command | Description |
| :--- | :--- |
| `svc start` | Boots the engine and all managed services. |
| `svc stop` | Gracefully shuts down services and the engine core. |
| `svc restart [all/name]` | Restarts the target service or all services. |
| `svc status` | Displays a detailed table of process health and uptimes. |
| `svc logs <name>` | Streams real-time logs from a specific process. |
| `svc watch` | Periodic refresh dashboard for live monitoring. |
| `svc reload` | Performs an atomic reload of the engine and config. |

### Forced Shutdown
In cases of unresponsive processes, use the `-Force` flag:
```powershell
svc stop -Force
```

### Process Group Management
SuperSvc supports standard supervisorctl group syntax. You can start, stop, or restart an entire group of processes at once:
```powershell
# Start all processes in the 'project-group'
svc start project-group:*

# Stop all processes in the 'project-group'
svc stop project-group:*

# Restart all processes in the 'project-group'
svc restart project-group:*
```

---

## 📂 Project Structure

- `supervisor.ps1`: The core orchestration logic.
- `conf.d/`: Drop your `.conf` files here for modular service management.
- `tmp/`: Stores runtime process IDs and temporary shims.
- `supervisord.conf`: Root configuration for the supervisor engine.

---

## 📄 License

This project is licensed under the [MIT License](LICENSE).

## 🤝 Contributing

Contributions are welcome! Please feel free to submit Pull Requests or open issues for feature requests and bug reports.
