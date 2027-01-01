package engine

import win "core:sys/windows"

// psapi's, which core:sys/windows doesn't declare (kernel32 exports it as K32...)
@(private)
PROCESS_MEMORY_COUNTERS :: struct {
	cb:                         win.DWORD,
	PageFaultCount:             win.DWORD,
	PeakWorkingSetSize:         win.SIZE_T,
	WorkingSetSize:             win.SIZE_T,
	QuotaPeakPagedPoolUsage:    win.SIZE_T,
	QuotaPagedPoolUsage:        win.SIZE_T,
	QuotaPeakNonPagedPoolUsage: win.SIZE_T,
	QuotaNonPagedPoolUsage:     win.SIZE_T,
	PagefileUsage:              win.SIZE_T,
	PeakPagefileUsage:          win.SIZE_T,
}

@(private)
IO_COUNTERS :: struct {
	reads, writes, others, read_bytes, write_bytes, other_bytes: u64,
}

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system", private)
foreign kernel32 {
	GetProcessIoCounters :: proc(process: win.HANDLE, counters: ^IO_COUNTERS) -> win.BOOL ---
	K32GetProcessMemoryInfo :: proc(process: win.HANDLE, counters: ^PROCESS_MEMORY_COUNTERS, cb: win.DWORD) -> win.BOOL ---
}

// Resident memory (working set) in bytes.
@(private)
read_rss :: proc() -> int {
	counters := PROCESS_MEMORY_COUNTERS {
		cb = size_of(PROCESS_MEMORY_COUNTERS),
	}
	if !K32GetProcessMemoryInfo(win.GetCurrentProcess(), &counters, counters.cb) {
		return 0
	}
	return int(counters.WorkingSetSize)
}

// User + kernel CPU time of the process in 100 ns ticks.
@(private)
read_cpu_ticks :: proc() -> int {
	creation, exit, kernel, user: win.FILETIME
	if !win.GetProcessTimes(win.GetCurrentProcess(), &creation, &exit, &kernel, &user) {
		return 0
	}
	ticks :: proc(t: win.FILETIME) -> int {
		return int(u64(t.dwHighDateTime) << 32 | u64(t.dwLowDateTime))
	}
	return ticks(kernel) + ticks(user)
}

@(private)
cpu_ticks_per_second :: proc() -> int {
	return 10_000_000
}

// Bytes read from and written to files since the start
@(private)
read_file_bytes :: proc() -> (read, written: int) {
	counters: IO_COUNTERS
	if !GetProcessIoCounters(win.GetCurrentProcess(), &counters) {
		return
	}
	return int(counters.read_bytes), int(counters.write_bytes)
}
