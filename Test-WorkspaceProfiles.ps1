param([string]$ApplicationRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
. (Join-Path $ApplicationRoot 'ThemeCatalog.ps1')
. (Join-Path $ApplicationRoot 'Performance.ps1')
. (Join-Path $ApplicationRoot 'SettingsProfiles.ps1')
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('framewell-workspace-profiles-'+[guid]::NewGuid().ToString('N'))
$state=Join-Path $fixture 'state';[void][IO.Directory]::CreateDirectory($state)
$script:GamingPerformanceRoot=$fixture;$script:GamingSettingsProfilesRoot=$fixture
$script:Checks=0
function Assert-WorkspaceProfile([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message};$script:Checks++}
function Assert-WorkspaceProfileReject([scriptblock]$Code,[string]$Message){$rejected=$false;try{& $Code|Out-Null}catch{$rejected=$true};Assert-WorkspaceProfile $rejected $Message}
function Clone-WorkspaceValue($Value){$Value|ConvertTo-Json -Depth 30|ConvertFrom-Json}
function Start-Process {throw 'Test must not start applications.'}
function Stop-Process {throw 'Test must not stop applications.'}
function Start-MediaStack {throw 'Test must not start media services.'}
function Stop-MediaStack {throw 'Test must not stop media services.'}
function Get-GMMediaDefinitions {@()}
$workspace=[pscustomobject]@{Version=1;Density='compact';Widgets=[pscustomobject]@{Readings=$true;Memory=$false;QuickAccess=$true;Recovery=$true;Readiness=$false;Activity=$true}}
Test-GamingSettingsProfileFile 'workspace-preferences.json' $workspace
Assert-WorkspaceProfile $true 'Valid workspace data is accepted.'
foreach($scope in @('All','Appearance','Overview','Settings')){Assert-WorkspaceProfile ('workspace-preferences.json' -in @(Get-GamingSettingsProfileScopeFiles $scope)) ('Workspace included in '+$scope)}
foreach($scope in @('Games','Network','Performance','Profiles','Memory','Tools')){Assert-WorkspaceProfile ('workspace-preferences.json' -notin @(Get-GamingSettingsProfileScopeFiles $scope)) ('Workspace excluded from '+$scope)}

foreach($case in @('UnknownTopLevel','StringVersion','BooleanVersion','FutureVersion','InvalidDensity','DensityCommand','MissingWidget','UnknownWidget','WrongCaseWidget','StringSwitch','NumericSwitch','WidgetArray')){
    $bad=Clone-WorkspaceValue $workspace
    switch($case){
        'UnknownTopLevel' {$bad|Add-Member -NotePropertyName Command -NotePropertyValue 'cmd.exe /c test'}
        'StringVersion' {$bad.Version='1'}
        'BooleanVersion' {$bad.Version=$true}
        'FutureVersion' {$bad.Version=2}
        'InvalidDensity' {$bad.Density='spacious'}
        'DensityCommand' {$bad.Density=[scriptblock]::Create('throw "must never execute"')}
        'MissingWidget' {$bad.Widgets.PSObject.Properties.Remove('Memory')}
        'UnknownWidget' {$bad.Widgets|Add-Member -NotePropertyName Command -NotePropertyValue $true}
        'WrongCaseWidget' {$bad.Widgets.PSObject.Properties.Remove('Memory');$bad.Widgets|Add-Member -NotePropertyName memory -NotePropertyValue $false}
        'StringSwitch' {$bad.Widgets.Memory='false'}
        'NumericSwitch' {$bad.Widgets.Memory=0}
        'WidgetArray' {$bad.Widgets=@($true,$false)}
    }
    Assert-WorkspaceProfileReject {Assert-GamingWorkspaceProfileData $bad}.GetNewClosure() ('Reject '+$case)
}
Assert-WorkspaceProfileReject {Test-GamingSettingsProfileFile 'workspace-preferences.json' $null} 'Reject null workspace.'
Assert-WorkspaceProfileReject {Test-GamingSettingsProfileFile 'workspace-preferences.json' @($workspace,$workspace)} 'Reject workspace array.'

# A fresh profile must capture defaults even before a workspace file has been written.
$defaults=Save-GamingSettingsProfile -Name 'Default layout' -Scope All
Assert-WorkspaceProfile ($defaults.Files.'workspace-preferences.json'.Density -eq 'comfortable') 'Capture default density.'
Assert-WorkspaceProfile (@($defaults.Files.'workspace-preferences.json'.Widgets.PSObject.Properties|Where-Object Value -eq $false).Count -eq 0) 'Capture default widget visibility.'
$workspacePath=Join-Path $state 'workspace-preferences.json'
$workspace|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $workspacePath -Encoding UTF8
foreach($scope in @('All','Appearance','Overview','Settings')){
    $profile=Save-GamingSettingsProfile -Name ('Layout '+$scope) -Scope $scope
    Assert-WorkspaceProfile ($profile.Files.'workspace-preferences.json'.Density -eq 'compact' -and -not $profile.Files.'workspace-preferences.json'.Widgets.Memory) ('Capture customized layout in '+$scope)
    $changed=Clone-WorkspaceValue $workspace;$changed.Density='comfortable';$changed.Widgets.Memory=$true
    $changed|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $workspacePath -Encoding UTF8
    $null=Apply-GamingSettingsProfile $profile.Id
    $actual=Get-Content -LiteralPath $workspacePath -Raw|ConvertFrom-Json
    Assert-WorkspaceProfile ($actual.Density -eq 'compact' -and -not $actual.Widgets.Memory) ('Apply customized layout in '+$scope)
}
$appearance=Save-GamingSettingsProfile -Name 'Appearance isolation' -Scope Appearance
$prefs=Get-GamingPreferences;$prefs.DeepTrim=$false;$null=Set-GamingPreferences $prefs
$null=Apply-GamingSettingsProfile $appearance.Id
Assert-WorkspaceProfile ((Get-GamingPreferences).DeepTrim -eq $false) 'Appearance keeps unrelated performance choices.'
$export=Join-Path $fixture 'export.json';$null=Export-GamingSettingsProfile -Id $appearance.Id -Path $export
$imported=Import-GamingSettingsProfile -Path $export
Assert-WorkspaceProfile ($imported.Id -ne $appearance.Id -and $imported.Files.'workspace-preferences.json'.Density -eq 'compact') 'Workspace export/import preserves data and uses a new profile identity.'

$beforeCount=@(Get-GamingSettingsProfiles).Count
$beforeWorkspace=[IO.File]::ReadAllText($workspacePath)
$document=Get-Content -LiteralPath $export -Raw|ConvertFrom-Json
$document.Profile.Files.'workspace-preferences.json'|Add-Member -NotePropertyName Command -NotePropertyValue 'cmd.exe /c test'
$document|ConvertTo-Json -Depth 30|Set-Content -LiteralPath $export -Encoding UTF8
Assert-WorkspaceProfileReject {Import-GamingSettingsProfile -Path $export} 'Malicious workspace import rejected.'
Assert-WorkspaceProfile (@(Get-GamingSettingsProfiles).Count -eq $beforeCount) 'Rejected import does not add a profile.'
Assert-WorkspaceProfile ([IO.File]::ReadAllText($workspacePath) -ceq $beforeWorkspace) 'Rejected import does not alter workspace.'

# Revalidate before writes even if a saved local profile was tampered with.
$saved=Read-GamingSettingsProfilesDocument
$target=@($saved.Profiles|Where-Object Id -eq $imported.Id)[0]
$target.Files.'workspace-preferences.json'.Density='cmd.exe'
Write-GamingSettingsProfilesDocument $saved
$prefPath=Join-Path $state 'preferences.json';$beforePreferences=[IO.File]::ReadAllText($prefPath)
Assert-WorkspaceProfileReject {Apply-GamingSettingsProfile $imported.Id} 'Tampered profile rejected during apply.'
Assert-WorkspaceProfile ([IO.File]::ReadAllText($workspacePath) -ceq $beforeWorkspace -and [IO.File]::ReadAllText($prefPath) -ceq $beforePreferences) 'Rejected apply leaves all settings untouched.'

$legacy=[pscustomobject]@{Id=('settings-'+[guid]::NewGuid().ToString('N'));Name='Legacy';Scope='Appearance';Preferences=[pscustomobject]@{Theme='Dark'};Files=[pscustomobject]@{}}
$null=ConvertTo-GamingSettingsProfile $legacy
Assert-WorkspaceProfile $true 'Older profiles without workspace data remain valid.'
Assert-WorkspaceProfile (@(Get-ChildItem -LiteralPath $state -Filter '*.pending*').Count -eq 0) 'Successful writes leave no pending files.'
[pscustomobject]@{Passed=$script:Checks;ApplicationRoot=$ApplicationRoot;Fixture=$fixture;LiveSettingsChanged=$false;LiveApplicationsStopped=$false}|ConvertTo-Json
