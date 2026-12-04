param([string]$Root=$PSScriptRoot)
# Builds the dashboard with the Battery page in a temporary install folder and renders it with a
# sample snapshot. No agent is started and no power, display or process state is changed.
$ErrorActionPreference='Stop'
. (Join-Path $Root 'MacInterface.ps1')
if(Test-Path -LiteralPath (Join-Path $Root 'SessionReview.ps1')){. (Join-Path $Root 'SessionReview.ps1')}
. (Join-Path $Root 'BatteryMode.ps1')
. (Join-Path $Root 'BatteryInterface.ps1')
function Get-GamingPreferences {[pscustomobject]@{Theme='Dark';CloseAfterActivation=$true}}
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('framewell-battery-ui-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($sandbox)
$script:FramewellWorkspaceRoot=$sandbox
$script:FramewellBatteryRoot=$sandbox
$script:Started=0
function Start-FramewellBatteryAgent {$script:Started++;[pscustomobject]@{Success=$true;Message='fake'}}
function Send-FramewellBatteryAgentSignal {param([string]$Signal);$false}
$checks=0
function Assert-BatteryUi($Condition,[string]$Name){if(-not $Condition){throw ('FAILED: '+$Name)};$script:checks++}
$ui=$null
try{
    $ui=Show-MacGamingPanel -CreateOnly
    Assert-BatteryUi $ui.BatteryBuilt 'Battery page is constructed'
    foreach($name in @('NavBattery','PageBattery','BatteryCharge','BatteryWatts','BatteryTime','BatteryAutomatic','BatteryEfficiency','BatteryIgnoreTimers','BatteryProtectAudio','BatteryMaximum','BatteryHdr','BatteryAppearanceGuard','BatterySave','BatteryThrottledList','BatteryExclusionList','BatteryImpactList','BatteryGraphics','QuickBattery')){
        Assert-BatteryUi ($ui.Controls.ContainsKey($name)) ('Battery control exists: '+$name)
    }
    $nav=$ui.Controls.NavOverview.Parent
    Assert-BatteryUi ($nav.Children.IndexOf($ui.Controls.NavBattery) -eq $nav.Children.IndexOf($ui.Controls.NavPerformance)+1) 'Battery sits right after Performance in the sidebar'
    Assert-BatteryUi ($script:Started -eq 0) 'Opening the dashboard does not start the agent while battery mode is off'
    $count=$ui.Controls.Count;Add-FramewellBatteryControls $ui
    Assert-BatteryUi ($count -eq $ui.Controls.Count) 'Battery page construction is idempotent'
    $snapshot=[pscustomobject]@{
        Reading=[pscustomobject]@{HasBattery=$true;OnBattery=$true;ChargePercent=44;Watts=12.4;Direction='Discharging';MinutesRemaining=135;HealthPercent=86;FullChargeWh=62.6;DesignWh=73;CycleCount=$null}
        Policy=Get-FramewellBatteryPolicy
        Agent=[pscustomobject]@{Running=$true;Active=$true;ProcessesInEfficiency=5;ProtectedVisible=3;ProtectedAudio=1;HdrTurnedOff=$false;Message='';Apps=@([pscustomobject]@{Name='OneDrive';Path='C:\Apps\OneDrive.exe';Processes=2})}
        Guard=[pscustomobject]@{Enabled=$false;ThresholdPercent=30;BrightnessPercent=70;Message=''}
        Hdr=[pscustomobject]@{Supported=$true;Enabled=$true;Message='HDR is on.'}
        Graphics=[pscustomobject]@{DiscreteActive=$false;Integrated='AMD Radeon 780M';Discrete='NVIDIA GeForce RTX 4060';Users=@();LaptopTool='G-Helper'}
    }
    $snapshot.Policy.Automatic=$true
    Update-FramewellBatteryPage $ui $snapshot
    Assert-BatteryUi ($ui.Controls.BatteryCharge.Text -eq '44%' -and $ui.Controls.BatteryChargeMeter.Value -eq 44) 'Charge and meter show the reading'
    Assert-BatteryUi ($ui.Controls.BatteryTime.Text -eq '2 h 15 min') 'Time left is shown on battery'
    Assert-BatteryUi ($ui.Controls.BatteryChargeCaption.Text -match 'health 86%') 'Battery health is shown'
    Assert-BatteryUi ($ui.Controls.BatteryAgentState.Text -match '^Active now') 'Active state summarizes the agent'
    Assert-BatteryUi ($ui.Controls.BatteryAutomatic.IsChecked -eq $true) 'Automatic toggle reflects the policy'
    Assert-BatteryUi (@($ui.Controls.BatteryThrottledList.ItemsSource).Count -eq 1) 'Efficiency list shows throttled apps'
    Assert-BatteryUi ($ui.Controls.BatteryAppearanceGuardHint.Text -match 'turns on at 30%') 'Guard hint explains the current Energy Saver threshold'
    Assert-BatteryUi ($ui.Controls.BatteryGraphicsHint.Text -match 'G-Helper') 'Graphics card credits G-Helper for GPU modes'
    $snapshot.Reading.HasBattery=$false;$snapshot.Reading.OnBattery=$false;$snapshot.Agent.Active=$false
    Update-FramewellBatteryPage $ui $snapshot
    Assert-BatteryUi ($ui.Controls.BatteryChargeCaption.Text -match 'No battery') 'Desktop PCs without a battery are handled'
    foreach($theme in @('Light','OLED','Dark')){
        Apply-MacGamingTheme $ui $theme;Set-MacGamingPage $ui 'Battery'
        $ui.Window.Content.Measure([Windows.Size]::new(1050,790));$ui.Window.Content.Arrange([Windows.Rect]::new(0,0,1050,790));$ui.Window.Content.UpdateLayout()
        Assert-BatteryUi ($ui.Controls.PageBattery.ActualWidth -gt 600) ($theme+' Battery page has usable content width')
    }
    Assert-BatteryUi ($ui.CurrentPage -eq 'Battery') 'Battery page can be selected'
    Assert-BatteryUi (-not(Test-Path -LiteralPath (Join-Path $sandbox 'state\battery-guard.json'))) 'Rendering never applies the appearance guard'
}finally{if($ui){if($ui.BatteryTimer){$ui.BatteryTimer.Stop()};$ui.Window.Close()};Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue}
[pscustomobject]@{Passed=$true;Checks=$checks;LiveSettingsChanged=$false}|ConvertTo-Json
