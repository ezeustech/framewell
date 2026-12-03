# Session history is informational. Only the current write-ahead journal can be restored.
function Write-FramewellHistory {
    param($State)
    $directory=Join-Path $script:GamingStateDirectory 'history'
    [void][IO.Directory]::CreateDirectory($directory)
    $id=[string]$State.HistoryId
    if($id -notmatch '^[a-f0-9]{32}$'){throw 'Invalid history identity.'}
    $changes=@(foreach($pass in @($State.Passes)){
        foreach($phase in @('TuningApply','MediaStop','AppStop','HelperStop','CustomStop','ChatStop','MediaRestore','HelperRestore','AppRestore','CustomRestore','TuningRestore')){
            foreach($row in @($pass.$phase.Results)){
                if($null -eq $row){continue}
                $name=if($row.Name){$row.Name}elseif($row.Id){$row.Id}else{$row.Key}
                [pscustomobject]@{Pass=$pass.Id;Phase=$phase;Name=[string]$name;Status=[string]$row.Status;Success=[bool]$row.Success;Message=([string]$row.Message+[string]$row.Detail)}
            }
        }
    })
    $entry=[pscustomobject]@{Version=1;Id=$id;StartedUtc=$State.CreatedUtc;UpdatedUtc=$State.UpdatedUtc;Active=[bool]$State.Active;Mode=$State.Mode;LastError=$State.LastError;BeforeCount=$State.BeforeCount;AfterCount=$State.AfterCount;PassCount=@($State.Passes).Count;Changes=$changes}
    $path=Join-Path $directory ($id+'.json');$pending=$path+'.pending'
    $entry|ConvertTo-Json -Depth 8|Set-Content -LiteralPath $pending -Encoding UTF8
    Move-Item -LiteralPath $pending -Destination $path -Force
}
function Get-FramewellHistory {
    $directory=Join-Path $script:GamingStateDirectory 'history'
    if(-not(Test-Path -LiteralPath $directory)){return}
    foreach($file in @(Get-ChildItem -LiteralPath $directory -Filter '*.json' | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 100)){
        $entry=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json
        if($entry.Version -ne 1 -or $entry.Id -ne $file.BaseName){throw 'A history entry is invalid; the current recovery journal is unchanged.'}
        $entry
    }
}
function Get-FramewellPreviewText {
    $preview=Get-GamingPreview;$p=$preview.Preferences
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('GAMING MODE CHANGE PREVIEW')
    $lines.Add('Snapshot: '+[datetime]::Now.ToString('g')+'. Running apps are checked again when you apply.')
    $lines.Add('')
    foreach($app in @($preview.Apps)){$lines.Add('Close app: '+$app.Name+' ('+@($app.Processes).Count+' processes detected)')}
    foreach($component in @($preview.Media.Components|Where-Object Running)){$lines.Add('Stop media component: '+$component.Key)}
    foreach($service in @($preview.Helpers.Services)){$lines.Add('Pause selected service: '+$service.Name)}
    foreach($custom in @($preview.Custom)){$lines.Add('Close selected custom app: '+[IO.Path]::GetFileName([string]$custom.Path))}
    if(@($preview.Helpers.ISLC).Count){$lines.Add('Stop the existing ISLC helper.')}
    foreach($pair in @(@('ReduceAnimations','Reduce Windows animations'),@('ReduceTransparency','Reduce transparency'),@('DisableBackgroundCapture','Pause background game recording'),@('DisableBrowserBackground','Limit browser background apps'),@('ReduceMenuAnimation','Reduce menu animation'),@('ReduceTooltipAnimation','Reduce tooltip animation'),@('ReduceComboAnimation','Reduce dropdown animation'),@('DisableCursorShadow','Disable cursor shadow'),@('DisableMouseAcceleration','Disable mouse acceleration'),@('PreventSleep','Prevent sleep during the gaming session'))){if($p.($pair[0])){$lines.Add('Setting: '+$pair[1])}}
    if($p.PowerMode -ne 'Current'){$lines.Add('Power plan: '+$p.PowerMode)}
    $lines.Add('');$lines.Add('Preserved: '+($preview.Preserved -join ', '))
    $lines.Add('Your current settings are saved before changes. Restore current session reopens apps and restores supported settings; unsaved documents and app activity cannot be recreated.')
    $lines.Add('This preview covers Gaming Mode. Separate Windows tools, driver settings, and profiles have their own controls and recovery rules.')
    $lines -join "`r`n"
}
function Show-FramewellReview {
    param($UI,[switch]$History,[switch]$Confirm)
    $dialog=New-Object Windows.Window
    $dialog.Owner=$UI.Window;$dialog.Title=if($History){'Recovery history'}else{'Change preview'}
    $dialog.Width=700;$dialog.Height=560;$dialog.MinWidth=420;$dialog.MinHeight=300;$dialog.WindowStartupLocation='CenterOwner'
    $dialog.Background=$UI.Window.Background;$dialog.Foreground=$UI.Window.Foreground
    $panel=New-Object Windows.Controls.DockPanel;$panel.Margin='20';$dialog.Content=$panel
    $bar=New-Object Windows.Controls.StackPanel;$bar.Orientation='Horizontal';$bar.HorizontalAlignment='Right';$bar.Margin='0,12,0,0'
    [Windows.Controls.DockPanel]::SetDock($bar,'Bottom');[void]$panel.Children.Add($bar)
    $close=New-Object Windows.Controls.Button;$close.Content='Close';$close.Padding='16,8';$close.IsCancel=$true;[void]$bar.Children.Add($close)
    $accept=New-Object Windows.Controls.Button;$accept.Content=if($History){'Restore current session'}else{'Apply Gaming Mode'};$accept.Padding='16,8';$accept.Margin='10,0,0,0';$accept.IsEnabled=$false
    if($History -or $Confirm){[void]$bar.Children.Add($accept)}
    $text=New-Object Windows.Controls.TextBox;$text.IsReadOnly=$true;$text.TextWrapping='Wrap';$text.VerticalScrollBarVisibility='Auto';$text.Background=$dialog.Background;$text.Foreground=$dialog.Foreground;$text.BorderThickness=0;$text.Text='Loading...';$panel.Children.Add($text)|Out-Null
    $state=@{Open=$true;Loaded=$false}
    $accept.Add_Click({$dialog.DialogResult=$true}.GetNewClosure());$close.Add_Click({$dialog.Close()}.GetNewClosure())
    $dialog.Add_Closed({$state.Open=$false}.GetNewClosure())
    $key='Review-'+[guid]::NewGuid().ToString('N')
    $code=if($History){'[pscustomobject]@{Entries=@(Get-FramewellHistory);Current=Read-GamingState}'}else{'Get-FramewellPreviewText'}
    Start-FramewellRead $UI $key $code {
        param($data)
        if(-not $state.Open){return}
        if($History){
            $lines=@('Current session: '+$(if($data.Current.Active){$data.Current.Mode+' — recovery available'}else{'No active session'}),'Historical entries are read-only. Restore operates only on the current journal.','')
            foreach($entry in @($data.Entries)){
                $lines+=([datetime]$entry.StartedUtc).ToLocalTime().ToString('g')+' | '+$entry.Mode+' | '+$entry.PassCount+' activation(s)'
                if($entry.LastError){$lines+='Error: '+$entry.LastError}
                foreach($row in @($entry.Changes)){$lines+='  '+$row.Phase+': '+$row.Name+' — '+$row.Status+' '+$row.Message}
                $lines+=''
            }
            if(-not @($data.Entries).Count){$lines+='No recorded history yet. New Gaming Mode sessions will appear here.'}
            $text.Text=$lines -join "`r`n";$accept.IsEnabled=[bool]$data.Current.Active
        }else{$text.Text=[string]$data;$accept.IsEnabled=$true}
        $state.Loaded=$true
    }.GetNewClosure() -OnError {param($message)if($state.Open){$text.Text='Could not load this view: '+$message+"`r`nClose this window and retry. Your recovery journal has not been changed.";$accept.IsEnabled=$false}}.GetNewClosure()
    $result=$dialog.ShowDialog()
    if($History -and $result){& $UI.Actions.Restore}
    return [bool]($result -and $state.Loaded)
}
function Add-FramewellReviewControls {
    param($UI)
    $card=New-MacCard $UI 'Changes and recovery'
    [void]$card.Panel.Children.Add((New-MacText $UI 'Review Gaming Mode changes before applying them. Recover the current session or inspect previous results.' 12 -Secondary))
    $buttons=New-Object Windows.Controls.WrapPanel
    [void]$buttons.Children.Add((New-MacButton $UI 'PreviewSession' 'Preview changes'))
    [void]$buttons.Children.Add((New-MacButton $UI 'SessionHistory' 'Recovery history'))
    [void]$card.Panel.Children.Add($buttons)
    $UI.Controls.PageOverview.Content.Children.Insert(2,$card.Border)
    $UI.Controls.PreviewSession.Add_Click({[void](Show-FramewellReview $UI)}.GetNewClosure())
    $UI.Controls.SessionHistory.Add_Click({[void](Show-FramewellReview $UI -History)}.GetNewClosure())
}
