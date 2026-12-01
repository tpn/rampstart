using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal sealed class HotasControl
    {
        public string Name, Model;
        public readonly List<string> Lines = new List<string>();
        public string Description => Lines.Count == 0 ? "No assignment" : string.Join("\n", Lines.Distinct());
    }

    internal sealed class HotasProfile
    {
        private sealed class Binding
        {
            public int button_index {get;set;}
            public int direction {get;set;}
            public string callback_name {get;set;}
            public string shift_state {get;set;}
            public string trigger {get;set;}
            public int? physical_axis_index {get;set;}
            public string logical_axis_name {get;set;}
        }
        private sealed class Device
        {
            public Binding[] button_bindings {get;set;} = Array.Empty<Binding>();
            public Binding[] axis_bindings {get;set;} = Array.Empty<Binding>();
            public Binding[] pov_bindings {get;set;} = Array.Empty<Binding>();
        }
        public readonly List<HotasControl>[] Devices = {new List<HotasControl>(),new List<HotasControl>(),new List<HotasControl>()};
        private readonly Dictionary<string,string> labels = new Dictionary<string,string>();
        private readonly string script;
        private readonly string macros;
        private readonly Device stick, throttle;
        private readonly string tapTime;

        public HotasProfile(string root, string targetProfile = null)
        {
            if (string.IsNullOrWhiteSpace(root)) throw new InvalidDataException("Choose the Falcon BMS installation folder.");
            var config=Path.Combine(root,"User","Config");
            var json=Path.Combine(config,"JSON");
            if(!Directory.Exists(json)) throw new DirectoryNotFoundException("No BMS controller profiles found in "+json);
            Device Read(string product) {
                var files=Directory.GetFiles(json,"DeviceBindings_F-16_*_"+product+".json");
                if(files.Length>1) throw new InvalidDataException("Multiple BMS profiles found for "+product+".");
                if(files.Length==0)return null;
                return new JavaScriptSerializer().Deserialize<Device>(File.ReadAllText(files[0]))
                    ?? throw new InvalidDataException("Empty BMS controller profile for "+product+".");
            }
            stick=Read("Joystick - HOTAS Warthog");
            throttle=Read("Thrustmaster Combined");
            if(stick==null && throttle==null) throw new InvalidDataException("No F-16 Warthog stick or Thrustmaster Combined bindings found in "+json);
            var keyFile=Path.Combine(config,"BMS - Auto.key");
            foreach(var line in File.Exists(keyFile)?File.ReadLines(keyFile):Array.Empty<string>()) {
                var m=Regex.Match(line,"^(\\w+) .* \"([^\"]+)\"$");
                if(m.Success)labels[m.Groups[1].Value]=m.Groups[2].Value;
            }
            var entry = string.IsNullOrWhiteSpace(targetProfile) ? Path.Combine(root,"Hotas","TARGET","FalconBMS.tmc") : targetProfile;
            script = TargetSource.Read(entry);
            macros = script + "\n" + TargetSource.Includes(entry,script,name => name.EndsWith(".ttm",StringComparison.OrdinalIgnoreCase));
            var timing=Regex.Match(string.Join("\n",new[]{"Falcon BMS.cfg","Falcon BMS User.cfg"}.Select(n=>Path.Combine(config,n)).Where(File.Exists).SelectMany(File.ReadLines)),@"(?im)^\s*set\s+g_nHotasShiftQuickPressTimeLimit\s+(\d+)",RegexOptions.RightToLeft);
            tapTime=timing.Success ? " under "+timing.Groups[1].Value+" ms" : "";
            if(stick!=null)BuildStick();
            if(throttle!=null){BuildThrottle();BuildPanel();}
        }
        private string Label(string name) {
            if(name=="SimHotasPinkyShift")return "Tap"+tapTime+" for EXP/FOV · hold for BMS shift";
            return labels.TryGetValue(name,out var label)?label:name;
        }
        private HotasControl Add(int device,string name,string model,params int[] indexes) {
            var item=new HotasControl{Name=name,Model=model};
            Devices[device].Add(item);
            var bindings=(device==0?stick:throttle).button_bindings;
            foreach(int i in indexes) {
                foreach(var b in bindings.Where(b=>b.button_index==i)) {
                    if(b.shift_state=="Shifted" && bindings.Any(n=>n.button_index==i && n.shift_state=="Unshifted" && n.callback_name==b.callback_name && n.trigger==b.trigger))continue;
                    string prefix=b.shift_state=="Shifted"?(device==1 && i==1?"Pinky held + up · ":"Pinky held · "):"";
                    item.Lines.Add(prefix+(b.trigger=="Release"?"Release · ":"")+Label(b.callback_name));
                }
            }
            return item;
        }
        private void Axes(HotasControl item,Device device,params int[] indices) {
            item.Lines.AddRange(device.axis_bindings.Where(b=>b.physical_axis_index.HasValue && indices.Contains(b.physical_axis_index.Value)).Select(b=>b.logical_axis_name.Replace('_',' ')));
        }
        private void BuildStick() {
            Add(0,"Pinky switch · S3","Btn3",2);
            var trim=Add(0,"Trim hat · H1","H1");
            foreach(var b in stick.pov_bindings)trim.Lines.Add(Label(b.callback_name));
            Add(0,"Target management · TMS","Btn7",6,7,8,9);
            Add(0,"Display management · DMS","Btn11",10,11,12,13);
            Add(0,"Countermeasures · CMS","Btn15",14,15,16,17,18);
            Add(0,"Trigger · both detents","Btn1",0,5);
            Add(0,"Release button · S2","Btn2",1);
            Add(0,"Step button · S1","Btn5",4);
            Add(0,"Paddle lever · S4","Btn4",3);
            Axes(Add(0,"Stick axes","RootGeometryContainer"),stick,0,1);
        }
        private bool Has(string pattern)=>Regex.IsMatch(script,pattern);
        private void AddAxisDirection(HotasControl item,string axis) {
            var direction = Regex.Match(script,@"\bMapAxis\(\s*&ViperTQS\s*,\s*"+axis+@"\s*,\s*\w+\s*,\s*AXIS_(NORMAL|REVERSED)\b");
            if (direction.Success) item.Lines.Add("TARGET axis direction · "+direction.Groups[1].Value.ToLowerInvariant());
        }
        private Match ThrottleLayers(string button) => Regex.Match(script,
            @"\bMapKeyIO\s*\(\s*&ViperTQS\s*,\s*"+Regex.Escape(button)+@"\s*,\s*(?<paddle>\w+(?:\s*\+\s*\w+)?)\s*,\s*(?<normal>\w+)\s*\)");

        private string MasterModeSequence(string macro) {
            var definition=Regex.Match(macros,@"(?m)^\s*define\s+"+Regex.Escape(macro)+@"\s+SEQ\(([^)]+)\)");
            if (!definition.Success) return null;
            var steps=definition.Groups[1].Value.Split(',')
                .Select(step=>Regex.Match(step,@"^\s*PULSE\s*\+\s*ICP_(AA|AG|NAV)\s*$")).ToArray();
            if (steps.Any(step=>!step.Success)) return null;
            return string.Join(" → ",steps.Select(step=>step.Groups[1].Value.Replace("AA","A-A").Replace("AG","A-G")));
        }

        private void AddWheelDirection(HotasControl wheel,string direction,string button) {
            var layers=ThrottleLayers(button);
            string normal=layers.Groups["normal"].Value;
            if (normal=="NEXT_AG_WEAPON") wheel.Lines.Add(direction+" · Next A-G weapon");
            if (normal=="DED_MARK") wheel.Lines.Add(direction+" · Open DED MARK page");
            if (normal=="WAYPOINT_NEXT") wheel.Lines.Add(direction+" · Next steerpoint");
            if (normal=="WAYPOINT_PREV") wheel.Lines.Add(direction+" · Previous steerpoint");
            string paddle=layers.Groups["paddle"].Value;
            string prefix="Paddle layer "+direction.ToLowerInvariant()+" · ";
            if (paddle=="TRACKIR_CENTER") wheel.Lines.Add(prefix+"Center TrackIR");
            if (paddle=="TRACKIR_FREEZE") wheel.Lines.Add(prefix+"Pause/resume TrackIR");
        }

        private void BuildThrottle() {
            var comm=Add(1,"COMMS hat","Q_BTN5",0,1,2,3,4);
            if(Has(@"TQS_COMMS_UP,\s*AWACS_DECLARE,\s*COMMS_UP"))comm.Lines.Add("Up · UHF | Paddle layer · AWACS Declare");
            var paddle=Add(1,"Throttle paddle","Q_BTN16",15);
            if(Has(@"SetShiftButton\(&ViperTQS,\s*TQS_PADDLE,.*IOTOGGLE"))paddle.Lines.Add("Press to toggle the TARGET paddle layer");
            if(Has(@"SetShiftButton\(\s*&ViperTQS,\s*TQS_PADDLE,\s*&ViperTQS,\s*Q_BTN7,\s*Q_BTN8,\s*UDTOGGLE\s*\)"))paddle.Lines.Add("Hold for the TARGET paddle layer");
            var uncage=Add(1,"Uncage button","Q_BTN6",5);
            var uncageLayers=ThrottleLayers("TQS_UNCAGE");
            if (uncageLayers.Groups["normal"].Value=="UNCAGE") uncage.Lines.Add("Normal · Uncage");
            if (uncageLayers.Success) {
                string sequence=MasterModeSequence(uncageLayers.Groups["paddle"].Value);
                if (sequence!=null) uncage.Lines.Add("Paddle layer · Cycle master modes "+sequence);
            }
            var wheel=Add(1,"Speed wheel","Q_BTN13",12,13,14);
            AddWheelDirection(wheel,"Forward","TQS_SPD_WHEEL_FORWARD");
            AddWheelDirection(wheel,"Back","TQS_SPD_WHEEL_BACKWARD");
            var brake=Add(1,"Speedbrake","Q_BTN09",8,9,20);
            if(Has(@"TQS_SPEED_BRAKE_OPEN\]\)\s*desired\s*=\s*65")) {
                foreach(var b in throttle.button_bindings.Where(b=>(b.button_index==64||b.button_index==65)&&b.shift_state=="Unshifted"))
                    brake.Lines.Add((b.button_index==64?"Either active position · ":"Center · ")+Label(b.callback_name));
            }
            Add(1,"Dogfight switch","Q_BTN7",6,7,19);
            var antenna=Add(1,"Antenna elevation knob","Q_BTN11",10);
            Axes(antenna,throttle,4);
            AddAxisDirection(antenna,"VQ2_AXIS");
            if(Has(@"Q_BTN11,\s*SEQ\("))antenna.Lines.Add("Press · Cycle precision gain presets");
            var cursor=Add(1,"Radar cursor and press","Q_BTN12",11);
            var cursorLayers=ThrottleLayers("TQS_CURSOR_ENABLE");
            if (cursorLayers.Groups["normal"].Value=="DX12") {
                for (int i=0;i<cursor.Lines.Count;i++) cursor.Lines[i]="Normal press · "+cursor.Lines[i];
            }
            switch (Regex.Replace(cursorLayers.Groups["paddle"].Value,@"\s+","")) {
                case "LMFD_OSB09": cursor.Lines.Add("Paddle + press · Left MFD OSB 9 (CZ on the A-G FCR page)"); break;
                case "PULSE+USB_PAGEUP": cursor.Lines.Add("Paddle + press · "+Label("SimRadarCursorZero")); break;
            }
            Axes(cursor,throttle,5,2);
            var range=Add(1,"Range knob","Q1_axis");
            Axes(range,throttle,3);
            AddAxisDirection(range,"VQ1_AXIS");
            Axes(Add(1,"Throttle travel","Q5_axis"),throttle,6);
            Add(1,"Base / detent contacts","Q_BTN17",16,17,18);
        }
        private void BuildPanel() {
            HotasControl Panel(string name,int button,params int[] dx)=>Add(2,name,"B_BTN_"+button.ToString("00"),dx);
            Panel("SEARCH",13,33);
            var act=Panel("ACT/PWR",14,34);
            if(Has(@"if\s*\(rwr_activity_status\)\s*SetLED"))act.Lines.Add("Lamp · Steady for power, flashes for activity");
             Panel("ALTITUDE",15,35); Panel("SYSTEM POWER",16,36);
            Panel("Landing gear",17,37,56); Panel("Mode selector",18,38,39,40,57);
            Panel("Heading / course encoder",21,41,42,43);
            Panel("Emergency jettison",1,21); Panel("Master arm",2,22,23,53);
            Panel("Countermeasures program",9,24,25,26,27,54);
            Panel("Countermeasures mode",4,28,29,30,31,32,55);
            Panel("Stores configuration",24,44,58); Panel("RF switch",25,45,46,59);
            Panel("Laser arm",27,47,60); Panel("Jammer",28,48,61);
            Panel("Autopilot left",29,49,50,62); Panel("Autopilot right",31,51,52,63);
            Axes(Add(2,"Panel analog axis","B1_axis"),throttle,7);
        }
    }
}
