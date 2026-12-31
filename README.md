# coen-qc-calibrate-zapit

Calibrates the stable parts of Zapit on a Coen Lab dome with optogenetics (BLUE-OPTO-1 and BLUE-OPTO-2): the laser power curve (a power meter read by a person at each control-volts step, monthly) and the camera and optics set-up (the camera's ROI, `micronsPerPixel`, the scanner invert flags, the `.pfs` exposures), checked when the optics change. The scanner calibration is not here: it runs at the start of every session, inside the session workflow.

Run it from app-rig-control's Calibrations page. It is a lib-coen-rigs project under `ExperimentControl`, which the page launches, watches and stops. It is not in the Setup page's Workflow list.

**Run on BLUE-OPTO-2**, the laser curve (29 Nov to 3 Dec 2026) and the camera and optics set-up, with its NI DAQ, Basler and a power meter. Every check that needs no hardware also passes off the rig (ZapitDaq's simulated twin included).

**Packages.** `.bonsai\Bonsai.config` pins lib-coen-rigs' Bonsai packages and `pyproject.toml` pins lib-coen-rigs itself. The lab's update-workflows moves them; never bump them here by hand.

## Bonsai Measures, app-rig-control Computes

This workflow drives the NI DAQ and the camera and writes raw data, nothing more. Every volts value is coen_rigs.zapit's or app-rig-control's (each laser curve step's volts, the aim and zap volts from the fit and the laser curve), computed by app-rig-control and sent as text; the laser curve's fit and its records are app-rig-control's Python. The C# in `src\Extensions` reads, checks and files: no maths (Pip, 7 Nov 2026).

## What It Takes

- **A rig with a `zapit` block**, read from the rig's rig.yml (the lab rig model, `RigConfigs`) at Start, so nothing about the wiring is a launch property: the NI `device`, the AO lines (`galvoXChannel`, `galvoYChannel`, `laserChannel`, `ledChannel`), the optional `laserEnableChannel` (the laser's digital enable line; empty drives no enable line), the photodiode's AI line `photodiodeChannel` (ZapitDaq's photodiode channel, which nothing here reads), `sampleRate`, `camera: Camera-Zapit` and `calibrationPfsPath`. The camera's `serialNumber` is its own rig.yml camera entry's, `camera: zapit:` with `discriminatorType: PylonCamera`; without that entry, or with another kind there, the workflow stops at Start. Each channel is joined to the device (`Dev1/ao0`) by the rig model. The laser's off level here is the launch property `LaserOffVolts`, not rig.yml's, which every Zero writes instead of 0 V. The only wiring launch property is `Simulated`, which runs ZapitDaq's twin on a desk.
- **The calibration `.pfs`** (`calibration\Zapit-Calibration.pfs` beside rig.yml by default: fixed exposure, free running), made with the camera set-up. A missing file stops the workflow at Start naming it.
- **The Behavior board** (`BehaviorBoard-Main`) and its clock (`ClockFromBoard`, `SetClock` false), as every lab calibration has them (the lab's lint requires a clock). Its pulsed lines are put in pulse mode (`PulseOutputs`), and its `ZapitTrigger` line lights the masking light. A calibration has no experiment folder (`NoExperimentFolder`).
- **The laser safety launch properties**: `TestSubject` (true only for the lab's `test` mouse) and `LaserCeilingVolts` (the most laser control volts a `Point` or `Pattern` may use, set by app-rig-control). Without `TestSubject` no laser above 0 V is fired; with a ceiling of 0 every laser is refused. `LaserOffVolts` (default 0, 0 or below) is the laser's off level in this run, for ZapitDaq (every zero writes it) and the lowest laser volts a `Point` or `Pattern` may use: app-rig-control passes -1 V for the laser curve, below rig.yml's off level (-0.04 V on BLUE-OPTO-2), so the curve starts dark; sessions keep rig.yml's. ZapitDaq stops the workflow on laser volts below its off level, so this workflow refuses them first. Below 0 V the laser is dark, so it needs no `TestSubject`. ZapitDaq also takes rig.yml's `zapit.ceilingMw` (`CeilingMw`): at 0 (laser disabled) it stops the workflow on any laser volts above 0 V. App-rig-control launches the laser curve with `TestSubject`, `LaserCeilingVolts` and `LaserOffVolts` only. For the laser curve (the test mouse) `LaserCeilingVolts` is the top of rig.yml's `laserMinMaxControlVolts` (ZapitDaq's own `LaserMaxVolts` limit), not `ceilingMw`'s volts: the steps end by the power the person types, which only app-rig-control knows, and app-rig-control refuses any `Point` or `Pattern` a window sends in this run above the sessions' ceiling (`ceilingMw` through the laser curve).

## Commands

All are sent as text to the experiment controller. A refused command is reported as the `refused` metric with its reason and never stops the run; a DAQ error does (ZapitDaq zeroes every line first). A newer command replaces one still running. The controller's stop is a `LaserOff` first (the workflow declares a 0.5 s stop delay), so the light, the laser and any pattern are off before it ends.

| Command | Text | Does |
| --- | --- | --- |
| `Point` | `x y laser [holdMs]` (volts) | Holds the beam at galvo X, Y volts with the laser's control volts. Point mode and Zap Site are both this, at the aiming and the stimulus volts. With `holdMs` every line goes to 0 V after it. |
| `Pattern` | `dwellMs;x y laser;x y laser;...` | Walks the beam through the points (a check pattern for the invert flags and the scale), each for the dwell, then every line to 0 V. |
| `MaskingLight` | `volts holdMs` | Lights the masking light as a trial does, to measure its power with a meter: the Behavior board's `ZapitTrigger` line high (what lights it on BLUE-OPTO-2, seen on its Zapit camera, 30 Dec 2026) and the DAQ's `ledChannel` at the volts (above 0, at most 5 V), the galvos at 0 V and the laser at `LaserOffVolts`, so dark and with no `TestSubject`. Out after `holdMs` (1 to 60000), which the board times itself, so it goes out even if Bonsai dies; `LaserOff`, `Point`, `Pattern` or the run's Stop ends it sooner. Refused where rig.yml wires no `ZapitTrigger`. |
| `LaserOff` | | Every line to 0 V. |
| `Snapshot` | `zapit-optics\<run>\<still>` | Saves the camera's latest frame, lossless, as `calibration\runs\<text>.png` beside rig.yml, for the `micronsPerPixel` check. |

Metrics: `daq` (the last ZapitDaq event), `refused`.

## A Laser Curve Run

A person and a power meter, step by step (Pip, 29 Nov 2026: "presenting voltage steps and asking user to enter the mW"). The workflow only holds each step; the steps, their timing, the laser's off and the fit are app-rig-control's (`laser_steps.py`, `calibrations.write_laser_curve`).

1. The page launches the workflow with `TestSubject` true, `LaserCeilingVolts` and `LaserOffVolts`, waits for Ready, and the person puts the power meter's head where the beam lands with the galvos at 0 V and presses Start Calibration (Go).
2. App-rig-control's agent holds one control-volts step at a time, rising from `laserMinMaxControlVolts`' low end (the laser's off level, so the curve starts at its true zero) by about a twelfth of `ceilingMw`'s volts on rig.yml's linear range (the first two steps half that, a step predicted to pass `ceilingMw` by more than 5% shortened), until a power typed reaches `ceilingMw` (that step is the last; nothing above it is lit) or the top of `laserMinMaxControlVolts`; ended in fewer than 6 steps, steps are added between them. Each is `Point 0 0 <volts> 30000`: the galvos at 0 V, the laser at the step's volts, every line to 0 V after 30 s by this workflow's own hold. The agent also sends `LaserOff` after 30 s with no power typed, after the last step and on Laser Off; on Stop or a dead workflow it sends nothing more, and ZapitDaq's teardown and the agent's backstop zero the lines.
3. The person types the meter's mW at each step (Back and Light Again to redo one). The agent writes the pairs so far to `calibration\runs\zapit-laser\<run>\Zapit-LaserSteps.csv` (`step,volts,mw`) as each is typed.
4. Save Curve checks the curve as the sessions read it, ends the run, and app-rig-control writes `calibration\Zapit-LaserCurve.json` (coen_rigs.zapit's LaserFit with `sensorUnit: mW`, the pairs, `calibratedAt`, `calibratedBy`, `machineName`), the one it replaces kept in `calibration\_backups`. Sessions read it as absolute mW.

## A Camera And Optics Set-Up

The camera streams live as `Camera-Zapit` (the workflow publishes `Camera-Zapit.Data`; the live view streams it from rig.yml's camera entry `camera: zapit:`, as any camera). A person checks the invert flags and the scale by aiming (`Point`, with the laser at a low volts, test subject only) and by `Pattern`, and `Snapshot`s a ruler or a known grid for the `micronsPerPixel` check. The settings, the `.pfs` files and the flags are then changed by hand in rig.yml and the camera set-up; nothing here writes them.

## Setup

`scripts\deploy.ps1` (or `.bonsai\Setup.ps1`) installs Bonsai and the packages: it syncs the `.venv` from `uv.lock` (uv must be on PATH), then runs the lab's one Bonsai setup from the coen-rigs it pins, which also removes package folders `Bonsai.config` no longer names. `Bonsai.Pylon` needs Basler's pylon 7.1 runtime on the rig, and `CoenRigs.Zapit` the NI-DAQmx runtime, only when a real task or camera runs.

Check a change without launching Bonsai: `uv run pytest` (`tests\test_workflow.py`, the lab's `workflow_lint` rules and this workflow's own; `tests\test_extensions.py`, `src\Extensions` built under C# 5 and a Point run through ZapitDaq's twin) and `scripts\check-workflow.ps1` (lib-coen-rigs' check-workflow, from the coen-rigs this repo pins; run `.bonsai\Setup.ps1` first).
