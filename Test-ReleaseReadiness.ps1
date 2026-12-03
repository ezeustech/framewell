param([string]$Root=$PSScriptRoot)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
. (Join-Path $Root 'FramewellMediaWatch.ps1')
. (Join-Path $Root 'ResponsiveUI.ps1')
. (Join-Path $Root 'SessionReview.ps1')
$fixture=Join-Path $Root ('test-results\release-ready-'+[guid]::NewGuid().ToString('N'))
$script:GamingRoot=Join-Path $fixture 'Framewell\app'
$script:GamingStateDirectory=Join-Path $script:GamingRoot 'state'
[void][IO.Directory]::CreateDirectory($script:GamingRoot)
$checks=0
function Assert-Ready($Value,[string]$Message){if(-not $Value){throw $Message};$script:checks++}
$media=Join-Path $fixture 'MediaWatch\MediaWatch.exe'
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $media));[IO.File]::WriteAllText($media,'fixture only')
Assert-Ready ((Get-FramewellMediaWatchPath) -eq $media) 'Portable companion discovery failed.'
$custom=Join-Path $fixture 'Selected & local\MediaWatch.exe'
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $custom));[IO.File]::WriteAllText($custom,'fixture only')
Set-FramewellMediaWatchPath $custom
Assert-Ready ((Get-FramewellMediaWatchPath) -eq $custom) 'Selected companion was not persisted.'
Assert-Ready (@(Get-ChildItem -LiteralPath $script:GamingStateDirectory -Filter '*.pending').Count -eq 0) 'A pending config file was left behind.'
foreach($invalid in @('cmd.exe','C:\Windows\System32\cmd.exe','\\server\MediaWatch.exe','C:\missing\MediaWatch.exe')){
    $failed=$false;try{Set-FramewellMediaWatchPath $invalid}catch{$failed=$true}
    Assert-Ready $failed 'An invalid companion path was accepted.'
    Assert-Ready ((Get-FramewellMediaWatchPath) -eq $custom) 'Invalid input replaced the selected companion.'
}
[IO.File]::WriteAllText((Join-Path $script:GamingStateDirectory 'companions.json'),'{broken')
Assert-Ready ((Get-FramewellMediaWatchPath) -eq $media) 'A malformed saved link prevented discovery.'
$area=[Windows.Rect]::new(-1280,0,1280,680)
$bounds=Get-FramewellFittedBounds ([Windows.Rect]::new(2500,1800,1600,1000)) $area
Assert-Ready ($area.Contains($bounds)) 'Window fitting placed the app outside the work area.'
$small=[Windows.Rect]::new(0,0,640,360)
Assert-Ready ($small.Contains((Get-FramewellFittedBounds ([Windows.Rect]::new(-100,-100,1000,800)) $small))) 'Small-screen fitting retained an oversized minimum.'
$state=[pscustomobject]@{HistoryId=[guid]::NewGuid().ToString('N');CreatedUtc=[datetime]::UtcNow.ToString('o');UpdatedUtc=[datetime]::UtcNow.ToString('o');Active=$false;Mode='Restored';LastError='';BeforeCount=100;AfterCount=120;Passes=@()}
Write-FramewellHistory $state
$history=@(Get-FramewellHistory)
Assert-Ready ($history.Count -eq 1 -and $history[0].Id -eq $state.HistoryId) 'Session history did not round-trip.'
Assert-Ready (-not(Test-Path -LiteralPath (Join-Path $script:GamingStateDirectory 'session.json'))) 'History test touched the recovery journal.'
[pscustomobject]@{Passed=$true;Checks=$checks;LiveSettingsChanged=$false;Fixture=$fixture}|ConvertTo-Json
