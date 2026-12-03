# Read-only UI work runs in a reusable background runspace. Controls stay on the UI thread.
function Get-FramewellFittedBounds {
    param([Windows.Rect]$Bounds,[Windows.Rect]$WorkArea)
    $width=[math]::Min([math]::Max(800.0,$Bounds.Width),$WorkArea.Width)
    $height=[math]::Min([math]::Max(500.0,$Bounds.Height),$WorkArea.Height)
    $left=[math]::Max($WorkArea.Left,[math]::Min($Bounds.Left,$WorkArea.Right-$width))
    $top=[math]::Max($WorkArea.Top,[math]::Min($Bounds.Top,$WorkArea.Bottom-$height))
    [Windows.Rect]::new($left,$top,$width,$height)
}
function Fit-FramewellWindow {
    param($UI)
    Add-Type -AssemblyName System.Windows.Forms
    $handle=([Windows.Interop.WindowInteropHelper]::new($UI.Window)).Handle
    $source=[Windows.Interop.HwndSource]::FromHwnd($handle)
    if(-not $source){return}
    $screen=[Windows.Forms.Screen]::FromHandle($handle).WorkingArea
    $transform=$source.CompositionTarget.TransformFromDevice
    $origin=$transform.Transform([Windows.Point]::new($screen.Left,$screen.Top))
    $size=$transform.Transform([Windows.Point]::new($screen.Width,$screen.Height))
    $area=[Windows.Rect]::new($origin.X,$origin.Y,$size.X,$size.Y)
    $UI.Window.MinWidth=[math]::Min(800.0,$area.Width);$UI.Window.MinHeight=[math]::Min(500.0,$area.Height)
    if($UI.Window.WindowState -ne 'Normal' -or $UI.Fullscreen){return}
    $left=$UI.Window.Left;$top=$UI.Window.Top
    if([double]::IsNaN($left)){$left=$area.Left};if([double]::IsNaN($top)){$top=$area.Top}
    $bounds=Get-FramewellFittedBounds ([Windows.Rect]::new($left,$top,$UI.Window.Width,$UI.Window.Height)) $area
    $UI.Window.Left=$bounds.Left;$UI.Window.Top=$bounds.Top;$UI.Window.Width=$bounds.Width;$UI.Window.Height=$bounds.Height
}
function Set-FramewellFullscreen {
    param($UI,[bool]$Enabled)
    if($Enabled -eq [bool]$UI.Fullscreen){return}
    if($Enabled){
        Add-Type -AssemblyName System.Windows.Forms
        $UI.RestoreWindowState=$UI.Window.WindowState
        $UI.Window.WindowState='Normal'
        $UI.SavedBounds=$UI.Window.RestoreBounds
        $source=[Windows.PresentationSource]::FromVisual($UI.Window)
        $screen=[Windows.Forms.Screen]::FromHandle($source.Handle).Bounds
        $transform=$source.CompositionTarget.TransformFromDevice
        $origin=$transform.Transform([Windows.Point]::new($screen.Left,$screen.Top))
        $size=$transform.Transform([Windows.Point]::new($screen.Width,$screen.Height))
        $UI.Window.ResizeMode='NoResize'
        $UI.Chrome.ResizeBorderThickness=[Windows.Thickness]::new(0)
        $UI.Window.Left=$origin.X;$UI.Window.Top=$origin.Y
        $UI.Window.Width=$size.X;$UI.Window.Height=$size.Y
    }else{
        $UI.Window.WindowState='Normal'
        $UI.Chrome.ResizeBorderThickness=[Windows.Thickness]::new(8)
        $UI.Window.ResizeMode='CanResizeWithGrip'
        $UI.Window.Left=$UI.SavedBounds.Left;$UI.Window.Top=$UI.SavedBounds.Top
        $UI.Window.Width=$UI.SavedBounds.Width;$UI.Window.Height=$UI.SavedBounds.Height
        $UI.Window.WindowState=$UI.RestoreWindowState
    }
    $UI.Fullscreen=$Enabled
    if(-not $Enabled){Fit-FramewellWindow $UI}
}

function Update-FramewellReadState {
    param($UI,[string]$Key,[string]$State,$Job,[string]$ErrorMessage='')
    $duration=[math]::Round(([datetime]::UtcNow-$Job.Started).TotalMilliseconds)
    $UI.ReadStatus[$Key]=[pscustomobject]@{State=$State;StartedUtc=$Job.Started.ToString('o');FinishedUtc=$(if($State -ne 'Running'){[datetime]::UtcNow.ToString('o')}else{$null});DurationMs=$duration;Error=$ErrorMessage}
    if(Get-Command Update-FramewellWorkspaceReadiness -ErrorAction SilentlyContinue){try{Update-FramewellWorkspaceReadiness -UI $UI}catch{}}
    if($State -in @('Failed','TimedOut') -and (Get-Command Add-FramewellWorkspaceActivity -ErrorAction SilentlyContinue)){
        try{Add-FramewellWorkspaceActivity -UI $UI -Message ($Key+': '+$ErrorMessage) -Kind 'Worker'}catch{}
    }
}
function Write-FramewellReadError {
    param($UI,[string]$Key,$Job,[string]$Message)
    if($Message.Length -gt 300){$Message=$Message.Substring(0,300)}
    try{if($Job.OnError){& $Job.OnError $Message}else{$UI.Controls.StatusText.Text='Could not refresh '+$Key+': '+$Message}}
    catch{$UI.Controls.StatusText.Text='Could not refresh '+$Key+'. Retry the read or reopen Framewell.'}
}
function Start-FramewellRead {
    param($UI,[string]$Key,[string]$Code,[scriptblock]$Apply,[object]$Argument=$null,[scriptblock]$OnError=$null,[ValidateRange(1,300)][int]$TimeoutSeconds=60)
    if($UI.ReadsClosed){return}
    if($UI.ReadJobs.ContainsKey($Key)){return}
    if(-not $UI.ReadPool){
        $UI.ReadPool=[RunspaceFactory]::CreateRunspacePool(1,1)
        $UI.ReadPool.ApartmentState='STA';$UI.ReadPool.ThreadOptions='ReuseThread';$UI.ReadPool.Open()
    }
    $shell=[PowerShell]::Create();$shell.RunspacePool=$UI.ReadPool
    [void]$shell.AddScript('param($root,$code,$argument) if(-not $global:FramewellReadInitialized){. (Join-Path $root "GamingMode.ps1") -LibraryOnly -NoUI; $global:FramewellReadInitialized=$true}; & ([scriptblock]::Create($code)) $argument', $false).AddArgument($script:GamingRoot).AddArgument($Code).AddArgument($Argument)
    try{$handle=$shell.BeginInvoke()}catch{$shell.Dispose();throw}
    $job=@{Shell=$shell;Handle=$handle;Apply=$Apply;OnError=$OnError;Started=[datetime]::UtcNow;TimeoutSeconds=$TimeoutSeconds;TimedOut=$false;StopHandle=$null}
    $UI.ReadJobs[$Key]=$job
    Update-FramewellReadState $UI $Key 'Running' $job
    $UI.ReadTimer.Start()
}

function Initialize-FramewellReads {
    param($UI)
    $UI.ReadJobs=@{};$UI.ReadPool=$null;$UI.ReadStatus=@{};$UI.ReadsClosed=$false
    $timer=New-Object Windows.Threading.DispatcherTimer
    $timer.Interval=[timespan]::FromMilliseconds(80)
    $timer.Add_Tick({
        foreach($key in @($UI.ReadJobs.Keys)){
            $job=$UI.ReadJobs[$key]
            if(-not $job.Handle.IsCompleted){
                if(-not $job.TimedOut -and ([datetime]::UtcNow-$job.Started).TotalSeconds -ge $job.TimeoutSeconds){
                    $job.TimedOut=$true
                    $message='This check took longer than '+$job.TimeoutSeconds+' seconds and was cancelled. Try Refresh again.'
                    Update-FramewellReadState $UI $key 'TimedOut' $job $message
                    Write-FramewellReadError $UI $key $job $message
                    # BeginStop does not block the WPF dispatcher while the worker unwinds.
                    try{$job.StopHandle=$job.Shell.BeginStop($null,$null)}catch{}
                }
                continue
            }
            if($job.StopHandle -and -not $job.StopHandle.IsCompleted){continue}
            $UI.ReadJobs.Remove($key)
            try{
                if($job.StopHandle){$job.Shell.EndStop($job.StopHandle)}
                $rows=@($job.Shell.EndInvoke($job.Handle))
                if($job.TimedOut -or $UI.ReadsClosed){continue}
                if($job.Shell.HadErrors){throw $job.Shell.Streams.Error[0]}
                $value=if($rows.Count -eq 1){$rows[0]}else{,$rows}
                & $job.Apply $value
                Update-FramewellReadState $UI $key 'Succeeded' $job
            }catch{
                if(-not $job.TimedOut -and -not $UI.ReadsClosed){
                    $message=$_.Exception.Message;if($message.Length -gt 300){$message=$message.Substring(0,300)}
                    Update-FramewellReadState $UI $key 'Failed' $job $message
                    Write-FramewellReadError $UI $key $job $message
                }
            }
            finally{$job.Shell.Dispose()}
        }
        if($UI.ReadJobs.Count -eq 0){$UI.ReadTimer.Stop()}
    }.GetNewClosure())
    $UI.ReadTimer=$timer
}

function Stop-FramewellReads {
    param($UI)
    $UI.ReadsClosed=$true
    if($UI.ReadTimer){$UI.ReadTimer.Stop()}
    foreach($job in @($UI.ReadJobs.Values)){try{$job.Shell.Stop()}finally{$job.Shell.Dispose()}}
    $UI.ReadJobs.Clear()
    if($UI.ReadPool){$UI.ReadPool.Close();$UI.ReadPool.Dispose();$UI.ReadPool=$null}
}

function Request-FramewellDashboard {
    param($UI)
    $UI.Controls.StatusText.Text='Refreshing system overview...'
    Start-FramewellRead $UI 'Overview' '[pscustomobject]@{Dashboard=Get-PerformanceDashboard;Preview=Get-GamingPreview;Preferences=Get-GamingPreferences}' {
        param($data) Update-MacGamingDashboard $UI -Snapshot $data
        $UI.Controls.StatusText.Text='System overview updated.'
    }.GetNewClosure()
}

function Request-FramewellGames {
    param($UI)
    if(-not $UI.Games.Count){$UI.Controls.GameEmpty.Text='Loading your game library...'}
    Start-FramewellRead $UI 'Games' '@(Get-GameLibrary)' {
        param($data) $UI.Games=@($data);$UI.Controls.GameEmpty.Text="No games found. Add any game's .exe file to get started.";Update-MacGamingGameList $UI
    }.GetNewClosure()
}

function Request-FramewellProfiles {
    param($UI)
    Start-FramewellRead $UI 'Profiles' '[pscustomobject]@{Components=Get-GamingProfileComponents;Profiles=@(Get-GamingProfiles)}' {
        param($data) Update-MacGamingProfiles $UI -Snapshot $data
    }.GetNewClosure()
}

function Request-FramewellWindowsSettings {
    param($UI,[switch]$Force)
    if($UI.WindowsSettingsLoaded -and -not $Force){return}
    Start-FramewellRead $UI 'Windows preferences' '[pscustomobject]@{State=Get-GamingWindowsSettings;Modes=@(Get-GamingDisplayModes)}' {
        param($data) Update-MacGamingWindowsSettings $UI -IncludeDisplay -Snapshot $data;$UI.WindowsSettingsLoaded=$true
    }.GetNewClosure()
}

function Request-FramewellNetwork {
    param($UI)
    if($UI.NetworkLoaded){return}
    Start-FramewellRead $UI 'Network games' '@(Get-GameLibrary)' {
        param($data) Update-MacGamingServers $UI -ReloadGames -CachedGames @($data)
    }.GetNewClosure()
}
