#+build !windows
package engine

import "core:os"
import "core:sys/posix"

// A pipe to a program about to be started, which gets the reading end alone (with the writing
// end too, it would never see the film's end)
@(private)
film_pipe :: proc() -> (take, feed: ^os.File, err: os.Error) {
	// Writing to a program that is gone is then an error (film_failed), not this one's end
	posix.signal(.SIGPIPE, auto_cast posix.SIG_IGN)
	return os.pipe()
}
