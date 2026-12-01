using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;

namespace RampStart
{
    // DCS saves bindings as literal Lua tables. Read data only; never run a profile.
    internal sealed class DcsTable : Dictionary<string,object>
    {
        public DcsTable Table(string key) => TryGetValue(key,out var value) ? value as DcsTable : null;
        public string Text(string key) => TryGetValue(key,out var value) ? value as string : null;
        public static DcsTable Load(string path)
        {
            var parser=new Reader(File.ReadAllText(path));
            try { return parser.ReadRoot(); }
            catch(FormatException ex){throw new InvalidDataException("Cannot read DCS profile "+path,ex);}
        }

        private sealed class Reader
        {
            private static readonly Regex Tokens=new Regex(
                @"\G(?:\s+|--[^\r\n]*|""(?:\\.|[^""\\])*""|'(?:\\.|[^'\\])*'|[a-zA-Z_]\w*|[-+]?\d+(?:\.\d*)?(?:[eE][-+]?\d+)?|[\[\]{}=,;])");
            private readonly string input;
            private int offset;
            private string token;
            public Reader(string input){this.input=input;}
            private void Next(){
                token=null;
                while(offset<input.Length){
                    var m=Tokens.Match(input,offset);
                    if(!m.Success)throw new FormatException("Unexpected text at "+offset);
                    offset+=m.Length;
                    if(char.IsWhiteSpace(m.Value[0])||m.Value.StartsWith("--"))continue;
                    token=m.Value;break;
                }
            }
            private void Take(string expected){
                if(token!=expected)throw new FormatException("Expected "+expected+" at "+offset);
                Next();
            }
            public DcsTable ReadRoot(){
                Next();
                if(token=="local"){Next();Next();Take("=");}
                else Take("return");
                return ReadTable(0);
            }
            private string Scalar(){
                if(token==null)throw new FormatException("Unexpected end of table");
                string s=token;Next();
                if(s.StartsWith("\"")||s.StartsWith("'"))
                    return Regex.Replace(s.Substring(1,s.Length-2),@"\\(['""\\])","$1");
                return s;
            }
            private DcsTable ReadTable(int depth){
                if(depth>64)throw new FormatException("DCS table exceeds the supported nesting depth.");
                Take("{");var result=new DcsTable();int index=1;
                while(token!="}"){
                    string key;
                    if(token=="["){Next();key=Scalar();Take("]");Take("=");}
                    else key=(index++).ToString(CultureInfo.InvariantCulture);
                    result[key]=token=="{"?(object)ReadTable(depth+1):Scalar();
                    if(token==","||token==";")Next();
                    else if(token!="}")throw new FormatException("Expected end of entry at "+offset);
                }
                Take("}");return result;
            }
        }
    }
}
