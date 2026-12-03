param([string]$Root=$PSScriptRoot)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -ne 5){throw 'Run this check with Windows PowerShell 5.1.'}
$checks=0
function Assert-ConsoleCheck($Condition,[string]$Message){if(-not $Condition){throw $Message};$script:checks++}
. (Join-Path $Root 'Performance.ps1')
. (Join-Path $Root 'SessionExtras.ps1')
$query=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/getactivescheme')
Assert-ConsoleCheck ($query.ExitCode -eq 0 -and $query.Output -match '[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}') 'Power scheme read failed.'
$plan=[regex]::Match($query.Output,'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
Assert-ConsoleCheck ((Get-GamingSleepTimeout $plan) -ge 0) 'Sleep timeout read failed.'
$wifi=Invoke-GamingSystemCommand -Name 'netsh.exe' -Arguments @('wlan','show','interfaces')
Assert-ConsoleCheck ($wifi.ExitCode -is [int] -and $null -ne $wifi.Output) 'Network helper output was not captured.'
$bad=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/framewell-invalid-option')
Assert-ConsoleCheck ($bad.ExitCode -ne 0 -and ($bad.Output+$bad.Error).Length -gt 0) 'A native error was not captured.'
foreach($attempt in @({Invoke-GamingSystemCommand -Name 'cmd.exe' -Arguments @('/c','echo')},{Invoke-GamingSystemCommand -Name 'netsh.exe' -Arguments @('wlan;echo')},{Invoke-GamingSystemCommand -Name 'netsh.exe' -Arguments @('show interfaces')})){
    $rejected=$false;try{& $attempt|Out-Null}catch{$rejected=$true};Assert-ConsoleCheck $rejected 'Unsupported native input was accepted.'
}
foreach($file in @('Performance.ps1','SessionExtras.ps1')){
    $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $Root $file),[ref]$tokens,[ref]$errors)
    Assert-ConsoleCheck ($errors.Count -eq 0) ('Parse failed: '+$file)
    $direct=@($ast.FindAll({param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq 'Ampersand' -and $node.CommandElements[0].Extent.Text -match '(powercfg|netsh)\.exe'},$true))
    Assert-ConsoleCheck ($direct.Count -eq 0) ('Direct console command remains in '+$file)
}
# Reproduce the production host: a Windows GUI executable hosting PowerShell,
# initially without a console. The read-only helpers must not allocate one.
$work=Join-Path $PSScriptRoot ('test-results\console-free-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$parameters=New-Object CodeDom.Compiler.CompilerParameters
$parameters.GenerateExecutable=$true;$parameters.GenerateInMemory=$false
$parameters.OutputAssembly=Join-Path $work 'ConsoleProbe.exe'
$parameters.CompilerOptions='/platform:x64 /target:winexe /optimize+'
$parameters.ReferencedAssemblies.AddRange(@([Management.Automation.PowerShell].Assembly.Location,'System.dll','System.Core.dll'))
$source=@'
using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Runtime.InteropServices;
internal static class ConsoleProbe {
 [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
 [STAThread] static int Main(string[] args) {
  IntPtr before=GetConsoleWindow();string result="";bool failed=false;
  try { using(Runspace space=RunspaceFactory.CreateRunspace()) {
   space.Open();using(PowerShell ps=PowerShell.Create()) {
    ps.Runspace=space;
    ps.AddScript("param($root) . (Join-Path $root 'Performance.ps1'); . (Join-Path $root 'SessionExtras.ps1'); $p=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/getactivescheme'); $n=Invoke-GamingSystemCommand -Name 'netsh.exe' -Arguments @('wlan','show','interfaces'); if($p.ExitCode -ne 0){throw 'Power read failed'}; 'ReadOnlyHelpersCompleted'").AddArgument(args[0]);
    foreach(PSObject value in ps.Invoke())result+=value.ToString()+Environment.NewLine;
    if(ps.HadErrors)throw new Exception(ps.Streams.Error[0].ToString());
   }
  }}catch(Exception error){failed=true;result+=error.ToString();}
  IntPtr after=GetConsoleWindow();
  File.WriteAllText(args[1],"ConsoleBefore="+before.ToInt64()+"\nConsoleAfter="+after.ToInt64()+"\n"+result);
  return failed||before!=IntPtr.Zero||after!=IntPtr.Zero?1:0;
 }
}
'@
$provider=[CodeDom.Compiler.CodeDomProvider]::CreateProvider('CSharp')
try{$build=$provider.CompileAssemblyFromSource($parameters,$source);if($build.Errors.HasErrors){throw (($build.Errors|ForEach-Object ToString)-join "`n")}}finally{$provider.Dispose()}
$report=Join-Path $work 'probe.txt'
$start=New-Object Diagnostics.ProcessStartInfo
$start.FileName=$parameters.OutputAssembly;$start.Arguments='"'+$Root+'" "'+$report+'"'
$start.UseShellExecute=$false;$start.CreateNoWindow=$true;$start.WindowStyle='Hidden'
$probe=[Diagnostics.Process]::Start($start)
try{if(-not $probe.WaitForExit(30000)){try{$probe.Kill()}catch{};throw 'Console-free probe timed out.'};Assert-ConsoleCheck ($probe.ExitCode -eq 0) ('GUI host probe failed: '+[IO.File]::ReadAllText($report))}finally{$probe.Dispose()}
$text=[IO.File]::ReadAllText($report)
Assert-ConsoleCheck ($text -match 'ConsoleBefore=0\r?\nConsoleAfter=0\r?\nReadOnlyHelpersCompleted') 'Embedded PowerShell allocated a console.'
[pscustomobject]@{Passed=$true;Checks=$checks;Root=$Root;ConsoleAllocated=$false;LiveSettingsChanged=$false;Report=$report}|ConvertTo-Json
