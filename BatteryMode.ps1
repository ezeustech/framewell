# Framewell Laptop: battery mode policy, agent control and battery readings.
# Windows PowerShell 5.1 compatible. Dot-sourcing defines functions only; nothing changes on import.
$script:FramewellBatteryRoot=$PSScriptRoot
$script:FramewellEnergySaverGroup='de830923-a562-41af-a086-e3a2c6bad2da'
$script:FramewellEnergySaverThreshold='e69653ca-cf7f-4f05-aa73-cb833fa90ad4'
$script:FramewellEnergySaverBrightness='13d09884-f74e-474a-a852-b6bde8ad03a8'

function Initialize-FramewellBatteryNative {
    if('Framewell.Battery.Native' -as [type]){return}
    Add-Type -Path (Join-Path $script:FramewellBatteryRoot 'BatteryNative.cs')
}
function Get-FramewellBatteryStatePath {
    param([Parameter(Mandatory=$true)][ValidatePattern('^battery-[a-z-]+\.json$')][string]$Name)
    Join-Path (Join-Path $script:FramewellBatteryRoot 'state') $Name
}
function Save-FramewellBatteryJson {
    param([string]$Path,$Value)
    $folder=Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $pending=$Path+'.'+[guid]::NewGuid().ToString('N')+'.pending'
    # UTF-8 without a byte-order mark, so the agent's JSON reader accepts it.
    [IO.File]::WriteAllText($pending,($Value|ConvertTo-Json -Depth 6),(New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $pending -Destination $Path -Force
}
function Read-FramewellBatteryJson {
    param([string]$Path)
    if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){return $null}
    try{Get-Content -LiteralPath $Path -Raw -ErrorAction Stop|ConvertFrom-Json}catch{$null}
}

# ---- Policy (shared with the agent) ----
function Get-FramewellBatteryPolicyDefaults {
    [ordered]@{Version=1;Automatic=$false;Efficiency=$true;IgnoreTimers=$true;Maximum=$false;ProtectAudio=$true;HdrOffOnBattery=$false;GraceSeconds=8;Exclusions=@()}
}
function Get-FramewellBatteryPolicy {
    $policy=Get-FramewellBatteryPolicyDefaults
    $saved=Read-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-policy.json')
    if($saved){
        foreach($key in @('Automatic','Efficiency','IgnoreTimers','Maximum','ProtectAudio','HdrOffOnBattery')){if($saved.PSObject.Properties[$key] -and $saved.$key -is [bool]){$policy[$key]=[bool]$saved.$key}}
        if($saved.PSObject.Properties['GraceSeconds']){$grace=0;if([int]::TryParse([string]$saved.GraceSeconds,[ref]$grace)){$policy.GraceSeconds=[math]::Min(120,[math]::Max(2,$grace))}}
        if($saved.PSObject.Properties['Exclusions']){$policy.Exclusions=@(ConvertTo-FramewellBatteryExclusions @($saved.Exclusions))}
    }
    [pscustomobject]$policy
}
function ConvertTo-FramewellBatteryExclusions {
    param([object[]]$Names)
    $set=New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($name in @($Names)){
        $value=[IO.Path]::GetFileName(([string]$name).Trim()).ToLowerInvariant()
        if($value -match '^[^\\/:*?"<>|]{1,120}\.exe$'){[void]$set.Add($value)}
    }
    @($set)
}
function Set-FramewellBatteryPolicy {
    param([Parameter(Mandatory=$true)]$Policy)
    $checked=Get-FramewellBatteryPolicyDefaults
    $current=Get-FramewellBatteryPolicy
    foreach($key in @($checked.Keys)){$checked[$key]=$current.$key}
    foreach($key in @('Automatic','Efficiency','IgnoreTimers','Maximum','ProtectAudio','HdrOffOnBattery')){
        if($Policy.PSObject.Properties[$key]){
            if($Policy.$key -isnot [bool]){throw "Invalid battery setting: $key"}
            $checked[$key]=[bool]$Policy.$key
        }
    }
    if($Policy.PSObject.Properties['GraceSeconds']){
        $grace=[int]$Policy.GraceSeconds
        if($grace -lt 2 -or $grace -gt 120){throw 'Choose a focus grace period from 2 to 120 seconds.'}
        $checked.GraceSeconds=$grace
    }
    if($Policy.PSObject.Properties['Exclusions']){$checked.Exclusions=@(ConvertTo-FramewellBatteryExclusions @($Policy.Exclusions))}
    $checked.Version=1
    $value=[pscustomobject]$checked
    # ConvertTo-Json writes an empty array as a scalar on PowerShell 5.1 unless it is wrapped.
    $value.Exclusions=[object[]]@($checked.Exclusions)
    Save-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-policy.json') $value
    Send-FramewellBatteryAgentSignal 'Reload' | Out-Null
    Get-FramewellBatteryPolicy
}

# ---- Agent process ----
function Get-FramewellBatteryInstallKey {
    $normalized=([IO.Path]::GetFullPath($script:FramewellBatteryRoot).TrimEnd('\')).ToLowerInvariant()+'\'
    $hash=[Security.Cryptography.SHA256]::Create()
    try{(([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($normalized)))) -replace '-','').Substring(0,32)}finally{$hash.Dispose()}
}
function Get-FramewellBatteryAgentPath {Join-Path $script:FramewellBatteryRoot 'Framewell.BatteryAgent.exe'}
function Test-FramewellBatteryAgentRunning {
    $mutex=$null
    try{$mutex=[Threading.Mutex]::OpenExisting('Local\FramewellBatteryAgent-'+(Get-FramewellBatteryInstallKey));return $true}
    catch [Threading.WaitHandleCannotBeOpenedException]{return $false}
    catch [UnauthorizedAccessException]{return $true}
    finally{if($mutex){$mutex.Dispose()}}
}
function Send-FramewellBatteryAgentSignal {
    param([ValidateSet('Stop','Reload')][string]$Signal)
    $handle=$null
    try{$handle=[Threading.EventWaitHandle]::OpenExisting('Local\FramewellBatteryAgent'+$Signal+'-'+(Get-FramewellBatteryInstallKey));[void]$handle.Set();return $true}
    catch [Threading.WaitHandleCannotBeOpenedException]{return $false}
    finally{if($handle){$handle.Dispose()}}
}
function Start-FramewellBatteryAgent {
    if(Test-FramewellBatteryAgentRunning){return [pscustomobject]@{Success=$true;Message='The battery agent is already running.'}}
    $agent=Get-FramewellBatteryAgentPath
    if(-not(Test-Path -LiteralPath $agent -PathType Leaf)){throw 'The battery agent is missing from this installation. Reinstall Framewell Laptop.'}
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=$agent;$start.WorkingDirectory=$script:FramewellBatteryRoot;$start.UseShellExecute=$false;$start.CreateNoWindow=$true
    $process=[Diagnostics.Process]::Start($start)
    try{
        $deadline=[datetime]::UtcNow.AddSeconds(5)
        while(-not(Test-FramewellBatteryAgentRunning) -and -not $process.HasExited -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
        if(-not(Test-FramewellBatteryAgentRunning)){throw 'The battery agent did not start. See state\battery-agent.log.'}
    }finally{$process.Dispose()}
    [pscustomobject]@{Success=$true;Message='Battery agent started.'}
}
function Stop-FramewellBatteryAgent {
    param([ValidateRange(1,30)][int]$TimeoutSeconds=8)
    if(-not(Test-FramewellBatteryAgentRunning)){return [pscustomobject]@{Success=$true;Message='The battery agent is not running.'}}
    [void](Send-FramewellBatteryAgentSignal 'Stop')
    $deadline=[datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    while((Test-FramewellBatteryAgentRunning) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
    if(Test-FramewellBatteryAgentRunning){return [pscustomobject]@{Success=$false;Message='The battery agent did not stop in time. It restores its changes when it exits or at the next sign-in.'}}
    [pscustomobject]@{Success=$true;Message='Battery agent stopped. Background apps are back to normal.'}
}
function Get-FramewellBatteryStartupPath {Join-Path ([Environment]::GetFolderPath('Startup')) 'Framewell Battery.lnk'}
function Get-FramewellBatteryAutostart {
    $path=Get-FramewellBatteryStartupPath;$enabled=$false
    if(Test-Path -LiteralPath $path){
        $shell=New-Object -ComObject WScript.Shell
        try{$enabled=([string]$shell.CreateShortcut($path).TargetPath -ieq (Get-FramewellBatteryAgentPath))}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
    }
    [pscustomobject]@{Enabled=$enabled;Path=$path}
}
function Set-FramewellBatteryAutostart {
    param([bool]$Enabled)
    $current=Get-FramewellBatteryAutostart
    if($Enabled){
        $agent=Get-FramewellBatteryAgentPath
        if(-not(Test-Path -LiteralPath $agent -PathType Leaf)){throw 'The battery agent is missing from this installation.'}
        if((Test-Path -LiteralPath $current.Path) -and -not $current.Enabled){throw 'Another Startup shortcut named Framewell Battery exists. It was preserved.'}
        $shell=New-Object -ComObject WScript.Shell
        try{$link=$shell.CreateShortcut($current.Path);$link.TargetPath=$agent;$link.WorkingDirectory=$script:FramewellBatteryRoot;$link.Description='Framewell battery mode: efficiency for background apps while on battery.';$link.IconLocation=(Join-Path $script:FramewellBatteryRoot 'GamingMode.ico');$link.WindowStyle=7;$link.Save()}
        finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
    }elseif($current.Enabled){Remove-Item -LiteralPath $current.Path -ErrorAction Stop}
    Get-FramewellBatteryAutostart
}
function Get-FramewellBatteryAgentStatus {
    $running=Test-FramewellBatteryAgentRunning
    $status=Read-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-status.json')
    $apps=if($running -and $status -and $status.Apps){@($status.Apps|ForEach-Object{[pscustomobject]@{Name=[string]$_.Name;Path=[string]$_.Path;Processes=[int]$_.Processes}})}else{@()}
    [pscustomobject]@{
        Running=$running
        OnBattery=[bool]($status -and $status.OnBattery)
        Active=[bool]($running -and $status -and $status.Active)
        ProcessesInEfficiency=$(if($running -and $status){[int]$status.ProcessesInEfficiency}else{0})
        ProtectedVisible=$(if($status){[int]$status.ProtectedVisible}else{0})
        ProtectedAudio=$(if($status){[int]$status.ProtectedAudio}else{0})
        HdrTurnedOff=[bool]($running -and $status -and $status.HdrTurnedOff)
        Message=$(if(-not $running){'The battery agent is not running.'}elseif($status){[string]$status.Message}else{'Starting...'})
        Apps=$apps
        Autostart=(Get-FramewellBatteryAutostart).Enabled
    }
}
function Enable-FramewellBatteryMode {
    $policy=Get-FramewellBatteryPolicy;$policy.Automatic=$true
    $null=Set-FramewellBatteryPolicy -Policy $policy
    $null=Set-FramewellBatteryAutostart -Enabled $true
    $started=Start-FramewellBatteryAgent
    [pscustomobject]@{Success=[bool]$started.Success;Message='Automatic battery mode is on. It starts with Windows and takes effect whenever you unplug.'}
}
function Disable-FramewellBatteryMode {
    $policy=Get-FramewellBatteryPolicy;$policy.Automatic=$false
    $null=Set-FramewellBatteryPolicy -Policy $policy
    $stopped=Stop-FramewellBatteryAgent
    $null=Set-FramewellBatteryAutostart -Enabled $false
    [pscustomobject]@{Success=[bool]$stopped.Success;Message=$(if($stopped.Success){'Automatic battery mode is off. Background apps are back to normal.'}else{$stopped.Message})}
}

# ---- Appearance guard: keep Windows Energy Saver from dimming or flattening the desktop ----
function Get-FramewellEnergySaverSettings {
    $scheme=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/getactivescheme')
    $guid=[regex]::Match([string]$scheme.Output,'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}').Value
    if(-not $guid){throw 'The active power plan could not be read.'}
    $values=@{}
    foreach($setting in @($script:FramewellEnergySaverThreshold,$script:FramewellEnergySaverBrightness)){
        # Energy Saver settings are hidden; /qh includes them.
        $query=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/qh',$guid,$script:FramewellEnergySaverGroup,$setting)
        $match=[regex]::Match([string]$query.Output,'(?im)DC Power Setting Index:\s*0x([0-9a-f]+)')
        $values[$setting]=if($match.Success){[Convert]::ToInt32($match.Groups[1].Value,16)}else{$null}
    }
    [pscustomobject]@{SchemeGuid=$guid;ThresholdPercent=$values[$script:FramewellEnergySaverThreshold];BrightnessPercent=$values[$script:FramewellEnergySaverBrightness]}
}
function Get-FramewellAppearanceGuard {
    $journal=Read-FramewellBatteryJson (Get-FramewellBatteryStatePath 'battery-guard.json')
    $current=$null;$message=''
    try{$current=Get-FramewellEnergySaverSettings}catch{$message=$_.Exception.Message}
    [pscustomobject]@{
        Enabled=[bool]($journal -and $journal.Enabled)
        ThresholdPercent=$(if($current){$current.ThresholdPercent}else{$null})
        BrightnessPercent=$(if($current){$current.BrightnessPercent}else{$null})
        Message=$message
    }
}
function Set-FramewellPowerSettingValue {
    param([string]$Scheme,[string]$Setting,[int]$Value)
    $result=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/setdcvalueindex',$Scheme,$script:FramewellEnergySaverGroup,$Setting,[string]$Value)
    if($result.ExitCode -ne 0){throw ('Windows did not accept the Energy Saver change: '+([string]$result.Error).Trim())}
}
function Enable-FramewellAppearanceGuard {
    $journalPath=Get-FramewellBatteryStatePath 'battery-guard.json'
    $existing=Read-FramewellBatteryJson $journalPath
    $current=Get-FramewellEnergySaverSettings
    if($null -eq $current.ThresholdPercent){throw 'Energy Saver settings are not available on this Windows version.'}
    # Keep the first recorded original if the guard is applied again.
    $original=if($existing -and $existing.Enabled -and $existing.SchemeGuid -eq $current.SchemeGuid){$existing}else{[pscustomobject]@{Enabled=$true;SchemeGuid=$current.SchemeGuid;ThresholdPercent=$current.ThresholdPercent;BrightnessPercent=$current.BrightnessPercent;AppliedUtc=[datetime]::UtcNow.ToString('o')}}
    Save-FramewellBatteryJson $journalPath $original
    Set-FramewellPowerSettingValue $current.SchemeGuid $script:FramewellEnergySaverThreshold 0
    if($null -ne $current.BrightnessPercent){Set-FramewellPowerSettingValue $current.SchemeGuid $script:FramewellEnergySaverBrightness 100}
    $null=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/setactive',$current.SchemeGuid)
    [pscustomobject]@{Success=$true;Message='Energy Saver will no longer turn itself on and change brightness or transparency. Battery mode handles background savings instead.'}
}
function Disable-FramewellAppearanceGuard {
    $journalPath=Get-FramewellBatteryStatePath 'battery-guard.json'
    $journal=Read-FramewellBatteryJson $journalPath
    if(-not($journal -and $journal.Enabled)){return [pscustomobject]@{Success=$true;Message='Energy Saver settings were not changed by Framewell.'}}
    $current=Get-FramewellEnergySaverSettings
    $notes=@()
    if($current.SchemeGuid -ne $journal.SchemeGuid){$notes+='Your power plan changed since the guard was applied; its settings were left as they are.'}
    else{
        # Restore only values that still match what Framewell set, preserving later manual changes.
        if($current.ThresholdPercent -eq 0 -and $null -ne $journal.ThresholdPercent){Set-FramewellPowerSettingValue $current.SchemeGuid $script:FramewellEnergySaverThreshold ([int]$journal.ThresholdPercent)}else{$notes+='The Energy Saver threshold was changed elsewhere and was kept.'}
        if($current.BrightnessPercent -eq 100 -and $null -ne $journal.BrightnessPercent){Set-FramewellPowerSettingValue $current.SchemeGuid $script:FramewellEnergySaverBrightness ([int]$journal.BrightnessPercent)}
        $null=Invoke-GamingSystemCommand -Name 'powercfg.exe' -Arguments @('/setactive',$current.SchemeGuid)
    }
    Remove-Item -LiteralPath $journalPath -ErrorAction SilentlyContinue
    [pscustomobject]@{Success=$true;Message=((@('Energy Saver settings restored.')+$notes) -join ' ')}
}

# ---- Readings ----
# Design capacity and cycle count need administrator WMI access on many laptops.
# The standard Windows battery report provides them without elevation; read it once.
function Get-FramewellBatteryDesign {
    if($script:FramewellBatteryDesign){return $script:FramewellBatteryDesign}
    $folder=Join-Path ([IO.Path]::GetTempPath()) ('framewell-battery-'+[guid]::NewGuid().ToString('N'))
    $result=[pscustomobject]@{DesignMWh=$null;FullMWh=$null;CycleCount=$null}
    try{
        New-Item -ItemType Directory -Path $folder -Force|Out-Null
        $start=New-Object Diagnostics.ProcessStartInfo
        $start.FileName=Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
        $start.Arguments='/batteryreport /xml /output battery-report.xml'
        $start.WorkingDirectory=$folder;$start.UseShellExecute=$false;$start.CreateNoWindow=$true
        $start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
        $process=[Diagnostics.Process]::Start($start)
        try{$null=$process.StandardOutput.ReadToEndAsync();$null=$process.StandardError.ReadToEndAsync();if(-not $process.WaitForExit(15000)){try{$process.Kill()}catch{};return $result}}finally{$process.Dispose()}
        $file=Join-Path $folder 'battery-report.xml'
        if(Test-Path -LiteralPath $file){
            $settings=New-Object Xml.XmlReaderSettings;$settings.DtdProcessing='Prohibit';$settings.XmlResolver=$null
            $reader=[Xml.XmlReader]::Create($file,$settings)
            try{$document=New-Object Xml.XmlDocument;$document.XmlResolver=$null;$document.Load($reader)}finally{$reader.Dispose()}
            $batteries=@($document.GetElementsByTagName('Battery'))
            $design=($batteries|ForEach-Object{[double]$_.DesignCapacity}|Measure-Object -Sum).Sum
            $full=($batteries|ForEach-Object{[double]$_.FullChargeCapacity}|Measure-Object -Sum).Sum
            $cycles=@($batteries|ForEach-Object{[int]$_.CycleCount}|Where-Object{$_ -gt 0})
            $result=[pscustomobject]@{DesignMWh=$(if($design -gt 0){$design}else{$null});FullMWh=$(if($full -gt 0){$full}else{$null});CycleCount=$(if($cycles.Count){($cycles|Measure-Object -Maximum).Maximum}else{$null})}
        }
    }catch{}
    finally{Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue}
    if($result.DesignMWh){$script:FramewellBatteryDesign=$result}
    $result
}
function Get-FramewellBatteryReading {
    Initialize-FramewellBatteryNative
    $power=[Framewell.Battery.Native]::ReadPower()
    $status=@(Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction SilentlyContinue|Where-Object Active)
    $full=(@(Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue)|Measure-Object FullChargedCapacity -Sum).Sum
    $design=(@(Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue)|Measure-Object DesignedCapacity -Sum).Sum
    $cycles=@(Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount -ErrorAction SilentlyContinue|ForEach-Object CycleCount|Where-Object {$_ -gt 0})
    if(-not($design -gt 0) -or -not $cycles.Count){
        $report=Get-FramewellBatteryDesign
        if(-not($design -gt 0) -and $report.DesignMWh){$design=$report.DesignMWh}
        if(-not($full -gt 0) -and $report.FullMWh){$full=$report.FullMWh}
        if(-not $cycles.Count -and $report.CycleCount){$cycles=@($report.CycleCount)}
    }
    $remaining=($status|Measure-Object RemainingCapacity -Sum).Sum
    $discharge=($status|Measure-Object DischargeRate -Sum).Sum
    $charge=($status|Measure-Object ChargeRate -Sum).Sum
    $watts=$null;$direction='Idle'
    if($power.OnBattery -and $discharge -gt 0){$watts=[math]::Round($discharge/1000,1);$direction='Discharging'}
    elseif(-not $power.OnBattery -and $charge -gt 0){$watts=[math]::Round($charge/1000,1);$direction='Charging'}
    $minutes=$null
    if($power.OnBattery -and $discharge -gt 0 -and $remaining -gt 0){$minutes=[int][math]::Round($remaining/$discharge*60)}
    elseif($power.OnBattery -and $power.SecondsRemaining -gt 0){$minutes=[int][math]::Round($power.SecondsRemaining/60)}
    [pscustomobject]@{
        HasBattery=$power.HasBattery;OnBattery=$power.OnBattery;ChargePercent=$power.ChargePercent
        Watts=$watts;Direction=$direction;MinutesRemaining=$minutes;EnergySaverOn=$power.EnergySaverOn
        HealthPercent=$(if($full -gt 0 -and $design -gt 0){[math]::Min(100,[math]::Round($full/$design*100))}else{$null})
        FullChargeWh=$(if($full -gt 0){[math]::Round($full/1000,1)}else{$null});DesignWh=$(if($design -gt 0){[math]::Round($design/1000,1)}else{$null})
        CycleCount=$(if($cycles.Count){[int]($cycles|Measure-Object -Maximum).Maximum}else{$null})
        ReadUtc=[datetime]::UtcNow.ToString('o')
    }
}
function Get-FramewellHdrState {
    Initialize-FramewellBatteryNative
    try{
        $display=[Framewell.Battery.Native]::InternalHdr()
        if(-not $display){return [pscustomobject]@{Available=$false;Supported=$false;Enabled=$false;Message='No built-in display was found.'}}
        [pscustomobject]@{Available=$true;Supported=$display.Supported;Enabled=$display.Enabled;Message=$(if(-not $display.Supported){'The built-in display does not support HDR.'}elseif($display.Enabled){'HDR is on for the built-in display.'}else{'HDR is off for the built-in display.'})}
    }catch{[pscustomobject]@{Available=$false;Supported=$false;Enabled=$false;Message=('HDR state could not be read: '+$_.Exception.Message)}}
}
function Get-FramewellGraphicsAdapters {
    Initialize-FramewellBatteryNative
    try{@([Framewell.Battery.Native]::ReadAdapters()|Where-Object {-not $_.Software})}catch{@()}
}
function Get-FramewellGpuCounterSamples {
    param([string]$Counter,[int]$SampleInterval=0)
    try{
        $arguments=@{Counter=$Counter;ErrorAction='Stop'}
        if($SampleInterval -gt 0){$arguments.SampleInterval=$SampleInterval;$arguments.MaxSamples=1}
        @((Get-Counter @arguments).CounterSamples)
    }catch{@()}
}
function ConvertFrom-FramewellGpuInstance {
    param([string]$InstanceName)
    $match=[regex]::Match($InstanceName,'pid_(\d+)_(luid_0x[0-9a-f]{8}_0x[0-9a-f]{8})',[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if(-not $match.Success){return $null}
    [pscustomobject]@{ProcessId=[int]$match.Groups[1].Value;Luid=$match.Groups[2].Value.ToLowerInvariant()}
}
function Get-FramewellEnergyImpact {
    param([ValidateRange(1,10)][int]$Seconds=2,[ValidateRange(1,30)][int]$Top=10)
    $adapters=@(Get-FramewellGraphicsAdapters)
    $nvidia=@($adapters|Where-Object Nvidia|ForEach-Object {$_.LuidKey.ToLowerInvariant()})
    $cores=[Environment]::ProcessorCount
    $before=@{}
    foreach($process in Get-Process){try{if($null -ne $process.TotalProcessorTime){$before[$process.Id]=@{Cpu=$process.TotalProcessorTime.TotalMilliseconds;Start=$process.StartTime}}}catch{}}
    $clock=[Diagnostics.Stopwatch]::StartNew()
    # The GPU engine sample doubles as the CPU measurement window.
    $engine=Get-FramewellGpuCounterSamples '\GPU Engine(*)\Utilization Percentage' $Seconds
    if(-not $engine.Count){Start-Sleep -Seconds $Seconds}
    $elapsed=[math]::Max(0.5,$clock.Elapsed.TotalMilliseconds)
    $memory=Get-FramewellGpuCounterSamples '\GPU Process Memory(*)\Local Usage'
    $gpu=@{};$onNvidia=@{}
    foreach($sample in $engine){$id=ConvertFrom-FramewellGpuInstance $sample.InstanceName;if(-not $id){continue};$gpu[$id.ProcessId]=[double]$gpu[$id.ProcessId]+$sample.CookedValue;if($id.Luid -in $nvidia -and $sample.CookedValue -gt 0){$onNvidia[$id.ProcessId]=$true}}
    foreach($sample in $memory){$id=ConvertFrom-FramewellGpuInstance $sample.InstanceName;if($id -and $id.Luid -in $nvidia -and $sample.CookedValue -gt 0){$onNvidia[$id.ProcessId]=$true}}
    $rows=@{}
    foreach($process in Get-Process){
        $cpu=0.0
        try{$previous=$before[$process.Id];if($previous -and $process.StartTime -eq $previous.Start){$cpu=[math]::Max(0,($process.TotalProcessorTime.TotalMilliseconds-$previous.Cpu)/$elapsed/$cores*100)}}catch{}
        $graphics=[math]::Min(100,[double]$gpu[$process.Id])
        if($cpu -le 0 -and $graphics -le 0 -and -not $onNvidia[$process.Id]){continue}
        $name=[string]$process.ProcessName
        if(-not $rows.ContainsKey($name)){$path='';try{$path=[string]$process.Path}catch{};$rows[$name]=[pscustomobject]@{Name=$name;Path=$path;Cpu=0.0;Gpu=0.0;Processes=0;Nvidia=$false}}
        $row=$rows[$name];$row.Cpu+=$cpu;$row.Gpu=[math]::Min(100,$row.Gpu+$graphics);$row.Processes++
        if($onNvidia[$process.Id]){$row.Nvidia=$true}
        if(-not $row.Path){try{$row.Path=[string]$process.Path}catch{}}
    }
    $idle=@('Idle','System','Memory Compression','Registry','Secure System')
    @($rows.Values|Where-Object {$_.Name -notin $idle}|ForEach-Object{
        $_|Add-Member -NotePropertyName Impact -NotePropertyValue ([math]::Round($_.Cpu+($_.Gpu*0.6),1)) -PassThru
    }|Sort-Object Impact -Descending|Select-Object -First $Top|ForEach-Object{
        $_.Cpu=[math]::Round($_.Cpu,1);$_.Gpu=[math]::Round($_.Gpu,1);$_
    })
}
function Get-FramewellGraphicsState {
    $adapters=@(Get-FramewellGraphicsAdapters)
    $nvidia=@($adapters|Where-Object Nvidia)|Select-Object -First 1
    $users=@()
    if($nvidia){
        $luid=$nvidia.LuidKey.ToLowerInvariant();$ids=@{}
        foreach($sample in (Get-FramewellGpuCounterSamples '\GPU Process Memory(*)\Local Usage')){$id=ConvertFrom-FramewellGpuInstance $sample.InstanceName;if($id -and $id.Luid -eq $luid -and $sample.CookedValue -gt 0){$ids[$id.ProcessId]=$true}}
        $users=@($ids.Keys|ForEach-Object{try{(Get-Process -Id $_ -ErrorAction Stop).ProcessName}catch{}}|Where-Object {$_}|Sort-Object -Unique)
    }
    $ghelper=[bool](Get-Process -Name 'GHelper' -ErrorAction SilentlyContinue)
    $armoury=[bool](Get-Process -Name 'ArmouryCrate*' -ErrorAction SilentlyContinue)
    [pscustomobject]@{
        Integrated=[string]((@($adapters|Where-Object {-not $_.Nvidia})|Select-Object -First 1).Name)
        Discrete=$(if($nvidia){[string]$nvidia.Name}else{''})
        DiscreteActive=[bool]$nvidia
        Users=$users
        LaptopTool=$(if($ghelper){'G-Helper'}elseif($armoury){'Armoury Crate'}else{''})
    }
}
function Get-FramewellBatterySnapshot {
    [pscustomobject]@{
        Reading=Get-FramewellBatteryReading
        Policy=Get-FramewellBatteryPolicy
        Agent=Get-FramewellBatteryAgentStatus
        Guard=Get-FramewellAppearanceGuard
        Hdr=Get-FramewellHdrState
        Graphics=Get-FramewellGraphicsState
    }
}
