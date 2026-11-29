# Backlog

History is in `git log`.

## Open

- First run on BLUE-OPTO-2 from a scratch copy (needs app-rig-control's `zapit-native` side, or a hand launch with the wiring as properties): Ready (board time, camera first frame), `Point` and `Pattern` on the scope, Zapit Laser Curve's steps with a power meter (each `Point 0 0 <volts> 30000` held, off after 30 s by the workflow's own hold), `Snapshot` of a ruler, Stop with every line at 0 V.
- Camera-Zapit in the live view: StreamDevices streams it only when it knows the device (a rig.yml camera entry, or a temporary Zapit instance in lib's LiveViewPlan as the balance camera has); lib-open-rigs' call.
- Take out `LaserCurve`, `SaveLaserCurve`, `LaserCurveFiles` and `SamplesPerLevel` (the photodiode staircase): app-rig-control no longer sends it and refuses it from any window (29 Nov 2026). Left in for now so this change needed no workflow edit.
- Reword the `LaserCeilingVolts` property's description in `main.bonsai` ("the rig's ceilingMw as volts"): for the laser curve's launch it is the top of `laserMinMaxControlVolts` (app-rig-control, 29 Nov 2026).

## Decided

- All commands are text; volts are lib_zapit's or app-rig-control's, sent by app-rig-control (Bonsai measures, app-rig-control computes).
- One workflow for both calibrations: everything is a command, so the laser curve and the optics set-up share the camera and the DAQ.
- The laser curve is typed off a power meter, not read by a photodiode (Pip, 29 Nov 2026: "presenting voltage steps and asking user to enter the mW"): app-rig-control holds each step with `Point`, times it and turns it off; no new command was needed. Its cap is the power typed (`ceilingMw` reached ends the staircase), so the laser curve's launch passes `LaserCeilingVolts` as the top of `laserMinMaxControlVolts` and app-rig-control holds a window's own `Point` and `Pattern` to the sessions' ceiling.