// A store on the disk of what takes long to make (WORLD_IN_PIECES.md, 4.6): each thing kept under the hash of all it was made from, so
// what changed is made again by itself and never found under its old name. It only saves time: without it, or with a broken file in
// it, everything is made as before, and deleting the folder does no harm. NME_STORE=off: neither read nor written; NME_STORE=<MB>:
// how much it may hold (512); what was used longest ago goes first.
package gpu

import "core:fmt"
import "core:hash/xxhash"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

// The store's folder (in the engine's cache)
store_dir :: proc() -> string {return cache_path("store")}
STORE_MOST :: 512 // MB

@(private = "file")
Store_Head :: struct {
	magic: [8]u8,
	key:   u128,
	size:  u64, // of what follows
	sum:   u64, // its hash: a file cut short or damaged is not used
}
@(private = "file")
MAGIC :: [8]u8{'N', 'M', 'E', 's', 't', 'o', 'r', '1'}

store_key :: proc(made_from: []byte) -> u128 {
	return u128(xxhash.XXH3_128(made_from))
}

@(private = "file")
store_room :: proc() -> int { 	// bytes; 0: off
	v := env("NME_STORE")
	if v == "off" do return 0
	return (strconv.parse_int(v) or_else STORE_MOST) * 1_000_000
}

@(private = "file")
store_path :: proc(name: string, key: u128) -> string {
	plain := make([]byte, len(name), context.temp_allocator)
	for &c, i in plain {
		c = name[i]
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '_', '#':
		case:
			c = '_'
		}
	}
	return fmt.tprintf("%s/%s-%032x.bin", store_dir(), string(plain), key)
}

// What was kept under this key (the caller deletes whole)
store_read :: proc(name: string, key: u128) -> (data, whole: []byte, ok: bool) {
	if store_room() == 0 do return
	path := store_path(name, key)
	err: os.Error
	whole, err = os.read_entire_file(path, context.allocator)
	if err != nil do return nil, nil, false
	head: Store_Head
	if len(whole) >= size_of(head) {
		mem.copy(&head, raw_data(whole), size_of(head))
		data = whole[size_of(head):]
		if head.magic == MAGIC &&
		   head.key == key &&
		   int(head.size) == len(data) &&
		   u64(xxhash.XXH3_64(data)) == head.sum {
			now := time.now()
			os.change_times(path, now, now) // (used: it stays)
			return data, whole, true
		}
	}
	fmt.eprintfln("store: %s is damaged: made again", path)
	delete(whole)
	return nil, nil, false
}

store_write :: proc(name: string, key: u128, data: []byte) {
	most := store_room()
	size := size_of(Store_Head) + len(data)
	if size > most do return
	store_trim(most - size)
	head := Store_Head{MAGIC, key, u64(len(data)), u64(xxhash.XXH3_64(data))}
	whole := make([]byte, size)
	defer delete(whole)
	mem.copy(raw_data(whole), &head, size_of(head))
	copy(whole[size_of(head):], data)
	// under another name until it is whole: a program stopped here, or two at once, leave nothing half written
	path := store_path(name, key)
	part := fmt.tprintf("%s.%d.part", path, os.get_pid())
	err := os.write_entire_file(part, whole)
	if err == nil do err = os.rename(part, path)
	if err != nil {
		os.remove(part)
		fmt.eprintfln("store: cannot keep %s: %v (it is made again at the next start)", path, err)
	}
}

// The files used longest ago away until the rest takes no more than `most`
@(private = "file")
store_trim :: proc(most: int) {
	files, err := os.read_all_directory_by_path(store_dir(), context.temp_allocator)
	if err != nil do return
	total := 0
	for f in files do total += int(f.size)
	if total <= most do return
	slice.sort_by(
		files,
		proc(a, b: os.File_Info) -> bool {return(
				time.to_unix_nanoseconds(a.modification_time) <
				time.to_unix_nanoseconds(b.modification_time) \
			)},
	)
	for f in files {
		if total <= most do break
		if f.type == .Directory || !(strings.has_suffix(f.name, ".bin") || strings.has_suffix(f.name, ".part")) do continue // (only its own)
		if os.remove(f.fullpath) == nil do total -= int(f.size)
	}
}
