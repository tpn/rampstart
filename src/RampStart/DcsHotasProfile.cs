using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace RampStart
{
    internal sealed class DcsHotasProfile
    {
        private const string Stick="Joystick - HOTAS Warthog", Tqs="Viper TQS";
        private static readonly string[] grip={"COMMS left","COMMS up","COMMS right","COMMS down","COMMS press","Uncage","Dogfight switch","Override switch","Speedbrake","Speedbrake","Antenna knob press","Cursor press","Wheel forward","Wheel press","Wheel back","Throttle paddle","Slap switch","Cutoff contact","Detent contact","Override center","Speedbrake center"};
        private static readonly string[] panel={"Emergency jettison","Master arm","Master arm","CMDS program","CMDS program","CMDS program","CMDS program","CMDS mode","CMDS mode","CMDS mode","CMDS mode","CMDS mode","SEARCH","ACT/PWR","ALTITUDE","SYSTEM POWER","Landing gear","Mode selector","Mode selector","Mode selector","Encoder clockwise","Encoder counterclockwise","Encoder press","Stores configuration","RF switch","RF switch","Laser arm","Jammer","Autopilot left","Autopilot left","Autopilot right","Autopilot right","Master arm","CMDS program","CMDS mode","Landing gear","Mode selector","Stores configuration","RF switch","Laser arm","Jammer","Autopilot left","Autopilot right"};
        private static readonly int[] panelModel={1,2,3,9,10,11,12,4,5,6,7,8,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,35,34,36,37,38,39,40,41,42,43};
        private static readonly string[] stickNames={"Trigger stage 1","Release button","Pinky switch","Paddle lever","Step button","Trigger stage 2","Upper hat up","Upper hat right","Upper hat down","Upper hat left","Display hat up","Display hat right","Display hat down","Display hat left","Side hat up","Side hat right","Side hat down","Side hat left","Side hat press"};
        public static string[] Aircraft(string input) => Directory.Exists(input)?Directory.GetDirectories(input)
            .Where(d=>new[]{Stick,Tqs}.Any(device=>Files(d,device).Any())).OrderBy(Path.GetFileName).ToArray():Array.Empty<string>();
        private static string[] Files(string aircraft,string device){
            string dir=Path.Combine(aircraft,"joystick");
            return Directory.Exists(dir)?Directory.GetFiles(dir,device+" {*.diff.lua"):Array.Empty<string>();
        }
        private sealed class Assignment { public string Key,Layer,Action; }
        private static List<Assignment> Read(string path){
            var result=new List<Assignment>();
            if(path==null||!File.Exists(path))return result;
            var root=DcsTable.Load(path);
            foreach(string section in new[]{"keyDiffs","axisDiffs"}){
                var commands=root.Table(section);
                if(commands==null)continue;
                foreach(var entry in commands.Values.OfType<DcsTable>()){
                    foreach(string kind in new[]{"added","changed"}){
                        var combos=entry.Table(kind);
                        if(combos==null)continue;
                        foreach(var c in combos.Values.OfType<DcsTable>()){
                            var key=c.Text("key");
                            if(key==null)continue;
                            result.Add(new Assignment{Key=key,Action=entry.Text("name")??key,
                                Layer=string.Join(" + ",c.Table("reformers")?.Values.OfType<string>()??Enumerable.Empty<string>())});
                        }
                    }
                }
            }
            return result;
        }
        private static HotasControl Physical(bool stick,string key,out int device){
            device=stick?0:1;
            var m=Regex.Match(key,@"^JOY_BTN(\d+)$");
            if(m.Success){
                if(!int.TryParse(m.Groups[1].Value,out int n))return null;
                if(n<1||n>(stick?stickNames.Length:64))return null;
                string name, model;
                if(stick){name=stickNames[n-1];model="Btn"+n;}
                else if(n<=21){name=grip[n-1];model=n==9?"Q_BTN09":"Q_BTN"+n;}
                else {device=2;name=panel[n-22];model="B_BTN_"+panelModel[n-22].ToString("00");}
                return new HotasControl{Name=name+" · "+n,Model=model};
            }
            if(stick && key.StartsWith("JOY_BTN_POV1_"))return new HotasControl{Name="Trim hat · "+key.Substring(13),Model="H1"};
            var axes=stick?new[]{"JOY_X","JOY_Y"}:new[]{"JOY_RX","JOY_RY","JOY_X","JOY_Y","JOY_Z","JOY_RZ"};
            int axis=Array.IndexOf(axes,key);
            if(axis<0)return null;
            if(!stick && axis==5)device=2;
            return new HotasControl{Name=(stick?new[]{"Stick X","Stick Y"}:new[]{"Range knob","Antenna knob","Cursor X","Cursor Y","Throttle travel","Panel analog knob"})[axis],
                Model=stick?"RootGeometryContainer":new[]{"Q1_axis","Q2_axis","Q3_Axis","Q4_axis","Q5_axis","B1_axis"}[axis]};
        }
        public static List<HotasControl>[] Load(string aircraft,string savedGames,string targetProfile = null){
            var devices=new[]{new List<HotasControl>(),new List<HotasControl>(),new List<HotasControl>()};
            var keyboard=Read(Path.Combine(aircraft,"keyboard","Keyboard.diff.lua"));
            string modFile=Path.Combine(aircraft,"modifiers.lua");
            var mods=File.Exists(modFile)?DcsTable.Load(modFile):new DcsTable();
            string script;
            if (string.IsNullOrWhiteSpace(targetProfile)) {
                script=TargetSource.Read(Path.Combine(savedGames,"Scripts","TQS-LEDs","native_coordinator.tmh"));
            } else {
                string entry=TargetSource.Read(targetProfile);
                script=entry+"\n"+TargetSource.Includes(targetProfile,entry,
                    name=>string.Equals(Path.GetFileName(name),"native_coordinator.tmh",StringComparison.OrdinalIgnoreCase));
            }
            var paddle=mods.FirstOrDefault(m=>m.Value is DcsTable t && t.Text("key")=="F13" && t.Text("device")=="Keyboard").Key;
            foreach(string device in new[]{Stick,Tqs}){
                var paths=Files(aircraft,device);
                if(paths.Length>1)throw new InvalidDataException("Multiple "+device+" profiles in "+aircraft+". Select the active device profile in DCS.");
                var profile=paths.FirstOrDefault();
                var actions=Read(profile);
                if(profile!=null){
                    string filename=Path.GetFileName(profile);
                    string deviceId=filename.Substring(0,filename.Length-".diff.lua".Length);
                    foreach(var modifier in mods){
                        if(!(modifier.Value is DcsTable def) || !string.Equals(def.Text("device"),deviceId,StringComparison.OrdinalIgnoreCase))continue;
                        string key=def.Text("key");
                        if(key!=null)actions.Add(new Assignment{Key=key,Layer="",Action=(def.Text("switch")=="true"?"Toggle ":"Hold for ")+modifier.Key});
                    }
                }
                if(device==Tqs && paddle!=null && script.Contains("KeyD(F13)") && script.Contains("button == Q_BTN16")){
                    bool held=Regex.IsMatch(script,@"\bcoordinator_shift\s*=\s*pressed\s*;");
                    string paddleAction=held ? "Hold for "+paddle+" · release for normal layer" : "Toggle "+paddle+" on/off";
                    actions.Add(new Assignment{Key="JOY_BTN16",Layer="",Action=paddleAction});
                    foreach(var shortcut in new[]{new[]{"13","F12","TrackIR center"},new[]{"15","F9","TrackIR pause / resume"}})
                        if(Regex.IsMatch(script,@"button\s*==\s*Q_BTN"+shortcut[0]+@"\)\s*Key\("+shortcut[1]+","))
                            actions.Add(new Assignment{Key="JOY_BTN"+shortcut[0],Layer=paddle,Action=shortcut[2]});
                    if(script.Contains("button == Q_BTN6") && script.Contains("Key(F14,") && script.Contains("Key(F15,")){
                        var sequence=new[]{"F14","F15"}.Select(k=>keyboard.FirstOrDefault(a=>a.Key==k && a.Layer==paddle)?.Action??k).ToList();
                        bool navStep=Path.GetFileName(aircraft).Equals("F-16C_50",StringComparison.OrdinalIgnoreCase)
                            && Regex.IsMatch(script,@"\bcoordinator_mode_step\s*>=\s*3\b")
                            && Regex.IsMatch(script,@"\baircraft\s*!=\s*F_16C_50\b");
                        if(navStep)sequence.Add(sequence[1]=="ICP Master Mode Button - A-G" ? "NAV (A-G again)" : sequence[1]);
                        actions.Add(new Assignment{Key="JOY_BTN6",Layer=paddle,Action=(navStep?"Cycle · ":"Alternate · ")+string.Join(" / ",sequence)});
                    }
                }
                foreach(var group in actions.GroupBy(a=>a.Key).OrderBy(g=>Regex.Replace(g.Key,@"\d+",m=>m.Value.PadLeft(3,'0')))){
                    var control=Physical(device==Stick,group.Key,out int view);
                    if(control==null)continue;
                    foreach(var action in group.GroupBy(a=>a.Action)){
                        var layers=action.Select(a=>a.Layer==""?"Normal":a.Layer).Distinct();
                        control.Lines.Add(string.Join(" / ",layers)+" · "+action.Key);
                    }
                    devices[view].Add(control);
                }
            }
            return devices;
        }
    }
}
