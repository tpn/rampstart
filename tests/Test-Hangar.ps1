param([string]$AssemblyPath = (Join-Path (Split-Path $PSScriptRoot) 'dist\RampStart.exe'))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    & powershell.exe -NoProfile -STA -File $PSCommandPath -AssemblyPath $AssemblyPath
    exit $LASTEXITCODE
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$asm = [Reflection.Assembly]::LoadFrom((Resolve-Path $AssemblyPath).Path)
[Windows.Application]::ResourceAssembly = $asm
$app = [Windows.Application]::new()
$app.ShutdownMode = 'OnExplicitShutdown'
$flags = [Reflection.BindingFlags]'Instance,Public,NonPublic'
$scratch = [IO.Directory]::CreateDirectory((Join-Path $env:TEMP ('RampStart-hangar-' + [guid]::NewGuid().ToString('N')))).FullName
$ids = [string[]]@('BMS','DCS','WarThunder','MSFS2024')
function RoutePath($id) { Join-Path $scratch "routes\$id.json" }
function ReadRoute($id) { Get-Content -LiteralPath (RoutePath $id) -Raw | ConvertFrom-Json }
function Assert($condition, $message) { if (!$condition) { throw $message } }
try {
    $data = $asm.GetType('RampStart.Launcher').GetField('DataDirectory', [Reflection.BindingFlags]'Static,NonPublic')
    $data.SetValue($null, $scratch)
    Assert ($data.GetValue($null) -eq $scratch) 'Cannot isolate cockpit settings.'
    $type = $asm.GetType('RampStart.MainWindow')
    $fresh = [Activator]::CreateInstance($type)
    try {
        $emptyCard = $type.GetField('cards',$flags).GetValue($fresh)[0]
        Assert (!$emptyCard.CanChoosePlanner -and !(Test-Path (RoutePath 'BMS'))) 'An unconfigured Falcon card exposed the planner or created a route.'
        $stop = $fresh.FindName('StopCockpitButton')
        Assert ($stop.IsEnabled -and $stop.Content -match 'Stop cockpit apps') 'A fresh hangar must offer a cockpit process scan.'
        $type.GetField('active',$flags).SetValue($fresh, $emptyCard)
        $refresh = $type.GetMethod('RefreshActions',$flags)
        foreach ($action in 'Launch','LampTest','Restore','Check') {
            $type.GetField('activeAction',$flags).SetValue($fresh, $action)
            $refresh.Invoke($fresh, @())
            Assert ($stop.IsEnabled -eq ($action -eq 'Launch')) "Unexpected stop availability during $action."
        }
        $type.GetField('stoppingCockpit',$flags).SetValue($fresh, $true)
        $type.GetField('activeAction',$flags).SetValue($fresh, 'Launch')
        $refresh.Invoke($fresh, @())
        Assert (!$stop.IsEnabled -and !$fresh.FindName('HangarInterface').IsEnabled) 'A second action could overlap the cockpit stop.'
        $argsList = [object[]]::new(1)
        $argsList[0] = [string[]]@('Fixture app (PID 42) — simulator')
        $dialog = $asm.GetType('RampStart.StopCockpitDialog').GetConstructors($flags)[0].Invoke($argsList)
        try {
            $buttons = @($dialog.Content.Children | Where-Object { $_ -is [Windows.Controls.StackPanel] })[0].Children
            Assert ($buttons[0].IsCancel -and $buttons[0].IsDefault -and !$buttons[1].IsDefault) 'The cockpit stop confirmation must default to Cancel.'
            Assert (@($dialog.Content.Children | Where-Object { $_ -is [Windows.Controls.TextBox] })[0].Text -match 'Fixture app \(PID 42\)') 'The cockpit stop confirmation omitted the reviewed identities.'
        } finally { $dialog.Close() }
    } finally { $fresh.Close() }
    $old = Join-Path $scratch 'Falcon BMS'
    $new = Join-Path $scratch 'Moved Simulator'
    [void][IO.Directory]::CreateDirectory($old)
    [void][IO.Directory]::CreateDirectory((Join-Path $scratch 'routes'))
    $game = Join-Path $old 'game.exe'
    [IO.File]::WriteAllText($game, 'placeholder')
    $tools = foreach ($pair in @(@('FoxVox','FoxVox'),@('TrackIR','TrackIR'),@('Companion','BMS Companion'),@('Control','BMS Control'),@('EZBoards','EZBoards'))) {
        @{ Name = $pair[1]; BmsRole = $pair[0]; Path = $game; Enabled = $pair[0] -eq 'FoxVox'; MyToolField = 'keep' }
    }
    $route = @{Target = $game; FalconRoot = $old; LampTestScript = $game; Companions = $tools; EnableBmsTacview = $true; MyExtension = 17; LogitechExecutable = $game}
    [IO.File]::WriteAllText((RoutePath 'BMS'), (ConvertTo-Json $route -Depth 8))
    $custom = Join-Path $scratch 'custom.exe'
    [IO.File]::WriteAllText((RoutePath 'DCS'), (ConvertTo-Json @{Target=$custom; HidHideFlight=@{Applications=@($game,$custom); MyVisibilitySetting=42}} -Depth 6))
    $w = [Activator]::CreateInstance($type)
    Assert ($w.FindName('StatusText').Text -eq 'Ready to launch') 'An isolated cockpit without a journal showed a recovery warning.'
    [IO.File]::WriteAllText((Join-Path $scratch 'target-hidhide-restore.json'), '{}')
    $recoveryWindow = [Activator]::CreateInstance($type)
    try {
        Assert ($recoveryWindow.FindName('StatusText').Text -match 'recovery' -and $recoveryWindow.FindName('RestoreButton').IsEnabled) 'An interrupted flight did not expose recovery.'
        $instruction = $recoveryWindow.FindName('StatusDetail')
        Assert ($instruction.Visibility -eq 'Visible' -and $instruction.Text -match 'active flight.*on exit.*close.*TARGET.*Restore controllers') 'Recovery instructions should be visible without expanding details.'
        $completed = $type.GetMethod('ShowCompletedAction',$flags)
        foreach ($action in 'Launch','LampTest','Restore') {
            $completed.Invoke($recoveryWindow,[object[]]@('Falcon BMS',$action,'Fixture output'))
            Assert ($recoveryWindow.FindName('StatusText').Text -match 'recovery' -and $recoveryWindow.FindName('OutputText').Text -eq 'Fixture output') 'A completed action hid a pending recovery journal or lost its output.'
        }
        $completed.Invoke($recoveryWindow,[object[]]@('Falcon BMS','Check','Fixture check'))
        Assert ($recoveryWindow.FindName('StatusText').Text -eq 'Falcon BMS settings passed.' -and $instruction.Text -match 'files passed.*Restore controllers') 'A file check reported a completed flight.'
        [IO.File]::Delete((Join-Path $scratch 'target-hidhide-restore.json'))
        $completed.Invoke($recoveryWindow,[object[]]@('Falcon BMS','Restore','Restored'))
        Assert ($recoveryWindow.FindName('StatusText').Text -eq 'Ready for your next flight') 'Successful recovery left a stale warning.'
    } finally { $recoveryWindow.Close() }
    $cards = $type.GetField('cards',$flags).GetValue($w)
    Assert ($cards.Count -eq 4 -and $cards[0].Readiness -eq 'CONFIGURED' -and $cards[1].Readiness -eq 'SETUP NEEDED') 'Wrong card readiness.'
    $options = $cards[0].BmsOptions
    Assert (($options.DisplayName -join '|') -eq 'BMS Companion|EZBoards|TrackIR|BMS Control|Tacview real-time output|FoxVox') 'Startup choices do not match the Falcon card.'
    Assert ($options[4].Enabled -and $options[5].Enabled -and !$options[0].Enabled) 'Wrong startup choice values.'
    $w.Content.Measure([Windows.Size]::new(1070,680))
    $w.Content.Arrange([Windows.Rect]::new(0,0,1070,680)); $w.Content.UpdateLayout()
    $cardList = $w.FindName('Cards')
    $falconCard = $cardList.ItemContainerGenerator.ContainerFromIndex(0)
    $planner = $cardList.ItemTemplate.FindName('PlannerChoice',$falconCard)
    Assert ($planner.SelectedValue -eq 'Companion' -and !(ReadRoute 'BMS').PSObject.Properties['ActivePlanner']) 'Opening an older Falcon route must display Companion / WDP without rewriting the route.'
    $apps = Join-Path $scratch 'Apps'
    $stockTactical = Join-Path $apps 'Tactical Vector\mission-planner.exe'
    $tactical = Join-Path $apps 'Tactical Vector\mission-planner-rampstart.exe'
    [void][IO.Directory]::CreateDirectory((Split-Path $tactical))
    [IO.File]::WriteAllText($stockTactical,'stock fixture')
    [IO.File]::WriteAllText($tactical,'fixture')
    $select = $type.GetMethod('SaveActivePlanner',[Reflection.BindingFlags]'NonPublic,Static')
    $select.Invoke($null,[object[]]@('Tactical',[string](Join-Path $apps 'BMS-Tools')))
    $detected = ReadRoute 'BMS'
    Assert ($detected.Companions.Count -eq 6 -and $detected.Companions[5].Path -eq $tactical -and !$detected.Companions[5].Enabled -and $detected.Companions[0].MyToolField -eq 'keep') 'Detecting Tactical Vector should append only its disabled preset and preserve extension fields.'
    $select.Invoke($null,[object[]]@('Companion',$null))
    [IO.File]::Delete($tactical)
    $planner.SelectedIndex = 1
    $w.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::Background)
    Assert ((ReadRoute 'BMS').ActivePlanner -eq 'Companion' -and $planner.SelectedValue -eq 'Companion' -and $w.FindName('StatusDetail').Text -match 'Locate app') 'A missing saved planner should keep the previous choice and show how to locate the app.'
    [IO.File]::WriteAllText($tactical,'fixture')
    $type.GetMethod('SetStartupChoice',$flags).Invoke($w, [object[]]@($options[0],$true))
    $planner.SelectedIndex = 1
    $planned = ReadRoute 'BMS'
    Assert ($planned.ActivePlanner -eq 'Tactical' -and $cards[0].ActivePlanner -eq 'Tactical') 'Choosing Tactical Vector did not update the route and card.'
    Assert ($planned.Companions.Count -eq 6 -and $planned.Companions[2].Enabled -and !$planned.Companions[5].Enabled -and $planned.MyExtension -eq 17 -and $planned.Companions[0].MyToolField -eq 'keep') 'Choosing a planner changed startup settings or removed saved fields.'
    $planner.SelectedIndex = 0
    Assert ((ReadRoute 'BMS').ActivePlanner -eq 'Companion' -and !(ReadRoute 'DCS').PSObject.Properties['ActivePlanner']) 'Switching back did not save the planner for Falcon alone.'
    $type.GetMethod('SetStartupChoice',$flags).Invoke($w, [object[]]@($options[1],$true))
    Assert ((ReadRoute 'BMS').Companions[4].Enabled -eq $true) 'Changing EZBoards did not update the matching route entry.'
    Assert ($w.FindName('BmsLights').IsEnabled -and !$w.FindName('DcsLights').IsEnabled) 'Direct pre-flight actions ignore local availability.'
    $type.GetMethod('OpenSetup',$flags).Invoke($w, [object[]]@($cards[3]))
    Assert ($w.FindName('SetupPage').Visibility -eq 'Visible' -and $w.FindName('Preflight').Visibility -eq 'Collapsed') 'Card setup did not open.'
    $type.GetMethod('ReturnToHangar',$flags).Invoke($w, @())
    Assert ($w.FindName('PageTitle').Text -eq 'Where are we flying?' -and $w.FindName('Preflight').Visibility -eq 'Visible') 'Hangar did not restore.'
    $settingsType = $asm.GetType('RampStart.InstalledSetupWindow')
    $argsList = [object[]]::new(3)
    $argsList[0] = $scratch; $argsList[1] = $ids; $argsList[2] = ''
    $settings = $settingsType.GetConstructors($flags)[0].Invoke($argsList)
    $fields = $settingsType.GetField('fields',$flags).GetValue($settings)
    Assert ($null -eq $settingsType.GetField('startLogitech',$flags).GetValue($settings).IsChecked) 'Different Logitech choices should be shown as mixed.'
    $fields['BMS'].Text = $new
    $settingsType.GetField('hardware',$flags).GetValue($settings).Text = 'Test stick and pedals'
    $settingsType.GetMethod('SaveSettings',$flags).Invoke($settings,@())
    $saved = ReadRoute 'BMS'
    Assert ($saved.FalconRoot -eq $new -and $saved.Target -eq (Join-Path $new 'game.exe')) 'Moved simulator paths were not resolved.'
    Assert ((ReadRoute 'DCS').HidHideFlight.Applications[0] -eq $saved.Target -and (ReadRoute 'DCS').Target -eq $custom) 'Visibility or independently selected paths lost.'
    Assert ($saved.MyExtension -eq 17 -and $saved.Companions[1].MyToolField -eq 'keep' -and (ReadRoute 'DCS').HidHideFlight.MyVisibilitySetting -eq 42) 'An edit lost unknown route extensions.'
    Assert ($saved.LogitechExecutable -eq $saved.Target -and !(ReadRoute 'DCS').LogitechExecutable) 'Saving installation paths flattened per-card Logitech startup choices.'
    Assert (!(Test-Path (RoutePath 'WarThunder')) -and !(Test-Path (RoutePath 'MSFS2024'))) 'Global settings created unconfigured cards.'
    $type.GetMethod('RefreshHardware',$flags).Invoke($w,@())
    Assert ($w.FindName('HardwareText').Text -eq 'Test stick and pedals') 'The saved inventory was not restored.'
    'PASS: hangar readiness, independent Falcon planner and startup choices, pre-flight actions, card setup, installed path relocation and hardware summary.'
} finally {
    if ($w) { $w.Close() }
    $app.Shutdown()
    $item = Get-Item -LiteralPath $scratch
    if ($item.Parent.FullName -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and $item.Name -match '^RampStart-hangar-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
    }
}
