# Checks src\Extensions without the rig: the
# camera's settings file (a missing one refused), ZapitRequests (Point, Pattern, LaserOff and LaserCurve as ZapitDaq commands, and
# every refusal: no test subject, over the ceiling, a bad number, a bad run), and the laser curve's raw file (one row per sample,
# written whole, a ragged read refused).
# Run by tests\test_extensions.py (pytest), which builds the extension into -Bin with its packages. Exit 0 when every check passes.
param([Parameter(Mandatory = $true)][string]$Bin)
$ErrorActionPreference = 'Stop'
foreach ($dll in 'System.Reactive.Interfaces', 'System.Reactive.Core', 'System.Reactive.Linq', 'System.Reactive.PlatformServices', 'Bonsai.Core', 'Newtonsoft.Json', 'CoenRigs.Control', 'CoenRigs.Zapit', 'Extensions') {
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
$null = New-Item -ItemType Directory (Join-Path $rig 'calibration/runs/zapit-laser/run1') -Force
$camera = New-Object CoenQcCalibrateZapit.ZapitCameraSettings
$camera.SerialNumber = '24012345'
Check 'camera: a missing settings file is refused' (Refused { Items ([CoenQcCalibrateZapit.ZapitCameraFile]) ($camera.Process((Obs ([string]) @($rig)))) })
Set-Content (Join-Path $rig 'calibration/Zapit-Calibration.pfs') 'pfs' -Encoding ascii
$file = (Items ([CoenQcCalibrateZapit.ZapitCameraFile]) ($camera.Process((Obs ([string]) @($rig)))))[0]
Check 'camera: the serial number and the settings file beside rig.yml' ($file.SerialNumber -eq '24012345' -and $file.ParameterFile -eq (Join-Path $rig 'calibration\Zapit-Calibration.pfs'))

# ZapitRequests.
function New-Requests([bool]$test = $true, [double]$ceiling = 2, [double]$off = 0) {
    $r = New-Object CoenQcCalibrateZapit.ZapitRequests
    $r.RunsFolder = Join-Path $rig 'calibration\runs'; $r.TestSubject = $test; $r.LaserCeilingVolts = $ceiling; $r.LaserOffVolts = $off; $r.SamplesPerLevel = 5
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
$h = Send $r 'Point' '0 0 1 50'
Check 'Point with a hold: the point, then every line to zero' ($h.Count -eq 2 -and $h[0].Command.Kind -eq 'Point' -and $h[1].Command.Kind -eq 'Zero')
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
function SendTwo($requests, $name1, $text1, $name2, $text2) {
    $events = foreach ($pair in @(@($name1, $text1), @($name2, $text2))) {
        $e = New-Object CoenRigs.Control.ControlEvent
        $e.Kind = [CoenRigs.Control.ControlEventKind]::Command; $e.Name = $pair[0]; $e.Arguments = $pair[1]
        $e
    }
    Items $request ($requests.Process((Obs $command $events)))
}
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

# LaserCurve: the volts file in the run, refusals, then the raw file.
$run = Join-Path $rig 'calibration\runs\zapit-laser\run1'
Check 'LaserCurve: no volts file refused' ((Send $r 'LaserCurve' 'zapit-laser/run1')[0].Refusal -match 'staircase_volts')
Set-Content (Join-Path $run 'staircase_volts.csv') "volts`n0`n1`n2`n3`n4" -Encoding ascii
$c = Send $r 'LaserCurve' 'zapit-laser/run1 0.1 -0.2'
Check 'LaserCurve: a Staircase of the file''s volts parked at the galvos' ($c.Count -eq 1 -and $c[0].Command.Kind -eq 'Staircase' -and $c[0].Command.LaserLevelsVolts.Count -eq 5 -and $c[0].Command.SamplesPerLevel -eq 5 -and $c[0].Command.GalvoXVolts -eq 0.1 -and $c[0].Command.GalvoYVolts -eq -0.2 -and $c[0].Folder -eq $run)
Check 'LaserCurve: the ceiling does not apply to the staircase' ($null -eq (Send (New-Requests $true 0.5) 'LaserCurve' 'zapit-laser/run1')[0].Refusal)
Check 'LaserCurve: refused, not run, when the laser is disabled (ceiling 0 V)' ((Send (New-Requests $true 0) 'LaserCurve' 'zapit-laser/run1')[0].Refusal -match 'laser is disabled')
Check 'LaserCurve: only with the test subject' ((Send (New-Requests $false) 'LaserCurve' 'zapit-laser/run1')[0].Refusal -match 'test subject')
Check 'LaserCurve: a run outside the runs folder refused' ((Send $r 'LaserCurve' '..\other')[0].Refusal -match 'not a folder')
Set-Content (Join-Path $run 'staircase_volts.csv') "volts`n0`n1`n11`n3" -Encoding ascii
Check 'LaserCurve: a volts value beyond 10 refused' ((Send $r 'LaserCurve' 'zapit-laser/run1')[0].Refusal -match '10 V')
Set-Content (Join-Path $run 'staircase_volts.csv') "volts`n0`n1`n2`n3" -Encoding ascii

# The raw file.
$read = New-Object CoenRigs.Zapit.ZapitDaqEvent
$read.Kind = [CoenRigs.Zapit.ZapitDaqEventKind]::StaircaseRead
$read.AnalogIn = [double[]](0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.0)
$said = [CoenQcCalibrateZapit.SaveLaserCurve]::Save($read, $run)
$lines = [IO.File]::ReadAllLines((Join-Path $run 'Zapit-LaserCurve.csv'))
Check 'raw file: a header and one row per step sample, the dark one dropped' ($said -eq '4 steps x 2 samples' -and $lines.Count -eq 9 -and $lines[0] -eq 'step,volts,reading' -and $lines[1] -eq '0,0,0' -and $lines[8] -eq '3,3,0.7')
Check 'raw file: no part file left behind' (-not (Test-Path (Join-Path $run 'Zapit-LaserCurve.csv.part')))
$read.AnalogIn = [double[]](0.0, 0.1, 0.2)
Check 'raw file: samples that do not divide into the steps refused, the file kept' ((Refused { [CoenQcCalibrateZapit.SaveLaserCurve]::Save($read, $run) }) -and (Test-Path (Join-Path $run 'Zapit-LaserCurve.csv')))

# The chain on ZapitDaq's simulated twin: the staircase command in, the photodiode's samples out, filed in the run's folder.
Set-Content (Join-Path $run 'staircase_volts.csv') "volts`n0`n1`n2`n3`n4" -Encoding ascii
Remove-Item (Join-Path $run 'Zapit-LaserCurve.csv')
$daq = New-Object CoenRigs.Zapit.ZapitDaq
$daq.Simulated = $true; $daq.SampleRate = 100000
$daq.CeilingMw = 20; $daq.LaserMaxVolts = 5   # rig.yml's, as main.bonsai maps them; the defaults (0) refuse any laser volts
$sent = Send $r 'LaserCurve' 'zapit-laser/run1'
$commands = Obs ([CoenRigs.Zapit.ZapitDaqCommand]) @($sent[0].Command)
$events = Items ([CoenRigs.Zapit.ZapitDaqEvent]) ($daq.Process($commands))
$staircase = @($events | Where-Object { $_.Kind -eq 'StaircaseRead' })
Check 'simulated twin: one StaircaseRead, a sample for each AO sample and the dark one at the end' ($staircase.Count -eq 1 -and $staircase[0].AnalogIn.Count -eq 26)
$said = [CoenQcCalibrateZapit.SaveLaserCurve]::Save($staircase[0], $run)
Check 'simulated twin: its readings filed, 5 steps x 5 samples' ($said -eq '5 steps x 5 samples' -and ([IO.File]::ReadAllLines((Join-Path $run 'Zapit-LaserCurve.csv'))).Count -eq 26)
# The laser curve's -1 V start: the launch's LaserOffVolts reaches ZapitRequests and ZapitDaq alike, so -1 V is held, not thrown.
$daq.LaserOffVolts = -1
$sent = Send (New-Requests $true 2 -1) 'Point' '0 0 -1'
$events = Items ([CoenRigs.Zapit.ZapitDaqEvent]) ($daq.Process((Obs ([CoenRigs.Zapit.ZapitDaqCommand]) @($sent[0].Command))))
Check 'simulated twin: a Point at the -1 V off level is held' ($null -eq $sent[0].Refusal -and $events.Count -ge 1)
Remove-Item $rig -Recurse -Force
if ($failed) { "$failed failed"; exit 1 }
"all passed"
