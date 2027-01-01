#+feature dynamic-literals
package main

import zse "../../engine"
import "core:os"
import "core:strings"

// NME's run_town.bat, as TOWN=<words> (any of them, in any order, e.g. TOWN="hills forest"): it
// sets the NME_* variables the batch file set, those not set already. With neither TOWN nor
// NME_SCENE: the game as the batch file started it, on foot, by night, in the candle-lit room
// (N: day or night), in a window (TOWN=full: a frameless window the screen's size).
//
//   street   the dusk street, flying        play     the game (the default)
//   maze     the basalt maze by the full moon, on foot, at the gate to the town
//   fly      a flight through the maze, round and round, 65 s a lap
//   room     the candle-lit room, flying    sun      the town by day (the sun 40° up)
//   night    the moonless night             fire     at the campfire, flying
//   dusk     the sun 12° under              moon     the full moon on
//   mist     the night with haze and low mist          haze     the day with haze
//   morning  the sun 6° up, haze and mist   mixed    House2, House3 and the ten-house wall, 230 m off
//   open     90 houses, the far ones from pictures     day      the game at midday
//   hills    a hamlet among hills (with low, forest, town, hamlet, villages, mist, auto)
//   tv       Vsync, 60 frames a second, frames begun as late as can be
//   full     a frameless window the screen's size
//   looks    the engine's looks in the world: three shapes where the first view meets it (looks.odin)
//   bricks   the town by day, its courtyard walls wearing a look as their material (town_looks.json)
//   column   the same, a look's shape standing before the north wall (a twisted column, column.look)
//
// Under the engine's autoplay (ZSE_AUTOPLAY=on, benchmarks) with no TOWN: "hills forest auto".
town_presets :: proc() {
	words := strings.fields(
		strings.to_lower(os.get_env("TOWN", context.temp_allocator), context.temp_allocator),
		context.temp_allocator,
	)
	if len(words) == 0 && os.get_env("NME_SCENE", context.temp_allocator) != "" do return
	// The engine's autoplay (benchmarks, ZSE_AUTOPLAY=on): a flight by itself over the hills,
	// the forest and the hilltop town
	if len(words) == 0 && zse.autoplay() do words = {"hills", "forest", "auto"}
	has :: proc(words: []string, w: string) -> bool {
		for x in words do if x == w do return true
		return false
	}
	ROOM :: "-38.45,1.07,-10.6,-0.5,-0.35,-1"
	v := map[string]string {
		"SCENE"          = "town_cycle_fullmoon",
		"NME_MOON"       = "off",
		"NME_VIEW"       = "",
		"NME_CAMERA"     = ROOM,
		"NME_WALK"       = "on",
		"NME_FLY"        = "",
		"NME_AUTO"       = "",
		"NME_DAY"        = "",
		"NME_FOG"        = "",
		"NME_VSYNC"      = "",
		"NME_FULLSCREEN" = "window" if has(words, "full") else "",
	}
	defer delete(v)
	if has(words, "tv") do v["NME_VSYNC"] = "late"
	for a in words {
		switch a {
		case "fire":
			v["NME_VIEW"], v["NME_WALK"] = "fire_look", ""
		case "street":
			v["NME_VIEW"], v["NME_WALK"] = "dusk_street", ""
		case "room":
			v["NME_WALK"] = ""
		case "play":
			v["NME_VIEW"], v["NME_WALK"] = "", "on"
		case "maze":
			v["SCENE"], v["NME_VIEW"], v["NME_MOON"], v["NME_WALK"] = "maze", "start", "", "on"
		case "sun":
			v["SCENE"], v["NME_WALK"] = "town_cycle_40", ""
			if v["NME_VIEW"] == "" do v["NME_VIEW"] = "fire_look"
		case "night":
			v["SCENE"] = "town_cycle_fullmoon"
		case "dusk":
			v["SCENE"], v["NME_WALK"] = "town_cycle_m12", ""
			if v["NME_VIEW"] == "" do v["NME_VIEW"] = "fire_look"
		case "mist":
			v["NME_FOG"], v["NME_WALK"] = "2000,60,60,6", ""
			if v["NME_VIEW"] == "" do v["NME_VIEW"] = "fire_look"
		case "haze":
			v["SCENE"], v["NME_VIEW"], v["NME_WALK"], v["NME_FOG"] =
				"town_cycle_40", "houses_street", "", "1500,60,0,0"
		case "morning":
			v["SCENE"], v["NME_VIEW"], v["NME_WALK"], v["NME_FOG"] =
				"town_cycle_6", "houses_street", "", "5000,60,500,10"
		case "bricks":
			v["SCENE"], v["NME_VIEW"], v["NME_WALK"] = "town_looks", "brick_wall", ""
		case "column":
			v["SCENE"], v["NME_VIEW"], v["NME_WALK"] = "town_looks", "shape_column", ""
		case "moon":
			v["SCENE"], v["NME_MOON"], v["NME_WALK"] = "town_cycle_fullmoon", "on", ""
			if v["NME_VIEW"] == "" do v["NME_VIEW"] = "fire_look"
		}
	}
	if has(words, "fly") {
		v["SCENE"], v["NME_MOON"], v["NME_VIEW"], v["NME_CAMERA"], v["NME_WALK"] =
			"maze", "", "", "", ""
		v["NME_FLY"] = "assets/scenes/maze/flyby.txt"
	}
	if has(words, "mixed") {
		v["SCENE"], v["NME_DAY"], v["NME_VIEW"], v["NME_WALK"] = "open_view_mix", "on", "", ""
		v["NME_CAMERA"] = "0,14,230,0,-0.06,-1"
	}
	if has(words, "open") {
		v["SCENE"], v["NME_DAY"], v["NME_VIEW"], v["NME_WALK"] = "open_view_90", "on", "", ""
		v["NME_CAMERA"] = "0,30,215,0,-0.13,-1"
	}
	if has(words, "day") {
		v["SCENE"], v["NME_DAY"], v["NME_VIEW"], v["NME_CAMERA"], v["NME_WALK"] =
			"town_cycle_fullmoon", "on", "", ROOM, "on"
	}
	if has(words, "hills") {
		v["SCENE"], v["NME_MOON"], v["NME_VIEW"], v["NME_CAMERA"], v["NME_WALK"] =
			"hills", "", "hamlet", "", "on"
	}
	if has(words, "low") do v["SCENE"] = "hills_low"
	if has(words, "forest") do v["SCENE"], v["NME_VIEW"] = "hills_forest", "door"
	if has(words, "town") {
		v["SCENE"], v["NME_MOON"], v["NME_VIEW"], v["NME_CAMERA"], v["NME_WALK"] =
			"hills_forest", "", "door", "", "on"
	}
	if has(words, "hamlet") {
		v["SCENE"], v["NME_MOON"], v["NME_VIEW"], v["NME_CAMERA"], v["NME_WALK"] =
			"hills_forest", "", "hamlet", "", "on"
	}
	if has(words, "villages") do v["SCENE"], v["NME_VIEW"], v["NME_WALK"] = "hills_villages", "villages", ""
	if has(words, "mist") && v["SCENE"] == "hills" do v["SCENE"], v["NME_FOG"] = "hills_mist", ""
	if has(words, "looks") do v["NME_LOOKS"] = "on" // the engine's looks in the world (looks.odin)
	if has(words, "auto") {
		v["NME_AUTO"] = "on"
		if v["NME_VIEW"] == "door" do v["NME_VIEW"] = "hamlet"
	}
	v["NME_SCENE"] = strings.concatenate(
		{"assets/scenes/", v["SCENE"], ".json"},
		context.temp_allocator,
	)
	for key, value in v {
		if key == "SCENE" || value == "" do continue
		if os.get_env(key, context.temp_allocator) == "" do os.set_env(key, value)
	}
}
