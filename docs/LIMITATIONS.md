# Behavior and limitations

## Performance

Process count alone is not a performance measurement. Essential Windows, security, driver, remote-access, Steam, Discord, and active-game processes are protected. Apps may keep save prompts open or refuse to close. Reducing background work can help when it removes actual contention; the app does not promise the lowest possible process count on every PC.

CPU priority, affinity, cache purging, timer resolution, GPU scheduling, and NVIDIA presets are configurable experiments. They can improve, worsen, or leave a game unchanged. Realtime CPU priority is excluded; affinity selection is unavailable on multiple processor groups. OS policy and app visibility can affect timer requests. A standby cache is already reusable memory.

## Networking and capture

ICMP echo and TCP handshake tests measure different operations. A timeout is not necessarily gameplay packet loss. A process's observed TCP endpoint can be a login service, CDN, or telemetry endpoint. Not every installed game has a published reliable test server, and the app does not fabricate missing endpoints. These tests do not measure bandwidth.

PresentMon support depends on an installed compatible binary. Rendering measurements are not physical input-latency measurements. NVIDIA presets affect supported driver settings in eligible individual EXE profiles, not all in-game graphics.

## Restore and profiles

Session Restore, NVIDIA Restore, Windows preference Restore, and individual upstream tool undo operations are separate. Destructive cleanup and uninstall actions may have no undo. Imported settings profiles load selections; they do not automatically execute system changes. Some saved profiles can contain local EXE paths or server names; review exports before sharing them.

## Windows tools

The embedded Optimizer controls retain upstream OS-specific behavior. Available actions vary by Windows edition/version, privileges, installed apps, and hardware. They are not all automatically reversible. The app disables the standalone upstream updater/tray lifecycle; the combined release is updated as a unit.

The built-in refresh picker currently targets the primary display at its current resolution and color depth. It previews only modes Windows enumerates and requires confirmation. GPU-scheduling controls save a preference; effective support depends on the installed GPU/driver and a Windows restart.

## Battery mode (Framewell Laptop)

Battery savings depend on what runs in the background. A laptop whose power draw is dominated by the display (brightness, HDR, refresh rate) gains less, because battery mode deliberately leaves those alone. Energy impact shows processor and graphics activity only; display, Wi-Fi and storage power are not attributed to apps.

Efficiency mode is a Windows scheduling hint (EcoQoS). Its effect depends on the processor and Windows version. Processes that set their own power-throttling policy, elevated processes, and other users' processes are left alone, because the agent runs without administrator rights. Windows components under `%WINDIR%` are never changed.

A hidden app that must react instantly (hotkeys, macros, game overlays) can feel slower on battery. Add it under "Always full speed". Apps with a visible window, audio, or focus are released immediately.

HDR off on battery applies only to the built-in display and only when HDR is supported and on. The appearance guard changes two on-battery values of the active Windows power plan (Energy Saver threshold and brightness); if you switch plans, the other plan is not modified. The agent's start, status and stop have been checked on one ASUS laptop with AMD and NVIDIA graphics. Throttling, release, restore and recovery rules are covered by tests against a simulated system; long real-world battery runs have not been measured yet.

## Distribution

Framewell 3.1.1-rc1 is unsigned and has been checked on one Windows 11 PC. Windows 10, high-DPI layouts, non-NVIDIA systems, CPUs with more than 64 logical processors, administrator transitions, and anti-cheat interactions need broader real-world validation. Source and isolated test results provide evidence, not an independent audit or certification.

The portable download opens through Framewell.exe after the complete ZIP is extracted. Keep its app folder beside it. Supported launch prerequisites are Windows 11 x64, or Windows 10 version 1903 or later with .NET Framework 4.8+ and Windows PowerShell 5.1 available. This does not make optional tools such as PresentMon or a vendor GPU driver part of the download. Windows publisher/reputation checks still apply to this unsigned candidate.
