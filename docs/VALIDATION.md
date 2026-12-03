# Validation approach

The app uses isolated tests for state transitions, profile validation, API planning, UI handlers, packaging, and restoration behavior. Mutating operations are tested through mocks/fakes wherever practical. Native read-only checks inspect the actual Windows environment without applying optimization settings.

For the embedded integration, tests verify:

- All 16 Windows-tool sections expose actual controls inside a WPF/WinForms host.
- The hosted native window belongs to the same process; no standalone Optimizer process is launched.
- Construction avoids automatic tweak application and keeps the standalone updater/tray/autostart disabled.
- Native controls unload, reopen, and dispose with the host.
- Page/theme layouts render across the 33 themes, and new UI handlers call the expected interfaces through mocks.
- Advanced CPU/process plans validate targets and restoration conflicts without changing the test machine.
- Clean installation uses default profiles and excludes private development state; extracted source can build and package the app.

Relevant entry points include `Test-EmbeddedOptimizer.ps1`, `Test-V3-Publication.ps1`, other `Test-*.ps1` scripts, and isolated `test-results/*tests.ps1` sources. Generated results and machine-specific fixtures are not part of public source releases.

The test suite does not establish correctness of every upstream operation. Live administrator changes, display transitions, every driver write, every app shutdown/relaunch, and every Windows build have not all been exercised. Tests developed with AI assistance are disclosed in [AI_TRANSPARENCY.md](../AI_TRANSPARENCY.md).

Portable release validation also needs the actual Framewell.exe entry point from a fresh extraction, with support files under app and no developer-state directory. A PowerShell-hosted UI test alone does not establish that the public EXE starts correctly. Preflight error paths and a successful dashboard launch should be checked separately from system-changing features.

Version 3.2 adds Test-Updater.ps1 (31 checks for archive integrity, protected paths, portable/flat upgrades, state preservation and failed-copy rollback) and Test-ResponsiveUI.ps1 (6 checks for asynchronous dispatch, duplicate-job suppression, UI heartbeat, idle polling and cancellation). Test-PortableLauncher.ps1 covers 30 launch and preflight cases. Live UI checks include the dashboard, Settings/update status, Games, Performance and embedded Windows tools. These are functionality checks, not FPS benchmarks.

## Version 3.3 release checks

The workspace and settings-profile suites cover 35 and 44 isolated checks. They exercise theme/layout construction, saved widget choices, atomic persistence, malformed inputs, profile scopes, and diagnostic field exclusions. Background-read reliability adds 7 checks for timeouts, late-result suppression, recovery, callback failure, and closed-window behavior. The 13 console checks include an actual Windows GUI host with embedded PowerShell.

The updater suite now has 37 checks, including cancellation and actual download-body limits. Session/lifecycle, memory-worker, timer, companion integration, portable-launcher, and release-readiness suites run separately. Tests create isolated state; they do not activate Gaming Mode, stop personal apps, or apply live driver changes. The Windows CI workflow rebuilds and packages the application with a focused regression suite.

Public screenshots use demonstration data and an isolated state directory. Actual installed-app checks and a fresh extracted ZIP launch are separate from those previews. Checksums establish that release assets match the tested files; they do not constitute publisher signing or a security audit.
