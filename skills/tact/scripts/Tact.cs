// Build with the 64-bit .NET Framework csc.exe /optimize+ /platform:x64 Tact.cs
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Management;
using System.Collections.Generic;
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;
using System.Text;

internal static class Tact
{
    [StructLayout(LayoutKind.Sequential)]
    struct Accounting {
        public long user, kernel, periodUser, periodKernel;
        public uint faults, processes, active, terminated;
    }
    const uint JOB_OBJECT_LIMIT_PRIORITY_CLASS = 0x20;
    const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000;
    const int JobObjectExtendedLimitInformation = 9;

    // JOBOBJECT_EXTENDED_LIMIT_INFORMATION starts with the basic limits.
    [StructLayout(LayoutKind.Sequential)]
    struct Limits {
        public long processTime, jobTime;
        public uint flags;
        public UIntPtr minWorkingSet, maxWorkingSet;
        public uint active;
        public UIntPtr affinity;
        public uint priority, schedulingClass;
        // IO_COUNTERS followed by four SIZE_T fields.
        public ulong readOperations, writeOperations, otherOperations;
        public ulong readBytes, writeBytes, otherBytes;
        public UIntPtr processMemoryLimit, jobMemoryLimit, peakProcessMemoryUsed, peakJobMemoryUsed;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct CpuRate { public uint flags, rate; }
    [StructLayout(LayoutKind.Sequential)]
    struct Memory {
        public uint length, load;
        public ulong physical, available, page, availablePage, address, availableAddress, extended;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct LastInput { public uint size, time; }

    const string K = "kernel32.dll";
    [DllImport(K, SetLastError=true)] static extern IntPtr CreateJobObject(IntPtr security, string name);
    [DllImport(K, SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport(K, SetLastError=true)] static extern bool TerminateJobObject(IntPtr job, uint exitCode);
    [DllImport(K, SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref Limits info, int length);
    [DllImport(K, SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref CpuRate info, int length);
    [DllImport(K, SetLastError=true)] static extern bool QueryInformationJobObject(IntPtr job, int kind, out Accounting info, int length, IntPtr returned);
    [DllImport(K, SetLastError=true)] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport(K, SetLastError=true)] static extern bool GlobalMemoryStatusEx(ref Memory status);
    [DllImport(K)] static extern uint GetTickCount();
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput input);

    [StructLayout(LayoutKind.Sequential)]
    struct IOCounts {
        public ulong reads, writes, other, readBytes, writtenBytes, otherBytes;
    }
    [DllImport(K, SetLastError=true)] static extern bool QueryInformationJobObject(IntPtr job, int kind, [Out] long[] ids, int length, IntPtr returned);
    [DllImport(K)] static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool member);
    [DllImport(K)] static extern bool GetProcessIoCounters(IntPtr process, out IOCounts counters);
    [DllImport("ntdll.dll")] static extern int NtQueryInformationProcess(IntPtr process, int kind, out int value, int size, IntPtr length);
    [DllImport("ntdll.dll")] static extern int NtSetInformationProcess(IntPtr process, int kind, ref int value, int size);
    [DllImport("gdi32.dll")] static extern int D3DKMTGetProcessSchedulingPriorityClass(IntPtr process, out int priority);
    [DllImport("gdi32.dll")] static extern int D3DKMTSetProcessSchedulingPriorityClass(IntPtr process, int priority);

    const int SampleMs = 2000;
    [Flags] enum Heavy { None = 0, Ram = 1, Gpu = 2, IO = 4 }
    // The launcher is a job member. Leave its sole, non-inheritable handle
    // open until process exit; closing it earlier would kill the launcher too.
    static IntPtr job;
    const string HeavyOwner = "TACT_HEAVY_OWNER";
    static void Check(bool ok) {
        if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());
    }
    static void SetCap(int hundredths) {
        // JobObjectCpuRateControlInformation: ENABLE | HARD_CAP, in hundredths of a percent.
        var rate = new CpuRate { flags = 1 | 4, rate = (uint)hundredths };
        Check(SetInformationJobObject(job, 15, ref rate, Marshal.SizeOf(rate)));
    }
    struct Sample {
        public long total, idle, task;
        public int freeMiB, totalMiB;
        public uint processes;
        public bool interactive;
    }
    static Memory ReadMemory() {
        var m = new Memory { length = (uint)Marshal.SizeOf(typeof(Memory)) };
        Check(GlobalMemoryStatusEx(ref m));
        return m;
    }
    static int Available(Memory m) { return (int)(Math.Min(m.available, m.availablePage) >> 20); }
    static int Reserve(int totalMiB) { return Math.Min(2048, totalMiB / 10); }

    static Sample Read() {
        long idle, kernel, user;
        Accounting a;
        var m = ReadMemory();
        var input = new LastInput { size = (uint)Marshal.SizeOf(typeof(LastInput)) };
        Check(GetSystemTimes(out idle, out kernel, out user));
        Check(QueryInformationJobObject(job, 1, out a, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero));
        return new Sample {
            total = kernel + user, idle = idle, task = a.user + a.kernel,
            freeMiB = Available(m), totalMiB = (int)(m.physical >> 20), processes = a.active,
            interactive = !GetLastInputInfo(ref input) || unchecked(GetTickCount() - input.time) < 20000
        };
    }

    // One seat per live task, plus a common CPU budget in 5-point units.
    // The empty file is opened read-only. Windows releases all leases on exit.
    sealed class Pool : IDisposable {
        const int Seats = 64, Stride = 101, FirstUnit = (Seats + 1) * Stride, End = FirstUnit + 18;
        readonly FileStream file = File.OpenRead(Path.ChangeExtension(typeof(Tact).Assembly.Location, ".pool"));
        [DllImport(K, SetLastError=true)] static extern bool LockFile(SafeFileHandle file, int offset, int high, int length, int upper);
        [DllImport(K, SetLastError=true)] static extern bool UnlockFile(SafeFileHandle file, int offset, int high, int length, int upper);
        int seat, used, budget, previous, older;
        public int Count, Share;
        public bool Leader;
        bool Take(int offset, int length = 1) {
            if (LockFile(file.SafeFileHandle, offset, 0, length, 0)) return true;
            int error = Marshal.GetLastWin32Error();
            if (error != 33) throw new Win32Exception(error);
            return false;
        }
        void Release(int offset, int length = 1) {
            Check(UnlockFile(file.SafeFileHandle, offset, 0, length, 0));
        }
        bool Held(int offset) {
            if (!Take(offset)) return true;
            Release(offset);
            return false;
        }
        // Windows reports per-process GPU counters. Sum clients of the same
        // physical engine, then take the busiest engine, never the sum of engines.
        static int Load(bool gpu, Dictionary<int,int> clients = null) {
            string query = gpu
                ? "SELECT Name,UtilizationPercentage FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine"
                : "SELECT Name,PercentIdleTime FROM Win32_PerfFormattedData_PerfDisk_PhysicalDisk";
            if (clients != null) query += " WHERE UtilizationPercentage > 0";
            int peak = -1;
            try {
                using (var search = new ManagementObjectSearcher(query)) {
                    search.Options.Timeout = TimeSpan.FromSeconds(2);
                    var engines = new Dictionary<string,int>();
                    using (var rows = search.Get())
                    foreach (ManagementObject row in rows) using (row) {
                        string name = row["Name"] as string;
                        if (name == null || name == "_Total") continue;
                        object value = row[gpu ? "UtilizationPercentage" : "PercentIdleTime"];
                        if (value == null || Convert.ToDouble(value) > 100) continue;
                        int percent = Convert.ToInt32(value);
                        if (gpu) {
                            int pos = name.IndexOf("_luid_", StringComparison.Ordinal);
                            if (pos < 0) continue;
                            int pid;
                            if (clients != null && pos > 4 && int.TryParse(name.Substring(4, pos - 4), out pid)) {
                                int old;
                                clients.TryGetValue(pid, out old);
                                clients[pid] = Math.Max(old, percent);
                            }
                            string key = name.Substring(pos);
                            int used;
                            engines.TryGetValue(key, out used);
                            percent = engines[key] = Math.Min(100, used + percent);
                        } else percent = 100 - percent;
                        peak = Math.Max(peak, percent);
                    }
                }
            } catch (TimeoutException) { return -1; }
              catch (ManagementException) { return -1; }
              catch (UnauthorizedAccessException) { return -1; }
              catch (COMException) { return -1; }
            return peak;
        }
        static int Measure(Heavy kind, bool trace) {
            int load = Load(kind == Heavy.Gpu);
            if (trace) Console.Error.WriteLine("load.{0}={1}", kind, load < 0 ? "unknown" : load + "%");
            return load;
        }
        // Wait without holding CPU shares or partial reservations.
        public bool Acquire(Heavy needed, bool trace) {
            bool waiting = false;
            var pressure = new Stopwatch();
            while (true) {
                var memory = ReadMemory();
                string busy = null;
                if (Available(memory) < Reserve((int)(memory.physical >> 20))) busy = "low memory";
                if (busy == null && (needed & Heavy.IO) != 0 && Measure(Heavy.IO, trace) >= 90)
                    busy = "disk busy";
                if (busy == null && (needed & Heavy.Gpu) != 0 && Measure(Heavy.Gpu, trace) >= 90)
                    busy = "GPU busy";
                if (busy != null) {
                    if (!pressure.IsRunning) {
                        Console.Error.WriteLine("Tact: {0}, waiting up to 60s before starting.", busy);
                        pressure.Start();
                    }
                    if (pressure.ElapsedMilliseconds >= 60000) {
                        Console.Error.WriteLine("Tact: {0}. Command not started.", busy);
                        return false;
                    }
                    System.Threading.Thread.Sleep(SampleMs);
                    continue;
                }
                pressure.Reset();
                if (needed == Heavy.None) return true;

                int mask = (int)needed, held = 0;
                for (int bit = 1; bit <= mask; bit <<= 1) {
                    if ((mask & bit) == 0) continue;
                    if (!Take(End + bit)) break;
                    held |= bit;
                }
                if (held == mask) {
                    reserved = needed;
                    if (trace) Console.Error.WriteLine("acquired={0}", needed);
                    return true;
                }
                for (int bit = 1; bit <= mask; bit <<= 1)
                    if ((held & bit) != 0) Release(End + bit);
                // A nested launcher cannot wait for slots held by its own ancestors.
                if (string.Equals(Environment.GetEnvironmentVariable(HeavyOwner),
                        typeof(Tact).Assembly.Location, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("Nested Tact resource wait: put all heavy flags on the outer launcher.");
                if (trace && !waiting) Console.Error.WriteLine("waiting={0}", needed);
                waiting = true;
                System.Threading.Thread.Sleep(SampleMs);
            }
        }
        // Explicit reservations can wait before launch. A running job never
        // waits on a lock: it advertises its active phases and yields via the OS.
        Heavy reserved, active;
        void Mark(Heavy kind, bool used) {
            if ((reserved & kind) != 0) return;
            int offset = End + (int)kind;
            if (!used && (active & kind) != 0) {
                Release(offset);
                active &= ~kind;
            } else if (used && (active & kind) == 0 && Take(offset)) active |= kind;
        }
        sealed class Client {
            public IOCounts last;
            public bool ioLow, gpuLow;
        }
        Dictionary<int,Client> clients = new Dictionary<int,Client>();
        static readonly int launcher = Process.GetCurrentProcess().Id;

        // Only lower normal priority, and only undo our own change.
        static void Priority(IntPtr handle, bool gpu, bool lower, ref bool changed, bool trace) {
            if (changed == lower) return;
            const int ProcessIoPriority = 33;
            int current;
            int rc = gpu ? D3DKMTGetProcessSchedulingPriorityClass(handle, out current)
                : NtQueryInformationProcess(handle, ProcessIoPriority, out current, 4, IntPtr.Zero);
            string kind = gpu ? "gpu" : "io";
            if (rc != 0) {
                if (trace) Console.Error.WriteLine("query.{0}=0x{1:X8}", kind, rc);
                return;
            }
            if (current != (changed ? 1 : 2)) {
                if (trace) Console.Error.WriteLine("preserved.{0}={1}", kind, current);
                changed = false;
                return;
            }
            int target = lower ? 1 : 2;
            rc = gpu ? D3DKMTSetProcessSchedulingPriorityClass(handle, target)
                : NtSetInformationProcess(handle, ProcessIoPriority, ref target, 4);
            if (rc == 0) changed = lower;
            else if (trace) Console.Error.WriteLine("set.{0}=0x{1:X8}", kind, rc);
        }

        public void Devices(uint count, double elapsed, bool trace) {
            // JobObjectBasicProcessIdList starts with two DWORDs, then x64 PIDs.
            var ids = new long[count + 16];
            if (!QueryInformationJobObject(job, 3, ids, ids.Length * 8, IntPtr.Zero)) return;
            var gpu = new Dictionary<int,int>();
            bool measured = Load(true, gpu) >= 0;
            var live = new Dictionary<int,Client>();
            bool ioActive = false, gpuActive = false;
            for (int i = 1; i <= (ids[0] >> 32); i++) {
                int pid = (int)ids[i];
                if (pid == launcher) continue;
                try {
                    using (var process = Process.GetProcessById(pid)) {
                        IntPtr handle = process.Handle;
                        bool member;
                        if (!IsProcessInJob(handle, job, out member) || !member) continue;
                        Client c;
                        if (!clients.TryGetValue(pid, out c)) c = new Client();
                        live[pid] = c;
                        IOCounts io;
                        double rate = -1;
                        bool reading = false;
                        if (GetProcessIoCounters(handle, out io)) {
                            double bytes = (double)io.readBytes + io.writtenBytes - c.last.readBytes - c.last.writtenBytes;
                            double ops = (double)io.reads + io.writes - c.last.reads - c.last.writes;
                            rate = bytes / elapsed / 1048576;
                            reading = rate >= (c.ioLow ? 2 : 4) || ops / elapsed >= (c.ioLow ? 256 : 512);
                            c.last = io;
                        }
                        int percent;
                        gpu.TryGetValue(pid, out percent);
                        bool rendering = measured && percent >= (c.gpuLow ? 5 : 10);
                        ioActive |= reading;
                        gpuActive |= rendering;
                        Priority(handle, false, reading, ref c.ioLow, trace);
                        Priority(handle, true, rendering, ref c.gpuLow, trace);
                        if (trace && (live.Count == 1 || reading || rendering || c.ioLow || c.gpuLow))
                            Console.Error.WriteLine("pid={0} io={1:F1}MiB/s gpu={2} ioLow={3} gpuLow={4}",
                                pid, rate, measured ? percent + "%" : "unknown", c.ioLow, c.gpuLow);
                    }
                } catch (ArgumentException) { } // Child exited during sampling.
                  catch (InvalidOperationException) { }
                  catch (Win32Exception) { }
            }
            clients = live;
            var prior = active;
            Mark(Heavy.IO, ioActive);
            Mark(Heavy.Gpu, gpuActive);
            if (trace && prior != active) Console.Error.WriteLine("devices={0}", active);
        }

        // Amounts are in hundredths of machine CPU. Each seat also holds its
        // latest request and current reservation, separate from the usage meter.
        const int Full = 10000;
        static int RequestSlot(int peer) { return Full + (peer / Stride) * 2 * Full; }
        int last = Full, prior = Full;
        public int Request { get; private set; }
        readonly int[] requests = new int[Seats];

        void Report(int offset, int from, int to) {
            if (from == to) return;
            if (from > 0) Release(offset, from);
            if (to > 0 && !Take(offset, to)) throw new IOException("CPU seat is in use");
        }
        int ReadAmount(int offset, int max) {
            int low = 0, high = max + 1;
            while (high - low > 1) {
                int mid = (low + high) / 2;
                if (Held(offset + mid - 1)) low = mid;
                else high = mid;
            }
            return low;
        }
        int Demand(double own) {
            // A task near its limit may be throttled. Let it compete for all spare CPU.
            int measured = (int)Math.Round(own * 100);
            // Reserve 25% headroom plus half a point. Round to quarter points to avoid churn.
            int wanted = measured * 5 >= Share * 4 ? Full : 50 + ((measured + 10) / 20) * 25;
            return Median(Math.Min(Full, wanted), ref last, ref prior);
        }
        // Max-min fairness: satisfy small requests first, then split what remains.
        static int Allocate(int total, int mine, int[] needs, int count) {
            Array.Sort(needs, 0, count);
            int left = total;
            for (int i = 0; i < count; i++) {
                int fair = left / (count - i);
                if (needs[i] >= fair) return Math.Min(mine, fair);
                left -= needs[i];
            }
            // No one is throttled. Keep the unused capacity available for bursts.
            return mine + left / count;
        }
        void Publish(int limit) {
            if (Leader) Release(FirstUnit + budget / 5);
            budget = limit;
            int first = FirstUnit + budget / 5;
            if (!Take(first)) throw new IOException("CPU pool is in use");
            Leader = true;
        }
        // Median of three budget estimates rejects a single spike in either direction.
        static int Median(int estimate, ref int previous, ref int older) {
            int middle = estimate + previous + older - Math.Min(estimate, Math.Min(previous, older))
                - Math.Max(estimate, Math.Max(previous, older));
            older = previous;
            previous = estimate;
            return middle;
        }
        public int Sync(Sample now, double busy, double own) {
            while (!Take(0)) System.Threading.Thread.Sleep(1);
            try {
                bool joining = seat == 0;
                if (joining) {
                    for (int i = 1; i <= Seats; i++) if (Take(i * Stride)) { seat = i * Stride; break; }
                    if (seat == 0) throw new IOException("All CPU pool seats are occupied");
                }
                int current = Math.Min(100, Math.Max(0, (int)Math.Round(own)));
                Report(seat + 1, used, current);
                used = current;
                int wanted = joining ? Full : Demand(own);
                Report(RequestSlot(seat), Request, wanted);
                Request = wanted;
                if (!Leader) {
                    int unit = FirstUnit + 1;
                    while (unit < End && !Held(unit)) unit++;
                    if (unit == End) {
                        Publish(budget == 0 ? 25 : budget);
                        older = previous = budget;
                    } else budget = (unit - FirstUnit) * 5;
                }
                Count = 1;
                double managed = own;
                int reserved = 0;
                requests[0] = Request;
                for (int peer = Stride; peer <= Seats * Stride; peer += Stride) {
                    if (peer == seat || !Held(peer)) continue;
                    if (Leader) managed += ReadAmount(peer + 1, 100);
                    requests[Count++] = ReadAmount(RequestSlot(peer), Full);
                    reserved += ReadAmount(RequestSlot(peer) + Full, Full);
                }
                if (Leader && !joining) {
                    int goal = now.interactive ? 65 : 85;
                    int estimate = goal - (int)Math.Round(Math.Max(0, busy - managed));
                    int floor = Reserve(now.totalMiB);
                    int normal = Math.Min(5120, now.totalMiB / 4);
                    int memory = 5 + (now.freeMiB - floor) * 80 / (normal - floor);
                    int next = Math.Min(goal, Median(Math.Max(5, Math.Min(memory, estimate)), ref previous, ref older));
                    if (next <= budget - 5 || next >= budget + 10) Publish((next + 2) / 5 * 5);
                }
                int total = budget * 100;
                int nextShare = Allocate(total, Request, requests, Count);
                // Borrow only released capacity. Give new jobs a small starting slice.
                int available = Math.Max(total - reserved, joining ? 100 : Share);
                nextShare = Math.Min(nextShare, available);
                if (joining && Count > 1) nextShare = Math.Min(500, nextShare);
                Report(RequestSlot(seat) + Full, Share, nextShare);
                Share = nextShare;
                return budget;
            } finally { Release(0); }
        }
        public void Dispose() { file.Dispose(); }
    }

    // Forward arguments to a Windows executable, including empty strings and quoted paths.
    static string Quote(string value) {
        // Native tools such as xcopy parse quoted switches as paths.
        if (value.Length > 0 && value.IndexOfAny(" \t\r\n\"&|<>()^".ToCharArray()) < 0) return value;
        var b = new StringBuilder("\"");
        int slashes = 0;
        foreach (char c in value) {
            if (c == '\\') { ++slashes; continue; }
            b.Append('\\', c == '"' ? 2 * slashes + 1 : slashes).Append(c);
            slashes = 0;
        }
        return b.Append('\\', slashes * 2).Append('"').ToString();
    }
    // cmd /s strips the outer pair. Quote each word separately and expand
    // literal percent signs once, without interpreting caller environment names.
    static ProcessStartInfo Batch(string[] args, int start) {
        var command = new StringBuilder("/d /v:off /s /c \"");
        for (int i = start; i < args.Length; i++) {
            string word = args[i];
            if (word.IndexOfAny(new char[] { '"', '\r', '\n' }) >= 0)
                throw new ArgumentException("Batch arguments cannot contain double quotes or line breaks. Use the underlying executable.");
            if (i > start) command.Append(' ');
            bool quote = word.Length == 0 || word.IndexOfAny(" \t&|<>()^%!,".ToCharArray()) >= 0;
            if (quote) command.Append('"');
            command.Append(word.Replace("%", "%TACT_PERCENT%"));
            if (quote) command.Append('"');
        }
        var info = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"),
            command.Append('"').ToString()) { UseShellExecute = false };
        info.EnvironmentVariables["TACT_PERCENT"] = "%";
        return info;
    }
    static int Run(string[] args) {
        bool trace = false;
        Heavy needed = Heavy.None;
        int start = 0;
        while (start < args.Length) {
            string flag = args[start];
            if (flag == "--trace") trace = true;
            else if (flag == "--ram") needed |= Heavy.Ram;
            else if (flag == "--gpu") needed |= Heavy.Gpu;
            else if (flag == "--io") needed |= Heavy.IO;
            else break;
            start++;
        }
        if (args.Length <= start) {
            Console.Error.WriteLine("Usage: Tact.exe [--trace] [--ram] [--gpu] [--io] executable [arguments...]");
            return 2;
        }
        // Only this launcher joins the new job. The calling shell stays outside.
        job = CreateJobObject(IntPtr.Zero, null);
        Check(job != IntPtr.Zero);
        var limits = new Limits {
            flags = JOB_OBJECT_LIMIT_PRIORITY_CLASS | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
            priority = (uint)ProcessPriorityClass.BelowNormal
        };
        Check(SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref limits, Marshal.SizeOf(limits)));
        using (var pool = new Pool()) {
            if (!pool.Acquire(needed, trace)) return 75;
            if (needed != Heavy.None)
                Environment.SetEnvironmentVariable(HeavyOwner, typeof(Tact).Assembly.Location);
            return Launch(args, start, trace, pool);
        }
    }
    static int Launch(string[] args, int start, bool trace, Pool pool) {
        Check(AssignProcessToJobObject(job, Process.GetCurrentProcess().Handle));
        Sample before = Read();
        pool.Sync(before, 0, 0);
        int cap = pool.Share;
        SetCap(cap);
        string file = args[start];
        ProcessStartInfo launch;
        if (file.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) || file.EndsWith(".bat", StringComparison.OrdinalIgnoreCase)) {
            launch = Batch(args, start);
        } else {
            var argv = new StringBuilder();
            for (int i = start + 1; i < args.Length; i++) {
                if (argv.Length > 0) argv.Append(' ');
                argv.Append(Quote(args[i]));
            }
            launch = new ProcessStartInfo(file, argv.ToString()) { UseShellExecute = false };
        }
        using (Process child = Process.Start(launch)) {
            try {
                return Watch(child, trace, pool, before, cap);
            } catch (Exception e) {
                // Stop the job while this process still owns the resource locks.
                try { Console.Error.WriteLine("Tact: " + e.Message); }
                finally { Check(TerminateJobObject(job, 1)); }
                return 1;
            }
        }
    }
    static int Watch(Process child, bool trace, Pool pool, Sample before, int cap) {
        var clock = Stopwatch.StartNew();
        bool exited = false;
        while (true) {
            if (exited) System.Threading.Thread.Sleep(SampleMs);
            else exited = child.WaitForExit(SampleMs);
            Sample now = Read();
            // Account for children that outlive their immediate parent.
            if (exited && now.processes == 1) break;
            double interval = now.total - before.total;
            if (interval <= 0) continue;
            double own = 100 * (now.task - before.task) / interval;
            double busy = 100 * (1 - (now.idle - before.idle) / interval);
            double elapsed = clock.Elapsed.TotalSeconds;
            clock.Restart();
            pool.Devices(now.processes, elapsed, trace);
            before = now;
            int budget = pool.Sync(now, busy, own);
            if (cap != pool.Share) { cap = pool.Share; SetCap(cap); }
            if (trace) Console.Error.WriteLine("system={0:F1}% task={1:F1}% headroom={2}MiB active={3} pool={4}% tasks={5} leader={6} cap={7:F2}% processes={8} demand={9:F2}%",
                busy, own, now.freeMiB, now.interactive, budget, pool.Count, pool.Leader, cap / 100.0, now.processes - 1, pool.Request / 100.0);
        }
        return child.ExitCode;
    }
    static int Main(string[] args) {
        try { return Run(args); }
        catch (Exception e) { Console.Error.WriteLine("Tact: " + e.Message); return 1; }
    }
}
