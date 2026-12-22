using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace WinPerf
{
    public sealed class GuidResult { public uint Code; public string Value; }

    public static class Power
    {
        const string Dll = "powrprof.dll";
        [DllImport(Dll)] static extern uint PowerSettingAccessCheck(int accessor, IntPtr guid);
        [DllImport(Dll)] static extern uint PowerGetUserConfiguredACPowerMode(out Guid g);
        [DllImport(Dll)] static extern uint PowerGetUserConfiguredDCPowerMode(out Guid g);
        [DllImport(Dll)] static extern uint PowerSetUserConfiguredACPowerMode(ref Guid g);
        [DllImport(Dll)] static extern uint PowerGetEffectiveOverlayScheme(out Guid g);
        [DllImport(Dll)] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr p);
        [DllImport(Dll)] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid g);
        [DllImport(Dll)] static extern uint PowerDuplicateScheme(IntPtr root, ref Guid src, ref IntPtr dst);
        [DllImport(Dll)] static extern uint PowerDeleteScheme(IntPtr root, ref Guid g);
        [DllImport(Dll)] static extern uint PowerEnumerate(IntPtr root, IntPtr s, IntPtr sub, int acc, uint i, byte[] b, ref uint n);
        [DllImport(Dll)] static extern uint PowerEnumerate(IntPtr root, ref Guid s, IntPtr sub, int acc, uint i, byte[] b, ref uint n);
        [DllImport(Dll)] static extern uint PowerEnumerate(IntPtr root, ref Guid s, ref Guid sub, int acc, uint i, byte[] b, ref uint n);
        [DllImport(Dll)] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid s, ref Guid sub, ref Guid set, out uint v);
        [DllImport(Dll)] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid s, ref Guid sub, ref Guid set, out uint v);
        [DllImport(Dll)] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid s, ref Guid sub, ref Guid set, uint v);
        [DllImport(Dll, CharSet = CharSet.Unicode)] static extern uint PowerReadFriendlyName(IntPtr root, ref Guid s, IntPtr sub, IntPtr set, byte[] b, ref uint n);
        [DllImport(Dll, CharSet = CharSet.Unicode)] static extern uint PowerWriteFriendlyName(IntPtr root, ref Guid s, IntPtr sub, IntPtr set, byte[] b, uint n);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

        [StructLayout(LayoutKind.Sequential)]
        struct SYSTEM_POWER_STATUS { public byte AC, Battery, Percent, SystemFlag; public uint Life, Full; }
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS s);

        static readonly Guid NoSubgroup = new Guid("fea3413e-7e05-4911-9a71-700331f1c294");
        static readonly Guid Processor = new Guid("54533251-82be-4824-96c1-47b60b740d00");

        static GuidResult R(uint code, Guid g) { return new GuidResult { Code = code, Value = code == 0 ? g.ToString("D") : null }; }

        public static uint AccessCheck(int accessor) { return PowerSettingAccessCheck(accessor, IntPtr.Zero); }
        public static GuidResult GetAcMode() { Guid g; uint r = PowerGetUserConfiguredACPowerMode(out g); return R(r, g); }
        public static GuidResult GetDcMode() { Guid g; uint r = PowerGetUserConfiguredDCPowerMode(out g); return R(r, g); }
        public static GuidResult GetEffective() { Guid g; uint r = PowerGetEffectiveOverlayScheme(out g); return R(r, g); }
        public static uint SetAcMode(Guid g) { return PowerSetUserConfiguredACPowerMode(ref g); }
        public static GuidResult GetActive()
        {
            IntPtr p; uint r = PowerGetActiveScheme(IntPtr.Zero, out p);
            if (r != 0) return R(r, Guid.Empty);
            if (p == IntPtr.Zero) return R(13, Guid.Empty);
            try { return R(0, Marshal.PtrToStructure<Guid>(p)); } finally { LocalFree(p); }
        }
        public static uint SetActive(Guid g) { return PowerSetActiveScheme(IntPtr.Zero, ref g); }
        public static uint Delete(Guid g) { return PowerDeleteScheme(IntPtr.Zero, ref g); }
        public static uint Duplicate(Guid src, Guid dst)
        {
            // A non-null destination pointer makes Windows use the GUID we chose and journaled beforehand.
            IntPtr mem = Marshal.AllocHGlobal(16);
            try { Marshal.StructureToPtr(dst, mem, false); IntPtr p = mem; return PowerDuplicateScheme(IntPtr.Zero, ref src, ref p); }
            finally { Marshal.FreeHGlobal(mem); }
        }
        public static uint WriteProcessorAc(Guid scheme, Guid setting, uint value)
        {
            Guid sub = Processor; return PowerWriteACValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, value);
        }
        public static uint SetName(Guid scheme, string name)
        {
            byte[] b = System.Text.Encoding.Unicode.GetBytes(name + "\0");
            return PowerWriteFriendlyName(IntPtr.Zero, ref scheme, IntPtr.Zero, IntPtr.Zero, b, (uint)b.Length);
        }
        public static string GetName(Guid scheme)
        {
            byte[] b = new byte[2048]; uint n = (uint)b.Length;
            uint r = PowerReadFriendlyName(IntPtr.Zero, ref scheme, IntPtr.Zero, IntPtr.Zero, b, ref n);
            return r == 0 ? System.Text.Encoding.Unicode.GetString(b, 0, (int)n).TrimEnd('\0') : null;
        }
        public static List<string> Schemes()
        {
            var o = new List<string>(); var b = new byte[16];
            for (uint i = 0; ; i++)
            {
                uint n = 16; uint r = PowerEnumerate(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 16, i, b, ref n);
                if (r == 259) return o;
                if (r != 0) throw new InvalidOperationException("Enumerating power schemes failed, code " + r);
                o.Add(new Guid(b).ToString("D"));
            }
        }
        // Every setting, hidden ones included. "ac|dc"; an unreadable index is "E<code>", never zero.
        public static SortedDictionary<string, string> Indices(Guid s)
        {
            var o = new SortedDictionary<string, string>(StringComparer.Ordinal); var b = new byte[16];
            var subs = new List<Guid> { NoSubgroup };
            for (uint i = 0; ; i++)
            {
                uint n = 16; uint r = PowerEnumerate(IntPtr.Zero, ref s, IntPtr.Zero, 17, i, b, ref n);
                if (r == 259) break;
                if (r != 0) throw new InvalidOperationException("Enumerating subgroups failed, code " + r);
                var g = new Guid(b); if (!subs.Contains(g)) subs.Add(g);
            }
            foreach (var x in subs)
            {
                Guid sub = x;
                for (uint i = 0; ; i++)
                {
                    uint n = 16; uint r = PowerEnumerate(IntPtr.Zero, ref s, ref sub, 18, i, b, ref n);
                    if (r == 259) break;
                    if (r != 0) { o[sub.ToString("D") + "/enumeration"] = "E" + r + "|E" + r; break; }
                    var set = new Guid(b); uint a, d;
                    uint ra = PowerReadACValueIndex(IntPtr.Zero, ref s, ref sub, ref set, out a);
                    uint rd = PowerReadDCValueIndex(IntPtr.Zero, ref s, ref sub, ref set, out d);
                    o[sub.ToString("D") + "/" + set.ToString("D")] = (ra == 0 ? a.ToString() : "E" + ra) + "|" + (rd == 0 ? d.ToString() : "E" + rd);
                }
            }
            return o;
        }
        public static string Source()
        {
            SYSTEM_POWER_STATUS s; if (!GetSystemPowerStatus(out s)) return "Unknown";
            return s.AC == 1 ? "AC" : s.AC == 0 ? "DC" : "Unknown";
        }
        public static bool BatterySaver() { SYSTEM_POWER_STATUS s; return GetSystemPowerStatus(out s) && s.SystemFlag == 1; }
        public static List<string> MissingApis()
        {
            var missing = new List<string>(); IntPtr h, p;
            if (!NativeLibrary.TryLoad(Dll, typeof(Power).Assembly, DllImportSearchPath.System32, out h)) { missing.Add(Dll); return missing; }
            foreach (var n in new[] { "PowerSetUserConfiguredACPowerMode", "PowerGetUserConfiguredACPowerMode", "PowerGetUserConfiguredDCPowerMode",
                "PowerGetEffectiveOverlayScheme", "PowerDuplicateScheme", "PowerDeleteScheme", "PowerSetActiveScheme", "PowerWriteACValueIndex", "PowerSettingAccessCheck" })
                if (!NativeLibrary.TryGetExport(h, n, out p)) missing.Add(n);
            return missing;
        }
    }

    public sealed class Cpu { public int Id, Core, Llc, Efficiency; public bool Parked; }

    public static class CpuSets
    {
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetSystemCpuSetInformation(byte[] b, uint n, out uint ret, IntPtr process, uint flags);
        public static List<Cpu> Read()
        {
            uint n; GetSystemCpuSetInformation(null, 0, out n, IntPtr.Zero, 0);
            var b = new byte[n]; var o = new List<Cpu>();
            if (n == 0 || !GetSystemCpuSetInformation(b, n, out n, IntPtr.Zero, 0)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            for (int i = 0; i < n;)
            {
                int size = BitConverter.ToInt32(b, i); if (size <= 0) break;
                if (BitConverter.ToInt32(b, i + 4) == 0)
                    o.Add(new Cpu { Id = BitConverter.ToUInt16(b, i + 12) * 64 + b[i + 14], Core = b[i + 15], Llc = b[i + 16], Efficiency = b[i + 18], Parked = (b[i + 19] & 1) != 0 });
                i += size;
            }
            return o;
        }
    }

    // English counter paths, so localized Windows works. Counters that cannot be added are listed, not zeroed.
    public sealed class PdhQuery : IDisposable
    {
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQueryW(string src, IntPtr user, out IntPtr q);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr q, string path, IntPtr user, out IntPtr c);
        [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr q);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr c, uint fmt, ref uint size, out uint count, IntPtr buf);
        [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr q);
        IntPtr q; readonly Dictionary<string, IntPtr> counters = new Dictionary<string, IntPtr>();
        public readonly List<string> Missing = new List<string>();
        public PdhQuery(string[] paths)
        {
            uint r = PdhOpenQueryW(null, IntPtr.Zero, out q); if (r != 0) throw new InvalidOperationException("PdhOpenQuery 0x" + r.ToString("x"));
            foreach (var p in paths) { IntPtr c; if (PdhAddEnglishCounterW(q, p, IntPtr.Zero, out c) == 0) counters[p] = c; else Missing.Add(p); }
        }
        public uint Collect() { return PdhCollectQueryData(q); }
        public Dictionary<string, double> Get(string path)
        {
            var o = new Dictionary<string, double>(); IntPtr c; if (!counters.TryGetValue(path, out c)) return o;
            uint size = 0, count; uint r = PdhGetFormattedCounterArrayW(c, 0x200 | 0x8000, ref size, out count, IntPtr.Zero);
            if (r != 0x800007D2 || size == 0) return o;
            IntPtr buf = Marshal.AllocHGlobal((int)size);
            try
            {
                if (PdhGetFormattedCounterArrayW(c, 0x200 | 0x8000, ref size, out count, buf) != 0) return o;
                for (int i = 0; i < count; i++)
                {
                    IntPtr it = buf + i * 24;
                    if ((uint)Marshal.ReadInt32(it, 8) > 1) continue;
                    o[Marshal.PtrToStringUni(Marshal.ReadIntPtr(it))] = BitConverter.Int64BitsToDouble(Marshal.ReadInt64(it, 16));
                }
            }
            finally { Marshal.FreeHGlobal(buf); }
            return o;
        }
        public void Dispose() { if (q != IntPtr.Zero) { PdhCloseQuery(q); q = IntPtr.Zero; } }
    }

    public sealed class ParkingSample
    {
        public string Time; public Dictionary<string, bool> CpuSet = new Dictionary<string, bool>();
        public Dictionary<string, bool> Pdh = new Dictionary<string, bool>(); public List<string> Changed = new List<string>();
    }

    public static class Parking
    {
        const string Path = @"\Processor Information(*)\Parking Status";
        public static List<ParkingSample> Sample(int count, int intervalMs, bool load)
        {
            var o = new List<ParkingSample>(); bool stop = false; var threads = new List<Thread>();
            if (load) for (int i = 0; i < Environment.ProcessorCount; i++)
            { var t = new Thread(() => { while (!Volatile.Read(ref stop)) Thread.SpinWait(5000); }) { IsBackground = true, Priority = ThreadPriority.BelowNormal }; t.Start(); threads.Add(t); }
            try
            {
                using (var q = new PdhQuery(new[] { Path }))
                {
                    q.Collect();
                    for (int k = 0; k < count; k++)
                    {
                        Thread.Sleep(intervalMs);
                        var s = new ParkingSample { Time = DateTime.UtcNow.ToString("o") };
                        var before = CpuSets.Read(); uint rc = q.Collect(); var after = CpuSets.Read();
                        // A CPU whose flag moved around the PDH read has no unambiguous matched value.
                        var last = new Dictionary<int, bool>(); foreach (var c in after) last[c.Id] = c.Parked;
                        foreach (var c in before) { s.CpuSet[c.Id.ToString()] = c.Parked; bool v; if (!last.TryGetValue(c.Id, out v) || v != c.Parked) s.Changed.Add(c.Id.ToString()); }
                        if (rc == 0) foreach (var kv in q.Get(Path))
                        {
                            var p = kv.Key.Split(','); int g, n;
                            if (p.Length == 2 && int.TryParse(p[0], out g) && int.TryParse(p[1], out n)) s.Pdh[(g * 64 + n).ToString()] = kv.Value != 0;
                        }
                        o.Add(s);
                    }
                }
            }
            finally { Volatile.Write(ref stop, true); foreach (var t in threads) t.Join(); }
            return o;
        }
    }
}
