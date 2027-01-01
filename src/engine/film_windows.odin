package engine

import "core:os"
import win "core:sys/windows"

// A pipe to a program about to be started, which gets the reading end alone (with the writing
// end too, it would never see the film's end), with room for a frame or two
@(private)
film_pipe :: proc() -> (take, feed: ^os.File, err: os.Error) {
	take_handle, feed_handle: win.HANDLE
	inherited := win.SECURITY_ATTRIBUTES {
		nLength        = size_of(win.SECURITY_ATTRIBUTES),
		bInheritHandle = true,
	}
	if !win.CreatePipe(&take_handle, &feed_handle, &inherited, 8 << 20) {
		return nil, nil, .Invalid_File
	}
	win.SetHandleInformation(feed_handle, win.HANDLE_FLAG_INHERIT, 0)
	return os.new_file(uintptr(take_handle), ""), os.new_file(uintptr(feed_handle), ""), nil
}
