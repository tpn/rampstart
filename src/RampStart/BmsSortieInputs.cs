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

        internal sealed class DebriefReader
        {
            private long length = -2, tailOffset;
            private int tailIndex;
            private DateTime write, created, lastVerified;
            private byte[] headerAnchor, endAnchor;
            private bool singleByte;
            internal bool Changed { get; private set; }
            internal bool Appended { get; private set; }
            internal bool Replaced { get; private set; }
            internal int HeaderCount { get; private set; }

            // BMS appends to this file. Re-read the last (possibly unfinished) record and
            // validate both its header and the old end before trusting a saved byte offset.
            internal BmsDebriefRecord[] Read(string root, string callsign, bool force, DateTime now)
            {
                var info = new FileInfo(Path.Combine(root, "User", "Briefings", "debrief.txt"));
                long size;
                try { size = info.Length; }
                catch (FileNotFoundException) { size = -1; }
                catch (DirectoryNotFoundException) { size = -1; }
                var modified = info.LastWriteTimeUtc;
                var creation = info.CreationTimeUtc;
                Changed = size != length || modified != write || creation != created;
                Appended = Replaced = false;
                // A restored debrief can preserve all three metadata values. Periodically
                // verify the small byte anchors without re-parsing an unchanged log.
                bool verify = size > 0 && (now < lastVerified || now - lastVerified >= TimeSpan.FromSeconds(30));
                if (!force && !Changed && !verify) return null;
                if (size < 0)
                {
                    Replaced = length >= 0;
                    length = size; write = modified; created = creation;
                    HeaderCount = tailIndex = 0; tailOffset = 0;
                    headerAnchor = endAnchor = null;
                    return Array.Empty<BmsDebriefRecord>();
                }
                using (var file = OpenInput(info.FullName))
                {
                    bool sharesTail = length >= 0 && headerAnchor != null && size >= length && creation == created &&
                        ReadAt(file, tailOffset, headerAnchor.Length).SequenceEqual(headerAnchor) &&
                        ReadAt(file, length - endAnchor.Length, endAnchor.Length).SequenceEqual(endAnchor);
                    if (!force && !Changed && sharesTail) {
                        lastVerified = now;
                        return null;
                    }
                    bool append = !force && size > length && sharesTail && singleByte;
                    long start = append ? tailOffset : 0;
                    file.Position = start;
                    using (var reader = new StreamReader(file, Ansi, start == 0, 4096, true))
                    {
                        var records = ParseDebrief(reader, callsign, start, append ? tailIndex : 0, out int count, out long nextOffset, out int nextIndex);
                        if (file.Length != size) throw new IOException("The BMS debrief changed while it was being read.");
                        // Byte offsets correspond to character positions in the simulator's single-byte text format.
                        // A BOM-encoded export is still readable through a full scan.
                        bool oneByte = reader.CurrentEncoding.CodePage == Ansi.CodePage;
                        if (!oneByte) nextOffset = 0;
                        var nextHeader = ReadAt(file, nextOffset, (int)Math.Min(512, size - nextOffset));
                        int endSize = (int)Math.Min(256, size);
                        var nextEnd = ReadAt(file, size - endSize, endSize);
                        info.Refresh();
                        if (!info.Exists || info.Length != size || file.Length != size || info.LastWriteTimeUtc != modified || info.CreationTimeUtc != creation)
                            throw new IOException("The BMS debrief changed while it was being read.");
                        Appended = append;
                        Replaced = length >= 0 && (size < length || creation != created || (headerAnchor != null && !sharesTail));
                        Changed |= Replaced;
                        length = size; write = modified; created = creation;
                        HeaderCount = count; tailOffset = nextOffset; tailIndex = nextIndex;
                        headerAnchor = nextHeader; endAnchor = nextEnd; singleByte = oneByte;
                        lastVerified = now;
                        return records;
                    }
                }
            }

            private static byte[] ReadAt(FileStream file, long offset, int count)
            {
                file.Position = offset;
                using (var reader = new BinaryReader(file, Ansi, true)) return reader.ReadBytes(count);
            }
        }

        private static BmsDebriefRecord[] ParseDebrief(StreamReader reader, string callsign, long start, int firstIndex,
            out int headerCount, out long tailOffset, out int tailIndex)
        {
            const string header = "RECORD BEGIN TIMESTAMP";
            var records = new List<BmsDebriefRecord>();
            headerCount = tailIndex = firstIndex;
            long position = tailOffset = start;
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

            var buffer = new StringBuilder();
            while (reader.Peek() >= 0)
            {
                long lineStart = position;
                buffer.Clear();
                int ch;
                while ((ch = reader.Read()) >= 0) {
                    position++;
                    if (ch == '\r' || ch == '\n') break;
                    buffer.Append((char)ch);
                }
                var line = buffer.ToString().Trim();
                bool partial = ch < 0;
                if (line.Length == 0) continue;
                // A baseline may end between the record separator and its header, or inside the header itself.
                separator = (line.Length >= 32 || partial) && line.All(c => c == '-');
                if (line.StartsWith(header, StringComparison.Ordinal) || (partial && header.StartsWith(line, StringComparison.Ordinal))) {
                    Finish();
                    mode = null; pilotSlot = human = false;
                    record = null;
                    int index = headerCount++;
                    // Count a possible header for baseline safety. Only a complete
                    // header line can replace the byte offset used to resume parsing.
                    if (partial) break;
                    tailOffset = lineStart; tailIndex = index;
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
