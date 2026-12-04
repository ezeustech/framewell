[CmdletBinding()]
param()
# Battery mode policy, agent wiring and the Energy Saver appearance guard.
# Uses a temporary install folder and a fake powercfg; no live power settings are read or changed.
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
. (Join-Path $root 'BatteryMode.ps1')
$fixture=Join-Path $root ('test-results\battery-mode-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixture)
$script:FramewellBatteryRoot=$fixture
$checks=New-Object 'System.Collections.Generic.List[string]'
function Assert-Mode($Condition,[string]$Name){if(-not $Condition){throw ('FAILED: '+$Name)};$checks.Add($Name)}
function Assert-Throws([scriptblock]$Action,[string]$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Assert-Mode $failed $Name}

# Fakes: no agent signalling, and an in-memory powercfg.
$script:Signals=New-Object 'System.Collections.Generic.List[string]'
function Send-FramewellBatteryAgentSignal {param([string]$Signal);$script:Signals.Add($Signal);$false}
$script:Plan='381b4222-f694-41f0-9685-ff5bb260df2e'
$script:Power=@{}
$script:Calls=New-Object 'System.Collections.Generic.List[string]'
function Reset-FakePower([int]$Threshold=30,[int]$Brightness=70){$script:Power=@{($script:FramewellEnergySaverThreshold)=$Threshold;($script:FramewellEnergySaverBrightness)=$Brightness};$script:Calls.Clear()}
function Invoke-GamingSystemCommand {
    param([string]$Name,[string[]]$Arguments)
    if($Name -ne 'powercfg.exe'){throw 'Unexpected command'}
    foreach($a in $Arguments){if($a -notmatch '^[A-Za-z0-9/_-]+$'){throw "Argument would be rejected: $a"}}
    $script:Calls.Add(($Arguments -join ' '))
    switch($Arguments[0]){
        '/getactivescheme'{return [pscustomobject]@{ExitCode=0;Output="Power Scheme GUID: $($script:Plan)  (Balanced)";Error=''}}
        '/qh'{$v=$script:Power[$Arguments[3]];return [pscustomobject]@{ExitCode=0;Output=("Current AC Power Setting Index: 0x{0:x8}`r`nCurrent DC Power Setting Index: 0x{0:x8}" -f $v);Error=''}}
        '/setdcvalueindex'{$script:Power[$Arguments[3]]=[int]$Arguments[4];return [pscustomobject]@{ExitCode=0;Output='';Error=''}}
        '/setactive'{return [pscustomobject]@{ExitCode=0;Output='';Error=''}}
    }
    throw 'Unexpected powercfg call'
}

# --- Policy ---
$policy=Get-FramewellBatteryPolicy
Assert-Mode (-not $policy.Automatic -and $policy.Efficiency -and -not $policy.HdrOffOnBattery -and $policy.GraceSeconds -eq 8) 'Default policy is conservative'
$saved=Set-FramewellBatteryPolicy -Policy ([pscustomobject]@{Maximum=$true;Exclusions=@('C:\Games\Steam.EXE','steam.exe','bad name.txt','  Discord.exe ')})
Assert-Mode ($saved.Maximum -and (($saved.Exclusions -join ',') -eq 'discord.exe,steam.exe')) 'Exclusions are validated, de-duplicated and saved'
Assert-Mode ($script:Signals -contains 'Reload') 'Saving the policy asks a running agent to reload'
Assert-Throws {Set-FramewellBatteryPolicy -Policy ([pscustomobject]@{Automatic='yes'})} 'Non-boolean switches are rejected'
Assert-Throws {Set-FramewellBatteryPolicy -Policy ([pscustomobject]@{GraceSeconds=500})} 'Out-of-range grace periods are rejected'
Assert-Mode ((Get-FramewellBatteryPolicy).Maximum) 'Rejected changes leave the saved policy unchanged'
$null=Set-FramewellBatteryPolicy -Policy ([pscustomobject]@{Exclusions=@()})
$text=[IO.File]::ReadAllText((Get-FramewellBatteryStatePath 'battery-policy.json'))
Assert-Mode ($text -match '"Exclusions"\s*:\s*\[\s*\]') 'An empty exclusion list is saved as an array'
$bytes=[IO.File]::ReadAllBytes((Get-FramewellBatteryStatePath 'battery-policy.json'))
Assert-Mode (-not($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) 'Policy file has no byte-order mark'
[IO.File]::WriteAllText((Get-FramewellBatteryStatePath 'battery-policy.json'),'{broken')
Assert-Mode (-not (Get-FramewellBatteryPolicy).Automatic) 'A corrupt policy file falls back to safe defaults'
Assert-Throws {Get-FramewellBatteryStatePath '..\preferences.json'} 'State paths cannot leave the battery files'

# --- The agent reads what the dashboard writes ---
$provider=New-Object Microsoft.CSharp.CSharpCodeProvider
try{
    $parameters=New-Object System.CodeDom.Compiler.CompilerParameters;$parameters.GenerateInMemory=$true
    $parameters.ReferencedAssemblies.AddRange(@('System.dll','System.Core.dll','System.Windows.Forms.dll','System.Web.Extensions.dll','System.Drawing.dll'))
    $build=$provider.CompileAssemblyFromSource($parameters,[string[]]@((Get-Content -LiteralPath (Join-Path $root 'BatteryNative.cs') -Raw),(Get-Content -LiteralPath (Join-Path $root 'BatteryAgent.cs') -Raw)))
    if($build.Errors.HasErrors){throw (($build.Errors|ForEach-Object ToString) -join "`n")}
}finally{$provider.Dispose()}
$null=Set-FramewellBatteryPolicy -Policy ([pscustomobject]@{Automatic=$true;HdrOffOnBattery=$true;GraceSeconds=15;Exclusions=@('obs64.exe')})
$agentPolicy=[Framewell.Battery.AgentFiles]::ReadPolicy((Get-FramewellBatteryStatePath 'battery-policy.json'))
Assert-Mode ($agentPolicy.Automatic -and $agentPolicy.HdrOffOnBattery -and $agentPolicy.GraceSeconds -eq 15 -and $agentPolicy.Exclusions[0] -eq 'obs64.exe') 'Agent reads the policy saved by the dashboard'
Assert-Mode ((Get-FramewellBatteryInstallKey) -eq [Framewell.Battery.AgentPaths]::InstallKey($fixture)) 'Dashboard and agent agree on the install identity'
Assert-Mode ((Get-FramewellBatteryInstallKey) -ne [Framewell.Battery.AgentPaths]::InstallKey((Join-Path $fixture 'other'))) 'Separate installations get separate agents'
Assert-Mode (-not (Test-FramewellBatteryAgentRunning)) 'No agent is running for the test installation'

# --- Appearance guard ---
Reset-FakePower 30 70
$null=Enable-FramewellAppearanceGuard
Assert-Mode ($script:Power[$script:FramewellEnergySaverThreshold] -eq 0 -and $script:Power[$script:FramewellEnergySaverBrightness] -eq 100) 'Guard stops Energy Saver from turning on or dimming'
Assert-Mode (@($script:Calls|Where-Object{$_ -like '/setactive*'}).Count -eq 1) 'Guard re-applies the active plan once'
Assert-Mode (@($script:Calls|Where-Object{$_ -match '/setacvalueindex|/setactive [0-9a-f-]+ '}).Count -eq 0) 'Guard only changes on-battery values of the current plan'
$journal=Read-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-guard.json')
Assert-Mode ($journal.Enabled -and $journal.ThresholdPercent -eq 30 -and $journal.BrightnessPercent -eq 70) 'Original Energy Saver values are recorded before changing them'
$null=Enable-FramewellAppearanceGuard
$journal=Read-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-guard.json')
Assert-Mode ($journal.ThresholdPercent -eq 30) 'Applying the guard twice keeps the first originals'
Assert-Mode ((Get-FramewellAppearanceGuard).Enabled) 'Guard reports as on'
$null=Disable-FramewellAppearanceGuard
Assert-Mode ($script:Power[$script:FramewellEnergySaverThreshold] -eq 30 -and $script:Power[$script:FramewellEnergySaverBrightness] -eq 70) 'Turning the guard off restores the originals'
Assert-Mode (-not (Test-Path -LiteralPath (Get-FramewellBatteryStatePath 'battery-guard.json'))) 'Guard journal is removed after restore'
Reset-FakePower 30 70;$null=Enable-FramewellAppearanceGuard
$script:Power[$script:FramewellEnergySaverThreshold]=20
$result=Disable-FramewellAppearanceGuard
Assert-Mode ($script:Power[$script:FramewellEnergySaverThreshold] -eq 20 -and $script:Power[$script:FramewellEnergySaverBrightness] -eq 70 -and $result.Message -match 'kept') 'A later manual change is preserved on restore'
Reset-FakePower 30 70;$null=Enable-FramewellAppearanceGuard;$script:Plan='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c';$script:Calls.Clear()
$result=Disable-FramewellAppearanceGuard
Assert-Mode (@($script:Calls|Where-Object{$_ -like '/setdcvalueindex*'}).Count -eq 0 -and $result.Message -match 'power plan changed') 'A different active plan is never modified on restore'
$script:Calls.Clear();$result=Disable-FramewellAppearanceGuard
Assert-Mode ($script:Calls.Count -eq 0) 'Restoring without a recorded change does nothing'

# --- Display minutes formatting used by the dashboard ---
. (Join-Path $root 'BatteryInterface.ps1')
Assert-Mode ((Format-FramewellBatteryMinutes 49) -eq '49 min' -and (Format-FramewellBatteryMinutes 135) -eq '2 h 15 min') 'Battery time is formatted for people'

Remove-Item -LiteralPath $fixture -Recurse -Force
[pscustomobject]@{Passed=$checks.Count;Checks=$checks;MachineSettingsChanged=$false}|ConvertTo-Json -Depth 4
