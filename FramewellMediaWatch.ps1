# Companion integration. Status reads are dispatched off the WPF UI thread.
function Get-FramewellRegisteredMediaWatchPath {
    try{[string](Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\EzeusTech\MediaWatch' -Name 'InstallPath' -ErrorAction Stop)}catch{return $null}
}
function Set-FramewellCompanionRegistration {
    param([string]$Root)
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\EzeusTech\Framewell')
    try{$key.SetValue('InstallPath',$Root,[Microsoft.Win32.RegistryValueKind]::String)}finally{$key.Dispose()}
}
function Register-FramewellCompanionLocation {
    # Only called after the actual dashboard renders. Offscreen previews do not register.
    if($env:FRAMEWELL_SKIP_REGISTRATION -eq '1'){return}
    try{
        if($script:GamingRoot -notmatch '^[A-Za-z]:[\\/]'){return}
        $root=[IO.Path]::GetFullPath($script:GamingRoot)
        if(-not(Test-Path -LiteralPath (Join-Path $root 'GamingMode.exe') -PathType Leaf) -or -not(Test-Path -LiteralPath (Join-Path $root 'GamingMode.ps1') -PathType Leaf)){return}
        Set-FramewellCompanionRegistration $root
    }catch{
        # Companion discovery is optional; a locked registry must not prevent startup.
    }
}
function Resolve-FramewellMediaWatchPath {
    param([string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){return $null}
    if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path -match '[\x00-\x1f]' -or $Path.Length -gt 1024){throw 'Choose a local MediaWatch.exe file.'}
    $full=[IO.Path]::GetFullPath($Path)
    if([IO.Path]::GetFileName($full) -ine 'MediaWatch.exe'){throw 'Choose MediaWatch.exe from the extracted Media Watch download.'}
    if(-not(Test-Path -LiteralPath $full -PathType Leaf)){return $null}
    return $full
}
function Get-FramewellMediaWatchPath {
    $settings=Join-Path $script:GamingRoot 'state\companions.json'
    if(Test-Path -LiteralPath $settings){
        try{
            $saved=Get-Content -LiteralPath $settings -Raw|ConvertFrom-Json
            if($saved.Version -eq 1){$found=Resolve-FramewellMediaWatchPath ([string]$saved.MediaWatchPath);if($found){return $found}}
        }catch{}
    }
    try{
        $registered=Get-FramewellRegisteredMediaWatchPath
        if($registered){$found=Resolve-FramewellMediaWatchPath (Join-Path $registered 'MediaWatch.exe');if($found){return $found}}
    }catch{}
    $folders=@((Join-Path $env:LOCALAPPDATA 'MediaWatch'),(Join-Path $env:LOCALAPPDATA 'Programs\MediaWatch'))
    foreach($base in @($script:GamingRoot,(Split-Path -Parent $script:GamingRoot),(Split-Path -Parent (Split-Path -Parent $script:GamingRoot)))){
        if(-not $base){continue}
        foreach($name in @('MediaWatch','Media Watch','media-watch')){$folders+=@(Join-Path $base $name)}
    }
    foreach($folder in ($folders|Select-Object -Unique)){
        $found=Resolve-FramewellMediaWatchPath (Join-Path $folder 'MediaWatch.exe');if($found){return $found}
    }
    return $null
}
function Set-FramewellMediaWatchPath {
    param([Parameter(Mandatory=$true)][string]$Path)
    $full=Resolve-FramewellMediaWatchPath $Path
    if(-not $full){throw 'The selected Media Watch executable is no longer available.'}
    $directory=Join-Path $script:GamingRoot 'state';[void][IO.Directory]::CreateDirectory($directory)
    $pending=Join-Path $directory ('companions.'+[guid]::NewGuid().ToString('N')+'.pending')
    try{
        @{Version=1;MediaWatchPath=$full}|ConvertTo-Json|Set-Content -LiteralPath $pending -Encoding UTF8
        Move-Item -LiteralPath $pending -Destination (Join-Path $directory 'companions.json') -Force
    }finally{if(Test-Path -LiteralPath $pending){Remove-Item -LiteralPath $pending -Force}}
}
function Get-FramewellMediaWatchSummary {
    param($Snapshot=$null)
    try {
        $data=if($Snapshot){$Snapshot}else{Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/status' -TimeoutSec 3 -ErrorAction Stop}
        $storage=@($data.storage)
        $downloads=@($data.downloads|Where-Object {[long]$_.amount_left -gt 0})
        $issues=@($data.validation.items|Where-Object {$_.status -eq 'attention'}).Count+@($data.imports).Count
        $offline=@($data.services|Where-Object {$_.status -ne 'online'}).Count
        $details=New-Object 'System.Collections.Generic.List[string]'
        foreach($disk in $storage){
            if(-not $disk){continue}
            [void]$details.Add(('{0} {1:N1} GB free' -f $disk.drive,([double]$disk.free/1GB)))
            if([double]$disk.overBudget -gt 0){[void]$details.Add(('Queue exceeds storage headroom by {0:N1} GB' -f ([double]$disk.overBudget/1GB)))}
        }
        [void]$details.Add(('{0} pending downloads' -f $downloads.Count))
        [void]$details.Add(('{0} validation / import issues' -f $issues))
        if($offline){[void]$details.Add(('{0} services need attention' -f $offline))}
        $updated=''
        if($data.updated){try{$updated='Last service check '+([datetimeoffset]::Parse([string]$data.updated)).ToLocalTime().ToString('t')}catch{}}
        [pscustomobject]@{Available=$true;Heading=$(if($data.gaming){'Checks paused for Gaming Mode'}elseif($issues -or $offline -or @($storage|Where-Object {[double]$_.overBudget -gt 0}).Count){'Media needs attention'}else{'Media monitor connected'});Detail=($details -join '  |  ');Updated=$updated}
    } catch {
        [pscustomobject]@{Available=$false;Heading='Media Watch is not running';Detail='Open the companion to view downloads, streaming quality, storage and validation. Framewell will not restart your media services.';Updated=''}
    }
}

function Open-FramewellMediaWatch {
    $wrapper=Get-FramewellMediaWatchPath
    if($wrapper){Start-Process -FilePath $wrapper -WorkingDirectory (Split-Path -Parent $wrapper) -WindowStyle Normal|Out-Null}
    else{throw 'Choose Locate app in the Media Watch companion card, then select MediaWatch.exe from its extracted folder.'}
}

function Request-FramewellMediaWatch {
    param($UI)
    if(-not $UI.Controls.ContainsKey('MediaWatchHeading')){return}
    $UI.Controls.MediaWatchUpdated.Text='Checking local monitor...'
    Start-FramewellRead $UI 'Media Watch' 'Get-FramewellMediaWatchSummary' {
        param($data)
        $UI.Controls.MediaWatchHeading.Text=[string]$data.Heading
        $UI.Controls.MediaWatchDetail.Text=[string]$data.Detail
        $UI.Controls.MediaWatchUpdated.Text=[string]$data.Updated
    }.GetNewClosure()
}

function Add-FramewellMediaWatchControls {
    param($UI)
    if($UI.Controls.ContainsKey('MediaWatchHeading')){return}
    $card=New-MacCard $UI 'Media Watch companion'
    $heading=New-MacText $UI 'Downloads and streaming, in view' 15
    $null=Register-MacControl $UI 'MediaWatchHeading' $heading
    [void]$card.Panel.Children.Add($heading)
    $detail=New-MacText $UI 'Monitor storage headroom, new-download validation, service health and original-video streaming. Checks pause during Gaming Mode.' 11 -Secondary
    $detail.Margin='0,7,0,11';$null=Register-MacControl $UI 'MediaWatchDetail' $detail
    [void]$card.Panel.Children.Add($detail)
    $buttons=New-Object Windows.Controls.WrapPanel
    foreach($entry in @(@('OpenMediaWatch','Open Media Watch'),@('RefreshMediaWatch','Refresh health'),@('LocateMediaWatch','Locate app'))){[void]$buttons.Children.Add((New-MacButton $UI $entry[0] $entry[1]))}
    [void]$card.Panel.Children.Add($buttons)
    $updated=New-MacText $UI 'Status refreshes when you open Profiles or choose Refresh health.' 10 -Secondary
    $updated.Margin='0,8,0,0';$null=Register-MacControl $UI 'MediaWatchUpdated' $updated
    [void]$card.Panel.Children.Add($updated)
    $UI.Controls.PageProfiles.Content.Children.Insert([math]::Min(2,$UI.Controls.PageProfiles.Content.Children.Count),$card.Border)
    $UI.Controls.OpenMediaWatch.Add_Click({try{Open-FramewellMediaWatch}catch{Set-MacGamingStatus $UI ('Could not open Media Watch: '+$_.Exception.Message)}}.GetNewClosure())
    $UI.Controls.LocateMediaWatch.Add_Click({
        $picker=New-Object Microsoft.Win32.OpenFileDialog
        $picker.Title='Locate Media Watch';$picker.Filter='Media Watch (MediaWatch.exe)|MediaWatch.exe';$picker.CheckFileExists=$true
        if($picker.ShowDialog($UI.Window)){
            try{Set-FramewellMediaWatchPath $picker.FileName;Set-MacGamingStatus $UI 'Media Watch linked. Use Open Media Watch to launch it.'}
            catch{Set-MacGamingStatus $UI ('Could not link Media Watch: '+$_.Exception.Message)}
        }
    }.GetNewClosure())
    $UI.Controls.RefreshMediaWatch.Add_Click({Request-FramewellMediaWatch $UI}.GetNewClosure())
    $UI.Controls.NavProfiles.Add_Click({Request-FramewellMediaWatch $UI}.GetNewClosure())
    if($UI.Controls.ContainsKey('QuickProfiles')){
        $quick=New-MacButton $UI 'QuickMediaWatch' 'Media Watch dashboard'
        $quick.HorizontalContentAlignment='Left';$quick.Margin='0,0,0,8'
        [void]$UI.Controls.QuickProfiles.Parent.Children.Add($quick)
        $quick.Add_Click({try{Open-FramewellMediaWatch}catch{Set-MacGamingStatus $UI $_.Exception.Message}}.GetNewClosure())
    }
}
