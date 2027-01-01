package shade

import "core:fmt"
import "core:os"

@(private)
fmt_dims :: proc(h, w: int) -> string {
	return fmt.tprintf("-Y %d +X %d\n", h, w)
}

@(private)
write_all :: proc(path: string, data: []u8) -> bool {
	return os.write_entire_file(path, data) == nil
}
