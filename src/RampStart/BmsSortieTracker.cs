using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

namespace RampStart
{
    internal sealed class BmsSortieRow
    {
        public string Id { get; set; }
        public string Timestamp { get; set; }
        public string Callsign { get; set; }
        public string FlightId { get; set; }
        public string MissionType { get; set; }
        public int? TotalScoreBefore { get; set; }
        public int? TotalScoreAfter { get; set; }
        public long? Delta { get; set; }
        public string Grade { get; set; }
        public string Note { get; set; }

        internal BmsSortieRow Copy() => (BmsSortieRow)MemberwiseClone();
    }

    internal sealed class BmsSortieTracker
    {
        // A debrief has no logbook sequence number. Never match across a long delay,
        // a break in observation, or a batch with more than one possible sortie.
        private static readonly TimeSpan PairingWindow = TimeSpan.FromMinutes(2);
        private static readonly string[] Grades = { "Horrible", "Poor", "Average", "Good", "Excellent" };
        private const string Unmeasured = "No matching campaign logbook update observed.";
        private const string Ambiguous = "Multiple campaign updates or debriefs could account for these points.";
        private const string Offline = "RampStart did not continuously observe this sortie.";
        private const string ScoreCorrection = "Career points changed without a matching campaign mission increment.";

        private sealed class Source
        {
            public string Root { get; set; }
            public string Callsign { get; set; }
            public bool DebriefInitialized { get; set; }
            public string LastId { get; set; }
            public int LastIndex { get; set; }
            public string LastTimestamp { get; set; }
            public int? Missions { get; set; }
            public int? TotalScore { get; set; }
            public int Balance { get; set; }
            public bool ScoreChangedWithoutMission { get; set; }
            internal bool HasUnmatchedUpdates => Balance != 0 || ScoreChangedWithoutMission;
            public string LatestId { get; set; }
            public string LastMeasuredId { get; set; }
            public long MeasuredTicks { get; set; }
            public string Gap { get; set; }
        }

        private sealed class History
        {
            public int Version { get; set; }
            public List<BmsSortieRow> Rows { get; set; }
            public List<Source> Sources { get; set; }
            public static History Empty() => new History { Version = 1, Rows = new List<BmsSortieRow>(), Sources = new List<Source>() };
        }

        private sealed class Pending
        {
            internal DateTime Started;
            internal List<BmsSortieRow> Rows = new List<BmsSortieRow>();
            internal int Missions;
            internal int Before;
            internal int After;
            internal string Gap;
        }

        private readonly object gate = new object();
        private readonly object polling = new object();
        private readonly string historyPath;
        private readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        private History history;
        private HashSet<string> rowIds;
        private bool dirty;
        private int revision;
        private string status = "Waiting for the Falcon BMS route.";
        private Source source;
        private Pending pending;
        private BmsScoreSample previous, candidate;
        private DateTime lastPoll, lastScoreRead, lastDebriefRead;
        private bool debriefReady;
        private long debriefLength;
        private DateTime debriefWrite, lastDebriefScan;
        private int baselineHeaders;
        private bool sawGame;
        private DateTime? quietWhileClosed;

        public BmsSortieTracker(string dataDirectory)
        {
            historyPath = Path.Combine(dataDirectory, "bms-sorties.json");
            LoadHistory();
        }

        public BmsSortieRow[] Rows { get { lock (gate) return history?.Rows.Select(r => r.Copy()).ToArray() ?? Array.Empty<BmsSortieRow>(); } }
        public int Revision { get { lock (gate) return revision; } }
        public string Status { get { lock (gate) return status; } }
        public string LatestSortieId { get { lock (gate) return source?.LatestId; } }

        private bool LoadHistory()
        {
            if (history != null) return true;
            try
            {
                History loaded;
                try { loaded = json.Deserialize<History>(File.ReadAllText(historyPath)); }
                catch (FileNotFoundException) { loaded = History.Empty(); }
                catch (DirectoryNotFoundException) { loaded = History.Empty(); }
                if (loaded == null || loaded.Version != 1 || loaded.Rows == null || loaded.Sources == null ||
                    loaded.Rows.Any(r => string.IsNullOrEmpty(r?.Id)) || loaded.Sources.Any(s => string.IsNullOrEmpty(s?.Root)))
                    throw new InvalidDataException("Unrecognized sortie history.");
                rowIds = new HashSet<string>(loaded.Rows.Select(r => r.Id));
                if (rowIds.Count != loaded.Rows.Count) throw new InvalidDataException("Duplicate sortie identities in history.");
                history = loaded;
                foreach (var row in history.Rows.Where(r => r.Delta == null && r.Note == Unmeasured)) {
                    row.Note = Offline;
                    dirty = true;
                }
                revision++;
                return true;
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is InvalidDataException ||
                ex is InvalidOperationException || ex is ArgumentException || ex is FormatException || ex is OverflowException)
            {
                SetStatus("Could not read bms-sorties.json. Tracking is paused. " + ex.Message);
                return false;
            }
        }

        private void Save()
        {
            if (!dirty) return;
            Launcher.WriteAtomically(historyPath, Encoding.UTF8.GetBytes(json.Serialize(history)));
            dirty = false;
        }

        public void SetGrade(string id, string grade)
        {
            if (!Grades.Contains(grade)) throw new ArgumentException("Choose a Falcon mission grade.");
            lock (gate)
            {
                if (!LoadHistory()) throw new IOException(status);
                var row = history.Rows.FirstOrDefault(r => r.Id == id) ?? throw new ArgumentException("Sortie not found.");
                if (row.Grade == grade) return;
                var old = row.Grade;
                row.Grade = grade;
                dirty = true;
                try { Save(); }
                catch { row.Grade = old; throw; }
                revision++;
            }
        }

        private void SetStatus(string value)
        {
            if (status != value) { status = value; revision++; }
        }

        public void Poll(string falconRoot) => Sample(falconRoot, DateTime.UtcNow, false, SelectedGameRunning);
        public void Analyze(string falconRoot) => Sample(falconRoot, DateTime.UtcNow, true, SelectedGameRunning);

        internal void PollAt(string falconRoot, DateTime now) => Sample(falconRoot, now, false, null);
        internal void SampleSessionAt(string falconRoot, DateTime now, bool running) => Sample(falconRoot, now, false, root => running);

        private void Sample(string falconRoot, DateTime now, bool force, Func<string, bool?> gameRunning)
        {
            lock (polling)
            {
                lock (gate) { if (!LoadHistory()) return; Save(); }
                string root = string.IsNullOrWhiteSpace(falconRoot) ? null : Path.GetFullPath(falconRoot).TrimEnd('\\', '/');
                string pilot = BmsSortieInputs.ResolveCallsign(root);
                if (pilot == null)
                {
                    lock (gate)
                    {
                        if (pending != null) EndPending(Offline);
                        source = null;
                        SetStatus(root == null ? "Set the Falcon BMS installation folder to track campaign points." :
                            "Waiting for the active BMS pilot and logbook.");
                        Save();
                    }
                    return;
                }

                bool starting = source == null || !Same(source.Root, root) || !Same(source.Callsign, pilot) ||
                    now < lastPoll || now - lastPoll > PairingWindow;
                if (starting)
                {
                    lock (gate)
                    {
                        if (pending != null) EndPending(Offline);
                        source = history.Sources.FirstOrDefault(s => Same(s.Root, root) && Same(s.Callsign, pilot));
                        if (source == null) {
                            source = new Source { Root = root, Callsign = pilot };
                            history.Sources.Add(source);
                            dirty = true;
                        }
                    }
                    previous = null;
                    candidate = null;
                    debriefReady = false;
                    baselineHeaders = 0;
                    sawGame = false;
                    quietWhileClosed = null;
                }
                lastPoll = now;

                BmsScoreSample book = null;
                BmsDebriefRecord[] debrief = null;
                string inputError = null;
                try {
                    var sample = BmsSortieInputs.ReadLogbook(root, pilot);
                    if (candidate != null && sample.Missions == candidate.Missions && sample.TotalScore == candidate.TotalScore)
                        book = sample;
                    candidate = sample;
                }
                catch (Exception ex) when (InputError(ex)) { candidate = null; inputError = "Waiting for a readable pilot logbook."; }
                bool debriefOk = true;
                bool debriefChanged = false;
                int headers = 0;
                try
                {
                    var file = new FileInfo(Path.Combine(root, "User", "Briefings", "debrief.txt"));
                    long length = file.Exists ? file.Length : -1;
                    var write = file.LastWriteTimeUtc;
                    if (force || !debriefReady || length != debriefLength || write != debriefWrite || now - lastDebriefScan >= TimeSpan.FromSeconds(30))
                    {
                        var records = BmsSortieInputs.ReadDebrief(root, pilot, out headers);
                        file.Refresh();
                        if ((file.Exists ? file.Length : -1) != length || file.LastWriteTimeUtc != write)
                            throw new IOException("The debrief changed during the read.");
                        debrief = records;
                        debriefChanged = length != debriefLength || write != debriefWrite;
                        if (length < debriefLength) baselineHeaders = 0;
                        debriefLength = length; debriefWrite = write; lastDebriefScan = now;
                    }
                }
                catch (Exception ex) when (InputError(ex)) { debriefOk = false; inputError = "Waiting for a readable debrief."; }

                // Most polls need only the two files. A confirmed game boundary allows recovery
                // from a permanently missing logbook update or debrief.
                bool? running = source.HasUnmatchedUpdates ? gameRunning?.Invoke(root) : null;
                lock (gate)
                {
                    bool interrupted = (previous != null && now - lastScoreRead > PairingWindow) ||
                        (debriefReady && now - lastDebriefRead > PairingWindow);
                    string gap = null;
                    var added = NewDebriefs(debrief, out bool rotated, out bool oldTail);
                    bool baseline = previous == null || !debriefReady;
                    if (rotated) gap = "The debrief file changed without a shared record.";
                    else if (interrupted || baseline || oldTail) gap = Offline;
                    else if (pending != null && now - pending.Started > PairingWindow)
                        gap = "A campaign logbook update or debrief was missing within the observation window.";
                    else if (pending == null && source.Balance != 0) gap = "A previous sortie is missing its matching logbook update or debrief.";
                    // Keep unmatched counts across restarts/timeouts, without carrying a score that
                    // could be given to a different sortie when the missing half finally arrives.
                    int missions = (book?.Missions - source.Missions) ?? 0;
                    if (missions != 0 || added.Count != 0) {
                        source.Balance = missions < 0 ? 0 : source.Balance + missions - added.Count;
                        dirty = true;
                    }
                    if (book != null && source.Missions.HasValue && missions == 0 && book.TotalScore != source.TotalScore)
                    {
                        // This can be either a late correction to the last measurement or the
                        // next sortie's score arriving ahead of its mission counter.
                        source.ScoreChangedWithoutMission = true;
                        SetGap(ScoreCorrection);
                        if (source.LastMeasuredId != null && now.Ticks >= source.MeasuredTicks &&
                            now.Ticks - source.MeasuredTicks <= PairingWindow.Ticks) {
                            var row = history.Rows.FindLast(r => r.Id == source.LastMeasuredId);
                            if (row != null && row.TotalScoreAfter == source.TotalScore) {
                                row.Delta = null; row.TotalScoreBefore = null; row.TotalScoreAfter = null;
                                row.Note = ScoreCorrection;
                                dirty = true; revision++;
                            }
                        }
                        source.LastMeasuredId = null;
                    }
                    if (source.ScoreChangedWithoutMission) {
                        gap = gap ?? ScoreCorrection;
                        if (missions != 0) source.ScoreChangedWithoutMission = false;
                    }
                    if (missions != 0) source.LastMeasuredId = null;
                    if (gap != null)
                    {
                        foreach (var row in added) row.Note = gap;
                        if (pending != null || added.Count != 0 || rotated || missions != 0) EndPending(gap);
                    }
                    else Correlate(added, book, now, debriefOk);

                    bool stable = book != null && book.Missions == source.Missions && book.TotalScore == source.TotalScore
                        && debriefOk && !debriefChanged && added.Count == 0;
                    CheckSessionBoundary(running, stable, now);
                    if (book != null) {
                        if (book.Missions != source.Missions || book.TotalScore != source.TotalScore) {
                            source.Missions = book.Missions; source.TotalScore = book.TotalScore; dirty = true;
                        }
                        previous = book; lastScoreRead = now;
                    }
                    if (debriefOk) {
                        if (!debriefReady || rotated) baselineHeaders = headers;
                        debriefReady = true; lastDebriefRead = now;
                    }
                    SetStatus((inputError ?? ("Tracking " + pilot + ".")) + (source.Gap == null ? "" : " Last gap: " + source.Gap));
                    Save();
                }
            }
        }

        private static bool Same(string x, string y) => string.Equals(x, y, StringComparison.OrdinalIgnoreCase);
        private static bool InputError(Exception ex) => ex is IOException || ex is InvalidDataException || ex is UnauthorizedAccessException;

        private static bool? SelectedGameRunning(string root)
        {
            try
            {
                var games = Process.GetProcessesByName("Falcon BMS");
                if (games.Length == 0) return false;
                try {
                    foreach (var game in games)
                        if (game.MainModule?.FileName?.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) == true)
                            return true;
                }
                finally { foreach (var game in games) game.Dispose(); }
            }
            catch (Exception ex) when (ex is InvalidOperationException || ex is Win32Exception || ex is UnauthorizedAccessException) { }
            return null; // Another installation or an unreadable process cannot establish a boundary.
        }

        private void CheckSessionBoundary(bool? running, bool stable, DateTime now)
        {
            bool quiet = quietWhileClosed.HasValue && now - quietWhileClosed.Value >= TimeSpan.FromSeconds(5);
            if (source.HasUnmatchedUpdates && stable && quiet && (running == true || (running == false && sawGame))) {
                EndPending("Started a new baseline after a Falcon BMS session boundary.");
                source.Balance = 0;
                source.ScoreChangedWithoutMission = false;
                dirty = true;
            }
            if (!source.HasUnmatchedUpdates) { sawGame = false; quietWhileClosed = null; return; }
            if (running == true) sawGame = true;
            if (running == false && stable) quietWhileClosed = quietWhileClosed ?? now;
            else quietWhileClosed = null;
        }

        private List<BmsSortieRow> NewDebriefs(BmsDebriefRecord[] records, out bool rotated, out bool oldTail)
        {
            rotated = false;
            oldTail = false;
            var added = new List<BmsSortieRow>();
            if (records == null) return added; // Unchanged, or retrying a busy file.
            int first = records.Length;
            if (source.DebriefInitialized && records.Length > 0)
            {
                first = source.LastId == null ? 0 : Array.FindIndex(records, r => r.Index == source.LastIndex && r.Id == source.LastId) + 1;
                if (first == 0 && source.LastId != null) first = Array.FindIndex(records, r => r.Id == source.LastId) + 1;
                if (first == 0 && source.LastId != null) {
                    rotated = true;
                    // A restored or rotated file may contain older flights from before tracking started.
                    first = Array.FindIndex(records, r => string.CompareOrdinal(r.Timestamp, source.LastTimestamp) > 0);
                    if (first < 0) return added;
                }
            }
            if (!source.DebriefInitialized) { source.DebriefInitialized = true; dirty = true; }
            var seen = new HashSet<string>(records.Take(first).Select(r => r.Id));
            for (int i = first; i < records.Length; i++)
            {
                var record = records[i];
                if (!record.Campaign || !seen.Add(record.Id) || !rowIds.Add(record.Id)) continue;
                var row = new BmsSortieRow { Id = record.Id, Timestamp = record.Timestamp, Callsign = record.Callsign,
                    FlightId = record.FlightId, MissionType = record.MissionType, Note = Unmeasured };
                oldTail |= record.Index < baselineHeaders;
                history.Rows.Add(row); added.Add(row); source.LatestId = row.Id; dirty = true; revision++;
            }
            var last = records.LastOrDefault();
            if (last != null && (source.LastId != last.Id || source.LastIndex != last.Index)) {
                source.LastId = last.Id; source.LastIndex = last.Index;
                source.LastTimestamp = records.Max(r => r.Timestamp);
                dirty = true;
            }
            return added;
        }

        private void Correlate(List<BmsSortieRow> added, BmsScoreSample book, DateTime now, bool debriefOk)
        {
            int missions = book == null ? 0 : book.Missions - previous.Missions;
            if (added.Count == 0 && missions == 0 && pending == null) return;

            if (pending == null) pending = new Pending { Started = now };
            pending.Rows.AddRange(added);
            if (missions > 0)
            {
                if (pending.Missions == 0) pending.Before = previous.TotalScore;
                pending.Missions += missions;
                pending.After = book.TotalScore;
            }
            else if (missions < 0) pending.Gap = "The campaign mission count decreased.";
            if (pending.Rows.Count > 1 || pending.Missions > 1) pending.Gap = Ambiguous;
            if (pending.Gap != null)
            {
                SetGap(pending.Gap);
                foreach (var row in pending.Rows) {
                    if (row.Note == pending.Gap) continue;
                    row.Note = pending.Gap; dirty = true; revision++;
                }
                // Consume the entire ambiguous group, including debriefs that arrive after a multi-mission jump.
                if (pending.Rows.Count > 0 && (missions < 0 || pending.Rows.Count == pending.Missions)) pending = null;
            }
            else if (book != null && debriefOk && pending.Rows.Count == 1 && pending.Missions == 1)
            {
                var row = pending.Rows[0];
                row.TotalScoreBefore = pending.Before;
                row.TotalScoreAfter = pending.After;
                row.Delta = (long)pending.After - pending.Before;
                row.Note = null;
                source.LastMeasuredId = row.Id; source.MeasuredTicks = now.Ticks;
                dirty = true; revision++;
                pending = null;
            }
        }

        private void SetGap(string message)
        {
            if (source.Gap != message) { source.Gap = message; dirty = true; }
        }

        private void EndPending(string gap)
        {
            SetGap(gap);
            if (pending == null) return;
            foreach (var row in pending.Rows) { row.Note = gap; dirty = true; revision++; }
            pending = null;
        }
    }
}
