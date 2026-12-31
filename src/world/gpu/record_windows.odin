// A pipe to a program started: it has the reading end alone (else it never sees the end), with room for a frame or two
package gpu

import "core:os"
import win "core:sys/windows"

@(private)
feed_pipe :: proc() -> (take, feed: ^os.File, err: os.Error) {
	take_, feed_: win.HANDLE
	all := win.SECURITY_ATTRIBUTES {
		nLength        = size_of(win.SECURITY_ATTRIBUTES),
		bInheritHandle = true,
	}
	if !win.CreatePipe(&take_, &feed_, &all, 8 << 20) do return nil, nil, .Invalid_File
	win.SetHandleInformation(feed_, win.HANDLE_FLAG_INHERIT, 0)
	return os.new_file(uintptr(take_), ""), os.new_file(uintptr(feed_), ""), nil
}
