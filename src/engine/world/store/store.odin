// A store on the disk of what takes long to make (WORLD_IN_PIECES.md, 4.6): each thing kept under the hash of all it was made from, so
// what changed is made again by itself and never found under its old name. It only saves time: without it, or with a broken file in
// it, everything is made as before, and deleting the folder does no harm. ZSE_WORLD_STORE=off: neither read nor written; ZSE_WORLD_STORE=<MB>:
// how much it may hold (512); what was used longest ago goes first.
package store

import eng "../.."
import "core:fmt"
import "core:hash/xxhash"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

// The store's folder (in the engine's cache)
dir :: proc() -> string {return eng.cache_path("world/store")}
MOST :: 512 // MB

@(private = "file")
Head :: struct {
	magic: [8]u8,
	key:   u128,
	size:  u64, // of what follows
	sum:   u64, // its hash: a file cut short or damaged is not used
}
@(private = "file")
MAGIC :: [8]u8{'N', 'M', 'E', 's', 't', 'o', 'r', '1'}

key_of :: proc(made_from: []byte) -> u128 {
	return u128(xxhash.XXH3_128(made_from))
}

@(private = "file")
room :: proc() -> int { 	// bytes; 0: off
	v := eng.env("ZSE_WORLD_STORE")
	if v == "off" do return 0
	return (strconv.parse_int(v) or_else MOST) * 1_000_000
}

@(private = "file")
path_of :: proc(name: string, key: u128) -> string {
	plain := make([]byte, len(name), context.temp_allocator)
	for &c, i in plain {
		c = name[i]
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '_', '#':
		case:
			c = '_'
		}
	}
	return fmt.tprintf("%s/%s-%032x.bin", dir(), string(plain), key)
}

// What was kept under this key (the caller deletes whole)
read :: proc(name: string, key: u128) -> (data, whole: []byte, ok: bool) {
	if room() == 0 do return
	path := path_of(name, key)
	err: os.Error
	whole, err = os.read_entire_file(path, context.allocator)
	if err != nil do return nil, nil, false
	head: Head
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

write :: proc(name: string, key: u128, data: []byte) {
	most := room()
	size := size_of(Head) + len(data)
	if size > most do return
	trim(most - size)
	head := Head{MAGIC, key, u64(len(data)), u64(xxhash.XXH3_64(data))}
	whole := make([]byte, size)
	defer delete(whole)
	mem.copy(raw_data(whole), &head, size_of(head))
	copy(whole[size_of(head):], data)
	path := path_of(name, key)
	if !eng.write_whole_file(path, whole) do fmt.eprintfln("store: cannot keep %s (it is made again at the next start)", path)
}

// The files used longest ago away until the rest takes no more than `most`
@(private = "file")
trim :: proc(most: int) {
	files, err := os.read_all_directory_by_path(dir(), context.temp_allocator)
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
