param([string]$Root=$PSScriptRoot)
$ErrorActionPreference='Stop'
$root=$Root
. (Join-Path $root 'MacInterface.ps1')
if(Test-Path -LiteralPath (Join-Path $root 'SessionReview.ps1')){. (Join-Path $root 'SessionReview.ps1')}
function Get-GamingPreferences {[pscustomobject]@{Theme='Dark';CloseAfterActivation=$true}}
$sandbox=Join-Path ([IO.Path]::GetTempPath()) ('framewell-workspace-tests-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($sandbox)
$script:FramewellWorkspaceRoot=$sandbox
$checks=0
function Assert-Workspace($Condition,[string]$Name){if(-not $Condition){throw $Name};$script:checks++}
$ui=$null
try {
    $defaults=Get-FramewellWorkspacePreferences
    Assert-Workspace ($defaults.Density -eq 'comfortable' -and @($defaults.Widgets.PSObject.Properties).Count -eq 6) 'Default workspace settings'
    foreach($bad in @([pscustomobject]@{Density='tiny'},[pscustomobject]@{Widgets=[pscustomobject]@{Bad=$true}},[pscustomobject]@{Widgets=[pscustomobject]@{Memory='yes'}},[pscustomobject]@{Unknown=1},[pscustomobject]@{Version=99})){$rejected=$false;try{$null=ConvertTo-FramewellWorkspacePreferences $bad}catch{$rejected=$true};Assert-Workspace $rejected 'Invalid setting rejected'}
    foreach($bad in @(123,'text',@(1,2),[pscustomobject]@{Widgets=123},[pscustomobject]@{Widgets=@(1,2)},[pscustomobject]@{Version=$true},[pscustomobject]@{Density=@('compact')})){$rejected=$false;try{$null=ConvertTo-FramewellWorkspacePreferences $bad}catch{$rejected=$true};Assert-Workspace $rejected 'Invalid object shape rejected'}
    $saved=Get-FramewellWorkspaceDefaults;$saved.Density='compact';$saved.Widgets.Memory=$false;$null=Set-FramewellWorkspacePreferences $saved
    $loaded=Get-FramewellWorkspacePreferences
    Assert-Workspace ($loaded.Density -eq 'compact' -and -not $loaded.Widgets.Memory) 'Preferences persist atomically'
    Assert-Workspace (@(Get-ChildItem (Join-Path $sandbox 'state') -Filter '*.tmp').Count -eq 0) 'No orphaned atomic-save files'
    $ui=Show-MacGamingPanel -CreateOnly
    Assert-Workspace $ui.WorkspaceBuilt 'Workspace UI constructed'
    Assert-Workspace ($ui.WorkspaceWidgets.Memory.Visibility -eq 'Collapsed') 'Saved widget visibility applied at startup'
    Assert-Workspace ($ui.WorkspaceQuickGrid.Columns -eq 1) 'Single visible quick widget fills its row'
    $controlCount=$ui.Controls.Count;Add-FramewellWorkspaceControls $ui
    Assert-Workspace ($controlCount -eq $ui.Controls.Count) 'Workspace construction is idempotent'
    $ui.Controls.WorkspaceThemeSearch.Text='jotaro'
    Assert-Workspace ($ui.Controls.WorkspaceThemeChoices.Children.Count -eq 1) 'Theme search filters the full catalog'
    $ui.Controls.WorkspaceThemeSearch.Text=''
    Assert-Workspace ($ui.Controls.WorkspaceThemeChoices.Children.Count -eq 33) 'All themes remain available'
    foreach($theme in @('Light','OLED','Diavolo')){Apply-MacGamingTheme $ui $theme;foreach($page in @('Overview','Settings')){Set-MacGamingPage $ui $page;$ui.Window.Content.Measure([Windows.Size]::new(1050,790));$ui.Window.Content.Arrange([Windows.Rect]::new(0,0,1050,790));$ui.Window.Content.UpdateLayout();Assert-Workspace ($ui.Controls[('Page'+$page)].ActualWidth -gt 600) ($theme+' '+$page+' has usable content width')}}
    Assert-Workspace ($ui.WorkspaceWidgets.Memory.Visibility -eq 'Collapsed') 'Navigation and theme changes retain widget preference'
    $normal=Get-FramewellWorkspaceDefaults;Apply-FramewellWorkspacePreferences $ui $normal
    Assert-Workspace ($ui.WorkspaceWidgets.Memory.Visibility -eq 'Visible' -and $ui.WorkspaceQuickGrid.Columns -eq 2) 'Default layout restores both widgets'
    Add-FramewellWorkspaceActivity $ui 'Example completed.' 'Action';Add-FramewellWorkspaceActivity $ui 'Example completed.' 'Action'
    Assert-Workspace (@($ui.WorkspaceEvents).Count -eq 1) 'Duplicate activity is suppressed'
    Assert-Workspace ((ConvertTo-FramewellWorkspaceMessage 'api_key=secretvalue') -eq 'api_key=[redacted]') 'Known secret labels are redacted'
    $ui.ReadStatus=@{Overview=@{State='TimedOut';StartedUtc='now';FinishedUtc='now';DurationMs=60000;Error='A test timeout'}}
    Update-FramewellWorkspaceReadiness $ui
    Assert-Workspace ($ui.Controls.WorkspaceReadinessHeading.Text -match 'needs attention') 'Worker failure is visible'
    $ui.Dashboard=[pscustomobject]@{ProcessCount=200;RamGiB=32;UsedRamGiB=12;RefreshHz=144;TimerCurrentMs=1;Secret='never-export'}
    $report=Get-FramewellWorkspaceReport $ui;$json=$report|ConvertTo-Json -Depth 8
    Assert-Workspace ($json -notmatch 'never-export|Example completed|A test timeout') 'Diagnostic report excludes raw activity, error text, and arbitrary fields'
    Assert-Workspace ($report.Readings.ProcessCount -eq 200 -and $report.Workers.Count -eq 1) 'Diagnostic report contains useful allowlisted values'
    $invalidPath=Join-Path $sandbox 'state\workspace-preferences.json';[IO.File]::WriteAllText($invalidPath,'broken-json');$badRead=Get-FramewellWorkspacePreferences
    Assert-Workspace ($badRead.Density -eq 'comfortable' -and $script:FramewellWorkspacePreferenceError -and [IO.File]::ReadAllText($invalidPath) -eq 'broken-json') 'Invalid saved preferences remain untouched with a recoverable message'
    [pscustomobject]@{Success=$true;Checks=$checks;Themes=33;Message='Isolated workspace persistence, UI layout, filtering, diagnostics and recovery checks; production state untouched.'}|ConvertTo-Json
} finally {if($ui){Stop-FramewellReads $ui;$ui.Window.Close()};if($sandbox.StartsWith([IO.Path]::GetTempPath(),[StringComparison]::OrdinalIgnoreCase)){Remove-Item -LiteralPath $sandbox -Recurse -Force}}
