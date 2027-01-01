// The settings menu (2026-12-18, the user: "an inside scene menu where I can try different settings
// with levers (snapping to sensible gradual values) ... F1 should open the menu and give mouse control
// to it"): F1 opens and closes it; while open the mouse is the menu's (the camera holds still). Each
// lever is a text bar: click or drag on it, or click its < >, and the value snaps to the lever's steps.
// The toggles and buttons below take the place of the old F2-F5 keys. Live only: the scene file is
// not written (an F12 debug shot lists the menu's values).
package main

import eng "../../engine"
import nw "../../engine/world"
import "../../engine/world/gpu"
import "core:fmt"
import "core:math"
import "core:strings"
import "vendor:glfw"

Lever_Id :: enum {
	Sky_Gain,
	Star_Gain,
	Star_Soft,
	Twinkle,
	Night_Ev,
	Moon_Gain,
	Moon_Blue,
	Moon_Haze,
	Moon_Disc,
	Disc_Blue,
	Moon_Size,
	Flame_Ev,
	Fire_Agx,
	Room_Ev,
	Haze,
	Mist,
	Mist_Height,
	Mist_Valley,
	Mist_Away,
	Upscaler,
	Drawn_Size,
	Sharpness,
	Flare,
}

Lever :: struct {
	name:  string,
	steps: []f32,
	unit:  string,
}

// the steps: gradual, finer where a change shows more
LEVERS := [Lever_Id]Lever {
	.Sky_Gain    = {
		"Night sky gain",
		{1, 1.5, 2, 2.5, 3, 4, 5, 6, 7, 8.414538, 10, 12, 15, 20},
		"x real",
	},
	.Star_Gain   = {"Star gain (extra)", {0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, 4, 5}, "x"},
	.Star_Soft   = {
		"Star softness",
		{0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6, 0.7, 0.8, 0.9, 1, 1.2, 1.5},
		"px overhead",
	},
	.Moon_Gain   = {
		"Moonlight gain",
		{0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.25, 1.5, 2},
		"x",
	},
	.Moon_Blue   = {
		"Moonlight blue shift",
		{0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1},
		"",
	},
	.Disc_Blue   = {
		"Moon disc blue shift",
		{0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1},
		"",
	},
	.Night_Ev    = {
		"Night darkening",
		{-4, -3.5, -3, -2.75, -2.5, -2.25, -2, -1.75, -1.5, -1.25, -1, -0.5, 0},
		"EV",
	},
	.Moon_Haze   = {"Moon haze (air)", {0.2, 0.3, 0.5, 0.75, 1, 1.5, 2, 3}, "x clear day"},
	.Moon_Disc   = {
		"Moon disc brightness",
		{
			0.1,
			0.15,
			0.2,
			0.25,
			0.3,
			0.35,
			0.4,
			0.45,
			0.5,
			0.55,
			0.6,
			0.65,
			0.7,
			0.75,
			0.8,
			0.85,
			0.9,
			0.95,
			1,
		},
		"of white",
	},
	.Moon_Size   = {"Moon size (drawn)", {0.52, 1, 1.5, 2, 2.5, 3, 3.5, 3.8, 4, 4.5, 5, 6}, "deg"},
	.Flame_Ev    = {
		"Flame exposure",
		{-8, -7, -6, -5, -4, -3.5, -3, -2.5, -2, -1.5, -1, -0.5, 0, 0.5, 1, 2},
		"EV (flame only)",
	},
	.Fire_Agx    = {"AgX on the fire", {0, 0.25, 0.33, 0.5, 0.67, 0.75, 1}, "strength"},
	.Room_Ev     = {
		"Room exposure",
		{
			0,
			0.5,
			1,
			1.5,
			2,
			2.5,
			3,
			3.5,
			4,
			4.5,
			5,
			5.5,
			6,
			6.5,
			7,
			7.5,
			8,
			8.5,
			9,
			9.5,
			10,
			10.5,
			11,
			11.5,
			12,
		},
		"stops",
	},
	.Haze        = {
		"Haze: seen as far as",
		{0, 20000, 10000, 5000, 3000, 2000, 1500, 1000, 700, 500, 300, 200},
		"m",
	},
	.Mist        = {
		"Mist: seen as far as",
		{0, 1000, 700, 500, 300, 200, 150, 100, 80, 60, 40, 20},
		"m",
	},
	.Mist_Height = {"Mist height", {0.5, 0.8, 1.2, 1.5, 2, 3, 4, 6, 8, 10, 15}, "m"},
	.Mist_Valley = {"  hills: valleys from", {0, 20, 40, 60, 80, 100, 150, 200, 300}, "m deep"},
	.Mist_Away   = {"  hills: only beyond", {0, 200, 500, 1000, 2000, 3000, 5000}, "m"},
	.Upscaler    = {"Upscaler", {0, 1, 2}, ""}, // (nw.Upscaler)
	.Drawn_Size  = {"  scene drawn at", {0.5, 0.588, 0.667, 0.77, 0.85, 1}, ""},
	.Sharpness   = {"  sharpening", {0, 0.25, 0.5, 0.75, 1}, ""},
	.Flare       = {"Lens flare (sun)", {0, 0.25, 0.5, 0.75, 1, 1.5, 2, 3}, "x"},
	.Twinkle     = {"Star twinkle", {0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1}, ""},
}

MENU_COLS :: 84
MENU_ROWS :: 38
MENU_SCALE :: 2
MENU_ORIGIN :: [2]i32{8, 8 + 7 * 12 * MENU_SCALE} // under the stats lines
LEVER_ROW0 :: 2 // the first lever's row
BAR_COL :: 27 // the bar's '[' (the steps from BAR_COL + 1 to BAR_COL + BAR_W)
BAR_W :: 30

Menu_Item :: enum {
	None,
	Moon,
	Gi,
	Stats,
	Boxes,
	Pictures,
	Light_Mean,
	Unseen,
	On_Foot,
	Next_View,
	Walk,
	Reset,
}
ITEM_ROW0 :: LEVER_ROW0 + len(Lever_Id) + 1

Menu :: struct {
	open:  bool,
	text:  gpu.Text,
	at:    [Lever_Id]int, // each lever's step
	start: [Lever_Id]int, // at the program's start (Reset)
	drag:  int, // the lever held (-1: none)
	gi_on: bool, // (the world's, for menu_summary)
}

menu_create :: proc(m: ^Menu, g: ^gpu.Gpu, frame: ^eng.Image, w: ^nw.World) {
	m.text = gpu.text_create(g, frame, MENU_COLS, MENU_ROWS, MENU_SCALE)
	m.drag = -1
	menu_sync(m, w)
	m.start = m.at
	m.gi_on = w.gi_on
}

menu_destroy :: proc(m: ^Menu, g: ^gpu.Gpu) {gpu.text_destroy(g, &m.text)}

// the levers at the world's values now (the nearest step)
menu_sync :: proc(m: ^Menu, w: ^nw.World) {
	for id in Lever_Id {
		v := lever_value_now(id, w)
		best, bd := 0, f32(1e30)
		for s, i in LEVERS[id].steps do if d := abs(s - v); d < bd do best, bd = i, d
		m.at[id] = best
	}
}

lever_value_now :: proc(id: Lever_Id, w: ^nw.World) -> f32 {
	look := w.s.file.look
	switch id {
	case .Sky_Gain:
		return look.sky_gain if look.sky_gain > 0 else nw.NIGHT_SKY_GAIN
	case .Star_Gain:
		return look.star_gain
	case .Night_Ev:
		return nw.NIGHT_EV
	case .Moon_Haze:
		return nw.NIGHT_MOON_HAZE
	case .Moon_Disc:
		return nw.MOON_DISC_MEAN
	case .Moon_Size:
		return look.moon_drawn
	case .Twinkle:
		return nw.NIGHT_TWINKLE
	case .Star_Soft:
		return nw.NIGHT_STAR_SIGMA
	case .Moon_Gain:
		return nw.NIGHT_MOON_GAIN
	case .Moon_Blue:
		return nw.NIGHT_MOON_BLUE
	case .Disc_Blue:
		return nw.MOON_DISC_BLUE
	case .Flame_Ev:
		return nw.FIRE_FLAME_EV
	case .Fire_Agx:
		return nw.FIRE_AGX
	case .Room_Ev:
		return nw.ROOM_EV
	case .Haze:
		return w.s.file.fog.haze_visibility
	case .Mist:
		return w.s.file.fog.mist_visibility
	case .Mist_Height:
		return w.s.file.fog.mist_height if w.s.file.fog.mist_height > 0 else nw.FOG_MIST_HEIGHT
	case .Mist_Valley:
		return w.s.file.fog.mist_valley
	case .Mist_Away:
		return w.s.file.fog.mist_away
	case .Upscaler:
		return f32(w.up.mode)
	case .Drawn_Size:
		return w.scale
	case .Sharpness:
		return w.up.sharpness
	case .Flare:
		return nw.LENS_FLARE
	}
	return 0
}

// sets a lever's step and the world's value, and lights the scene again
lever_set :: proc(m: ^Menu, w: ^nw.World, id: Lever_Id, step: int) {
	step := clamp(step, 0, len(LEVERS[id].steps) - 1)
	if step == m.at[id] do return
	m.at[id] = step
	v := LEVERS[id].steps[step]
	sky := false
	switch id {
	case .Upscaler:
		w.up.mode = nw.Upscaler(int(v)); return
	case .Drawn_Size:
		w.scale = v; return
	case .Sharpness:
		w.up.sharpness = v; return
	case .Flare:
		nw.LENS_FLARE = v; return
	case .Sky_Gain:
		w.s.file.look.sky_gain = v
	case .Star_Gain:
		w.s.file.look.star_gain = v
	case .Night_Ev:
		nw.NIGHT_EV, sky = v, true
	case .Moon_Haze:
		nw.NIGHT_MOON_HAZE, sky = v, true
	case .Moon_Disc:
		nw.MOON_DISC_MEAN = v
	case .Moon_Size:
		w.s.file.look.moon_drawn = v
	case .Twinkle:
		nw.NIGHT_TWINKLE = v
	case .Star_Soft:
		nw.NIGHT_STAR_SIGMA = v
	case .Moon_Gain:
		nw.NIGHT_MOON_GAIN, sky = v, true
	case .Moon_Blue:
		nw.NIGHT_MOON_BLUE, sky = v, true
	case .Disc_Blue:
		nw.MOON_DISC_BLUE = v
	case .Flame_Ev:
		nw.FIRE_FLAME_EV = v
	case .Fire_Agx:
		nw.FIRE_AGX = v
	case .Room_Ev:
		nw.ROOM_EV = v
	case .Haze:
		w.s.file.fog.haze_visibility = v
	case .Mist:
		w.s.file.fog.mist_visibility = v
	case .Mist_Height:
		w.s.file.fog.mist_height = v
	case .Mist_Valley:
		w.s.file.fog.mist_valley = v
	case .Mist_Away:
		w.s.file.fog.mist_away = v
	}
	nw.settings_changed(w, sky)
}

lever_text :: proc(id: Lever_Id, step: int) -> string {
	v := LEVERS[id].steps[step]
	if id == .Sky_Gain && v > 8.4 && v < 8.5 do return "8.41 x real"
	if (id == .Haze || id == .Mist) && v == 0 do return "none"
	if id == .Upscaler do return v == 0 ? "off" : v == 1 ? "plain stretch" : "FSR 3.1 for NME"
	if id == .Drawn_Size do return fmt.tprintf("%.0f%%%s", v * 100, v == 1 ? " (edges only)" : "")
	return fmt.tprintf("%g %s", v, LEVERS[id].unit)
}

// the menu's values, one line (F12's debug shot)
menu_summary :: proc(m: ^Menu) -> string {
	b := strings.builder_make(context.temp_allocator)
	for id, i in Lever_Id {
		if i > 0 do strings.write_string(&b, ", ")
		fmt.sbprintf(&b, "%s %s", LEVERS[id].name, lever_text(id, m.at[id]))
	}
	fmt.sbprintf(&b, ", GI %s", "on" if m.gi_on else "off")
	return strings.to_string(b)
}

Menu_Actions :: struct {
	toggle_moon, toggle_stats, toggle_boxes, on_foot, next_view, walk: bool,
}

// One frame of the open menu: reads the mouse, changes values, writes the text. The caller acts on
// the returned toggles and buttons.
menu_frame :: proc(
	m: ^Menu,
	g: ^gpu.Gpu,
	w: ^nw.World,
	frame: ^eng.Image,
	stats, boxes: bool,
	view: string,
	foot := false,
) -> (
	act: Menu_Actions,
) {
	gpu.mouse_capture(g, false)
	// the cursor in the frame's pixels (the frame may be drawn at another size than the window)
	ww, wh := glfw.GetWindowSize(g.window)
	c := gpu.mouse_position(g)
	fx := c.x * f32(frame.extent.width) / f32(max(ww, 1)) - f32(MENU_ORIGIN.x)
	fy := c.y * f32(frame.extent.height) / f32(max(wh, 1)) - f32(MENU_ORIGIN.y)
	col_f := fx / f32(6 * MENU_SCALE)
	row := int(math.floor(fy / f32(12 * MENU_SCALE)))
	col := int(math.floor(col_f))
	inside := fx >= 0 && row >= 0 && row < MENU_ROWS && col < MENU_COLS
	pressed := gpu.mouse_pressed(g, glfw.MOUSE_BUTTON_LEFT)
	held := gpu.mouse_down(g, glfw.MOUSE_BUTTON_LEFT)
	if !held do m.drag = -1
	m.gi_on = w.gi_on
	if m.drag < 0 do menu_sync(m, w) // (the scene file's look may have changed under it)

	bar_step :: proc(id: Lever_Id, col_f: f32) -> int {
		n := len(LEVERS[id].steps)
		t := clamp((col_f - f32(BAR_COL + 1)) / f32(BAR_W - 1), 0, 1)
		return int(math.round(t * f32(n - 1)))
	}
	if inside && pressed {
		if li := row - LEVER_ROW0; li >= 0 && li < len(Lever_Id) {
			id := Lever_Id(li)
			if col >= BAR_COL + 1 && col <= BAR_COL + BAR_W {
				m.drag = li
				lever_set(m, w, id, bar_step(id, col_f))
			} else if col == BAR_COL - 2 {
				lever_set(m, w, id, m.at[id] - 1) // <
			} else if col == BAR_COL + BAR_W + 3 {
				lever_set(m, w, id, m.at[id] + 1) // >
			}
		}
		switch Menu_Item(row - ITEM_ROW0 + 1) {
		case .Moon:
			act.toggle_moon = true
		case .Gi:
			nw.gi_set(w, !w.gi_on)
		case .Stats:
			act.toggle_stats = true
		case .Boxes:
			act.toggle_boxes = true
		case .Pictures:
			nw.pictures_set(w, !w.pictures.on)
		case .Light_Mean:
			w.up.light = !w.up.light
		case .Unseen:
			w.unseen.mode = .Auto if w.unseen.mode == .Off else .Off
		case .On_Foot:
			act.on_foot = true
		case .Next_View:
			act.next_view = true
		case .Walk:
			act.walk = true
		case .Reset:
			for id in Lever_Id do lever_set(m, w, id, m.start[id])
		case .None:
		}
	} else if m.drag >= 0 && held {
		id := Lever_Id(m.drag)
		lever_set(m, w, id, bar_step(id, col_f))
	}

	// the text
	t := &m.text
	gpu.text_line(t, 0, "SETTINGS   click or drag a lever (it snaps), < > a step   F1: close")
	for id in Lever_Id {
		r := LEVER_ROW0 + int(id)
		bar: [BAR_W]u8
		for &ch in bar do ch = '-'
		n := len(LEVERS[id].steps)
		bar[int(math.round(f32(m.at[id]) / f32(max(n - 1, 1)) * f32(BAR_W - 1)))] = '#'
		mark := ">" if inside && row == r || m.drag == int(id) else " "
		gpu.text_line(
			t,
			r,
			fmt.tprintf(
				"%s %-22s < [%s] > %s",
				mark,
				LEVERS[id].name,
				string(bar[:]),
				lever_text(id, m.at[id]),
			),
		)
	}
	moon_has := w.s.file.moon.to_moon != {}
	item :: proc(t: ^gpu.Text, it: Menu_Item, s: string, hover: bool) {
		gpu.text_line(t, ITEM_ROW0 + int(it) - 1, fmt.tprintf("%s %s", ">" if hover else " ", s))
	}
	hov :: proc(inside: bool, row: int, it: Menu_Item) -> bool {return(
			inside &&
			row == ITEM_ROW0 + int(it) - 1 \
		)}
	item(
		t,
		.Moon,
		fmt.tprintf(
			"[%s] Moon%s",
			"x" if moon_has && !w.moon_off else " ",
			"" if moon_has else " (none in this scene)",
		),
		hov(inside, row, .Moon),
	)
	item(
		t,
		.Gi,
		fmt.tprintf(
			"[%s] GI (light bouncing off surfaces)%s",
			"x" if w.gi_on else " ",
			" (none in this scene)" if !w.gi_built else " (off at night by default)" if w.gi_night_off && !w.gi_on else "",
		),
		hov(inside, row, .Gi),
	)
	item(t, .Stats, fmt.tprintf("[%s] Stats", "x" if stats else " "), hov(inside, row, .Stats))
	item(
		t,
		.Boxes,
		fmt.tprintf("[%s] Moving boxes", "x" if boxes else " "),
		hov(inside, row, .Boxes),
	)
	item(
		t,
		.Pictures,
		fmt.tprintf(
			"[%s] Far houses from pictures (%d now)",
			"x" if w.pictures.on else " ",
			w.pictures.n,
		),
		hov(inside, row, .Pictures),
	)
	item(
		t,
		.Light_Mean,
		fmt.tprintf(
			"[%s] Upscaler averages light (not screen values)",
			"x" if w.up.light else " ",
		),
		hov(inside, row, .Light_Mean),
	)
	item(
		t,
		.Unseen,
		fmt.tprintf(
			"[%s] Skip shapes that can't be seen%s",
			"x" if w.unseen.mode != .Off else " ",
			" (too few here to pay)" if w.unseen.mode == .Auto && !nw.unseen_runs(w) else "",
		),
		hov(inside, row, .Unseen),
	)
	item(
		t,
		.On_Foot,
		fmt.tprintf("[%s] On foot (F)", "x" if foot else " "),
		hov(inside, row, .On_Foot),
	)
	item(
		t,
		.Next_View,
		fmt.tprintf("Next view%s", fmt.tprintf(" (now: %s)", view) if view != "" else ""),
		hov(inside, row, .Next_View),
	)
	item(t, .Walk, "Walk the street loop", hov(inside, row, .Walk))
	item(t, .Reset, "Reset the levers", hov(inside, row, .Reset))
	return
}
