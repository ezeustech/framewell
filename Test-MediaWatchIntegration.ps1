$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
. (Join-Path $PSScriptRoot 'MacInterface.ps1')
$script:GamingRoot=$PSScriptRoot
$snapshot=[pscustomobject]@{storage=@([pscustomobject]@{drive='E:';free=25GB;overBudget=5GB});downloads=@([pscustomobject]@{amount_left=10GB});validation=[pscustomobject]@{items=@([pscustomobject]@{status='attention'})};imports=@();services=@([pscustomobject]@{status='online'});gaming=$false;updated=[datetimeoffset]::UtcNow.ToString('o')}
$summary=Get-FramewellMediaWatchSummary -Snapshot $snapshot
if($summary.Heading -ne 'Media needs attention' -or $summary.Detail -notmatch '25.0 GB free' -or $summary.Detail -notmatch '1 pending downloads'){throw 'Status summary did not preserve storage and queue details'}
$snapshot.gaming=$true
if((Get-FramewellMediaWatchSummary -Snapshot $snapshot).Heading -ne 'Checks paused for Gaming Mode'){throw 'Gaming Mode state is not represented'}
$window=New-Object Windows.Window
[Windows.NameScope]::SetNameScope($window,(New-Object Windows.NameScope))
$window.Resources['Card']=New-Object Windows.Style([Windows.Controls.Border])
$scroll=New-Object Windows.Controls.ScrollViewer;$scroll.Content=New-Object Windows.Controls.StackPanel
$quick=New-Object Windows.Controls.Button;$quickPanel=New-Object Windows.Controls.StackPanel;[void]$quickPanel.Children.Add($quick)
$ui=@{Window=$window;Controls=@{PageProfiles=$scroll;NavProfiles=(New-Object Windows.Controls.Button);QuickProfiles=$quick;StatusText=(New-Object Windows.Controls.TextBlock)}}
Initialize-FramewellReads $ui
Add-FramewellMediaWatchControls $ui
Add-FramewellMediaWatchControls $ui
foreach($name in @('MediaWatchHeading','MediaWatchDetail','MediaWatchUpdated','OpenMediaWatch','RefreshMediaWatch','QuickMediaWatch')){if(-not $ui.Controls.ContainsKey($name)){throw "Missing control $name"}}
if($scroll.Content.Children.Count -ne 1 -or $quickPanel.Children.Count -ne 2){throw 'Companion controls were added more than once'}
$watch=[Diagnostics.Stopwatch]::StartNew();Request-FramewellMediaWatch $ui;$dispatch=$watch.ElapsedMilliseconds
while($ui.ReadJobs.Count -and $watch.Elapsed.TotalSeconds -lt 15){
 $frame=New-Object Windows.Threading.DispatcherFrame;$exit=New-Object Windows.Threading.DispatcherTimer;$exit.Interval=[timespan]::FromMilliseconds(30)
 $exit.Add_Tick({$frame.Continue=$false;$exit.Stop()}.GetNewClosure());$exit.Start();[Windows.Threading.Dispatcher]::PushFrame($frame)
}
if($ui.ReadJobs.Count){throw 'Companion status did not return'}
if($ui.Controls.MediaWatchHeading.Text -notin @('Media monitor connected','Media needs attention','Checks paused for Gaming Mode','Media Watch is not running')){throw ('Unexpected companion state: '+$ui.Controls.MediaWatchHeading.Text+' '+$ui.Controls.StatusText.Text)}
Stop-FramewellReads $ui
[pscustomobject]@{Passed=5;ControlsAddedOnce=$true;Status=$ui.Controls.MediaWatchHeading.Text;BackgroundDispatchMs=$dispatch;SystemSettingsChanged=$false}|ConvertTo-Json
