// Framewell Laptop battery agent. C# 5 / .NET Framework 4.8 compatible.
// On battery it moves background work into Windows efficiency mode (EcoQoS)
// and restores every change when power returns. It never changes power plans,
// refresh rate, brightness, transparency or animations.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Framewell battery agent")]
[assembly: System.Reflection.AssemblyProduct("Framewell")]
[assembly: System.Reflection.AssemblyVersion("3.4.0.0")]
[assembly: System.Reflection.AssemblyFileVersion("3.4.0.0")]

namespace Framewell.Battery {
    public sealed class Policy {
        public int Version { get; set; }
        public bool Automatic { get; set; }
        public bool Efficiency { get; set; }
        public bool IgnoreTimers { get; set; }
        public bool Maximum { get; set; }
        public bool ProtectAudio { get; set; }
        public bool HdrOffOnBattery { get; set; }
        public int GraceSeconds { get; set; }
        public string[] Exclusions { get; set; }
        public Policy() {
            Version = 1; Automatic = false; Efficiency = true; IgnoreTimers = true; Maximum = false;
            ProtectAudio = true; HdrOffOnBattery = false; GraceSeconds = 8; Exclusions = new string[0];
        }
        public Policy Normalized() {
            var copy = (Policy)MemberwiseClone();
            if (copy.GraceSeconds < 2) copy.GraceSeconds = 2;
            if (copy.GraceSeconds > 120) copy.GraceSeconds = 120;
            copy.Exclusions = (Exclusions ?? new string[0])
                .Where(x => !String.IsNullOrWhiteSpace(x))
                .Select(x => Path.GetFileName(x.Trim()).ToLowerInvariant())
                .Where(x => x.EndsWith(".exe", StringComparison.Ordinal) && x.Length < 128)
                .Distinct().Take(200).ToArray();
            return copy;
        }
    }

    public sealed class ProcessView {
        public int Id;
        public int ParentId;
        public int SessionId;
        public string Name;          // lower-case file name
        public string Path;          // full image path; family key
        public long StartTicks;
    }

    public sealed class ThrottleState {
        public uint ControlMask;
        public uint StateMask;
        public string Priority;
    }

    public sealed class JournalEntry {
        public int ProcessId { get; set; }
        public string Path { get; set; }
        public long StartTicks { get; set; }
        public uint ControlMask { get; set; }
        public uint StateMask { get; set; }
        public string Priority { get; set; }
        public string AppliedPriority { get; set; }
    }

    public sealed class Journal {
        public int Version { get; set; }
        public List<JournalEntry> Entries { get; set; }
        public bool HdrTurnedOff { get; set; }
        public uint HdrAdapterLow { get; set; }
        public int HdrAdapterHigh { get; set; }
        public uint HdrTarget { get; set; }
        public Journal() { Version = 1; Entries = new List<JournalEntry>(); }
    }

    public sealed class ThrottledApp {
        public string Name { get; set; }
        public string Path { get; set; }
        public int Processes { get; set; }
    }

    public sealed class AgentStatus {
        public int Version { get; set; }
        public bool Running { get; set; }
        public bool Automatic { get; set; }
        public bool OnBattery { get; set; }
        public bool Active { get; set; }
        public int ProcessesInEfficiency { get; set; }
        public int ProtectedVisible { get; set; }
        public int ProtectedAudio { get; set; }
        public bool HdrTurnedOff { get; set; }
        public string Message { get; set; }
        public string UpdatedUtc { get; set; }
        public List<ThrottledApp> Apps { get; set; }
        public AgentStatus() { Version = 1; Apps = new List<ThrottledApp>(); Message = ""; }
    }

    // Everything the engine needs from Windows, so tests can supply a fake system.
    public interface ISystem {
        IList<ProcessView> Processes();
        int CurrentSession();
        int CurrentProcessId();
        ISet<int> VisibleWindowProcesses();
        int ForegroundProcess();
        ISet<int> AudioProcesses();        // null when audio state cannot be read
        ThrottleState Read(ProcessView process);   // null when unavailable
        bool Write(ProcessView process, ThrottleState state);
        bool OnBattery();
        HdrDisplay InternalHdr();
        void SetHdr(HdrDisplay display, bool enabled);
    }

    public sealed class Engine {
        public const uint ExecutionSpeed = 1, IgnoreTimerResolution = 4;
        static readonly HashSet<string> ProtectedNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            // Windows shell, session and input infrastructure.
            "explorer.exe","dwm.exe","csrss.exe","winlogon.exe","sihost.exe","ctfmon.exe","textinputhost.exe","tabtip.exe",
            "shellexperiencehost.exe","startmenuexperiencehost.exe","searchhost.exe","searchapp.exe","lockapp.exe","logonui.exe",
            "applicationframehost.exe","runtimebroker.exe","fontdrvhost.exe","dllhost.exe","svchost.exe","taskhostw.exe","userinit.exe",
            "consent.exe","smartscreen.exe","conhost.exe","openconsole.exe","wudfhost.exe","audiodg.exe","systemsettings.exe","taskmgr.exe",
            "widgets.exe","widgetservice.exe","shellhost.exe","peopleexperiencehost.exe","windowsinternal.composableshell.experiences.textinput.inputapp.exe",
            // Accessibility.
            "narrator.exe","magnify.exe","osk.exe","atbroker.exe","nvda.exe",
            // Security.
            "securityhealthsystray.exe","securityhealthservice.exe","msmpeng.exe","nissrv.exe","mpdefendercoreservice.exe",
            // Laptop control and power tools stay responsive.
            "ghelper.exe","armourycrate.exe","armourycrate.service.exe","asusoptimization.exe","atkosd2.exe",
            // Framewell itself.
            "gamingmode.exe","framewell.exe","framewell.batteryagent.exe","framewell.updater.exe"
        };
        static readonly string[] ProtectedPrefixes = { "wacos", "powertoys", "autohotkey", "rtkaud", "nahimic", "realtek" };

        readonly ISystem system;
        readonly Func<DateTime> clock;
        Policy policy = new Policy();
        Journal journal = new Journal();
        readonly Dictionary<string, DateTime> lastExempt = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
        readonly HashSet<string> unavailable = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string hdrError;
        public bool Active { get; private set; }
        public AgentStatus Status { get; private set; }
        public event Action JournalChanged;

        public Engine(ISystem system, Func<DateTime> clock) {
            this.system = system; this.clock = clock ?? (() => DateTime.UtcNow);
            Status = new AgentStatus { Running = true };
        }

        public Journal CurrentJournal { get { return journal; } }
        public Policy CurrentPolicy { get { return policy; } }

        public void SetPolicy(Policy value) { policy = (value ?? new Policy()).Normalized(); }

        public static string Key(ProcessView process) { return process.Id + "|" + process.StartTicks; }

        public static bool IsProtectedName(string name) {
            if (String.IsNullOrEmpty(name)) return true;
            if (ProtectedNames.Contains(name)) return true;
            foreach (var prefix in ProtectedPrefixes) if (name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        static bool IsWindowsComponent(string path) {
            string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            if (String.IsNullOrEmpty(windows)) return false;
            return path.StartsWith(windows.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
        }

        // Recover from a previous agent that ended without restoring its changes.
        public int Recover(Journal saved) {
            if (saved == null) return 0;
            int restored = 0;
            var live = system.Processes().ToDictionary(p => p.Id);
            foreach (var entry in saved.Entries ?? new List<JournalEntry>()) {
                ProcessView process;
                if (!live.TryGetValue(entry.ProcessId, out process) || process.StartTicks != entry.StartTicks ||
                    !String.Equals(process.Path, entry.Path, StringComparison.OrdinalIgnoreCase)) continue;
                if (RestoreEntry(process, entry)) restored++;
            }
            if (saved.HdrTurnedOff) {
                try {
                    var display = system.InternalHdr();
                    if (display != null && display.AdapterLow == saved.HdrAdapterLow && display.AdapterHigh == saved.HdrAdapterHigh &&
                        display.TargetId == saved.HdrTarget && display.Supported && !display.Enabled) system.SetHdr(display, true);
                } catch { }
            }
            return restored;
        }

        // One evaluation pass. Cheap enough to run on every relevant window event.
        public void Evaluate() {
            bool battery = system.OnBattery();
            bool shouldRun = policy.Automatic && battery;
            if (!shouldRun) {
                if (Active || journal.Entries.Count > 0 || journal.HdrTurnedOff) RestoreAll();
                Active = false;
                UpdateStatus(battery, 0, 0, policy.Automatic ? (battery ? "" : "Plugged in. Battery mode is waiting.") : "Automatic battery mode is off.");
                return;
            }
            Active = true;
            hdrError = null;
            ApplyHdr();
            if (!policy.Efficiency) {
                if (journal.Entries.Count > 0) RestoreProcesses(e => true);
                UpdateStatus(true, 0, 0, "On battery. Background efficiency is off.");
                return;
            }
            DateTime now = clock();
            int session = system.CurrentSession(), self = system.CurrentProcessId();
            var processes = system.Processes();
            var byId = new Dictionary<int, ProcessView>();
            foreach (var p in processes) byId[p.Id] = p;
            var exemptPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var seeds = new List<ProcessView>();
            int visibleCount = 0, audioCount = 0;
            ProcessView foreground;
            if (byId.TryGetValue(system.ForegroundProcess(), out foreground) && foreground.Path != null) { exemptPaths.Add(foreground.Path); seeds.Add(foreground); }
            foreach (int id in system.VisibleWindowProcesses()) {
                ProcessView p;
                if (byId.TryGetValue(id, out p) && p.Path != null) { seeds.Add(p); if (exemptPaths.Add(p.Path)) visibleCount++; }
            }
            if (policy.ProtectAudio) {
                var audio = system.AudioProcesses();
                if (audio != null) foreach (int id in audio) {
                    ProcessView p;
                    if (byId.TryGetValue(id, out p) && p.Path != null) { seeds.Add(p); if (exemptPaths.Add(p.Path)) audioCount++; }
                }
            }
            // Helpers of an app the user can see or hear (renderers, web helpers, terminals)
            // stay at full speed too. Shell processes do not pass this on, or every app
            // started from the desktop would be exempt.
            var exemptIds = Descendants(processes, seeds.Where(s => !IsProtectedName(s.Name)));
            foreach (var path in exemptPaths) lastExempt[path] = now;
            var exclusions = new HashSet<string>(policy.Exclusions ?? new string[0], StringComparer.OrdinalIgnoreCase);
            var wanted = new Dictionary<string, ProcessView>();
            foreach (var p in processes) {
                if (p.Id == self || p.SessionId != session || p.Path == null) continue;
                if (IsProtectedName(p.Name) || exclusions.Contains(p.Name) || IsWindowsComponent(p.Path)) continue;
                if (exemptPaths.Contains(p.Path) || exemptIds.Contains(p.Id)) continue;
                DateTime seen;
                if (lastExempt.TryGetValue(p.Path, out seen) && (now - seen).TotalSeconds < policy.GraceSeconds) continue;
                wanted[Key(p)] = p;
            }
            // Release first: anything journaled that is no longer eligible.
            RestoreProcesses(e => !wanted.ContainsKey(e.ProcessId + "|" + e.StartTicks));
            var journaled = new HashSet<string>(journal.Entries.Select(e => e.ProcessId + "|" + e.StartTicks));
            bool changed = false;
            foreach (var pair in wanted) {
                if (journaled.Contains(pair.Key) || unavailable.Contains(pair.Key)) continue;
                if (Throttle(pair.Value)) changed = true; else unavailable.Add(pair.Key);
            }
            // Forget dead processes so the journal never targets a reused PID.
            int removed = journal.Entries.RemoveAll(e => { ProcessView p; return !byId.TryGetValue(e.ProcessId, out p) || p.StartTicks != e.StartTicks; });
            unavailable.RemoveWhere(k => { int id = Int32.Parse(k.Split('|')[0]); ProcessView p; return !byId.TryGetValue(id, out p) || Key(p) != k; });
            foreach (var path in lastExempt.Keys.ToList()) if ((now - lastExempt[path]).TotalMinutes > 30) lastExempt.Remove(path);
            if (changed || removed > 0) OnJournalChanged();
            UpdateStatus(true, visibleCount, audioCount, "");
        }

        // A child is only accepted when it started after its parent, so a reused
        // parent PID never adopts unrelated processes.
        public static HashSet<int> Descendants(IList<ProcessView> processes, IEnumerable<ProcessView> roots) {
            var children = new Dictionary<int, List<ProcessView>>();
            foreach (var p in processes) {
                if (p.ParentId <= 0 || p.ParentId == p.Id) continue;
                List<ProcessView> list;
                if (!children.TryGetValue(p.ParentId, out list)) children[p.ParentId] = list = new List<ProcessView>();
                list.Add(p);
            }
            var result = new HashSet<int>();
            var queue = new Queue<ProcessView>(roots);
            while (queue.Count > 0) {
                var parent = queue.Dequeue();
                List<ProcessView> list;
                if (!children.TryGetValue(parent.Id, out list)) continue;
                foreach (var child in list) if (child.StartTicks >= parent.StartTicks && result.Add(child.Id)) queue.Enqueue(child);
            }
            return result;
        }

        // Fast path for focus changes: release the new foreground app immediately.
        public void Release(int processId) {
            var processes = system.Processes();
            var target = processes.FirstOrDefault(p => p.Id == processId);
            if (target == null || target.Path == null) return;
            lastExempt[target.Path] = clock();
            var helpers = IsProtectedName(target.Name) ? new HashSet<int>() : Descendants(processes, new[] { target });
            if (RestoreProcesses(e => helpers.Contains(e.ProcessId) || String.Equals(e.Path, target.Path, StringComparison.OrdinalIgnoreCase)) > 0)
                UpdateStatus(true, Status.ProtectedVisible, Status.ProtectedAudio, "");
        }

        bool Throttle(ProcessView process) {
            ThrottleState before = system.Read(process);
            if (before == null) return false;
            // Respect a process that already manages its own execution-speed policy.
            if ((before.ControlMask & ExecutionSpeed) != 0) return false;
            var after = new ThrottleState { ControlMask = before.ControlMask | ExecutionSpeed, StateMask = before.StateMask | ExecutionSpeed, Priority = before.Priority };
            if (policy.IgnoreTimers && (before.ControlMask & IgnoreTimerResolution) == 0) { after.ControlMask |= IgnoreTimerResolution; after.StateMask |= IgnoreTimerResolution; }
            string applied = null;
            if (policy.Maximum && (before.Priority == "Normal" || before.Priority == "BelowNormal")) { after.Priority = "Idle"; applied = "Idle"; }
            if (!system.Write(process, after)) return false;
            journal.Entries.Add(new JournalEntry {
                ProcessId = process.Id, Path = process.Path, StartTicks = process.StartTicks,
                ControlMask = before.ControlMask, StateMask = before.StateMask, Priority = before.Priority, AppliedPriority = applied
            });
            return true;
        }

        bool RestoreEntry(ProcessView process, JournalEntry entry) {
            ThrottleState current = system.Read(process);
            if (current == null) return false;
            const uint ours = ExecutionSpeed | IgnoreTimerResolution;
            var restored = new ThrottleState {
                ControlMask = (current.ControlMask & ~ours) | (entry.ControlMask & ours),
                StateMask = (current.StateMask & ~ours) | (entry.StateMask & ours),
                // Preserve a later manual priority change.
                Priority = entry.AppliedPriority != null && current.Priority == entry.AppliedPriority ? entry.Priority : current.Priority
            };
            return system.Write(process, restored);
        }

        int RestoreProcesses(Func<JournalEntry, bool> select) {
            var targets = journal.Entries.Where(select).ToList();
            if (targets.Count == 0) return 0;
            var live = new Dictionary<int, ProcessView>();
            foreach (var p in system.Processes()) live[p.Id] = p;
            foreach (var entry in targets) {
                ProcessView process;
                if (live.TryGetValue(entry.ProcessId, out process) && process.StartTicks == entry.StartTicks) RestoreEntry(process, entry);
                journal.Entries.Remove(entry);
            }
            OnJournalChanged();
            return targets.Count;
        }

        void ApplyHdr() {
            try {
                if (policy.HdrOffOnBattery && !journal.HdrTurnedOff) {
                    var display = system.InternalHdr();
                    if (display != null && display.Supported && display.Enabled) {
                        system.SetHdr(display, false);
                        journal.HdrTurnedOff = true; journal.HdrAdapterLow = display.AdapterLow; journal.HdrAdapterHigh = display.AdapterHigh; journal.HdrTarget = display.TargetId;
                        OnJournalChanged();
                    }
                } else if (!policy.HdrOffOnBattery && journal.HdrTurnedOff) RestoreHdr();
            } catch (Exception error) { hdrError = "HDR could not be changed: " + error.Message; }
        }

        void RestoreHdr() {
            if (!journal.HdrTurnedOff) return;
            try {
                var display = system.InternalHdr();
                // Only turn HDR back on when it is still the display we changed and nobody re-enabled it.
                if (display != null && display.AdapterLow == journal.HdrAdapterLow && display.AdapterHigh == journal.HdrAdapterHigh &&
                    display.TargetId == journal.HdrTarget && display.Supported && !display.Enabled) system.SetHdr(display, true);
            } catch { }
            journal.HdrTurnedOff = false;
            OnJournalChanged();
        }

        public void RestoreAll() {
            RestoreProcesses(e => true);
            RestoreHdr();
            unavailable.Clear();
            Active = false;
        }

        void OnJournalChanged() { var handler = JournalChanged; if (handler != null) handler(); }

        void UpdateStatus(bool battery, int visible, int audio, string message) {
            var groups = journal.Entries.GroupBy(e => e.Path, StringComparer.OrdinalIgnoreCase)
                .Select(g => new ThrottledApp { Path = g.Key, Name = System.IO.Path.GetFileNameWithoutExtension(g.Key), Processes = g.Count() })
                .OrderByDescending(a => a.Processes).ThenBy(a => a.Name, StringComparer.OrdinalIgnoreCase).ToList();
            Status = new AgentStatus {
                Running = true, Automatic = policy.Automatic, OnBattery = battery, Active = Active,
                ProcessesInEfficiency = journal.Entries.Count, ProtectedVisible = visible, ProtectedAudio = audio,
                HdrTurnedOff = journal.HdrTurnedOff, Apps = groups, UpdatedUtc = DateTime.UtcNow.ToString("o"),
                Message = message != "" ? message : (hdrError != null ? hdrError :
                    "On battery. " + journal.Entries.Count + " background processes are in efficiency mode.")
            };
        }
    }

    // ---- Windows implementation ----
    public sealed class WindowsSystem : ISystem {
        const uint QueryLimited = 0x1000, SetInformation = 0x0200;
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint rights, bool inherit, int id);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool QueryFullProcessImageName(IntPtr h, uint flags, StringBuilder text, ref uint size);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
        [DllImport("kernel32.dll", SetLastError = true)] static extern uint GetPriorityClass(IntPtr h);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetPriorityClass(IntPtr h, uint value);
        [StructLayout(LayoutKind.Sequential)] struct PowerThrottle { public uint Version, ControlMask, StateMask; }
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessInformation(IntPtr process, int kind, ref PowerThrottle state, uint size);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessInformation(IntPtr process, int kind, ref PowerThrottle state, uint size);
        [DllImport("kernel32.dll")] static extern bool ProcessIdToSessionId(int processId, out int sessionId);
        delegate bool EnumWindowsProc(IntPtr window, IntPtr parameter);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int processId);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left, Top, Right, Bottom; }
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect rect);
        [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr window, out uint key, out byte alpha, out uint flags);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);

        readonly Dictionary<int, ProcessView> cache = new Dictionary<int, ProcessView>();
        readonly int session;
        public WindowsSystem() { int value; ProcessIdToSessionId(Process.GetCurrentProcess().Id, out value); session = value; }

        public int CurrentSession() { return session; }
        public int CurrentProcessId() { return Process.GetCurrentProcess().Id; }
        public bool OnBattery() { return Native.ReadPower().OnBattery; }
        public HdrDisplay InternalHdr() { return Native.InternalHdr(); }
        public void SetHdr(HdrDisplay display, bool enabled) { Native.SetHdr(display, enabled); }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct ProcessEntry {
            public uint Size, Usage, ProcessId; public IntPtr HeapId; public uint ModuleId, Threads, ParentProcessId; public int PriorityBase; public uint Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string ExeFile;
        }
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32FirstW(IntPtr snapshot, ref ProcessEntry entry);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32NextW(IntPtr snapshot, ref ProcessEntry entry);

        public IList<ProcessView> Processes() {
            var result = new List<ProcessView>();
            var alive = new HashSet<int>();
            IntPtr snapshot = CreateToolhelp32Snapshot(2, 0);
            if (snapshot == new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                var entry = new ProcessEntry { Size = (uint)Marshal.SizeOf(typeof(ProcessEntry)) };
                for (bool more = Process32FirstW(snapshot, ref entry); more; more = Process32NextW(snapshot, ref entry)) {
                    int id = (int)entry.ProcessId, parent = (int)entry.ParentProcessId;
                    if (id <= 4) continue;
                    alive.Add(id);
                    ProcessView view;
                    string exe = (entry.ExeFile ?? "").ToLowerInvariant();
                    // A reused PID shows up with a different image or parent; describe it again.
                    if (cache.TryGetValue(id, out view) && (view.ParentId != parent || !String.Equals(view.Name, exe, StringComparison.OrdinalIgnoreCase))) { cache.Remove(id); view = null; }
                    if (view == null) {
                        int sessionId;
                        if (!ProcessIdToSessionId(id, out sessionId) || sessionId != session) { cache[id] = view = new ProcessView { Id = id, ParentId = parent, SessionId = sessionId, Name = (entry.ExeFile ?? "").ToLowerInvariant() }; }
                        else {
                            view = Describe(id, sessionId);
                            if (view == null) { cache[id] = view = new ProcessView { Id = id, ParentId = parent, SessionId = -1, Name = (entry.ExeFile ?? "").ToLowerInvariant() }; }
                            else { view.ParentId = parent; cache[id] = view; }
                        }
                    }
                    if (view.SessionId == session && view.Path != null) result.Add(view);
                }
            } finally { CloseHandle(snapshot); }
            foreach (int stale in cache.Keys.Where(k => !alive.Contains(k)).ToList()) cache.Remove(stale);
            return result;
        }

        static ProcessView Describe(int id, int sessionId) {
            IntPtr handle = OpenProcess(QueryLimited, false, id);
            if (handle == IntPtr.Zero) return null;
            try {
                uint length = 1024; var name = new StringBuilder((int)length);
                if (!QueryFullProcessImageName(handle, 0, name, ref length)) return null;
                long created, exited, kernel, user;
                if (!GetProcessTimes(handle, out created, out exited, out kernel, out user)) return null;
                string path = name.ToString();
                return new ProcessView { Id = id, SessionId = sessionId, Path = path, Name = System.IO.Path.GetFileName(path).ToLowerInvariant(), StartTicks = DateTime.FromFileTimeUtc(created).Ticks };
            } finally { CloseHandle(handle); }
        }

        public ISet<int> VisibleWindowProcesses() {
            var result = new HashSet<int>();
            int left = GetSystemMetrics(76), top = GetSystemMetrics(77);
            int right = left + GetSystemMetrics(78), bottom = top + GetSystemMetrics(79);
            EnumWindows((window, parameter) => {
                if (!IsWindowVisible(window) || IsIconic(window)) return true;
                int cloaked;
                if (DwmGetWindowAttribute(window, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
                Rect rect;
                if (!GetWindowRect(window, out rect)) return true;
                int width = Math.Min(rect.Right, right) - Math.Max(rect.Left, left);
                int height = Math.Min(rect.Bottom, bottom) - Math.Max(rect.Top, top);
                if (width < 24 || height < 24) return true;
                // A fully transparent layered window is invisible to the user.
                const int ExStyle = -20, Layered = 0x80000;
                if ((GetWindowLong(window, ExStyle) & Layered) != 0) {
                    uint key, flags; byte alpha;
                    if (GetLayeredWindowAttributes(window, out key, out alpha, out flags) && (flags & 2) != 0 && alpha == 0) return true;
                }
                int processId;
                GetWindowThreadProcessId(window, out processId);
                if (processId > 0) result.Add(processId);
                return true;
            }, IntPtr.Zero);
            return result;
        }

        public int ForegroundProcess() {
            IntPtr window = GetForegroundWindow();
            if (window == IntPtr.Zero) return 0;
            int id; GetWindowThreadProcessId(window, out id); return id;
        }

        public ISet<int> AudioProcesses() {
            try { return AudioSessions.ActiveProcesses(); } catch { return null; }
        }

        static string PriorityName(uint value) {
            switch (value) {
                case 0x40: return "Idle"; case 0x4000: return "BelowNormal"; case 0x20: return "Normal";
                case 0x8000: return "AboveNormal"; case 0x80: return "High"; case 0x100: return "RealTime";
                default: return "Unknown";
            }
        }
        static uint PriorityValue(string value) {
            switch (value) {
                case "Idle": return 0x40; case "BelowNormal": return 0x4000; case "Normal": return 0x20;
                case "AboveNormal": return 0x8000; case "High": return 0x80; default: return 0;
            }
        }

        // The same handle validates identity and performs the read, preventing PID reuse races.
        IntPtr OpenVerified(ProcessView process, uint rights) {
            IntPtr handle = OpenProcess(rights, false, process.Id);
            if (handle == IntPtr.Zero) return IntPtr.Zero;
            long created, exited, kernel, user;
            if (!GetProcessTimes(handle, out created, out exited, out kernel, out user) || DateTime.FromFileTimeUtc(created).Ticks != process.StartTicks) {
                CloseHandle(handle); return IntPtr.Zero;
            }
            return handle;
        }

        public ThrottleState Read(ProcessView process) {
            IntPtr handle = OpenVerified(process, QueryLimited);
            if (handle == IntPtr.Zero) return null;
            try {
                var state = new PowerThrottle { Version = 1 };
                if (!GetProcessInformation(handle, 4, ref state, 12)) return null;
                uint priority = GetPriorityClass(handle);
                return new ThrottleState { ControlMask = state.ControlMask, StateMask = state.StateMask, Priority = PriorityName(priority) };
            } finally { CloseHandle(handle); }
        }

        public bool Write(ProcessView process, ThrottleState value) {
            IntPtr handle = OpenVerified(process, QueryLimited | SetInformation);
            if (handle == IntPtr.Zero) return false;
            try {
                var state = new PowerThrottle { Version = 1, ControlMask = value.ControlMask, StateMask = value.StateMask };
                if (!SetProcessInformation(handle, 4, ref state, 12)) return false;
                uint wanted = PriorityValue(value.Priority);
                if (wanted != 0 && GetPriorityClass(handle) != wanted) SetPriorityClass(handle, wanted);
                return true;
            } finally { CloseHandle(handle); }
        }
    }

    // Core Audio session enumeration: which processes are producing sound right now.
    static class AudioSessions {
        [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorComObject { }
        [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMMDeviceEnumerator {
            [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
        }
        [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMMDeviceCollection {
            [PreserveSig] int GetCount(out int count);
            [PreserveSig] int Item(int index, out IMMDevice device);
        }
        [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMMDevice {
            [PreserveSig] int Activate(ref Guid id, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object value);
        }
        [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAudioSessionManager2 {
            void GetAudioSessionControl(); void GetSimpleAudioVolume();
            [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator sessions);
        }
        [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAudioSessionEnumerator {
            [PreserveSig] int GetCount(out int count);
            [PreserveSig] int GetSession(int index, out IAudioSessionControl2 session);
        }
        [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAudioSessionControl2 {
            [PreserveSig] int GetState(out int state);
            void GetDisplayName(); void SetDisplayName(); void GetIconPath(); void SetIconPath(); void GetGroupingParam(); void SetGroupingParam();
            void RegisterAudioSessionNotification(); void UnregisterAudioSessionNotification();
            void GetSessionIdentifier(); void GetSessionInstanceIdentifier();
            [PreserveSig] int GetProcessId(out int processId);
        }

        public static ISet<int> ActiveProcesses() {
            var result = new HashSet<int>();
            var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
            try {
                IMMDeviceCollection devices;
                // eAll data flow so recording apps (calls, dictation) also stay at full speed.
                if (enumerator.EnumAudioEndpoints(2, 1, out devices) != 0) return result;
                try {
                    int count; devices.GetCount(out count);
                    for (int i = 0; i < count; i++) {
                        IMMDevice device;
                        if (devices.Item(i, out device) != 0) continue;
                        try {
                            Guid managerId = typeof(IAudioSessionManager2).GUID; object activated;
                            if (device.Activate(ref managerId, 0x17, IntPtr.Zero, out activated) != 0) continue;
                            var manager = (IAudioSessionManager2)activated;
                            try {
                                IAudioSessionEnumerator sessions;
                                if (manager.GetSessionEnumerator(out sessions) != 0) continue;
                                try {
                                    int total; sessions.GetCount(out total);
                                    for (int s = 0; s < total; s++) {
                                        IAudioSessionControl2 session;
                                        if (sessions.GetSession(s, out session) != 0) continue;
                                        try {
                                            int state, processId;
                                            if (session.GetState(out state) == 0 && state == 1 && session.GetProcessId(out processId) == 0 && processId > 0) result.Add(processId);
                                        } finally { Marshal.ReleaseComObject(session); }
                                    }
                                } finally { Marshal.ReleaseComObject(sessions); }
                            } finally { Marshal.ReleaseComObject(manager); }
                        } finally { Marshal.ReleaseComObject(device); }
                    }
                } finally { Marshal.ReleaseComObject(devices); }
            } finally { Marshal.ReleaseComObject(enumerator); }
            return result;
        }
    }

    public static class AgentPaths {
        public static string InstallKey(string root) {
            string normalized = System.IO.Path.GetFullPath(root).TrimEnd('\\').ToLowerInvariant() + "\\";
            using (var hash = SHA256.Create())
                return BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(normalized))).Replace("-", "").Substring(0, 32);
        }
        public static string MutexName(string root) { return "Local\\FramewellBatteryAgent-" + InstallKey(root); }
        public static string StopEventName(string root) { return "Local\\FramewellBatteryAgentStop-" + InstallKey(root); }
        public static string ReloadEventName(string root) { return "Local\\FramewellBatteryAgentReload-" + InstallKey(root); }
    }

    public static class AgentFiles {
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
        public static Policy ReadPolicy(string path) {
            try { if (File.Exists(path)) return (Json.Deserialize<Policy>(File.ReadAllText(path)) ?? new Policy()).Normalized(); }
            catch { }
            return new Policy().Normalized();
        }
        public static Journal ReadJournal(string path) {
            try { if (File.Exists(path)) return Json.Deserialize<Journal>(File.ReadAllText(path)); } catch { }
            return null;
        }
        public static void WriteAtomic(string path, object value) {
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(path));
            string pending = path + "." + Guid.NewGuid().ToString("N") + ".pending";
            File.WriteAllText(pending, Json.Serialize(value), new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(pending, path, null); else File.Move(pending, path);
        }
    }

    // Hidden-window host: owns the message loop, WinEvent hooks, timers and files.
    sealed class AgentHost : ApplicationContext {
        delegate void WinEventProc(IntPtr hook, uint eventType, IntPtr window, int objectId, int childId, uint thread, uint time);
        [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr module, WinEventProc callback, uint process, uint thread, uint flags);
        [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int processId);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window, uint flags);
        const uint EventForeground = 0x0003, EventMinimizeStart = 0x0016, EventMinimizeEnd = 0x0017;
        const uint EventShow = 0x8002, EventHide = 0x8003, EventCloaked = 0x8017, EventUncloaked = 0x8018;

        readonly Engine engine;
        readonly string statePath, policyPath, journalPath, statusPath, logPath;
        readonly System.Windows.Forms.Timer debounce = new System.Windows.Forms.Timer();
        readonly System.Windows.Forms.Timer sweep = new System.Windows.Forms.Timer();
        readonly System.Windows.Forms.Timer journalWriter = new System.Windows.Forms.Timer();
        readonly List<IntPtr> hooks = new List<IntPtr>();
        readonly WinEventProc callback;
        readonly SynchronizationContext ui;
        readonly RegisteredWaitHandle stopWait, reloadWait;
        readonly EventWaitHandle stopEvent, reloadEvent;
        FileSystemWatcher watcher;
        string lastStatus = "";
        bool exiting;

        public AgentHost(string root, EventWaitHandle stop, EventWaitHandle reload) {
            ui = new WindowsFormsSynchronizationContext();
            SynchronizationContext.SetSynchronizationContext(ui);
            statePath = System.IO.Path.Combine(root, "state");
            Directory.CreateDirectory(statePath);
            policyPath = System.IO.Path.Combine(statePath, "battery-policy.json");
            journalPath = System.IO.Path.Combine(statePath, "battery-journal.json");
            statusPath = System.IO.Path.Combine(statePath, "battery-status.json");
            logPath = System.IO.Path.Combine(statePath, "battery-agent.log");
            engine = new Engine(new WindowsSystem(), null);
            engine.JournalChanged += () => { journalWriter.Stop(); journalWriter.Start(); };
            engine.SetPolicy(AgentFiles.ReadPolicy(policyPath));
            try {
                int recovered = engine.Recover(AgentFiles.ReadJournal(journalPath));
                if (recovered > 0) Log("Restored " + recovered + " processes left in efficiency mode by an earlier session.");
                if (File.Exists(journalPath)) File.Delete(journalPath);
            } catch (Exception error) { Log("Recovery: " + error.Message); }

            callback = OnWinEvent;
            foreach (var range in new[] { new[] { EventForeground, EventForeground }, new[] { EventMinimizeStart, EventMinimizeEnd }, new[] { EventShow, EventHide }, new[] { EventCloaked, EventUncloaked } }) {
                IntPtr hook = SetWinEventHook(range[0], range[1], IntPtr.Zero, callback, 0, 0, 0x0002 /* out of context, skip own */);
                if (hook != IntPtr.Zero) hooks.Add(hook);
            }
            debounce.Interval = 700; debounce.Tick += (s, e) => { debounce.Stop(); Evaluate(); };
            sweep.Interval = 15000; sweep.Tick += (s, e) => Evaluate();
            journalWriter.Interval = 400; journalWriter.Tick += (s, e) => { journalWriter.Stop(); WriteJournal(); };
            Microsoft.Win32.SystemEvents.PowerModeChanged += OnPowerModeChanged;
            Microsoft.Win32.SystemEvents.SessionEnding += (s, e) => Shutdown();
            stopEvent = stop; reloadEvent = reload;
            stopWait = ThreadPool.RegisterWaitForSingleObject(stop, (state, timedOut) => ui.Post(x => Shutdown(), null), null, -1, true);
            reloadWait = ThreadPool.RegisterWaitForSingleObject(reload, (state, timedOut) => ui.Post(x => Reload(), null), null, -1, false);
            try {
                watcher = new FileSystemWatcher(statePath, "battery-policy.json") { NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.CreationTime };
                FileSystemEventHandler changed = (s, e) => ui.Post(x => Reload(), null);
                watcher.Changed += changed; watcher.Created += changed;
                watcher.Renamed += (s, e) => ui.Post(x => Reload(), null);
                watcher.EnableRaisingEvents = true;
            } catch (Exception error) { Log("Policy watcher: " + error.Message); }
            sweep.Start();
            Evaluate();
            Log("Battery agent started.");
        }

        void OnPowerModeChanged(object sender, Microsoft.Win32.PowerModeChangedEventArgs e) {
            if (e.Mode == Microsoft.Win32.PowerModes.StatusChange || e.Mode == Microsoft.Win32.PowerModes.Resume) ui.Post(x => Evaluate(), null);
        }

        void OnWinEvent(IntPtr hook, uint eventType, IntPtr window, int objectId, int childId, uint thread, uint time) {
            if (exiting || !engine.Active || window == IntPtr.Zero) return;
            if (eventType == EventForeground) {
                int id; GetWindowThreadProcessId(window, out id);
                try { if (id > 0) engine.Release(id); } catch (Exception error) { Log("Release: " + error.Message); }
                WriteStatus();
            } else if (objectId != 0 || childId != 0 || GetAncestor(window, 2) != window) return;
            debounce.Stop(); debounce.Start();
        }

        void Reload() {
            if (exiting) return;
            engine.SetPolicy(AgentFiles.ReadPolicy(policyPath));
            Evaluate();
        }

        void Evaluate() {
            if (exiting) return;
            try { engine.Evaluate(); }
            catch (Exception error) { Log("Evaluate: " + error.Message); }
            sweep.Interval = engine.Active ? 15000 : 60000;
            WriteStatus();
        }

        void WriteJournal() {
            try {
                var journal = engine.CurrentJournal;
                if (journal.Entries.Count == 0 && !journal.HdrTurnedOff) { if (File.Exists(journalPath)) File.Delete(journalPath); }
                else AgentFiles.WriteAtomic(journalPath, journal);
            } catch (Exception error) { Log("Journal: " + error.Message); }
        }

        void WriteStatus() {
            try {
                var status = engine.Status;
                status.Running = !exiting;
                string signature = status.Running + "|" + status.Automatic + "|" + status.OnBattery + "|" + status.Active + "|" + status.ProcessesInEfficiency + "|" + status.HdrTurnedOff + "|" + status.Message + "|" +
                    String.Join(",", status.Apps.Select(a => a.Path + ":" + a.Processes));
                if (signature == lastStatus) return;
                lastStatus = signature;
                AgentFiles.WriteAtomic(statusPath, status);
            } catch (Exception error) { Log("Status: " + error.Message); }
        }

        void Log(string message) {
            try {
                var info = new FileInfo(logPath);
                if (info.Exists && info.Length > 256 * 1024) File.Delete(logPath);
                File.AppendAllText(logPath, DateTime.UtcNow.ToString("o") + " " + message + Environment.NewLine);
            } catch { }
        }

        void Shutdown() {
            if (exiting) return;
            exiting = true;
            try { engine.RestoreAll(); } catch (Exception error) { Log("Restore: " + error.Message); }
            journalWriter.Stop(); WriteJournal();
            try { engine.Status.Running = false; engine.Status.Active = false; engine.Status.Message = "Battery agent stopped."; lastStatus = ""; AgentFiles.WriteAtomic(statusPath, engine.Status); } catch { }
            foreach (var hook in hooks) UnhookWinEvent(hook);
            hooks.Clear();
            Microsoft.Win32.SystemEvents.PowerModeChanged -= OnPowerModeChanged;
            debounce.Stop(); sweep.Stop();
            if (watcher != null) watcher.Dispose();
            stopWait.Unregister(null); reloadWait.Unregister(null);
            Log("Battery agent stopped and restored its changes.");
            ExitThread();
        }

        protected override void Dispose(bool disposing) {
            if (disposing) { debounce.Dispose(); sweep.Dispose(); journalWriter.Dispose(); }
            base.Dispose(disposing);
        }
    }

    static class AgentProgram {
        [STAThread]
        static int Main(string[] args) {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            bool owned = false;
            using (var mutex = new Mutex(false, AgentPaths.MutexName(root))) {
                try { owned = mutex.WaitOne(0); } catch (AbandonedMutexException) { owned = true; }
                if (!owned) return 0;
                try {
                    using (var stop = new EventWaitHandle(false, EventResetMode.AutoReset, AgentPaths.StopEventName(root)))
                    using (var reload = new EventWaitHandle(false, EventResetMode.AutoReset, AgentPaths.ReloadEventName(root))) {
                        stop.Reset();
                        Application.EnableVisualStyles();
                        Application.Run(new AgentHost(root, stop, reload));
                    }
                    return 0;
                } catch (Exception error) {
                    try { File.AppendAllText(System.IO.Path.Combine(root, "state", "battery-agent.log"), DateTime.UtcNow.ToString("o") + " Fatal: " + error + Environment.NewLine); } catch { }
                    return 1;
                } finally { mutex.ReleaseMutex(); }
            }
        }
    }
}
