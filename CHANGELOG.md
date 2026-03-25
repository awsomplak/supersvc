# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.3.0] - 2026-03-25

### Added
- Professional `README.md` with detailed architecture and bug fix documentation.
- Built-in `env.exe` C# shim for robust environment variable expansion.
- Automated pre-creation of log directories via `Invoke-LogRotation`.
- Full support for supervisorctl group syntax (`group:*`) in `svc start/stop/restart`.
- Developer-friendly comments throughout the source code.

### Changed
- Refined `svc` command registration in PowerShell profiles to be more robust.
- Improved UTF-8 encoding stability for console output and Python execution.

## [2.2.0] - 2026-03-21

### Added
- Automated `svc` command installation option (`svc install`).
- Enhanced log rotation logic to use Supervisor's native size-based rotation.

## [2.1.0] - 2026-02-15

### Added
- Real-time monitoring dashboard (`svc watch`).
- Support for `svc logs` and `svc trace` to stream process output.

## [2.0.0] - 2026-01-10

### Added
- Modular configuration support via `conf.d/` directory.
- Support for `%(here)s` variable expansion in configuration files.
- Cross-platform detection for basic Windows and Linux compatibility.

### Changed
- Major refactor of the orchestration engine for better stability and error handling.

## [1.2.0] - 2025-11-20

### Added
- `svc status` and `svc list` commands for process inventory.
- Colored output for better log visibility.

## [1.1.0] - 2025-09-15

### Added
- Basic directory initialization (`conf.d`, `tmp`).
- Validation of system dependencies (Python, package binaries).

## [1.0.0] - 2025-07-01

### Added
- Initial release of the Supervisord Orchestrator.
- Core `svc start`, `svc stop`, and `svc restart` functionality.
- Basic background process management for `supervisord`.
