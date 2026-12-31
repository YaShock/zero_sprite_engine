package gpu

import win "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(private = "file")
Io_Counters :: struct {
	reads, writes, others, read_bytes, write_bytes, other_bytes: u64,
}

@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	GetProcessIoCounters :: proc(process: win.HANDLE, counters: ^Io_Counters) -> win.BOOL ---
}

@(private)
usage_system :: proc(u: ^Usage) {
	m := win.PROCESS_MEMORY_COUNTERS {
		cb = size_of(win.PROCESS_MEMORY_COUNTERS),
	}
	if win.GetProcessMemoryInfo(win.GetCurrentProcess(), &m, m.cb) do u.ram, u.ram_most = int(m.WorkingSetSize), int(m.PeakWorkingSetSize)
	io: Io_Counters
	if GetProcessIoCounters(win.GetCurrentProcess(), &io) do u.read, u.written = int(io.read_bytes), int(io.write_bytes)
}
