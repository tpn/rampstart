param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $AssemblyPath).Path)
$pageType = $assembly.GetType('RampStart.BmsDashboardPage',$true)
$view = $pageType.BaseType
$flags = [Reflection.BindingFlags]'NonPublic,Instance'
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('RampStart-dashboard-' + [guid]::NewGuid().ToString('N')))).FullName
# Only this test process uses the disposable settings folder.
$launcher = $assembly.GetType('RampStart.Launcher',$true)
$launcher.GetField('DataDirectory',[Reflection.BindingFlags]'NonPublic,Static').SetValue($null,$scratch)
function Get-Buttons($node) {
    if ($node -is [System.Windows.Controls.Button]) { return $node }
    if ($node -is [System.Windows.DependencyObject]) {
        foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($node)) { Get-Buttons $child }
    }
}
function Click($button) {
    $button.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
}
function Get-Options($entry) {
    Get-Buttons $entry.Value.Parent | Where-Object {
        [System.Windows.Automation.AutomationProperties]::GetName($_) -eq ('Configure ' + $entry.Key.Name)
    }
}
try {
    $route = [Activator]::CreateInstance($assembly.GetType('RampStart.Route'))
    $route.Companions = @(foreach ($role in 'Cards','Companion','Tactical','Briefing','EZBoards','AeroGraph','Control','FoxVox','TrackIR','Bridge') {
        $tool = [Activator]::CreateInstance($assembly.GetType('RampStart.Companion'))
        $tool.Name = 'Fixture ' + $role; $tool.BmsRole = $role
        $extension = if ($role -eq 'EZBoards') { '.ps1' } else { '.exe' }
        $tool.Path = Join-Path $scratch ($role + $extension)
        [IO.File]::WriteAllText($tool.Path,'fixture')
        $tool
    })
    $launcher.GetMethod('Save',[Reflection.BindingFlags]'Public,Static').Invoke($null,@('BMS',$route))
    $file = Join-Path $scratch 'routes\BMS.json'; $before = (Get-FileHash $file).Hash
    $script:saved = 0
    $page = $pageType.GetConstructor([type[]]@([Action])).Invoke(@([Action]{$script:saved++}))
    $page.Refresh()
    $dashboard = $view.GetField('dashboard',$flags).GetValue($page)
    $sequence = $view.GetField('sequence',$flags).GetValue($page)
    $buttons = @(Get-Buttons $dashboard); $labels = @($buttons | ForEach-Object Content)
    foreach ($label in 'Refresh status','Setup guide','Tools folder','Locate app','Project','Open Companion','Copy iPad address','Connection help','Analyze last sortie') {
        if ($label -notin $labels) { throw "Missing dashboard action: $label" }
    }
    $expected = @{
        Companion = @('Open browser','Project'); Cards = @('Launch','Project'); Tactical = @('Launch','Project')
        Briefing = @('Open browser','Project'); Control = @('Launch','Project','Server log')
        EZBoards = @('Refresh kneeboards','View status','Edit layout'); AeroGraph = @('Open binder','Edit layout','View log','Project')
        FoxVox = @('Launch','Setup guide'); TrackIR = @('Launch'); Bridge = @('Launch')
    }
    $states = $view.GetField('states',$flags).GetValue($page)
    foreach ($entry in $states.GetEnumerator()) {
        $actions = @(Get-Buttons $entry.Value.Parent.Parent); $role = $entry.Key.BmsRole
        $options = Get-Options $entry
        if (!$options -or !$options.IsEnabled -or !$options.Focusable -or !$options.ToolTip) { throw "Missing accessible options button for $role." }
        foreach ($action in @($expected[$role]) + @('Locate app','Open folder')) {
            if (!($actions | Where-Object { $_.Content -eq $action -and $_.IsEnabled })) { throw "Missing $role action $action." }
        }
    }
    $guide = $assembly.GetManifestResourceStream('RampStart.Guide.BmsTools')
    if (!$guide) { throw 'Standalone tablet connection guide missing.' }
    $guide.Dispose()
    $static = [Reflection.BindingFlags]'NonPublic,Static'
    $localGuide = $view.GetMethod('LocalToolsGuide',$static)
    if ($null -ne $localGuide.Invoke($null,@($scratch))) { throw 'Fresh setup must use the included guide.' }
    $guideFile = Join-Path $scratch 'bms-tools.txt'
    $missing = Join-Path $scratch 'moved\bms-tools.txt'
    [IO.File]::WriteAllText($guideFile,'Local setup fixture')
    [IO.File]::WriteAllText((Join-Path $scratch 'references.json'),(ConvertTo-Json -InputObject @($missing,$guideFile)))
    if ($localGuide.Invoke($null,@($scratch)) -ne $guideFile) { throw 'Expected the linked former launcher guide.' }
    [IO.File]::Delete($guideFile)
    if ($null -ne $localGuide.Invoke($null,@($scratch))) { throw 'Removed local guide must fall back to the included guide.' }
    $manual = $view.GetMethod('ManualArguments',$static)
    $url = $view.GetMethod('DashboardUrl',$static)
    $companion = ($states.Keys | Where-Object BmsRole -eq 'Companion').PSObject.BaseObject
    $companion.Arguments = '--tray'; $companion.FollowCompanionPort = $false; $companion.ReadyPort = 47891
    if ($manual.Invoke($null,@($companion)) -ne '' -or $companion.Arguments -ne '--tray') { throw 'Manual Companion launch must open its desktop without changing startup.' }
    if ($url.Invoke($null,@($companion)) -ne 'http://127.0.0.1:47891/?route=mission') { throw 'Incorrect Companion mission page.' }
    $companion.Arguments = '--custom'
    if ($manual.Invoke($null,@($companion)) -ne '--custom') { throw 'Manual launch discarded custom arguments.' }
    $briefing = ($states.Keys | Where-Object BmsRole -eq 'Briefing').PSObject.BaseObject; $briefing.ReadyPort = 47892
    if ($url.Invoke($null,@($briefing)) -ne 'http://127.0.0.1:47892/') { throw 'Incorrect HTML Briefing page.' }
    Click ($buttons | Where-Object Content -eq 'Refresh status')
    if ((Get-FileHash $file).Hash -ne $before) { throw 'Opening the dashboard changed the saved route.' }
    $cards = $states.GetEnumerator() | Where-Object { $_.Key.BmsRole -eq 'Cards' }
    Click (Get-Options $cards)
    if ($sequence.Visibility -ne 'Visible' -or $dashboard.Visibility -ne 'Collapsed') { throw 'Configure did not open the selected tool editor.' }
    $view.GetField('name',$flags).GetValue($page).Text = 'Edited fixture'
    Click (@(Get-Buttons $sequence) | Where-Object Content -eq 'Save tool')
    if ($saved -ne 1 -or (Get-Content $file -Raw | ConvertFrom-Json).Companions[0].Name -ne 'Edited fixture') {
        throw 'Saving the embedded editor did not update the route and notify the hangar.'
    }
    Click (@(Get-Buttons $sequence) | Where-Object Content -eq 'Back to Falcon BMS tools')
    if ($sequence.Visibility -ne 'Collapsed' -or $dashboard.Visibility -ne 'Visible') { throw 'Back did not restore the dashboard.' }
    $route.Companions = @($route.Companions | Where-Object BmsRole -eq 'Cards')
    $launcher.GetMethod('Save',[Reflection.BindingFlags]'Public,Static').Invoke($null,@('BMS',$route))
    $before = (Get-FileHash $file).Hash
    $page.Refresh()
    if ($states.Count -ne $expected.Count) { throw 'On-demand tools disappeared when only one startup tool was configured.' }
    Click (Get-Options ($states.GetEnumerator() | Where-Object { $_.Key.BmsRole -eq 'TrackIR' }))
    Click (@(Get-Buttons $sequence) | Where-Object Content -eq 'Back to Falcon BMS tools')
    if ((Get-FileHash $file).Hash -ne $before -or $view.GetField('tools',$flags).GetValue($page).Count -ne 1) { throw 'Inspecting an on-demand tool changed the startup sequence.' }
    $history = $view.GetField('sortieHistory',$flags).GetValue($page)
    $list = $history.FindName('Sorties')
    if ($history.FindName('ExcellentOnly')) { throw 'The dashboard still offers an Excellent-only filter.' }
    $historyPath = Join-Path $scratch 'bms-sorties.json'
    $rows = @(
        @{ Id='a'; Timestamp='2026-01-02 12:00:00'; Callsign='Fixture'; FlightId='Falcon1'; MissionType='CAP'; TotalScoreBefore=30; TotalScoreAfter=33; Delta=3; Grade='Excellent' }
        @{ Id='b'; Timestamp='2026-01-02 13:00:00'; Callsign='Fixture'; FlightId='Falcon2'; MissionType='CAP'; TotalScoreBefore=33; TotalScoreAfter=33; Delta=0 }
        @{ Id='c'; Timestamp='2026-01-02 14:00:00'; Callsign='SecondPilot'; FlightId='Falcon3'; MissionType='CAP'; Note='Missing logbook measurement.' }
    )
    [IO.File]::WriteAllText($historyPath,(@{Version=1;Rows=$rows;Sources=@()} | ConvertTo-Json -Depth 5))
    $trackerType = $assembly.GetType('RampStart.BmsSortieTracker',$true)
    $tracker = [Activator]::CreateInstance($trackerType,([Reflection.BindingFlags]'Instance,Public,NonPublic'),$null,@($scratch),$null)
    $history.GetType().GetMethod('Refresh',$flags).Invoke($history,@($tracker,'Fixture tracking'))
    if ($list.Items.Count -ne 3 -or $list.Items[0].FlightId -ne 'Falcon3') { throw 'Expected three campaign sorties with the newest first.' }
    function Render-Row($index) {
        $row = $list.ItemTemplate.LoadContent()
        $row.DataContext = $list.Items[$index]
        $row.Measure([Windows.Size]::new(640,320))
        [void][Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Windows.Threading.DispatcherPriority]::ContextIdle,[Action]{})
        return $row
    }
    function Get-Text($node) {
        if ($node -is [Windows.Controls.TextBlock]) { return $node.Text }
        if ($node -is [Windows.DependencyObject]) {
            foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($node)) { Get-Text $child }
        }
    }
    $unmeasured = Render-Row 0
    $unknown = @(Get-Text $unmeasured)
    $zero = @(Get-Text (Render-Row 1))
    $earned = @(Get-Text (Render-Row 2))
    if ('Unknown' -notin $unknown -or 'Ungraded' -notin $unknown -or '0' -notin $zero -or '+3' -notin $earned) {
        throw "Unexpected rendered history. Missing measurement [$unknown]. Measured zero [$zero]. Earned points [$earned]."
    }
    $grades = @(Get-Buttons $unmeasured)
    foreach ($grade in 'Horrible','Poor','Average','Good','Excellent') {
        if ($grade -notin @($grades | ForEach-Object Content)) { throw "Missing one-click grade $grade." }
    }
    Click ($grades | Where-Object Content -eq 'Excellent')
    if (($list.Items.Id -join ',') -ne 'c,b,a' -or $list.Items[0].Grade -ne 'Excellent' -or $list.Items[1].Grade) {
        throw 'Grading a sortie must keep the full history visible and leave other ungraded sorties alone.'
    }
    Click (@(Get-Buttons (Render-Row 0)) | Where-Object Content -eq 'Good')
    if (($list.Items.Id -join ',') -ne 'c,b,a' -or $list.Items[0].Grade -ne 'Good' -or
        ((Get-Content $historyPath -Raw | ConvertFrom-Json).Rows | Where-Object Id -eq 'c').Grade -ne 'Good') {
        throw 'Correcting a grade must update the row and saved history while keeping all sorties visible.'
    }
    $reveal = $history.GetType().GetMethod('RevealLatestSortie',$flags)
    $reveal.Invoke($history,@('b'))
    if ($list.Items.Count -ne 3 -or $list.SelectedItem.Id -ne 'b' -or $list.SelectedItem.Grade) {
        throw 'Analyze did not reveal the latest ungraded sortie for the active pilot.'
    }
    $reveal.Invoke($history,@('c'))
    if ($list.Items.Count -ne 3 -or $list.SelectedItem.Id -ne 'c' -or $list.SelectedItem.Grade -ne 'Good') {
        throw 'Analyze did not reveal the latest graded sortie after a pilot switch.'
    }
    $reveal.Invoke($history,@($null))
    $notice = $history.FindName('EmptyHistory')
    if ($list.SelectedItem -or $notice.Visibility -ne 'Visible' -or $notice.Text -notmatch 'current BMS pilot') {
        throw 'Analyze selected an unrelated flight or did not explain the missing current-pilot sortie.'
    }
    Write-Output 'PASS: dashboard actions, guides, Companion paths, startup editing, full campaign history, grade correction and latest-sortie selection.'
} finally {
    $path = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($path) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and [IO.Path]::GetFileName($path) -match '^RampStart-dashboard-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $path -Recurse -Force
    }
}
