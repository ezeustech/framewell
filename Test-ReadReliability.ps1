param()
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
. (Join-Path $PSScriptRoot 'ResponsiveUI.ps1')
$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('FramewellReadQA-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($testRoot)
$stub=Join-Path $testRoot 'GamingMode.ps1'
'param([switch]$LibraryOnly,[switch]$NoUI); $global:ReadQAImports++' | Set-Content -LiteralPath $stub
$script:GamingRoot=$testRoot
$ui=@{Controls=@{StatusText=[pscustomobject]@{Text=''}};Result=$null;Errors=0}
function Wait-ReadQueue {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($ui.ReadJobs.Count -and $watch.Elapsed.TotalSeconds -lt 8){
        $frame=New-Object Windows.Threading.DispatcherFrame
        $exit=New-Object Windows.Threading.DispatcherTimer
        $exit.Interval=[timespan]::FromMilliseconds(25)
        $exit.Add_Tick({$frame.Continue=$false;$exit.Stop()}.GetNewClosure());$exit.Start()
        [Windows.Threading.Dispatcher]::PushFrame($frame)
    }
    if($ui.ReadJobs.Count){throw 'Read queue did not finish'}
}
try{
    Initialize-FramewellReads $ui
    Start-FramewellRead $ui 'Timeout' 'Start-Sleep -Seconds 5; "late"' {param($value)throw 'Late result must never apply'} -OnError {param($message)$ui.Errors++}.GetNewClosure() -TimeoutSeconds 1
    Wait-ReadQueue
    if($ui.ReadStatus.Timeout.State -ne 'TimedOut' -or $ui.Errors -ne 1){throw 'Timeout was not reported once'}
    if($ui.ReadTimer.IsEnabled){throw 'Timer stayed active after cancellation'}
    Start-FramewellRead $ui 'Recovery' '$global:ReadQAImports' {param($value)$ui.Result=$value}.GetNewClosure()
    Wait-ReadQueue
    if($ui.Result -ne 1 -or $ui.ReadStatus.Recovery.State -ne 'Succeeded'){throw 'Worker did not recover or reimported its modules'}
    Start-FramewellRead $ui 'ErrorCallback' 'throw "Expected isolated failure"' {param($value)} -OnError {param($message)throw 'Expected callback failure'}
    Wait-ReadQueue
    if($ui.ReadStatus.ErrorCallback.State -ne 'Failed' -or $ui.Controls.StatusText.Text -notlike '*Retry*'){throw 'Error callback failure escaped the dispatcher'}
    Start-FramewellRead $ui 'ApplyFailure' '42' {param($value)throw 'Expected UI apply failure'}
    Wait-ReadQueue
    if($ui.ReadStatus.ApplyFailure.State -ne 'Failed'){throw 'UI apply failure was not visible'}
    Stop-FramewellReads $ui
    Start-FramewellRead $ui 'AfterClose' 'throw "Must not run"' {param($value)}
    if($ui.ReadJobs.Count -or $ui.ReadPool){throw 'Closed window accepted background work'}
    [pscustomobject]@{Passed=7;TimeoutVisible=$true;WorkerRecovered=$true;Imports=1;LiveStateChanged=$false}|ConvertTo-Json
}finally{
    Stop-FramewellReads $ui
    Remove-Item -LiteralPath $stub -Force
    Remove-Item -LiteralPath $testRoot -Force
}
