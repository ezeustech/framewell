[CmdletBinding()]
param()
# Exercises the battery agent's decision engine against a fake system.
# No process, power, display or registry state on this PC is read or changed.
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$fake=@'
using System;
using System.Collections.Generic;
using Framewell.Battery;
namespace Framewell.Battery.Tests {
    public sealed class FakeSystem : ISystem {
        public List<ProcessView> List = new List<ProcessView>();
        public Dictionary<int, ThrottleState> States = new Dictionary<int, ThrottleState>();
        public HashSet<int> Visible = new HashSet<int>();
        public HashSet<int> Audio = new HashSet<int>();
        public bool AudioUnavailable;
        public int Foreground;
        public bool Battery = true;
        public HdrDisplay Hdr;
        public int HdrWrites;
        public bool HdrThrows;
        public HashSet<int> DenyWrite = new HashSet<int>();
        public ProcessView Add(int id, int parent, string path, long start) {
            var p = new ProcessView { Id = id, ParentId = parent, SessionId = 1, Path = path, Name = System.IO.Path.GetFileName(path).ToLowerInvariant(), StartTicks = start };
            List.Add(p); States[id] = new ThrottleState { Priority = "Normal" }; return p;
        }
        public void Remove(int id) { List.RemoveAll(p => p.Id == id); States.Remove(id); }
        public IList<ProcessView> Processes() { return new List<ProcessView>(List); }
        public int CurrentSession() { return 1; }
        public int CurrentProcessId() { return 1; }
        public ISet<int> VisibleWindowProcesses() { return new HashSet<int>(Visible); }
        public int ForegroundProcess() { return Foreground; }
        public ISet<int> AudioProcesses() { return AudioUnavailable ? null : new HashSet<int>(Audio); }
        public ThrottleState Read(ProcessView p) { ThrottleState s; if (!States.TryGetValue(p.Id, out s)) return null; return new ThrottleState { ControlMask = s.ControlMask, StateMask = s.StateMask, Priority = s.Priority }; }
        public bool Write(ProcessView p, ThrottleState s) { if (DenyWrite.Contains(p.Id) || !States.ContainsKey(p.Id)) return false; States[p.Id] = s; return true; }
        public bool OnBattery() { return Battery; }
        public HdrDisplay InternalHdr() { if (HdrThrows) throw new InvalidOperationException("display busy"); return Hdr; }
        public void SetHdr(HdrDisplay d, bool enabled) { HdrWrites++; d.Enabled = enabled; }
        public bool Throttled(int id) { return (States[id].ControlMask & Engine.ExecutionSpeed) != 0 && (States[id].StateMask & Engine.ExecutionSpeed) != 0; }
    }
}
'@
$sources=@((Get-Content -LiteralPath (Join-Path $root 'BatteryNative.cs') -Raw),(Get-Content -LiteralPath (Join-Path $root 'BatteryAgent.cs') -Raw),$fake)
$provider=New-Object Microsoft.CSharp.CSharpCodeProvider
try{
    $parameters=New-Object System.CodeDom.Compiler.CompilerParameters
    $parameters.GenerateInMemory=$true
    $parameters.ReferencedAssemblies.AddRange(@('System.dll','System.Core.dll','System.Windows.Forms.dll','System.Web.Extensions.dll','System.Drawing.dll'))
    $build=$provider.CompileAssemblyFromSource($parameters,[string[]]$sources)
    if($build.Errors.HasErrors){throw (($build.Errors|ForEach-Object ToString) -join "`n")}
}finally{$provider.Dispose()}
Add-Type -AssemblyName System.Web.Extensions
$checks=New-Object 'System.Collections.Generic.List[string]'
function Assert-Battery($Condition,[string]$Name){if(-not $Condition){throw ('FAILED: '+$Name)};$checks.Add($Name)}

$script:now=[datetime]'2026-01-01T12:00:00Z'
function New-Scenario {
    param([switch]$Automatic)
    $system=New-Object Framewell.Battery.Tests.FakeSystem
    $clock=[Func[datetime]]{$script:now}
    $engine=New-Object Framewell.Battery.Engine -ArgumentList $system,$clock
    $policy=New-Object Framewell.Battery.Policy
    $policy.Automatic=[bool]$Automatic
    $engine.SetPolicy($policy)
    [pscustomobject]@{System=$system;Engine=$engine;Policy=$policy}
}
function Set-ScenarioPolicy($Scenario,[scriptblock]$Change){& $Change $Scenario.Policy;$Scenario.Engine.SetPolicy($Scenario.Policy)}

# --- Policy normalization ---
$p=New-Object Framewell.Battery.Policy
Assert-Battery (-not $p.Automatic -and $p.Efficiency -and $p.ProtectAudio -and -not $p.HdrOffOnBattery -and -not $p.Maximum) 'Defaults are conservative: automatic off, HDR untouched, normal priority'
$p.GraceSeconds=0;$p.Exclusions=@('C:\Tools\Steam.EXE','  discord.exe ','notes.txt','',$null,'discord.exe')
$n=$p.Normalized()
Assert-Battery ($n.GraceSeconds -eq 2) 'Grace period has a lower bound'
Assert-Battery (($n.Exclusions -join ',') -eq 'steam.exe,discord.exe') 'Exclusions become unique lower-case exe names'
$p.GraceSeconds=999;Assert-Battery ($p.Normalized().GraceSeconds -eq 120) 'Grace period has an upper bound'

# --- Plugged in / automatic off never touches processes ---
$s=New-Scenario
$null=$s.System.Add(100,4,'C:\Apps\sync.exe',10)
$s.Engine.Evaluate()
Assert-Battery (-not $s.System.Throttled(100) -and -not $s.Engine.Active) 'Automatic off leaves every process alone'
$s=New-Scenario -Automatic;$s.System.Battery=$false
$null=$s.System.Add(100,4,'C:\Apps\sync.exe',10)
$s.Engine.Evaluate()
Assert-Battery (-not $s.System.Throttled(100) -and $s.Engine.Status.Message -match 'Plugged in') 'Plugged in leaves every process alone'

# --- Core throttling and exemptions ---
$s=New-Scenario -Automatic;$f=$s.System
$null=$f.Add(100,4,'C:\Apps\sync.exe',10)          # background: throttle
$null=$f.Add(200,4,'C:\Apps\Editor\editor.exe',10)  # foreground
$null=$f.Add(201,200,'C:\Apps\Editor\helper.exe',20) # child of foreground
$null=$f.Add(202,200,'C:\Apps\Editor\old.exe',5)     # "child" started before parent: PID reuse, not a helper
$null=$f.Add(300,4,'C:\Apps\Video\player.exe',10)    # visible window
$null=$f.Add(400,4,'C:\Apps\Music\music.exe',10)     # audio
$null=$f.Add(500,4,'C:\Apps\explorer.exe',10)        # protected name
$null=$f.Add(501,500,'C:\Apps\launched.exe',20)      # child of shell: not exempt
$null=$f.Add(600,4,'C:\Apps\ghelper.exe',10)         # G-Helper
$null=$f.Add(601,4,'C:\Apps\WacOS.Shell.exe',10)     # WacOS prefix
$null=$f.Add(700,4,'C:\Apps\steam.exe',10)           # user exclusion
$null=$f.Add(800,4,(Join-Path $env:WINDIR 'System32\backgroundTaskHost.exe'),10) # Windows component
$x=$f.Add(900,4,'C:\Apps\other.exe',10);$x.SessionId=0 # other session
$null=$f.Add(1,4,'C:\Apps\Framewell.BatteryAgent.exe',10) # self
$null=$f.Add(950,4,'C:\Apps\selfmanaged.exe',10);$f.States[950].ControlMask=1 # already manages EcoQoS
$f.Foreground=200;[void]$f.Visible.Add(300);[void]$f.Audio.Add(400)
Set-ScenarioPolicy $s {param($q)$q.Exclusions=@('Steam.exe')}
$s.Engine.Evaluate()
Assert-Battery ($f.Throttled(100)) 'Background app enters efficiency mode on battery'
Assert-Battery (($f.States[100].ControlMask -band 4) -ne 0) 'Timer-resolution requests are ignored for background apps'
Assert-Battery ($f.States[100].Priority -eq 'Normal') 'Balanced mode keeps the original priority'
Assert-Battery (-not $f.Throttled(200)) 'Foreground app stays at full speed'
Assert-Battery (-not $f.Throttled(201)) 'Helpers of the foreground app stay at full speed'
Assert-Battery ($f.Throttled(202)) 'A process older than its claimed parent is not adopted (PID reuse)'
Assert-Battery (-not $f.Throttled(300)) 'Apps with visible windows stay at full speed'
Assert-Battery (-not $f.Throttled(400)) 'Apps playing audio stay at full speed'
Assert-Battery (-not $f.Throttled(500)) 'Shell is never throttled'
Assert-Battery ($f.Throttled(501)) 'Apps launched from the shell do not inherit its exemption'
Assert-Battery (-not $f.Throttled(600)) 'G-Helper is never throttled'
Assert-Battery (-not $f.Throttled(601)) 'WacOS is never throttled'
Assert-Battery (-not $f.Throttled(700)) 'User exclusions are respected (case-insensitive)'
Assert-Battery (-not $f.Throttled(800)) 'Windows components are never throttled'
Assert-Battery (-not $f.Throttled(900)) 'Other sessions are never touched'
Assert-Battery (-not $f.Throttled(1)) 'The agent never throttles itself'
Assert-Battery ($f.States[950].ControlMask -eq 1 -and $f.States[950].StateMask -eq 0) 'Apps that set their own power policy are left alone'
Assert-Battery ($s.Engine.Status.ProcessesInEfficiency -eq 3 -and $s.Engine.Status.ProtectedVisible -eq 1 -and $s.Engine.Status.ProtectedAudio -eq 1) 'Status counts efficiency, visible and audio apps'

# --- Focus changes: release fast path and grace period ---
$f.Foreground=100;$s.Engine.Release(100)
Assert-Battery (-not $f.Throttled(100) -and $f.States[100].ControlMask -eq 0) 'Focused app is released instantly with its original state'
$f.Foreground=200;$s.Engine.Evaluate()
Assert-Battery (-not $f.Throttled(100)) 'Recently used app keeps full speed during the grace period'
$script:now=$script:now.AddSeconds(9);$s.Engine.Evaluate()
Assert-Battery ($f.Throttled(100)) 'App returns to efficiency mode after the grace period'
[void]$f.Visible.Add(100);$s.Engine.Evaluate()
Assert-Battery (-not $f.Throttled(100)) 'Restoring a window releases the app on the next pass'
[void]$f.Visible.Remove(100)

# --- Audio state unavailable never blocks evaluation ---
$f.AudioUnavailable=$true;$script:now=$script:now.AddSeconds(30);$s.Engine.Evaluate()
Assert-Battery ($f.Throttled(400)) 'Unreadable audio state falls back to window rules'
$f.AudioUnavailable=$false

# --- Exited processes leave the journal; reused PIDs are never targeted ---
$f.Remove(501);$null=$f.Add(501,4,'C:\Apps\reused.exe',99)
$s.Engine.Evaluate()
Assert-Battery (@($s.Engine.CurrentJournal.Entries|Where-Object{$_.ProcessId -eq 501 -and $_.StartTicks -eq 20}).Count -eq 0) 'Exited processes are removed from the journal'

# --- Restore preserves changes the user made afterwards ---
$s2=New-Scenario -Automatic;$g=$s2.System
Set-ScenarioPolicy $s2 {param($q)$q.Maximum=$true}
$null=$g.Add(100,4,'C:\Apps\a.exe',1);$null=$g.Add(101,4,'C:\Apps\b.exe',1);$null=$g.Add(102,4,'C:\Apps\c.exe',1)
$g.States[102].Priority='High'
$s2.Engine.Evaluate()
Assert-Battery ($g.States[100].Priority -eq 'Idle') 'Maximum mode lowers background priority'
Assert-Battery ($g.States[102].Priority -eq 'High') 'Maximum mode never lowers a raised priority'
$g.States[101].Priority='AboveNormal'
$g.Battery=$false;$s2.Engine.Evaluate()
Assert-Battery ($g.States[100].Priority -eq 'Normal' -and $g.States[100].ControlMask -eq 0 -and $g.States[100].StateMask -eq 0) 'Plugging in restores the original state'
Assert-Battery ($g.States[101].Priority -eq 'AboveNormal' -and -not $g.Throttled(101)) 'A priority the user changed later is preserved'
Assert-Battery ($s2.Engine.CurrentJournal.Entries.Count -eq 0 -and -not $s2.Engine.Active) 'Journal is empty after plugging in'

# --- Only our bits are restored ---
$s3=New-Scenario -Automatic;$h=$s3.System
$null=$h.Add(100,4,'C:\Apps\a.exe',1);$h.States[100].ControlMask=2;$h.States[100].StateMask=2
$s3.Engine.Evaluate();$s3.Engine.RestoreAll()
Assert-Battery ($h.States[100].ControlMask -eq 2 -and $h.States[100].StateMask -eq 2) 'Unrelated power-throttling bits survive a restore'

# --- Write failures are not retried every pass ---
$s4=New-Scenario -Automatic;$k=$s4.System
$null=$k.Add(100,4,'C:\Apps\elevated.exe',1);[void]$k.DenyWrite.Add(100)
$s4.Engine.Evaluate();$s4.Engine.Evaluate()
Assert-Battery ($s4.Engine.CurrentJournal.Entries.Count -eq 0) 'Processes that refuse changes are not journaled'

# --- Efficiency off on battery releases everything ---
$s5=New-Scenario -Automatic;$m=$s5.System;$null=$m.Add(100,4,'C:\Apps\a.exe',1)
$s5.Engine.Evaluate();Set-ScenarioPolicy $s5 {param($q)$q.Efficiency=$false};$s5.Engine.Evaluate()
Assert-Battery (-not $m.Throttled(100)) 'Turning background efficiency off releases throttled apps'

# --- HDR ---
function New-Hdr{$d=New-Object Framewell.Battery.HdrDisplay;$d.AdapterLow=7;$d.AdapterHigh=0;$d.TargetId=3;$d.Internal=$true;$d.Supported=$true;$d.Enabled=$true;$d}
$s6=New-Scenario -Automatic;$s6.System.Hdr=New-Hdr
$s6.Engine.Evaluate()
Assert-Battery ($s6.System.Hdr.Enabled -and $s6.System.HdrWrites -eq 0) 'HDR is untouched unless the user opts in'
Set-ScenarioPolicy $s6 {param($q)$q.HdrOffOnBattery=$true};$s6.Engine.Evaluate()
Assert-Battery (-not $s6.System.Hdr.Enabled -and $s6.Engine.CurrentJournal.HdrTurnedOff) 'HDR turns off on battery when chosen, and is journaled'
$s6.System.Battery=$false;$s6.Engine.Evaluate()
Assert-Battery ($s6.System.Hdr.Enabled -and -not $s6.Engine.CurrentJournal.HdrTurnedOff) 'HDR comes back when plugged in'
$s6.System.Battery=$true;$s6.Engine.Evaluate();$s6.System.Hdr.Enabled=$true;$writes=$s6.System.HdrWrites
$s6.System.Battery=$false;$s6.Engine.Evaluate()
Assert-Battery ($s6.System.HdrWrites -eq $writes) 'HDR the user re-enabled manually is not touched again'
$s7=New-Scenario -Automatic;$s7.System.Hdr=New-Hdr;Set-ScenarioPolicy $s7 {param($q)$q.HdrOffOnBattery=$true}
$s7.Engine.Evaluate();$other=New-Hdr;$other.TargetId=9;$other.Enabled=$false;$s7.System.Hdr=$other;$s7.Engine.RestoreAll()
Assert-Battery (-not $other.Enabled) 'HDR is only restored on the same display that was changed'
$s8=New-Scenario -Automatic;$s8.System.HdrThrows=$true;Set-ScenarioPolicy $s8 {param($q)$q.HdrOffOnBattery=$true}
$null=$s8.System.Add(100,4,'C:\Apps\a.exe',1);$s8.Engine.Evaluate()
Assert-Battery ($s8.System.Throttled(100) -and $s8.Engine.Status.Message -match '^HDR') 'An HDR failure is reported without stopping battery mode'
$s8.System.HdrThrows=$false;$s8.System.Hdr=New-Hdr;$s8.System.Hdr.Enabled=$false;$s8.Engine.Evaluate()
Assert-Battery ($s8.Engine.Status.Message -notmatch '^HDR') 'A resolved HDR failure clears from the status'

# --- Crash recovery ---
$s9=New-Scenario -Automatic;$r=$s9.System
$null=$r.Add(100,4,'C:\Apps\a.exe',1);$null=$r.Add(101,4,'C:\Apps\b.exe',1);$r.Hdr=New-Hdr
Set-ScenarioPolicy $s9 {param($q)$q.HdrOffOnBattery=$true}
$s9.Engine.Evaluate()
$serializer=New-Object System.Web.Script.Serialization.JavaScriptSerializer
$saved=$serializer.Deserialize($serializer.Serialize($s9.Engine.CurrentJournal),[Framewell.Battery.Journal])
$r.Remove(101);$null=$r.Add(101,4,'C:\Apps\b.exe',50) # PID reused by a new process
$fresh=New-Object Framewell.Battery.Engine -ArgumentList $r,([Func[datetime]]{$script:now})
$restored=$fresh.Recover($saved)
Assert-Battery ($restored -eq 1 -and -not $r.Throttled(100)) 'Recovery restores processes left in efficiency mode by a crash'
Assert-Battery ($r.States[101].ControlMask -eq 0) 'Recovery never touches a process that reused a journaled PID'
Assert-Battery ($r.Hdr.Enabled) 'Recovery turns HDR back on'
Assert-Battery ($fresh.Recover($null) -eq 0) 'Missing journal is a no-op'

# --- Update channel selection (Framewell Laptop releases only) ---
$updates=Join-Path $root 'FramewellUpdates.cs'
if(-not ('Framewell.Updates' -as [type])){Add-Type -TypeDefinition (Get-Content -LiteralPath $updates -Raw) -ReferencedAssemblies @('System.Core','System.Net.Http','System.Web.Extensions','System.IO.Compression','System.IO.Compression.FileSystem')}
function New-Release([string]$Tag,[bool]$Draft=$false,[bool]$Pre=$false){$d=New-Object 'System.Collections.Generic.Dictionary[string,object]';$d['tag_name']=$Tag;$d['draft']=$Draft;$d['prerelease']=$Pre;$d}
$list=New-Object 'System.Collections.Generic.List[System.Collections.Generic.Dictionary[string,object]]'
foreach($rel in @((New-Release 'v3.9.0'),(New-Release 'v3.4.0-laptop'),(New-Release 'v3.5.0-laptop' -Draft $true),(New-Release 'v3.6.0-laptop' -Pre $true),(New-Release 'v3.4.2-laptop'),(New-Release 'v3.4.10-laptop'),(New-Release 'laptop'))){$list.Add($rel)}
$best=[Framewell.Updates]::SelectChannelRelease($list)
Assert-Battery ($best['tag_name'] -eq 'v3.4.10-laptop') 'Updater picks the newest stable laptop release and ignores mainline, drafts and pre-releases'
Assert-Battery ($null -eq [Framewell.Updates]::SelectChannelRelease((New-Object 'System.Collections.Generic.List[System.Collections.Generic.Dictionary[string,object]]'))) 'No laptop release means no update'
Assert-Battery ([Framewell.Updates]::PackageName([version]'3.4.0') -eq 'Framewell-Laptop-3.4.0-win-x64.zip') 'Laptop package name matches the release archive'

[pscustomobject]@{Passed=$checks.Count;Checks=$checks;MachineSettingsChanged=$false}|ConvertTo-Json -Depth 4
