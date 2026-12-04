$ErrorActionPreference='Stop'
# Framewell Laptop battery agent: a small native background process with no PowerShell runtime.
$compiler=New-Object Microsoft.CSharp.CSharpCodeProvider
$options=New-Object CodeDom.Compiler.CompilerParameters
$options.GenerateExecutable=$true;$options.GenerateInMemory=$false
$options.OutputAssembly=Join-Path $PSScriptRoot 'Framewell.BatteryAgent.exe'
$options.CompilerOptions='/target:winexe /platform:x64 /optimize+ /win32icon:"'+(Join-Path $PSScriptRoot 'GamingMode.ico')+'"'
$options.ReferencedAssemblies.AddRange(@('System.dll','System.Core.dll','System.Windows.Forms.dll','System.Web.Extensions.dll'))
try{
    $sources=@((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'BatteryNative.cs') -Raw),(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'BatteryAgent.cs') -Raw))
    $result=$compiler.CompileAssemblyFromSource($options,[string[]]$sources)
    if($result.Errors.HasErrors){throw (($result.Errors|Where-Object {-not $_.IsWarning}|ForEach-Object ToString)-join "`n")}
}finally{$compiler.Dispose()}
