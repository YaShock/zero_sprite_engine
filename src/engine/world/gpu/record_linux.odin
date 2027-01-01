package gpu

import "core:os"

@(private)
feed_pipe :: proc() -> (take, feed: ^os.File, err: os.Error) {return os.pipe()}
