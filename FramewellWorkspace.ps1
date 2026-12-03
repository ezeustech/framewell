# Local workspace customization. It never changes gaming, media or Windows settings.
$script:FramewellWorkspaceRoot=$PSScriptRoot

function Get-FramewellWorkspaceDefaults {
    [pscustomobject]@{Version=1;Density='comfortable';Widgets=[pscustomobject][ordered]@{Readings=$true;Memory=$true;QuickAccess=$true;Recovery=$true;Readiness=$true;Activity=$true}}
}
function ConvertTo-FramewellWorkspacePreferences {
    param([Parameter(Mandatory=$true)]$Preferences)
    if($Preferences -isnot [pscustomobject]){throw 'Workspace settings must be an object.'}
    $result=Get-FramewellWorkspaceDefaults
    foreach($property in $Preferences.PSObject.Properties){if($property.Name -notin @('Version','Density','Widgets')){throw ('Unknown workspace setting: '+$property.Name)}}
    if($Preferences.PSObject.Properties['Version'] -and (($Preferences.Version -isnot [int] -and $Preferences.Version -isnot [long]) -or $Preferences.Version -ne 1)){throw 'Unsupported workspace settings version.'}
    if($Preferences.PSObject.Properties['Density']){if($Preferences.Density -isnot [string] -or $Preferences.Density -notin @('comfortable','compact')){throw 'Choose Comfortable or Compact density.'};$result.Density=[string]$Preferences.Density}
    if($Preferences.PSObject.Properties['Widgets']){
        if($Preferences.Widgets -isnot [pscustomobject]){throw 'Invalid overview widget settings.'}
        foreach($property in $Preferences.Widgets.PSObject.Properties){
            if(-not $result.Widgets.PSObject.Properties[$property.Name]){throw ('Unknown overview widget: '+$property.Name)}
            if($property.Value -isnot [bool]){throw ('Widget visibility must be true or false: '+$property.Name)}
            $result.Widgets.($property.Name)=[bool]$property.Value
        }
    }
    return $result
}
function Get-FramewellWorkspacePreferences {
    $path=Join-Path $script:FramewellWorkspaceRoot 'state\workspace-preferences.json'
    $script:FramewellWorkspacePreferenceError=$null
    if(Test-Path -LiteralPath $path){try{return ConvertTo-FramewellWorkspacePreferences (Get-Content -LiteralPath $path -Raw|ConvertFrom-Json)}catch{$script:FramewellWorkspacePreferenceError='Saved workspace settings could not be read. Defaults are shown; Save workspace will replace the invalid settings.'}}
    Get-FramewellWorkspaceDefaults
}
function Save-FramewellWorkspaceJson {
    param([string]$Name,$Value)
    $folder=Join-Path $script:FramewellWorkspaceRoot 'state';[void][IO.Directory]::CreateDirectory($folder)
    $target=Join-Path $folder $Name;$temporary=Join-Path $folder ($Name+'.'+[guid]::NewGuid().ToString('N')+'.tmp')
    try{[IO.File]::WriteAllText($temporary,($Value|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false));if([IO.File]::Exists($target)){[IO.File]::Replace($temporary,$target,$null)}else{[IO.File]::Move($temporary,$target)}}finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
}
function Set-FramewellWorkspacePreferences {
    param([Parameter(Mandatory=$true)]$Preferences)
    $checked=ConvertTo-FramewellWorkspacePreferences $Preferences
    Save-FramewellWorkspaceJson 'workspace-preferences.json' $checked
    return $checked
}
function ConvertTo-FramewellWorkspaceMessage {
    param([string]$Message)
    $value=($Message -replace '[\r\n]+',' ').Trim()
    foreach($path in @($env:USERPROFILE,$script:FramewellWorkspaceRoot)){if($path){$value=$value.Replace($path,'[local folder]')}}
    $value=[regex]::Replace($value,'(?i)(token|api[_-]?key|password|secret)\s*[:=]\s*\S+','$1=[redacted]')
    if($value.Length -gt 350){$value=$value.Substring(0,350)+'...'}
    return $value
}
function Get-FramewellWorkspaceActivity {
    $path=Join-Path $script:FramewellWorkspaceRoot 'state\workspace-activity.json'
    if(Test-Path -LiteralPath $path){try{return @(Get-Content -LiteralPath $path -Raw|ConvertFrom-Json|Select-Object -Last 80)}catch{}}
    return @()
}
function Add-FramewellWorkspaceActivity {
    param($UI,[string]$Message,[string]$Kind='Action')
    if(-not $UI -or -not $UI.WorkspaceBuilt -or [string]::IsNullOrWhiteSpace($Message)){return}
    $message=ConvertTo-FramewellWorkspaceMessage $Message
    if(@($UI.WorkspaceEvents).Count -and $UI.WorkspaceEvents[-1].Message -eq $message){return}
    if($Kind -notin @('Action','Workspace','Worker','Report')){$Kind='Action'}
    $UI.WorkspaceEvents=@(@($UI.WorkspaceEvents)+[pscustomobject]@{At=[datetime]::UtcNow.ToString('o');Kind=$Kind;Message=$message}|Select-Object -Last 80)
    try{Save-FramewellWorkspaceJson 'workspace-activity.json' $UI.WorkspaceEvents}catch{}
    Update-FramewellWorkspaceActivity $UI
}
function Update-FramewellWorkspaceActivity {
    param($UI)
    if(-not $UI.Controls.ContainsKey('WorkspaceActivityText')){return}
    $rows=@($UI.WorkspaceEvents|Select-Object -Last 6);[array]::Reverse($rows)
    $lines=@($rows|ForEach-Object{$time='';try{$time=([datetime]::Parse($_.At)).ToLocalTime().ToString('MMM d, h:mm tt')}catch{};$time+'  '+$_.Kind+"`n"+$_.Message})
    $UI.Controls.WorkspaceActivityText.Text=if($lines.Count){$lines -join "`n`n"}else{'Your recent actions and check results will appear here.'}
}
function Get-FramewellWorkspaceAncestor {
    param($Control,[type]$Type)
    $node=$Control
    while($node){if($node -is $Type){return $node};$node=[Windows.LogicalTreeHelper]::GetParent($node)}
}
function Get-FramewellWorkspaceElements {
    param([Windows.DependencyObject]$Root)
    if(-not $Root){return}
    $Root
    foreach($child in [Windows.LogicalTreeHelper]::GetChildren($Root)){if($child -is [Windows.DependencyObject]){Get-FramewellWorkspaceElements $child}}
}
function Apply-FramewellWorkspacePreferences {
    param($UI,$Preferences)
    if(-not $UI.WorkspaceBuilt){return}
    $UI.WorkspacePreferences=ConvertTo-FramewellWorkspacePreferences $Preferences
    foreach($key in $UI.WorkspaceWidgets.Keys){if($UI.WorkspaceWidgets[$key]){$UI.WorkspaceWidgets[$key].Visibility=if($UI.WorkspacePreferences.Widgets.$key){'Visible'}else{'Collapsed'}}}
    if($UI.WorkspaceQuickGrid){$visible=@($UI.WorkspaceQuickGrid.Children|Where-Object Visibility -eq 'Visible').Count;$UI.WorkspaceQuickGrid.Columns=[math]::Max(1,$visible);$UI.WorkspaceQuickGrid.Visibility=if($visible){'Visible'}else{'Collapsed'}}
    foreach($entry in $UI.WorkspaceDensityTargets){$factor=if($UI.WorkspacePreferences.Density -eq 'compact'){0.72}else{1.0};$p=$entry.Padding;$entry.Control.Padding=[Windows.Thickness]::new($p.Left*$factor,$p.Top*$factor,$p.Right*$factor,$p.Bottom*$factor)}
    $UI.Controls.WorkspaceDensity.SelectedIndex=if($UI.WorkspacePreferences.Density -eq 'compact'){1}else{0}
    foreach($key in $UI.WorkspaceWidgets.Keys){$UI.Controls[('WorkspaceWidget'+$key)].IsChecked=[bool]$UI.WorkspacePreferences.Widgets.$key}
}
function Update-FramewellWorkspaceReadiness {
    param($UI)
    if(-not $UI -or -not $UI.WorkspaceBuilt){return}
    $jobs=if($UI.ReadJobs){$UI.ReadJobs.Count}else{0}
    $states=if($UI.ReadStatus){@($UI.ReadStatus.Values)}else{@()}
    $failed=@($states|Where-Object {$_.State -in @('Failed','TimedOut')})
    $UI.Controls.WorkspaceReadinessHeading.Text=if($failed.Count){'A background check needs attention'}elseif($jobs){'Refreshing '+$jobs+' background check'+$(if($jobs -ne 1){'s'})}elseif(-not $UI.WorkspaceSnapshotAt){'Waiting for a system snapshot'}elseif($UI.Active){'Gaming Mode is active'}else{'Your workspace is ready'}
    $at=if($UI.WorkspaceSnapshotAt){([datetime]$UI.WorkspaceSnapshotAt).ToLocalTime().ToString('h:mm:ss tt')}else{'not checked yet'}
    $rows=@('System snapshot: '+$at,'Read-only checks run when requested. No continuous system polling.')
    if($UI.ReadStatus){foreach($key in @($UI.ReadStatus.Keys|Sort-Object)){$r=$UI.ReadStatus[$key];$rows+=([string]$key+': '+[string]$r.State);if($r.State -in @('Failed','TimedOut') -and $r.Error){$rows+=(ConvertTo-FramewellWorkspaceMessage ([string]$r.Error))}}}
    $UI.Controls.WorkspaceReadinessDetail.Text=$rows -join "`n"
}
function Get-FramewellWorkspaceReport {
    param($UI)
    $d=$UI.Dashboard
    $workers=@();if($UI.ReadStatus){foreach($key in $UI.ReadStatus.Keys){$r=$UI.ReadStatus[$key];$workers+=[pscustomobject]@{Check=[string]$key;State=[string]$r.State;StartedUtc=$r.StartedUtc;FinishedUtc=$r.FinishedUtc;DurationMs=$r.DurationMs}}}
    # Deliberately whitelist values: no process command lines, executable paths, API secrets, or restore snapshots.
    [pscustomobject]@{Application='Framewell';ReportVersion=1;CreatedUtc=[datetime]::UtcNow.ToString('o');Theme=[string]$UI.Theme;GamingActive=[bool]$UI.Active;Busy=[bool]$UI.Busy;Workspace=ConvertTo-FramewellWorkspacePreferences $UI.WorkspacePreferences;SnapshotAt=$UI.WorkspaceSnapshotAt;Readings=[pscustomobject]@{ProcessCount=$d.ProcessCount;TotalMemoryGiB=$d.RamGiB;UsedMemoryGiB=$d.UsedRamGiB;RefreshHz=$d.RefreshHz;TimerResolutionMs=$d.TimerCurrentMs};LoadedGameCount=@($UI.Games).Count;LoadedProfileCount=@($UI.Profiles).Count;Workers=$workers;RecentActivityCount=@($UI.WorkspaceEvents).Count;Note='Only cached readings and allowlisted workspace settings are included. Free-text activity, paths, credentials and recovery data are omitted.'}
}
function Export-FramewellWorkspaceReport {
    param($UI)
    $dialog=New-Object Microsoft.Win32.SaveFileDialog;$dialog.Title='Export Framewell diagnostic report';$dialog.Filter='JSON report (*.json)|*.json';$dialog.FileName='framewell-report-'+(Get-Date -Format 'yyyy-MM-dd')+'.json';$dialog.InitialDirectory=[Environment]::GetFolderPath('MyDocuments')
    if($dialog.ShowDialog($UI.Window)){
        [IO.File]::WriteAllText($dialog.FileName,((Get-FramewellWorkspaceReport $UI)|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
        Add-FramewellWorkspaceActivity $UI 'Exported a local diagnostic report. Review it before sharing.' 'Report'
        Set-MacGamingStatus $UI 'Diagnostic report saved.'
    }
}
function Update-FramewellWorkspaceThemes {
    param($UI)
    if(-not $UI.Controls.ContainsKey('WorkspaceThemeChoices')){return}
    $panel=$UI.Controls.WorkspaceThemeChoices;$panel.Children.Clear();$search=[string]$UI.Controls.WorkspaceThemeSearch.Text
    $themes=@(Get-GamingThemes|Where-Object{[string]::IsNullOrWhiteSpace($search) -or ($_.Name+' '+$_.Group+' '+$_.Description).IndexOf($search,[StringComparison]::OrdinalIgnoreCase) -ge 0})
    foreach($theme in $themes){
        $choice=New-Object Windows.Controls.Button;$choice.Width=180;$choice.Margin='0,0,8,8';$choice.Padding='10,9';$choice.HorizontalContentAlignment='Stretch';$choice.Tag=[string]$theme.Id;$choice.ToolTip=$theme.Description
        [Windows.Automation.AutomationProperties]::SetName($choice,[string]$theme.Name)
        $content=New-Object Windows.Controls.StackPanel
        $swatches=New-Object Windows.Controls.WrapPanel
        foreach($color in @($theme.Accent,$theme.Metric,$theme.Background)){$swatch=New-Object Windows.Controls.Border;$swatch.Width=34;$swatch.Height=10;$swatch.CornerRadius=3;$swatch.Margin='0,0,4,7';$swatch.Background=[Windows.Media.BrushConverter]::new().ConvertFromString($color);[void]$swatches.Children.Add($swatch)}
        [void]$content.Children.Add($swatches);$label=New-MacText $UI $theme.Name 11;$label.FontWeight=if($UI.Theme -eq $theme.Id){'Bold'}else{'Normal'};[void]$content.Children.Add($label);$choice.Content=$content
        $choice.Add_Click({param($sender,$args)try{Save-MacGamingTheme $UI ([string]$sender.Tag);Update-FramewellWorkspaceThemes $UI}catch{Set-MacGamingStatus $UI $_.Exception.Message}}.GetNewClosure())
        [void]$panel.Children.Add($choice)
    }
    $UI.Controls.WorkspaceThemeCount.Text=[string]$themes.Count+' of '+@(Get-GamingThemes).Count+' themes'
}
function Add-FramewellWorkspaceControls {
    param($UI)
    if($UI.WorkspaceBuilt){return}
    $prefs=Get-FramewellWorkspacePreferences;$errorMessage=$script:FramewellWorkspacePreferenceError
    $UI.WorkspaceEvents=@(Get-FramewellWorkspaceActivity);$UI.WorkspaceWidgets=@{}
    $overview=$UI.Controls.PageOverview.Content
    $UI.WorkspaceWidgets.Readings=Get-FramewellWorkspaceAncestor $UI.Controls.ProcessCount ([Windows.Controls.Primitives.UniformGrid])
    $UI.WorkspaceWidgets.Memory=Get-FramewellWorkspaceAncestor $UI.Controls.QuickMemoryAvailable ([Windows.Controls.Border])
    $UI.WorkspaceWidgets.QuickAccess=Get-FramewellWorkspaceAncestor $UI.Controls.QuickGames ([Windows.Controls.Border])
    $UI.WorkspaceWidgets.Recovery=Get-FramewellWorkspaceAncestor $UI.Controls.StartMedia ([Windows.Controls.Border])
    $UI.WorkspaceQuickGrid=$UI.WorkspaceWidgets.Memory.Parent
    $readiness=New-MacCard $UI 'Workspace status';$UI.WorkspaceWidgets.Readiness=$readiness.Border
    $title=New-MacText $UI 'Waiting for your first snapshot' 15;$null=Register-MacControl $UI 'WorkspaceReadinessHeading' $title;[void]$readiness.Panel.Children.Add($title)
    $detail=New-MacText $UI '' 11 -Secondary;$detail.Margin='0,8,0,14';$null=Register-MacControl $UI 'WorkspaceReadinessDetail' $detail;[void]$readiness.Panel.Children.Add($detail)
    $buttons=New-Object Windows.Controls.WrapPanel
    foreach($entry in @(@('WorkspaceRefresh','Refresh system snapshot'),@('WorkspaceExport','Export report'),@('WorkspaceCustomize','Customize overview'))){[void]$buttons.Children.Add((New-MacButton $UI $entry[0] $entry[1]))}
    [void]$readiness.Panel.Children.Add($buttons);$overview.Children.Insert([math]::Min(4,$overview.Children.Count),$readiness.Border)
    $activity=New-MacCard $UI 'Recent activity';$UI.WorkspaceWidgets.Activity=$activity.Border
    $activityText=New-MacText $UI '' 11 -Secondary;$null=Register-MacControl $UI 'WorkspaceActivityText' $activityText;[void]$activity.Panel.Children.Add($activityText);[void]$overview.Children.Add($activity.Border)
    $appearance=$UI.Controls.AppearanceTheme.Parent
    $search=New-Object Windows.Controls.TextBox;$search.Margin='0,12,0,7';$search.ToolTip='Find a theme by name, group, or color description';[Windows.Automation.AutomationProperties]::SetName($search,'Search themes');$null=Register-MacControl $UI 'WorkspaceThemeSearch' $search
    [void]$appearance.Children.Add((New-MacText $UI 'Browse themes' 12));[void]$appearance.Children.Add($search)
    $count=New-MacText $UI '' 10 -Secondary;$count.Margin='0,0,0,8';$null=Register-MacControl $UI 'WorkspaceThemeCount' $count;[void]$appearance.Children.Add($count)
    $themeScroll=New-Object Windows.Controls.ScrollViewer;$themeScroll.MaxHeight=245;$themeScroll.VerticalScrollBarVisibility='Auto';$themeScroll.HorizontalScrollBarVisibility='Disabled'
    $choices=New-Object Windows.Controls.WrapPanel;$null=Register-MacControl $UI 'WorkspaceThemeChoices' $choices;$themeScroll.Content=$choices;[void]$appearance.Children.Add($themeScroll)
    $card=New-MacCard $UI 'Your workspace';$null=Register-MacControl $UI 'WorkspaceSettingsCard' $card.Border
    [void]$card.Panel.Children.Add((New-MacText $UI 'Choose overview widgets and spacing. Gaming Mode and your app profiles keep their own settings.' 11 -Secondary))
    [void]$card.Panel.Children.Add((New-MacInput $UI 'WorkspaceDensity' 'Information density' -Options @('Comfortable','Compact')))
    $widgetGrid=New-Object Windows.Controls.Primitives.UniformGrid;$widgetGrid.Columns=2;$widgetGrid.Margin='0,8,0,10'
    $labels=@{Readings='System readings';Memory='Memory toolkit';QuickAccess='Quick access';Recovery='Session recovery';Readiness='Workspace status';Activity='Recent activity'}
    foreach($key in @('Readings','Memory','QuickAccess','Recovery','Readiness','Activity')){[void]$widgetGrid.Children.Add((New-MacToggle $UI ('WorkspaceWidget'+$key) $labels[$key]))}
    [void]$card.Panel.Children.Add($widgetGrid)
    $saveRow=New-Object Windows.Controls.WrapPanel
    foreach($entry in @(@('WorkspaceSave','Save workspace'),@('WorkspaceReset','Restore default layout'),@('WorkspaceSettingsExport','Export report'))){[void]$saveRow.Children.Add((New-MacButton $UI $entry[0] $entry[1]))}
    [void]$card.Panel.Children.Add($saveRow)
    $hint=New-MacText $UI $(if($errorMessage){$errorMessage}else{'Navigation has no animated transitions. Views stay loaded while you switch tabs; system readings refresh on demand.'}) 11 -Secondary;$null=Register-MacControl $UI 'WorkspaceSettingsStatus' $hint;[void]$card.Panel.Children.Add($hint)
    $UI.Controls.PageSettings.Content.Children.Insert([math]::Min(3,$UI.Controls.PageSettings.Content.Children.Count),$card.Border)
    $UI.WorkspaceDensityTargets=@()
    foreach($page in @('Overview','Games','Profiles','Performance','Network','Tools','Settings')){foreach($element in @(Get-FramewellWorkspaceElements $UI.Controls[('Page'+$page)])){if(($element -is [Windows.Controls.Border] -and $element.Style -eq $UI.Window.Resources['Card']) -or $element -is [Windows.Controls.Button] -or $element -is [Windows.Controls.TextBox]){$UI.WorkspaceDensityTargets+=@{Control=$element;Padding=$element.Padding}}}}
    $UI.WorkspaceBuilt=$true
    Apply-FramewellWorkspacePreferences $UI $prefs;Update-FramewellWorkspaceActivity $UI;Update-FramewellWorkspaceReadiness $UI;Update-FramewellWorkspaceThemes $UI
    $UI.Controls.WorkspaceThemeSearch.Add_TextChanged({Update-FramewellWorkspaceThemes $UI}.GetNewClosure())
    $UI.Controls.AppearanceTheme.Add_SelectionChanged({if($UI.WorkspaceBuilt -and -not $UI.ApplyingTheme){Update-FramewellWorkspaceThemes $UI}}.GetNewClosure())
    $UI.Controls.WorkspaceSave.Add_Click({try{$p=Get-FramewellWorkspaceDefaults;$p.Density=if($UI.Controls.WorkspaceDensity.SelectedIndex -eq 1){'compact'}else{'comfortable'};foreach($key in $UI.WorkspaceWidgets.Keys){$p.Widgets.$key=[bool]$UI.Controls[('WorkspaceWidget'+$key)].IsChecked};$saved=Set-FramewellWorkspacePreferences $p;Apply-FramewellWorkspacePreferences $UI $saved;$UI.Controls.WorkspaceSettingsStatus.Text='Workspace saved. Your session and app profiles are unchanged.';Add-FramewellWorkspaceActivity $UI 'Saved overview widgets and information density.' 'Workspace'}catch{$UI.Controls.WorkspaceSettingsStatus.Text=$_.Exception.Message}}.GetNewClosure())
    $UI.Controls.WorkspaceReset.Add_Click({try{$saved=Set-FramewellWorkspacePreferences (Get-FramewellWorkspaceDefaults);Apply-FramewellWorkspacePreferences $UI $saved;$UI.Controls.WorkspaceSettingsStatus.Text='Default layout restored.';Add-FramewellWorkspaceActivity $UI 'Restored the default overview layout.' 'Workspace'}catch{$UI.Controls.WorkspaceSettingsStatus.Text=$_.Exception.Message}}.GetNewClosure())
    $UI.Controls.WorkspaceRefresh.Add_Click({Request-FramewellDashboard $UI;Update-FramewellWorkspaceReadiness $UI}.GetNewClosure())
    $UI.Controls.WorkspaceCustomize.Add_Click({Set-MacGamingPage $UI 'Settings';$UI.Controls.WorkspaceSettingsCard.BringIntoView()}.GetNewClosure())
    foreach($key in @('WorkspaceExport','WorkspaceSettingsExport')){$UI.Controls[$key].Add_Click({try{Export-FramewellWorkspaceReport $UI}catch{Set-MacGamingStatus $UI ('Report export failed: '+$_.Exception.Message)}}.GetNewClosure())}
    $UI.Controls.NavOverview.Add_Click({Update-FramewellWorkspaceReadiness $UI;Update-FramewellWorkspaceActivity $UI}.GetNewClosure())
}
