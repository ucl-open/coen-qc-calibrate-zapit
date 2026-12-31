# Checks src\Extensions without the rig: the
# camera's settings file (a missing one refused), ZapitRequests (Point, Pattern, MaskingLight and LaserOff as ZapitDaq commands, and
# every refusal: no test subject, over the ceiling, a bad number), and a Point at the laser's off level on ZapitDaq's simulated twin.
# Run by tests\test_extensions.py (pytest), which builds the extension into -Bin with its packages. Exit 0 when every check passes.
param([Parameter(Mandatory = $true)][string]$Bin)
$ErrorActionPreference = 'Stop'
foreach ($dll in 'System.Reactive.Interfaces', 'System.Reactive.Core', 'System.Reactive.Linq', 'System.Reactive.PlatformServices', 'Bonsai.Core', 'Newtonsoft.Json', 'Bonsai.Harp', 'Harp.Behavior', 'CoenRigs.Control', 'CoenRigs.Devices', 'CoenRigs.Zapit', 'Extensions') {
    $null = [Reflection.Assembly]::LoadFrom((Join-Path $Bin "$dll.dll"))
}
$failed = 0
function Check($name, $ok) {
    if ($ok) { "  ok    $name" } else { "  FAIL  $name"; $script:failed++ }
}
function Refused($block) { try { $null = & $block; $false } catch { $true } }
$rx = [System.Reactive.Linq.Observable]
function Method($name, $count) { $rx.GetMethods() | Where-Object { $_.Name -eq $name -and $_.GetParameters().Count -eq $count } | Select-Object -First 1 }
function Items($type, $source) { @((Method 'ToEnumerable' 1).MakeGenericMethod($type).Invoke($null, @($source))) }
function Obs($type, $items) {
    $array = [Array]::CreateInstance($type, @($items).Count)
    for ($i = 0; $i -lt $array.Length; $i++) { $array.SetValue(@($items)[$i], $i) }
    (Method 'ToObservable' 1).MakeGenericMethod($type).Invoke($null, @(, $array))
}
$wiring = [CoenQcCalibrateZapit.ZapitRequests]
$request = [CoenQcCalibrateZapit.ZapitRequest]
$command = [CoenRigs.Control.ControlEvent]

# The camera's settings file: found beside rig.yml, a missing one named.
$rig = Join-Path ([IO.Path]::GetTempPath()) ("zapit-ext-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory (Join-Path $rig 'calibration') -Force
$camera = New-Object CoenQcCalibrateZapit.ZapitCameraSettings
$camera.SerialNumber = '24012345'
Check 'camera: a missing settings file is refused' (Refused { Items ([CoenQcCalibrateZapit.ZapitCameraFile]) ($camera.Process((Obs ([string]) @($rig)))) })
Set-Content (Join-Path $rig 'calibration/Zapit-Calibration.pfs') 'pfs' -Encoding ascii
$file = (Items ([CoenQcCalibrateZapit.ZapitCameraFile]) ($camera.Process((Obs ([string]) @($rig)))))[0]
Check 'camera: the serial number and the settings file beside rig.yml' ($file.SerialNumber -eq '24012345' -and $file.ParameterFile -eq (Join-Path $rig 'calibration\Zapit-Calibration.pfs'))

# ZapitRequests.
function New-Requests([bool]$test = $true, [double]$ceiling = 2, [double]$off = 0) {
    $r = New-Object CoenQcCalibrateZapit.ZapitRequests
    $r.TestSubject = $test; $r.LaserCeilingVolts = $ceiling; $r.LaserOffVolts = $off
    $r.LightLine = [Harp.Behavior.DigitalOutputs]::DO3
    $r
}
function Send($requests, $name, $text) {
    $e = New-Object CoenRigs.Control.ControlEvent
    $e.Kind = [CoenRigs.Control.ControlEventKind]::Command; $e.Name = $name; $e.Arguments = $text
    Items $request ($requests.Process((Obs $command @($e))))
}
$r = New-Requests
$p = Send $r 'Point' '0.5 -0.25 1.5'
Check 'Point: galvo volts and laser volts as a Point command' ($p.Count -eq 1 -and $null -eq $p[0].Refusal -and "$($p[0].Command.Kind) $($p[0].Command.GalvoXVolts) $($p[0].Command.GalvoYVolts) $($p[0].Command.LaserVolts)" -eq 'Point 0.5 -0.25 1.5')
$p = Send $r 'Point' '0 0 0'
Check 'Point: the laser off is allowed without a test subject' ($null -eq (Send (New-Requests $false) 'Point' '0 0 0')[0].Refusal)
Check 'Point: a laser needs the test subject' ((Send (New-Requests $false) 'Point' '0 0 1')[0].Refusal -match 'test subject')
Check 'Point: over the ceiling refused' ((Send $r 'Point' '0 0 2.5')[0].Refusal -match 'ceiling')
Check 'Point: a ceiling of 0 refuses every laser' ((Send (New-Requests $true 0) 'Point' '0 0 0.1')[0].Refusal -match 'ceiling')
Check 'Point: down to the laser''s off level, dark, without a test subject' ($null -eq (Send (New-Requests $false 2 -0.04) 'Point' '0 0 -0.04')[0].Refusal)
Check 'Point: below the laser''s off level refused' ((Send (New-Requests $true 2 -0.04) 'Point' '0 0 -0.05')[0].Refusal -match 'below its off level')
Check 'Point: with the default off level of 0 V a negative laser refused' ((Send $r 'Point' '0 0 -0.01')[0].Refusal -match 'below its off level')
Check 'Point: an off level above 0 V refused' ((Send (New-Requests $true 2 0.1) 'Point' '0 0 0.5')[0].Refusal -match 'off level')
Check 'Point: a galvo beyond 10 V refused' ((Send $r 'Point' '11 0 0')[0].Refusal -match 'galvo')
Check 'Point: a word for a number refused, not thrown' ((Send $r 'Point' '0 zero 0')[0].Refusal -match 'Point takes')
Check 'Point: two numbers refused' ((Send $r 'Point' '0 0')[0].Refusal -match 'Point takes')
$z = Send $r 'LaserOff' ''
Check 'LaserOff: a Zero command' ($z.Count -eq 1 -and $z[0].Command.Kind -eq 'Zero')
Check 'a command that is not the calibration''s is passed over' ((Send $r 'Snapshot' 'x').Count -eq 0)
Check 'LaserCurve, the retired photodiode staircase, is passed over' ((Send $r 'LaserCurve' 'zapit-laser/run1').Count -eq 0)
$h = Send $r 'Point' '0 0 1 50'
Check 'Point with a hold: the point, then every line to zero' ($h.Count -eq 2 -and $h[0].Command.Kind -eq 'Point' -and $h[1].Command.Kind -eq 'Zero')
function SendTwo($requests, $name1, $text1, $name2, $text2) {
    $events = foreach ($pair in @(@($name1, $text1), @($name2, $text2))) {
        $e = New-Object CoenRigs.Control.ControlEvent
        $e.Kind = [CoenRigs.Control.ControlEventKind]::Command; $e.Name = $pair[0]; $e.Arguments = $pair[1]
        $e
    }
    Items $request ($requests.Process((Obs $command $events)))
}
# MaskingLight is a Point with the galvos at 0 V, the laser at the off level and the LED at the volts, and the ZapitTrigger line's time.
$m = Send (New-Requests $false 0 -0.04) 'MaskingLight' '5 50'
Check 'MaskingLight: a Point with galvos at 0, the laser at its off level, the LED at the volts (no test subject, ceiling 0)' ($m.Count -eq 2 -and $null -eq $m[0].Refusal -and "$($m[0].Command.Kind) $($m[0].Command.GalvoXVolts) $($m[0].Command.GalvoYVolts) $($m[0].Command.LaserVolts) $($m[0].Command.LedVolts)" -eq 'Point 0 0 -0.04 5')
$m = Send $r 'MaskingLight' '2.5 50'
Check 'MaskingLight with a hold: the point, then every line to zero' ($m.Count -eq 2 -and $m[0].Command.LedVolts -eq 2.5 -and $m[1].Command.Kind -eq 'Zero')
Check 'MaskingLight: the line is held for the hold, and by nothing else' ("$($m[0].LightLine) $($m[0].LightMs) $($m[1].LightMs)" -eq 'DO3 50 0' -and (Send $r 'Point' '0 0 1')[0].LightMs -eq 0)
$unwired = New-Requests
$unwired.LightLine = [Harp.Behavior.DigitalOutputs]::None
Check 'MaskingLight: refused where rig.yml wires no ZapitTrigger, and Point is not' ((Send $unwired 'MaskingLight' '5 50')[0].Refusal -match 'no ZapitTrigger' -and $null -eq (Send $unwired 'Point' '0 0 1')[0].Refusal)
# The board's writes: low, the line's own width, high; low again at the next command; nothing for a refusal or a Point alone.
$harp = [Bonsai.Harp.HarpMessage]
function Writes($requests) {
    $source = Obs $request @($requests)
    $out = (New-Object CoenQcCalibrateZapit.MaskingLightWrites).Process($source)
    # Never completes, so what it wrote is taken up to a short timer.
    $timer = $rx.GetMethods() | Where-Object { $_.Name -eq 'Timer' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType -eq [TimeSpan] } | Select-Object -First 1
    $until = $rx.GetMethods() | Where-Object { $_.Name -eq 'TakeUntil' -and $_.GetGenericArguments().Count -eq 2 } | Select-Object -First 1
    $taken = $until.MakeGenericMethod($harp, [long]).Invoke($null, @($out, $timer.Invoke($null, @([TimeSpan]::FromMilliseconds(100)))))
    (@(Items $harp $taken) | ForEach-Object { "$($_.Address):$($_.GetPayloadUInt16())" }) -join ' '
}
$do3 = [int][Harp.Behavior.DigitalOutputs]::DO3
$zero = (Send $r 'LaserOff' '')[0]
$point = (Send $r 'Point' '0 0 1')[0]
$refused = (Send $r 'MaskingLight' '5 zero')[0]
Check 'light writes: DO3 low, its width the hold, then high' ((Writes @($m[0])) -eq "35:$do3 59:50 34:$do3")
Check 'light writes: low at the hold''s zero' ((Writes $m) -eq "35:$do3 59:50 34:$do3 35:$do3")
Check 'light writes: again starts the time again, a Point puts it out, once' ((Writes @($m[0], $m[0], $point, $zero)) -eq "35:$do3 59:50 34:$do3 35:$do3 59:50 34:$do3 35:$do3")
Check 'light writes: a refusal leaves it lit' ((Writes @($m[0], $refused)) -eq "35:$do3 59:50 34:$do3")
Check 'light writes: none for a command that lit nothing' ((Writes @($point, $zero)) -eq '')
# The controller's stop on its way: a LaserOff, so the light's line goes low and a hold or a pattern sends nothing more.
foreach ($run in @(@('MaskingLight', '5 200'), @('Point', '0 0 1 200'), @('Pattern', '200;0 0 1;1 0 1'))) {
    $events = foreach ($kind in 'Command', 'Stopping') {
        $e = New-Object CoenRigs.Control.ControlEvent
        $e.Kind = [CoenRigs.Control.ControlEventKind]::$kind; $e.Name = $(if ($kind -eq 'Command') { $run[0] } else { 'stop' }); $e.Arguments = $(if ($kind -eq 'Command') { $run[1] } else { 'a person' })
        $e
    }
    $s = Items $request ($r.Process((Obs $command $events)))
    Check "Stop during $($run[0]): one Zero, last" (@($s | Where-Object { "$($_.Command.Kind)" -eq 'Zero' }).Count -eq 1 -and "$($s[-1].Command.Kind)" -eq 'Zero')
    if ($run[0] -eq 'MaskingLight') { Check 'light writes: low at Stop' ((Writes $s) -eq "35:$do3 59:200 34:$do3 35:$do3") }
}
$mid = SendTwo $r 'MaskingLight' '5 50' 'MaskingLight' '5 zero'
Check 'MaskingLight with a hold then a refused one: reported, and the hold still ends at zero' (@($mid | Where-Object { $_.Refusal -match 'MaskingLight takes' }).Count -eq 1 -and @($mid | Where-Object { $null -ne $_.Command }).Count -eq 2)
$mid = SendTwo $r 'MaskingLight' '5 50' 'Point' '0.5 0 0'
Check 'MaskingLight then a valid Point: the Point takes over, no zero' ($mid[-1].Command.GalvoXVolts -eq 0.5 -and $mid[-1].Command.LedVolts -eq 0 -and @($mid | Where-Object { "$($_.Command.Kind)" -eq 'Zero' }).Count -eq 0)
foreach ($bad in @(@('', 'takes'), @('5', 'takes'), @('1 2 3', 'takes'), @('five 50', 'takes'), @('0 50', 'LED'), @('-1 50', 'LED'), @('5.01 50', 'LED'), @('5 0', 'hold'), @('5 -1', 'hold'), @('5 60001', 'hold'))) {
    Check "MaskingLight: '$($bad[0])' refused ($($bad[1]))" ((Send $r 'MaskingLight' $bad[0])[0].Refusal -match $bad[1])
}
Check 'MaskingLight: an off level above 0 V refused' ((Send (New-Requests $true 2 0.1) 'MaskingLight' '5 50')[0].Refusal -match 'off level')
$pat = Send $r 'Pattern' '20;-1 -1 0;1 -1 0;1 1 1'
Check 'Pattern: each point in turn, then zero' ($pat.Count -eq 4 -and (($pat | ForEach-Object { "$($_.Command.Kind)" }) -join ' ') -eq 'Point Point Point Zero' -and $pat[2].Command.LaserVolts -eq 1)
# A dwell far under 1 ms puts every old-style timer at 0 ms, so only running the steps in sequence keeps them in order.
$many = '0.001;' + ((0..199 | ForEach-Object { "$($_ * 0.01) 0 0" }) -join ';')
$inOrder = 0
foreach ($k in 1..20) {
    $pat = Send $r 'Pattern' $many
    $kinds = @($pat | ForEach-Object { "$($_.Command.Kind)" })
    $xs = @($pat | Select-Object -First 200 | ForEach-Object { [math]::Round($_.Command.GalvoXVolts / 0.01) })
    if ($pat.Count -eq 201 -and $kinds[200] -eq 'Zero' -and @($kinds | Where-Object { $_ -eq 'Zero' }).Count -eq 1 -and ($xs -join ',') -eq ((0..199) -join ',')) { $inOrder++ }
}
Check 'Pattern: 200 points at a dwell under 1 ms, 20 times, always in turn and then one zero' ($inOrder -eq 20)
# A command arriving while a Pattern or a held Point runs: a refused one is reported and the run still ends at zero; a valid one takes over.
$mid = SendTwo $r 'Pattern' '20;-1 -1 1;1 -1 1;1 1 1' 'Point' '0 0 2.5'
$sent = @($mid | Where-Object { $null -ne $_.Command })
Check 'Pattern then a refused Point: reported, and the pattern runs on to its zero' (@($mid | Where-Object { $_.Refusal -match 'ceiling' }).Count -eq 1 -and $sent.Count -eq 4 -and "$($sent[3].Command.Kind)" -eq 'Zero')
$mid = SendTwo $r 'Point' '0 0 1 50' 'Point' '0 zero 0'
$sent = @($mid | Where-Object { $null -ne $_.Command })
Check 'Point with a hold then a refused Point: reported, and the hold still ends at zero' (@($mid | Where-Object { $_.Refusal -match 'Point takes' }).Count -eq 1 -and $sent.Count -eq 2 -and "$($sent[1].Command.Kind)" -eq 'Zero')
$mid = SendTwo $r 'Pattern' '20;-1 -1 1;1 -1 1;1 1 1' 'Point' '0.5 0 0'
Check 'Pattern then a valid Point: the Point takes over, the rest of the pattern dropped' ($mid.Count -ge 1 -and $mid[-1].Command.GalvoXVolts -eq 0.5 -and @($mid | Where-Object { "$($_.Command.Kind)" -eq 'Zero' }).Count -eq 0)
Check 'Pattern: a point over the ceiling refuses the whole pattern' ((Send $r 'Pattern' '20;0 0 0;0 0 3').Count -eq 1 -and (Send $r 'Pattern' '20;0 0 0;0 0 3')[0].Refusal -match 'point 2')
Check 'Pattern: no dwell refused' ((Send $r 'Pattern' '0 0 0')[0].Refusal -match 'Pattern takes')

# ZapitDaq's simulated twin, with rig.yml's limits as main.bonsai maps them; the defaults (0) refuse any laser volts.
$daq = New-Object CoenRigs.Zapit.ZapitDaq
$daq.Simulated = $true; $daq.SampleRate = 100000
$daq.CeilingMw = 20; $daq.LaserMaxVolts = 5
# The laser curve's -1 V start: the launch's LaserOffVolts reaches ZapitRequests and ZapitDaq alike, so -1 V is held, not thrown.
$daq.LaserOffVolts = -1
$sent = Send (New-Requests $true 2 -1) 'Point' '0 0 -1'
$events = Items ([CoenRigs.Zapit.ZapitDaqEvent]) ($daq.Process((Obs ([CoenRigs.Zapit.ZapitDaqCommand]) @($sent[0].Command))))
Check 'simulated twin: a Point at the -1 V off level is held' ($null -eq $sent[0].Refusal -and $events.Count -ge 1)
Remove-Item $rig -Recurse -Force
if ($failed) { "$failed failed"; exit 1 }
"all passed"
