# Framewell Laptop: Battery page. Built from the same cards, toggles and palette
# tokens as the rest of the dashboard. Reads run in the background reader.

function New-FramewellBatteryMetric {
    param($UI,[string]$Label,[string]$ValueName,[string]$CaptionName,[switch]$Accent,[switch]$Meter,[string]$Margin='0,0,10,0')
    $card=New-Object Windows.Controls.Border;$card.Style=$UI.Window.Resources['Card'];$card.Margin=$Margin
    $panel=New-Object Windows.Controls.StackPanel;$card.Child=$panel
    $title=New-Object Windows.Controls.TextBlock;$title.Text=$Label;$title.FontSize=9;$title.FontWeight='SemiBold';$title.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'MacBrush919BAD');[void]$panel.Children.Add($title)
    $value=New-Object Windows.Controls.TextBlock;$value.Text='--';$value.FontSize=27;$value.FontWeight='SemiBold';$value.Margin='0,8,0,4'
    $value.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,$(if($Accent){'MacMetricAccent'}else{'MacBrush202634'}))
    $null=Register-MacControl $UI $ValueName $value;[void]$panel.Children.Add($value)
    $caption=New-Object Windows.Controls.TextBlock;$caption.Text='Checking...';$caption.FontSize=10;$caption.TextWrapping='Wrap';$caption.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'MacBrush969EAD')
    $null=Register-MacControl $UI $CaptionName $caption;[void]$panel.Children.Add($caption)
    if($Meter){
        $bar=New-Object Windows.Controls.ProgressBar;$bar.Minimum=0;$bar.Maximum=100;$bar.Height=3;$bar.BorderThickness=0;$bar.Margin='0,9,0,0'
        $bar.SetResourceReference([Windows.Controls.Control]::ForegroundProperty,'MacBrush6CAEFF');$bar.SetResourceReference([Windows.Controls.Control]::BackgroundProperty,'MacBrushEDF2F9')
        $null=Register-MacControl $UI 'BatteryChargeMeter' $bar;[void]$panel.Children.Add($bar)
    }
    return $card
}

function New-FramewellBatteryList {
    param($UI,[string]$Name,[int]$Height=120)
    $list=New-Object Windows.Controls.ListBox;$list.DisplayMemberPath='Label';$list.Height=$Height;$list.Margin='0,10,0,10'
    $list.ItemContainerStyle=$UI.Controls.GameList.ItemContainerStyle
    $list.SetResourceReference([Windows.Controls.Control]::BackgroundProperty,'MacBrushF6F7FA');$list.SetResourceReference([Windows.Controls.Control]::BorderBrushProperty,'MacBrushE1E5EC')
    Register-MacControl $UI $Name $list
}

function Add-FramewellBatteryControls {
    param($UI)
    if($UI.BatteryBuilt){return};$UI.BatteryBuilt=$true
    $UI.BatteryLoading=$false
    # Navigation, placed right after Performance.
    $nav=$UI.Controls.NavOverview.Parent
    $button=New-MacButton $UI 'NavBattery' 'Battery' 'Nav';$button.Margin='0,3'
    $content=New-Object Windows.Controls.StackPanel;$content.Orientation='Horizontal'
    $icon=New-Object Windows.Controls.TextBlock;$icon.FontFamily='Segoe MDL2 Assets';$icon.Text=[char]0xE83F;$icon.Width=27
    $label=New-Object Windows.Controls.TextBlock;$label.Text='Battery'
    [void]$content.Children.Add($icon);[void]$content.Children.Add($label);$button.Content=$content
    $nav.Children.Insert($nav.Children.IndexOf($UI.Controls.NavPerformance)+1,$button)

    $page=New-MacPage $UI 'Battery' 'Battery' 'Longer battery life with the same look. Battery mode slows hidden background work while you are unplugged and puts everything back when you plug in.'
    $toolbar=New-Object Windows.Controls.WrapPanel;$toolbar.Margin='0,0,0,6'
    [void]$toolbar.Children.Add((New-MacButton $UI 'BatteryRefresh' 'Refresh'))
    [void]$toolbar.Children.Add((New-MacButton $UI 'BatteryOpenSettings' 'Windows battery settings'))
    [void]$page.Children.Add($toolbar)

    $metrics=New-Object Windows.Controls.Primitives.UniformGrid;$metrics.Columns=3;$metrics.Margin='0,4,0,15'
    [void]$metrics.Children.Add((New-FramewellBatteryMetric $UI 'CHARGE' 'BatteryCharge' 'BatteryChargeCaption' -Meter))
    [void]$metrics.Children.Add((New-FramewellBatteryMetric $UI 'POWER DRAW' 'BatteryWatts' 'BatteryWattsCaption' -Accent))
    [void]$metrics.Children.Add((New-FramewellBatteryMetric $UI 'TIME LEFT' 'BatteryTime' 'BatteryTimeCaption' -Margin '0'))
    [void]$page.Children.Add($metrics)

    $mode=New-MacCard $UI 'Battery mode'
    $state=New-MacText $UI 'Checking battery mode...' 11 -Secondary;$state.Margin='0,0,0,12';$null=Register-MacControl $UI 'BatteryAgentState' $state;[void]$mode.Panel.Children.Add($state)
    [void]$mode.Panel.Children.Add((New-MacToggle $UI 'BatteryAutomatic' 'Automatic battery mode' 'Turns on when you unplug and off when you plug in. A small agent starts with Windows and stays idle while plugged in.'))
    $divider=New-Object Windows.Controls.Border;$divider.Height=1;$divider.Margin='0,2,0,14';$divider.SetResourceReference([Windows.Controls.Border]::BackgroundProperty,'MacBrushEDF0F4');[void]$mode.Panel.Children.Add($divider)
    foreach($entry in @(
        @('BatteryEfficiency','Efficiency mode for background apps','Uses Windows EcoQoS for apps you cannot see. Apps on screen, their helpers, the shell, WacOS and G-Helper always run at full speed.'),
        @('BatteryIgnoreTimers','Ignore background timer requests','Stops hidden apps from waking the processor a thousand times a second with high-resolution timers.'),
        @('BatteryProtectAudio','Keep apps playing or recording audio at full speed','Music, calls and dictation stay smooth even when their window is hidden.'),
        @('BatteryMaximum','Maximum savings','Also gives hidden apps the lowest priority. Background downloads and syncs finish later.'),
        @('BatteryHdr','Turn HDR off on battery','On an OLED panel, HDR raises desktop power use. Standard content looks the same; HDR returns when you plug in.'),
        @('BatteryAppearanceGuard','Keep Energy Saver from changing the look','Windows Energy Saver lowers brightness and turns off transparency when it starts. This keeps your look; battery mode does the background savings instead.')
    )){
        $toggle=New-MacToggle $UI $entry[0] $entry[1] $entry[2]
        if($toggle.Children.Count -gt 1){$null=Register-MacControl $UI ($entry[0]+'Hint') $toggle.Children[1]}
        [void]$mode.Panel.Children.Add($toggle)
    }
    $save=New-MacButton $UI 'BatterySave' 'Save battery settings' 'Primary';$save.HorizontalAlignment='Left';$save.Margin='0,6,0,0';[void]$mode.Panel.Children.Add($save)
    $saveStatus=New-MacText $UI '' 11 -Secondary;$saveStatus.Margin='0,8,0,0';$null=Register-MacControl $UI 'BatterySaveStatus' $saveStatus;[void]$mode.Panel.Children.Add($saveStatus)
    $null=Register-MacControl $UI 'BatteryModeCard' $mode.Border
    [void]$page.Children.Add($mode.Border)

    $active=New-MacCard $UI 'In efficiency mode now'
    [void]$active.Panel.Children.Add((New-MacText $UI 'Hidden apps the agent has slowed down. Bring any of them to the front and it returns to full speed immediately.' 11 -Secondary))
    $null=New-FramewellBatteryList $UI 'BatteryThrottledList' 130;[void]$active.Panel.Children.Add($UI.Controls.BatteryThrottledList)
    $keep=New-MacButton $UI 'BatteryKeepSelected' 'Always keep selected app at full speed';$keep.HorizontalAlignment='Left';$keep.IsEnabled=$false;[void]$active.Panel.Children.Add($keep)
    [void]$page.Children.Add($active.Border)

    $exclusions=New-MacCard $UI 'Always full speed'
    [void]$exclusions.Panel.Children.Add((New-MacText $UI 'Apps listed here are never slowed down, even when hidden. Use this for tools that must react instantly, such as hotkey or macro apps.' 11 -Secondary))
    $null=New-FramewellBatteryList $UI 'BatteryExclusionList' 92;[void]$exclusions.Panel.Children.Add($UI.Controls.BatteryExclusionList)
    $UI.Controls.BatteryExclusionList.DisplayMemberPath=$null
    [void]$exclusions.Panel.Children.Add((New-MacInput $UI 'BatteryExclusionName' 'App file name, for example Discord.exe' ''))
    $exclusionButtons=New-Object Windows.Controls.WrapPanel
    [void]$exclusionButtons.Children.Add((New-MacButton $UI 'BatteryExclusionAdd' '+ Add app'))
    [void]$exclusionButtons.Children.Add((New-MacButton $UI 'BatteryExclusionRemove' 'Remove selected'))
    [void]$exclusions.Panel.Children.Add($exclusionButtons)
    [void]$page.Children.Add($exclusions.Border)

    $impact=New-MacCard $UI 'Energy impact'
    [void]$impact.Panel.Children.Add((New-MacText $UI 'What is using power right now: processor and graphics activity over a short sample. Display brightness and HDR are not included.' 11 -Secondary))
    $null=New-FramewellBatteryList $UI 'BatteryImpactList' 190;[void]$impact.Panel.Children.Add($UI.Controls.BatteryImpactList)
    $measure=New-MacButton $UI 'BatteryMeasure' 'Measure for 3 seconds';$measure.HorizontalAlignment='Left';[void]$impact.Panel.Children.Add($measure)
    $impactStatus=New-MacText $UI 'Not measured yet.' 11 -Secondary;$null=Register-MacControl $UI 'BatteryImpactStatus' $impactStatus;[void]$impact.Panel.Children.Add($impactStatus)
    [void]$page.Children.Add($impact.Border)

    $graphics=New-MacCard $UI 'Graphics'
    $graphicsText=New-MacText $UI 'Checking graphics...' 13;$null=Register-MacControl $UI 'BatteryGraphics' $graphicsText;[void]$graphics.Panel.Children.Add($graphicsText)
    $graphicsHint=New-MacText $UI '' 11 -Secondary;$graphicsHint.Margin='0,8,0,0';$null=Register-MacControl $UI 'BatteryGraphicsHint' $graphicsHint;[void]$graphics.Panel.Children.Add($graphicsHint)
    [void]$page.Children.Add($graphics.Border)

    $note=New-Object Windows.Controls.Border;$note.CornerRadius=12;$note.Padding=16;$note.Margin='0,2,0,0'
    $note.SetResourceReference([Windows.Controls.Border]::BackgroundProperty,'MacBrushEDF3FB')
    $notePanel=New-Object Windows.Controls.StackPanel;$note.Child=$notePanel
    $noteTitle=New-Object Windows.Controls.TextBlock;$noteTitle.Text='What battery mode never changes';$noteTitle.FontWeight='SemiBold';$noteTitle.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'MacBrush536F93');[void]$notePanel.Children.Add($noteTitle)
    $noteText=New-Object Windows.Controls.TextBlock;$noteText.Text='Refresh rate, brightness, G-Helper power and GPU profiles, Windows power plans, transparency and animations. Apps you can see or hear run exactly as before.';$noteText.TextWrapping='Wrap';$noteText.FontSize=11;$noteText.LineHeight=18;$noteText.Margin='0,6,0,0';$noteText.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'MacBrush7C8FA9');[void]$notePanel.Children.Add($noteText)
    [void]$page.Children.Add($note)

    # Overview shortcut, alongside the other quick-access entries.
    if($UI.Controls.ContainsKey('QuickProfiles')){
        $quick=New-MacButton $UI 'QuickBattery' 'Battery mode & energy use';$quick.HorizontalContentAlignment='Left';$quick.Margin='0,0,0,8'
        $parent=$UI.Controls.QuickProfiles.Parent;$parent.Children.Insert($parent.Children.IndexOf($UI.Controls.QuickProfiles)+1,$quick)
        $quick.Add_Click({Show-FramewellBatteryPage $UI}.GetNewClosure())
    }

    $timer=New-Object Windows.Threading.DispatcherTimer;$timer.Interval=[timespan]::FromSeconds(10)
    $timer.Add_Tick({if($UI.CurrentPage -ne 'Battery' -or $UI.ReadsClosed){$UI.BatteryTimer.Stop();return};Request-FramewellBattery $UI -Quiet}.GetNewClosure())
    $UI.BatteryTimer=$timer
    Register-FramewellBatteryHandlers $UI
    $UI.Window.Add_Closed({if($UI.BatteryTimer){$UI.BatteryTimer.Stop()}}.GetNewClosure())
    Resume-FramewellBatteryAgent $UI
}

# If battery mode is on but its agent is not running (after an update, for example), start it again.
function Resume-FramewellBatteryAgent {
    param($UI)
    try{
        $policy=Get-FramewellBatteryPolicy
        if($policy.Automatic -and -not(Test-FramewellBatteryAgentRunning) -and (Test-Path -LiteralPath (Get-FramewellBatteryAgentPath) -PathType Leaf)){$null=Start-FramewellBatteryAgent}
    }catch{if($UI.Controls.ContainsKey('BatteryAgentState')){$UI.Controls.BatteryAgentState.Text=$_.Exception.Message}}
}

function Show-FramewellBatteryPage {
    param($UI)
    Set-MacGamingPage $UI 'Battery'
    Request-FramewellBattery $UI
    $UI.BatteryTimer.Start()
}

function Request-FramewellBattery {
    param($UI,[switch]$Quiet)
    if(-not $Quiet){$UI.Controls.BatteryAgentState.Text='Reading battery and power settings...'}
    Start-FramewellRead $UI 'Battery' 'Get-FramewellBatterySnapshot' {
        param($data) Update-FramewellBatteryPage $UI $data
    }.GetNewClosure() -OnError {param($message) $UI.Controls.BatteryAgentState.Text='Could not read battery state: '+$message}.GetNewClosure() -TimeoutSeconds 30
}

function Format-FramewellBatteryMinutes {
    param($Minutes)
    if($null -eq $Minutes -or [int]$Minutes -le 0){return '--'}
    $m=[int]$Minutes
    if($m -lt 60){return [string]$m+' min'}
    $hours=[math]::Floor($m/60);$rest=$m%60
    if($rest -eq 0){return [string]$hours+' h'}
    return [string]$hours+' h '+$rest+' min'
}

function Update-FramewellBatteryPage {
    param($UI,$Snapshot)
    $UI.BatterySnapshot=$Snapshot
    $reading=$Snapshot.Reading;$policy=$Snapshot.Policy;$agent=$Snapshot.Agent;$guard=$Snapshot.Guard;$hdr=$Snapshot.Hdr;$graphics=$Snapshot.Graphics
    $c=$UI.Controls
    if(-not $reading.HasBattery){
        $c.BatteryCharge.Text='--';$c.BatteryChargeCaption.Text='No battery was found on this PC.'
    }else{
        $c.BatteryCharge.Text=[string]$reading.ChargePercent+'%'
        $c.BatteryChargeMeter.Value=[math]::Max(0,[math]::Min(100,[int]$reading.ChargePercent))
        $health=if($null -ne $reading.HealthPercent){' · health '+$reading.HealthPercent+'%'}else{''}
        $c.BatteryChargeCaption.Text=$(if($reading.OnBattery){'On battery'}else{'Plugged in'})+$health
        $c.BatteryChargeCaption.ToolTip=$(if($reading.FullChargeWh -and $reading.DesignWh){[string]$reading.FullChargeWh+' Wh of '+$reading.DesignWh+' Wh design capacity'+$(if($reading.CycleCount){' · '+$reading.CycleCount+' cycles'}else{''})}else{$null})
    }
    $c.BatteryWatts.Text=if($null -ne $reading.Watts){(Format-MacGamingNumber $reading.Watts 1)+' W'}else{'--'}
    $c.BatteryWattsCaption.Text=switch($reading.Direction){'Discharging'{'Drawn from the battery now'}'Charging'{'Charging rate'}default{'Not charging or discharging'}}
    $c.BatteryTime.Text=if($reading.OnBattery){Format-FramewellBatteryMinutes $reading.MinutesRemaining}else{'--'}
    $c.BatteryTimeCaption.Text=if($reading.OnBattery){'At the current power draw'}else{'Shown while on battery'}

    $UI.BatteryLoading=$true
    try{
        $c.BatteryAutomatic.IsChecked=[bool]$policy.Automatic
        if(-not $UI.BatteryDirty){
            $c.BatteryEfficiency.IsChecked=[bool]$policy.Efficiency
            $c.BatteryIgnoreTimers.IsChecked=[bool]$policy.IgnoreTimers
            $c.BatteryProtectAudio.IsChecked=[bool]$policy.ProtectAudio
            $c.BatteryMaximum.IsChecked=[bool]$policy.Maximum
            $c.BatteryHdr.IsChecked=[bool]$policy.HdrOffOnBattery
            $c.BatteryAppearanceGuard.IsChecked=[bool]$guard.Enabled
            $c.BatteryExclusionList.ItemsSource=@($policy.Exclusions)
        }
    }finally{$UI.BatteryLoading=$false}
    $c.BatteryHdr.IsEnabled=[bool]$hdr.Supported
    $hdrBase='On an OLED panel, HDR raises desktop power use. Standard content looks the same; HDR returns when you plug in.'
    $c.BatteryHdrHint.Text=$hdrBase+' '+$(if($agent.HdrTurnedOff){'HDR is off for now because you are on battery.'}else{[string]$hdr.Message})
    $guardBase='Windows Energy Saver lowers brightness and turns off transparency when it starts. This keeps your look; battery mode does the background savings instead.'
    $threshold=if($guard.Enabled){'Energy Saver is set to never turn on automatically.'}elseif($null -ne $guard.ThresholdPercent){if([int]$guard.ThresholdPercent -eq 0){'Energy Saver does not turn on automatically.'}else{'Energy Saver currently turns on at '+$guard.ThresholdPercent+'%.'}}else{[string]$guard.Message}
    $c.BatteryAppearanceGuardHint.Text=$guardBase+' '+$threshold

    $c.BatteryAgentState.Text=if(-not $policy.Automatic){'Battery mode is off. Turn it on to save power automatically whenever you unplug.'}
        elseif(-not $agent.Running){'Battery mode is on, but its agent is not running. Turn it off and on again, or check state\battery-agent.log.'}
        elseif($agent.Active){'Active now · '+$agent.ProcessesInEfficiency+' background processes in efficiency mode · '+$agent.ProtectedVisible+' visible apps at full speed'+$(if($agent.ProtectedAudio){' · '+$agent.ProtectedAudio+' playing audio'}else{''})}
        elseif($reading.OnBattery){[string]$agent.Message}
        else{'Ready. Battery mode starts the moment you unplug.'}
    $c.BatteryThrottledList.ItemsSource=@($agent.Apps|ForEach-Object{[pscustomobject]@{Label=$_.Name+$(if($_.Processes -gt 1){'   ·   '+$_.Processes+' processes'}else{''});Name=$_.Name;Path=$_.Path}})
    $c.BatteryKeepSelected.IsEnabled=$false

    if($graphics.DiscreteActive){
        $c.BatteryGraphics.Text=$graphics.Discrete+' is powered on.'
        $c.BatteryGraphicsHint.Text=$(if(@($graphics.Users).Count){'Keeping it awake: '+(@($graphics.Users) -join ', ')+'. '}else{'No app is using it right now. '})+$(if($graphics.LaptopTool){$graphics.LaptopTool+' manages GPU modes. Its Eco or Optimized mode turns this GPU off on battery; Framewell leaves '+$graphics.LaptopTool+' settings alone.'}else{'Windows powers it down when no app uses it.'})
    }else{
        $c.BatteryGraphics.Text=if($graphics.Integrated){$graphics.Integrated+' is drawing the screen.'}else{'Graphics information is not available.'}
        $c.BatteryGraphicsHint.Text='The dedicated GPU is off, which saves the most power.'+$(if($graphics.LaptopTool){' '+$graphics.LaptopTool+' controls GPU modes and power profiles; Framewell does not change them.'}else{''})
    }
}

function Get-FramewellBatteryPolicyFromUi {
    param($UI)
    $c=$UI.Controls;$policy=Get-FramewellBatteryPolicy
    $policy.Efficiency=[bool]$c.BatteryEfficiency.IsChecked
    $policy.IgnoreTimers=[bool]$c.BatteryIgnoreTimers.IsChecked
    $policy.ProtectAudio=[bool]$c.BatteryProtectAudio.IsChecked
    $policy.Maximum=[bool]$c.BatteryMaximum.IsChecked
    $policy.HdrOffOnBattery=[bool]$c.BatteryHdr.IsChecked
    $policy.Exclusions=@($c.BatteryExclusionList.ItemsSource)
    return $policy
}

function Save-FramewellBatterySettings {
    param($UI)
    $messages=@()
    $null=Set-FramewellBatteryPolicy -Policy (Get-FramewellBatteryPolicyFromUi $UI)
    $guardWanted=[bool]$UI.Controls.BatteryAppearanceGuard.IsChecked
    $guard=Get-FramewellAppearanceGuard
    if($guardWanted -and -not $guard.Enabled){$messages+=[string](Enable-FramewellAppearanceGuard).Message}
    elseif(-not $guardWanted -and $guard.Enabled){$messages+=[string](Disable-FramewellAppearanceGuard).Message}
    $UI.BatteryDirty=$false
    [pscustomobject]@{Success=$true;Message=((@('Battery settings saved.')+$messages) -join ' ')}
}

function Add-FramewellBatteryExclusion {
    param($UI,[string]$Name)
    $clean=@(ConvertTo-FramewellBatteryExclusions @($Name))
    if(-not $clean.Count){throw 'Enter an app file name that ends in .exe, for example Discord.exe.'}
    $UI.Controls.BatteryExclusionList.ItemsSource=@(ConvertTo-FramewellBatteryExclusions (@($UI.Controls.BatteryExclusionList.ItemsSource)+$clean))
    $UI.BatteryDirty=$true
    $policy=Get-FramewellBatteryPolicy;$policy.Exclusions=@($UI.Controls.BatteryExclusionList.ItemsSource)
    $null=Set-FramewellBatteryPolicy -Policy $policy
    $UI.Controls.BatterySaveStatus.Text=$clean[0]+' will always run at full speed.'
}

function Register-FramewellBatteryHandlers {
    param($UI)
    $c=$UI.Controls
    $c.NavBattery.Add_Click({Show-FramewellBatteryPage $UI}.GetNewClosure())
    $c.BatteryRefresh.Add_Click({Request-FramewellBattery $UI}.GetNewClosure())
    $c.BatteryOpenSettings.Add_Click({try{Start-Process 'ms-settings:batterysaver'}catch{Set-MacGamingStatus $UI $_.Exception.Message}}.GetNewClosure())
    $c.BatteryAutomatic.Add_Click({
        if($UI.BatteryLoading){return}
        $enable=[bool]$UI.Controls.BatteryAutomatic.IsChecked
        $operation=if($enable){{Enable-FramewellBatteryMode}}else{{Disable-FramewellBatteryMode}}
        $result=Invoke-MacGamingBusy $UI $operation $(if($enable){'Turning on battery mode...'}else{'Turning off battery mode and restoring background apps...'}) 'Battery mode updated.' -InlineResult
        if($result){$UI.Controls.BatterySaveStatus.Text=[string]$result.Message}
        Request-FramewellBattery $UI -Quiet
    }.GetNewClosure())
    foreach($name in @('BatteryEfficiency','BatteryIgnoreTimers','BatteryProtectAudio','BatteryMaximum','BatteryHdr','BatteryAppearanceGuard')){
        $c[$name].Add_Click({if(-not $UI.BatteryLoading){$UI.BatteryDirty=$true;$UI.Controls.BatterySaveStatus.Text='Unsaved changes.'}}.GetNewClosure())
    }
    $c.BatterySave.Add_Click({
        $result=Invoke-MacGamingBusy $UI {Save-FramewellBatterySettings $UI} 'Saving battery settings...' 'Battery settings saved.' -InlineResult
        if($result){$UI.Controls.BatterySaveStatus.Text=[string]$result.Message}
        Request-FramewellBattery $UI -Quiet
    }.GetNewClosure())
    $c.BatteryThrottledList.Add_SelectionChanged({$UI.Controls.BatteryKeepSelected.IsEnabled=[bool]$UI.Controls.BatteryThrottledList.SelectedItem}.GetNewClosure())
    $c.BatteryKeepSelected.Add_Click({
        try{$item=$UI.Controls.BatteryThrottledList.SelectedItem;if($item -and $item.Path){Add-FramewellBatteryExclusion $UI ([IO.Path]::GetFileName([string]$item.Path));Request-FramewellBattery $UI -Quiet}}
        catch{$UI.Controls.BatterySaveStatus.Text=$_.Exception.Message}
    }.GetNewClosure())
    $c.BatteryExclusionAdd.Add_Click({
        try{Add-FramewellBatteryExclusion $UI ([string]$UI.Controls.BatteryExclusionName.Text);$UI.Controls.BatteryExclusionName.Text=''}
        catch{$UI.Controls.BatterySaveStatus.Text=$_.Exception.Message}
    }.GetNewClosure())
    $c.BatteryExclusionRemove.Add_Click({
        try{
            $selected=[string]$UI.Controls.BatteryExclusionList.SelectedItem;if(-not $selected){return}
            $UI.Controls.BatteryExclusionList.ItemsSource=@(@($UI.Controls.BatteryExclusionList.ItemsSource)|Where-Object{$_ -ne $selected})
            $policy=Get-FramewellBatteryPolicy;$policy.Exclusions=@($UI.Controls.BatteryExclusionList.ItemsSource)
            $null=Set-FramewellBatteryPolicy -Policy $policy
            $UI.Controls.BatterySaveStatus.Text=$selected+' can be slowed down again when hidden.'
        }catch{$UI.Controls.BatterySaveStatus.Text=$_.Exception.Message}
    }.GetNewClosure())
    $c.BatteryMeasure.Add_Click({
        $UI.Controls.BatteryImpactStatus.Text='Measuring for 3 seconds...';$UI.Controls.BatteryMeasure.IsEnabled=$false
        Start-FramewellRead $UI 'Energy impact' '@(Get-FramewellEnergyImpact -Seconds 3 -Top 12)' {
            param($rows)
            $UI.Controls.BatteryMeasure.IsEnabled=$true
            $items=@(@($rows)|Where-Object{$_}|ForEach-Object{
                $parts=@('CPU '+(Format-MacGamingNumber $_.Cpu 1)+'%')
                if($_.Gpu -gt 0){$parts+='GPU '+(Format-MacGamingNumber $_.Gpu 1)+'%'}
                if($_.Processes -gt 1){$parts+=[string]$_.Processes+' processes'}
                if($_.Nvidia){$parts+='uses NVIDIA GPU'}
                [pscustomobject]@{Label=$_.Name+'   ·   '+($parts -join '   ·   ');Name=$_.Name;Path=$_.Path}
            })
            $UI.Controls.BatteryImpactList.ItemsSource=$items
            $UI.Controls.BatteryImpactStatus.Text=if($items.Count){'Measured at '+[datetime]::Now.ToString('t')+'. Higher in the list uses more power.'}else{'Nothing measurable is running.'}
        }.GetNewClosure() -OnError {param($message) $UI.Controls.BatteryMeasure.IsEnabled=$true;$UI.Controls.BatteryImpactStatus.Text='Measurement failed: '+$message}.GetNewClosure() -TimeoutSeconds 30
    }.GetNewClosure())
}
