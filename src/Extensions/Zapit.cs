using Bonsai;
using Bonsai.Harp;
using CoenRigs.Control;
using CoenRigs.Devices;
using CoenRigs.Zapit;
using Harp.Behavior;
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reactive.Linq;

// The Zapit calibration's plumbing (Bonsai measures, app-rig-control computes): the camera's settings file and the commands a person or app-rig-control sends as ZapitDaq commands.
// No maths here: every volts value is coen_rigs.zapit's, computed by app-rig-control and sent as text. This code only
// reads it and refuses what is out of range or not allowed. Compiled by Bonsai under C# 5.
namespace CoenQcCalibrateZapit
{
    /// <summary>PylonCapture's SerialNumber and ParameterFile.</summary>
    public class ZapitCameraFile
    {
        public string SerialNumber { get; set; }
        public string ParameterFile { get; set; }
    }

    /// <summary>
    /// The calibration camera's settings (.pfs: fixed exposure, free running), found beside rig.yml from rig.yml's
    /// zapit.calibrationPfsPath. A missing file stops the workflow naming it: the camera set-up is what makes it.
    /// </summary>
    [Combinator]
    [WorkflowElementCategory(ElementCategory.Transform)]
    [Description("Takes rig.yml's folder and gives the Basler camera's serial number and calibration settings file.")]
    public class ZapitCameraSettings
    {
        public ZapitCameraSettings()
        {
            CalibrationPfs = "calibration/Zapit-Calibration.pfs";
        }

        [Description("The Basler camera's serial number; blank opens the first Basler camera.")]
        public string SerialNumber { get; set; }

        [Description("The calibration settings file, relative to rig.yml's folder (zapit.calibrationPfsPath).")]
        public string CalibrationPfs { get; set; }

        public IObservable<ZapitCameraFile> Process(IObservable<string> source)
        {
            return source.Select(delegate (string folder)
            {
                var file = System.IO.Path.GetFullPath(System.IO.Path.Combine(folder, (CalibrationPfs ?? "").Replace('/', '\\')));
                if (!File.Exists(file))
                    throw new FileNotFoundException("The Zapit camera's calibration settings file is missing, so the camera is not opened: " + file + ". Make it with the camera set-up (Pylon Viewer: fixed exposure, free running) and save it there.");
                return new ZapitCameraFile { SerialNumber = SerialNumber ?? "", ParameterFile = file };
            });
        }
    }

    /// <summary>A command made ready for ZapitDaq, or why it was refused.</summary>
    public class ZapitRequest
    {
        public ZapitDaqCommand Command { get; set; }
        /// <summary>Why nothing was done; null when Command is to be sent.</summary>
        public string Refusal { get; set; }
        /// <summary>How long this command holds the masking light's Behavior line high, in ms; 0 leaves it low.</summary>
        public int LightMs { get; set; }
        /// <summary>The Behavior line LightMs is for: rig.yml's ZapitTrigger.</summary>
        public DigitalOutputs LightLine { get; set; }
    }

    /// <summary>
    /// The calibration commands as ZapitDaq commands. A newer command replaces one still running (a pattern), and a refusal
    /// is a request with a reason, not an error: a mistyped command must not end the run.
    ///   Point x y laser [holdMs]       galvo X and Y volts and the laser's control volts, held (point mode, zap site);
    ///                                  holdMs above 0 ends it with laser and LED at 0 V after that long
    ///   Pattern dwellMs;x y laser;...  each point in turn for dwellMs, then every line to 0 V (check pattern)
    ///   MaskingLight volts holdMs      the masking light as a trial lights it, for holdMs (1 to MaxDwellMs): the ZapitTrigger
    ///                                  line high (MaskingLightWrites; seen to light it on BLUE-OPTO-2, 30 Dec 2026) and the DAQ's LED line
    ///                                  at volts (above 0, at most MaxLedVolts), galvos at 0 V and the laser at its off level (dark, so
    ///                                  no test subject). Refused where rig.yml wires no ZapitTrigger (LightLine None)
    ///   LaserOff                       every line to 0 V
    /// A laser above 0 V needs TestSubject, and a Point or Pattern laser must be at least LaserOffVolts (the laser's off
    /// level, 0 or below: below it ZapitDaq would stop the workflow; below 0 V is dark, so needs no test subject) and at most
    /// LaserCeilingVolts (given by app-rig-control at launch; 0 refuses every laser).
    /// </summary>
    [Combinator]
    [WorkflowElementCategory(ElementCategory.Transform)]
    [Description("Turns the Point, Pattern, MaskingLight and LaserOff commands into ZapitDaq commands.")]
    public class ZapitRequests
    {
        const double MaxVolts = 10;
        const int MaxPatternPoints = 200;
        const double MaxDwellMs = 60000;
        const double MaxLedVolts = 5;

        [Description("Whether the subject is the lab's test mouse: without it no laser above 0 V is fired.")]
        public bool TestSubject { get; set; }

        [Description("The Behavior board line that lights the masking light, rig.yml's ZapitTrigger (ZapitTriggerLine); None refuses MaskingLight.")]
        public DigitalOutputs LightLine { get; set; }

        [Description("The most laser control volts a Point or Pattern may use, given by app-rig-control at launch (0 refuses every laser).")]
        public double LaserCeilingVolts { get; set; }

        [Description("The laser's off level, the lowest laser control volts a Point or Pattern may use (0 or below): ZapitDaq's off level, given by app-rig-control at launch.")]
        public double LaserOffVolts { get; set; }

        public IObservable<ZapitRequest> Process(IObservable<ControlEvent> source)
        {
            // A refusal is reported beside what runs, not through the Switch, so it never cuts a Pattern or a hold short of its zero.
            // The controller's stop on its way (Stopping, sent as main.bonsai declares a stop delay) is a LaserOff: nothing else would
            // put the masking light's board line low before its time is up.
            return source.Where(e => e.Kind == ControlEventKind.Command || e.Kind == ControlEventKind.Stopping)
                .Select(e => e.Kind == ControlEventKind.Stopping ? Observable.Return(Zero()) : Handle(e.Name ?? "", (e.Arguments ?? "").Trim()))
                .Where(r => r != null)
                .Publish(rs => Observable.Merge(rs.OfType<Refused>().Select(r => r.Request), rs.Where(r => !(r is Refused)).Switch()));
        }

        sealed class Refused : IObservable<ZapitRequest>
        {
            public ZapitRequest Request;
            public IDisposable Subscribe(IObserver<ZapitRequest> observer) { return Observable.Return(Request).Subscribe(observer); }
        }

        IObservable<ZapitRequest> Handle(string name, string arguments)
        {
            switch (name)
            {
                case "LaserOff": return Observable.Return(Zero());
                case "Point": return Point(arguments);
                case "Pattern": return Pattern(arguments);
                case "MaskingLight": return MaskingLight(arguments);
                default: return null;
            }
        }

        static ZapitRequest Zero()
        {
            return new ZapitRequest { Command = new ZapitDaqCommand { Kind = ZapitDaqCommandKind.Zero } };
        }

        static IObservable<ZapitRequest> Refuse(string why)
        {
            return new Refused { Request = new ZapitRequest { Refusal = why } };
        }

        static double[] Numbers(string text)
        {
            var parts = text.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
            var numbers = new double[parts.Length];
            for (var i = 0; i < parts.Length; i++)
                if (!double.TryParse(parts[i], NumberStyles.Float, CultureInfo.InvariantCulture, out numbers[i]) || double.IsNaN(numbers[i]) || double.IsInfinity(numbers[i]))
                    return null;
            return numbers;
        }

        string Check(double x, double y, double laser)
        {
            if (Math.Abs(x) > MaxVolts || Math.Abs(y) > MaxVolts)
                return "a galvo's volts are beyond " + MaxVolts.ToString(CultureInfo.InvariantCulture) + " V";
            if (LaserOffVolts > 0 || LaserOffVolts < -MaxVolts)
                return "the laser's off level (LaserOffVolts " + LaserOffVolts.ToString(CultureInfo.InvariantCulture) + " V) is not between -" + MaxVolts.ToString(CultureInfo.InvariantCulture) + " and 0 V";
            if (laser < LaserOffVolts)
                return "the laser's " + laser.ToString(CultureInfo.InvariantCulture) + " V is below its off level's " + LaserOffVolts.ToString(CultureInfo.InvariantCulture) + " V";
            if (laser > MaxVolts)
                return "the laser's volts are above " + MaxVolts.ToString(CultureInfo.InvariantCulture) + " V";
            if (laser > 0 && !TestSubject)
                return "the laser is fired only with the test subject";
            if (laser > LaserCeilingVolts)
                return "the laser's " + laser.ToString(CultureInfo.InvariantCulture) + " V is above the ceiling's " + LaserCeilingVolts.ToString(CultureInfo.InvariantCulture) + " V";
            return null;
        }

        static ZapitRequest At(double x, double y, double laser)
        {
            return new ZapitRequest { Command = new ZapitDaqCommand { Kind = ZapitDaqCommandKind.Point, GalvoXVolts = x, GalvoYVolts = y, LaserVolts = laser } };
        }

        IObservable<ZapitRequest> Point(string text)
        {
            var n = Numbers(text);
            if (n == null || (n.Length != 3 && n.Length != 4))
                return Refuse("Point takes galvo X volts, galvo Y volts, the laser's volts and optionally a hold in ms, not '" + text + "'");
            var why = Check(n[0], n[1], n[2]);
            if (why != null) return Refuse("Point: " + why);
            return Held("Point", At(n[0], n[1], n[2]), n.Length == 4 ? n[3] : 0);
        }

        // The point, then (holdMs above 0) every line to 0 V after that long.
        static IObservable<ZapitRequest> Held(string command, ZapitRequest point, double hold)
        {
            if (hold < 0 || hold > MaxDwellMs) return Refuse(command + ": the hold is not between 0 and " + MaxDwellMs.ToString(CultureInfo.InvariantCulture) + " ms");
            var start = Observable.Return(point);
            return hold > 0 ? start.Concat(Observable.Timer(TimeSpan.FromMilliseconds(hold)).Select(_ => Zero())) : start;
        }

        IObservable<ZapitRequest> MaskingLight(string text)
        {
            var n = Numbers(text);
            if (n == null || n.Length != 2)
                return Refuse("MaskingLight takes the LED's volts and a hold in ms, not '" + text + "'");
            if (LightLine == DigitalOutputs.None)
                return Refuse("MaskingLight: rig.yml's wiring has no ZapitTrigger, the line that lights it");
            if (!(n[0] > 0) || n[0] > MaxLedVolts)
                return Refuse("MaskingLight: the LED's volts are not above 0 and at most " + MaxLedVolts.ToString(CultureInfo.InvariantCulture) + " V");
            // Always timed, so the board can put the light out itself.
            if (n[1] < 1 || n[1] > MaxDwellMs)
                return Refuse("MaskingLight: the hold is not between 1 and " + MaxDwellMs.ToString(CultureInfo.InvariantCulture) + " ms");
            // Dark: galvos at 0 V and the laser at its off level, which Check also holds to a level ZapitDaq takes.
            var why = Check(0, 0, LaserOffVolts);
            if (why != null) return Refuse("MaskingLight: " + why);
            var point = At(0, 0, LaserOffVolts);
            point.Command.LedVolts = n[0];
            point.LightLine = LightLine;
            point.LightMs = (int)Math.Round(n[1]);
            return Held("MaskingLight", point, n[1]);
        }

        IObservable<ZapitRequest> Pattern(string text)
        {
            var parts = text.Split(';');
            double dwell;
            if (parts.Length < 2 || !double.TryParse(parts[0].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out dwell) || !(dwell > 0) || dwell > MaxDwellMs)
                return Refuse("Pattern takes a dwell in ms, then x y laser for each point, all separated by ';', not '" + text + "'");
            if (parts.Length - 1 > MaxPatternPoints)
                return Refuse("Pattern has more than " + MaxPatternPoints + " points");
            var points = new List<ZapitRequest>();
            for (var i = 1; i < parts.Length; i++)
            {
                var n = Numbers(parts[i]);
                if (n == null || n.Length != 3)
                    return Refuse("Pattern point " + i + " is not 'x y laser': '" + parts[i].Trim() + "'");
                var why = Check(n[0], n[1], n[2]);
                if (why != null) return Refuse("Pattern point " + i + ": " + why);
                points.Add(At(n[0], n[1], n[2]));
            }
            // In turn: each step waits for the one before, so a late timer lengthens a dwell and never puts a point after the zero.
            var steps = points.Select((p, i) => Observable.Timer(TimeSpan.FromMilliseconds(i == 0 ? 0 : dwell)).Select(_ => p)).ToList();
            steps.Add(Observable.Timer(TimeSpan.FromMilliseconds(dwell)).Select(_ => Zero()));
            return Observable.Concat(steps);
        }
    }

    /// <summary>
    /// The masking light's Behavior board writes for each request: one with LightMs puts its line low, sets the line's pulse
    /// width to LightMs, then puts it high, so the board itself puts the light out after that long whatever happens to this
    /// workflow (PulseOutputs pulse-enables the line), and a light asked for again starts its time again. Any other command
    /// (its Zero, a LaserOff, a Point, a Pattern, the run's Stop) puts a lit line low; a refusal changes nothing. ZapitDaq has no trigger
    /// terminal here, so the line starts no trial. Never completes, so the board's Commands never do.
    /// </summary>
    [Combinator]
    [WorkflowElementCategory(ElementCategory.Transform)]
    [Description("The masking light's writes to the Behavior board: a MaskingLight request raises its line for its hold, timed by the board; any later command lowers it. Never completes.")]
    public class MaskingLightWrites
    {
        public IObservable<HarpMessage> Process(IObservable<ZapitRequest> source)
        {
            return Observable.Defer(() =>
            {
                var lit = DigitalOutputs.None;
                return source.Where(r => r.Command != null).SelectMany(r =>
                {
                    var writes = new List<HarpMessage>();
                    if (lit != DigitalOutputs.None) writes.Add(ZapitTriggerLineWrites.LineMessage(lit, false));
                    lit = DigitalOutputs.None;
                    if (r.LightMs > 0)
                    {
                        if (writes.Count == 0) writes.Add(ZapitTriggerLineWrites.LineMessage(r.LightLine, false));
                        writes.Add(PulseLines.WidthWrite(r.LightLine, r.LightMs));
                        writes.Add(ZapitTriggerLineWrites.LineMessage(r.LightLine, true));
                        lit = r.LightLine;
                    }
                    return writes;
                }).Concat(Observable.Never<HarpMessage>());
            });
        }
    }
}
