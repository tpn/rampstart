using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace RampStart
{
    internal sealed class BmsScoreSample
    {
        public int Missions { get; set; }
        public int TotalScore { get; set; }
    }

    internal sealed class BmsDebriefRecord
    {
        public int Index { get; set; }
        public string Id { get; set; }
        public string Timestamp { get; set; }
        public string Callsign { get; set; }
        public string FlightId { get; set; }
        public string MissionType { get; set; }
        public bool Campaign { get; set; }
    }

    internal static class BmsSortieInputs
    {
        private static readonly Encoding Ansi = Encoding.GetEncoding(1252);
        private static readonly byte[] LogbookKey = Encoding.ASCII.GetBytes("Falcon is your Master");
        private static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;

        private static bool ValidCallsign(string name) => !string.IsNullOrWhiteSpace(name) && name == name.Trim()
            && name.Length <= 12 && name.IndexOfAny(Path.GetInvalidFileNameChars()) < 0 && !name.EndsWith(".", StringComparison.Ordinal);

        public static string ResolveCallsign(string root)
        {
            if (string.IsNullOrWhiteSpace(root)) return null;
            string config = Path.Combine(root, "User", "Config");
            if (!Directory.Exists(config)) return null;
            string fullRoot = Path.GetFullPath(root).TrimEnd('\\', '/');
            foreach (var view in new[] { RegistryView.Registry32, RegistryView.Registry64 })
            using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, view))
            using (var sims = machine.OpenSubKey(@"SOFTWARE\Benchmark Sims"))
            {
                if (sims == null) continue;
                foreach (var name in sims.GetSubKeyNames().Where(n => n.StartsWith("Falcon BMS ", StringComparison.OrdinalIgnoreCase)))
                using (var version = sims.OpenSubKey(name))
                {
                    var dir = version?.GetValue("baseDir") as string;
                    if (!Directory.Exists(dir) || !Names.Equals(fullRoot, Path.GetFullPath(dir).TrimEnd('\\', '/'))) continue;
                    var value = version.GetValue("PilotCallsign");
                    string registered = value is byte[] bytes ? Ansi.GetString(bytes).Split('\0')[0] : value as string;
                    if (!string.IsNullOrWhiteSpace(registered)) return ValidCallsign(registered) ? registered : null;
                }
            }
            // An unregistered installation can identify a pilot only if there is a single local logbook.
            var pilots = Directory.EnumerateFiles(config, "*.lbk").Select(Path.GetFileNameWithoutExtension).Take(2).ToArray();
            return pilots.Length == 1 && ValidCallsign(pilots[0]) ? pilots[0] : null;
        }

        private static FileStream OpenInput(string path) =>
            new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);

        public static BmsScoreSample ReadLogbook(string root, string callsign)
        {
            if (!ValidCallsign(callsign)) throw new InvalidDataException("A valid BMS pilot callsign is required.");
            // Falcon LB_PILOT (372 bytes), little endian. Decode only the identity, scoring and validation fields.
            const int size = 372;
            byte[] cipher;
            var path = Path.Combine(root, "User", "Config", callsign + ".lbk");
            var writeTime = File.GetLastWriteTimeUtc(path);
            using (var file = OpenInput(path))
            using (var reader = new BinaryReader(file))
            {
                cipher = reader.ReadBytes(size + 1);
                if (cipher.Length != size) throw new InvalidDataException("The BMS logbook is incomplete or has an unsupported layout.");
                if (file.Length != size || writeTime != File.GetLastWriteTimeUtc(path))
                    throw new IOException("The BMS logbook changed while it was being read.");
            }
            byte[] Decode(int offset, int length)
            {
                var field = new byte[length];
                for (int n = 0; n < length; n++) {
                    int i = n + offset;
                    field[n] = (byte)(cipher[i] ^ cipher[i - 1] ^ LogbookKey[i % LogbookKey.Length]);
                }
                return field;
            }
            var identity = Decode(21, 13);
            int end = Array.IndexOf(identity, (byte)0);
            if (end < 1 || !Names.Equals(Ansi.GetString(identity, 0, end), callsign))
                throw new InvalidDataException("The BMS logbook identity does not match the selected pilot.");
            var stats = Decode(72, 12);
            float hours = BitConverter.ToSingle(stats, 0), ace = BitConverter.ToSingle(stats, 4);
            int rank = BitConverter.ToInt32(stats, 8);
            var tail = Decode(366, 6);
            int voice = BitConverter.ToInt16(tail, 0);
            if (!(hours >= 0 && hours <= 1000000 && ace >= 0 && ace <= 100)
                || rank < 0 || rank > 6 || voice < 0 || voice > 11 || BitConverter.ToInt32(tail, 2) != 0)
                throw new InvalidDataException("The BMS logbook is incomplete or invalid.");
            var campaign = Decode(106, 6);
            return new BmsScoreSample { Missions = BitConverter.ToInt16(campaign, 0), TotalScore = BitConverter.ToInt32(campaign, 2) };
        }

        public static BmsDebriefRecord[] ReadDebrief(string root, string callsign) => ReadDebrief(root, callsign, out _);

        public static BmsDebriefRecord[] ReadDebrief(string root, string callsign, out int headerCount)
        {
            headerCount = 0;
            if (!ValidCallsign(callsign)) throw new InvalidDataException("A valid BMS pilot callsign is required.");
            FileStream file;
            try { file = OpenInput(Path.Combine(root, "User", "Briefings", "debrief.txt")); }
            catch (FileNotFoundException) { return Array.Empty<BmsDebriefRecord>(); }
            catch (DirectoryNotFoundException) { return Array.Empty<BmsDebriefRecord>(); }
            using (file)
            {
                long length = file.Length;
                if (length == 0) return Array.Empty<BmsDebriefRecord>();
                file.Seek(-1, SeekOrigin.End);
                bool completeLastLine = file.ReadByte() == '\n';
                file.Position = 0;
                using (var reader = new StreamReader(file, Ansi, true))
                {
                    var records = ParseDebrief(reader, completeLastLine, callsign, out headerCount);
                    if (file.Length != length) throw new IOException("The BMS debrief changed while it was being read.");
                    return records;
                }
            }
        }

        private static BmsDebriefRecord[] ParseDebrief(StreamReader reader, bool completeLastLine, string callsign, out int headerCount)
        {
            const string header = "RECORD BEGIN TIMESTAMP";
            var records = new List<BmsDebriefRecord>();
            headerCount = 0;
            BmsDebriefRecord record = null;
            string mode = null;
            bool pilotSlot = false, human = false, separator = false;
            void Finish()
            {
                if (record?.Callsign == null || mode == null || string.IsNullOrEmpty(record.FlightId) || string.IsNullOrEmpty(record.MissionType)) return;
                record.Campaign = Names.Equals(mode, "Campaign");
                // BMS appends details after the pilot slot. Identity must survive partial writes and log rotation.
                var key = string.Join("\n", record.Timestamp, callsign.ToUpperInvariant(), record.FlightId, record.MissionType, mode);
                using (var sha = SHA256.Create()) record.Id = Convert.ToBase64String(sha.ComputeHash(Encoding.UTF8.GetBytes(key)));
                records.Add(record);
            }

            string line;
            while ((line = reader.ReadLine()) != null)
            {
                line = line.Trim();
                bool partial = !completeLastLine && reader.EndOfStream;
                if (line.Length == 0) continue;
                // A baseline may end between the record separator and its header, or inside the header itself.
                separator = (line.Length >= 32 || partial) && line.All(c => c == '-');
                if (line.StartsWith(header, StringComparison.Ordinal) || (partial && header.StartsWith(line, StringComparison.Ordinal))) {
                    Finish();
                    mode = null; pilotSlot = human = false;
                    record = null;
                    int index = headerCount++;
                    if (partial) break;
                    var stamp = line.Substring(header.Length).Trim().TrimEnd('.');
                    record = DateTime.TryParseExact(stamp, "M/d/yyyy H:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var time)
                        ? new BmsDebriefRecord { Index = index, Timestamp = time.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) } : null;
                }
                if (partial) break;
                if (record == null) continue;
                if (line.StartsWith("Game is ", StringComparison.Ordinal)) {
                    int type = line.IndexOf(" type ", StringComparison.OrdinalIgnoreCase);
                    if (type > 8) {
                        string game = line.Substring(8, type - 8);
                        if (Names.Equals(game, "Campaign") || Names.Equals(game, "Tactical Engagement") ||
                            Names.Equals(game, "Instant Action") || Names.Equals(game, "DogFight") || Names.Equals(game, "Training")) mode = game;
                    }
                }
                else if (line.StartsWith("Mission Type:", StringComparison.OrdinalIgnoreCase)) record.MissionType = line.Substring(13).Trim();
                else if (line.StartsWith("Flight Unique Id:", StringComparison.OrdinalIgnoreCase)) record.FlightId = line.Substring(17).Trim();
                else if (line.StartsWith("PILOT SLOT ", StringComparison.Ordinal)) { pilotSlot = true; human = false; }
                else if (pilotSlot && line.StartsWith("Human Player:", StringComparison.Ordinal)) human = true;
                else if (pilotSlot && line.StartsWith("Callsign:", StringComparison.Ordinal)) {
                    if (human && Names.Equals(callsign, line.Substring(9).Trim())) record.Callsign = callsign;
                    pilotSlot = human = false;
                }
            }
            Finish();
            if (separator) headerCount++;
            return records.ToArray();
        }
    }
}
