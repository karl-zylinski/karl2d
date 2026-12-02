#+build linux, windows, darwin
#+private package
#+vet explicit-allocators
package karl2d

import "base:runtime"

// The nil platform runs karl2d without a window or a display server. Pair it
// with the nil render and audio backends for headless tests and servers:
//
//	-define:KARL2D_PLATFORM=nil
//	-define:KARL2D_RENDER_BACKEND=nil
//	-define:KARL2D_AUDIO_BACKEND=nil
//
// It reports the requested screen size, a scale of 1, and no events. Every
// window operation is a no-op.
Nil_State :: struct {
	using _:         Platform_State,
	width:           int,
	height:          int,
	window_mode:     Window_Mode,
	cursor_hidden:   bool,
	mouse_locked:    bool,
}

PLATFORM_NIL :: Platform_Interface {
	init = nil_init,
	shutdown = nil_shutdown,
	get_window_render_glue = nil_get_window_render_glue,
	get_events = nil_get_events,
	before_present = nil_before_present,
	set_window_title = nil_set_window_title,
	set_window_position = nil_set_window_position,
	get_window_position = nil_get_window_position,
	set_screen_size = nil_set_screen_size,
	get_screen_width = nil_get_screen_width,
	get_screen_height = nil_get_screen_height,
	get_window_scale = nil_get_window_scale,
	set_window_mode = nil_set_window_mode,
	get_window_mode = nil_get_window_mode,
	set_window_icon = nil_set_window_icon,
	get_monitors = nil_get_monitors,
	get_window_monitor = nil_get_window_monitor,
	set_window_monitor = nil_set_window_monitor,
	set_cursor_hidden = nil_set_cursor_hidden,
	is_cursor_hidden = nil_is_cursor_hidden,
	set_mouse_locked = nil_set_mouse_locked,
	is_mouse_locked = nil_is_mouse_locked,
	create_custom_cursor = nil_create_custom_cursor,
	set_cursor = nil_set_cursor,
	destroy_custom_cursor = nil_destroy_custom_cursor,
	is_gamepad_active = nil_is_gamepad_active,
	get_gamepad_axis = nil_get_gamepad_axis,
	set_gamepad_vibration = nil_set_gamepad_vibration,
	open_url = nil_open_url,
}

nil_init :: proc(
	s: ^Nil_State,
	window_width: int,
	window_height: int,
	window_title: string,
	init_options: Init_Options,
	allocator: runtime.Allocator,
) {
	s.width = window_width
	s.height = window_height
	s.window_mode = init_options.window_mode
}

nil_shutdown :: proc(s: ^Nil_State) {}

nil_get_window_render_glue :: proc(s: ^Nil_State) -> ^Window_Render_Glue {return nil}

nil_get_events :: proc(s: ^Nil_State, events: ^[dynamic]Event) {}

nil_before_present :: proc(s: ^Nil_State) {}

nil_set_window_title :: proc(s: ^Nil_State, title: string) {}

nil_set_window_position :: proc(s: ^Nil_State, x: int, y: int) {}

nil_get_window_position :: proc(s: ^Nil_State) -> Vec2 {return {}}

nil_set_screen_size :: proc(s: ^Nil_State, w, h: int) {
	s.width = w
	s.height = h
}

nil_get_screen_width :: proc(s: ^Nil_State) -> int {return s.width}

nil_get_screen_height :: proc(s: ^Nil_State) -> int {return s.height}

nil_get_window_scale :: proc(s: ^Nil_State) -> f32 {return 1}

nil_set_window_mode :: proc(s: ^Nil_State, window_mode: Window_Mode) {
	s.window_mode = window_mode
}

nil_get_window_mode :: proc(s: ^Nil_State) -> Window_Mode {return s.window_mode}

nil_set_window_icon :: proc(s: ^Nil_State, image: Image) -> bool {return false}

nil_get_monitors :: proc(s: ^Nil_State, allocator: runtime.Allocator) -> []Monitor_Info {
	return nil
}

nil_get_window_monitor :: proc(s: ^Nil_State) -> Monitor_Id {return Monitor_Id(0)}

nil_set_window_monitor :: proc(s: ^Nil_State, monitor: Monitor_Id) {}

nil_set_cursor_hidden :: proc(s: ^Nil_State, hidden: bool) {
	s.cursor_hidden = hidden
}

nil_is_cursor_hidden :: proc(s: ^Nil_State) -> bool {return s.cursor_hidden}

nil_set_mouse_locked :: proc(s: ^Nil_State, locked: bool) {
	s.mouse_locked = locked
}

nil_is_mouse_locked :: proc(s: ^Nil_State) -> bool {return s.mouse_locked}

nil_create_custom_cursor :: proc(
	s: ^Nil_State,
	image: Image,
	hotspot: [2]int,
) -> (
	Custom_Cursor,
	bool,
) {
	return {}, false
}

nil_set_cursor :: proc(s: ^Nil_State, cursor: Cursor) {}

nil_destroy_custom_cursor :: proc(s: ^Nil_State, custom_cursor: Custom_Cursor) {}

nil_is_gamepad_active :: proc(s: ^Nil_State, gamepad: int) -> bool {return false}

nil_get_gamepad_axis :: proc(s: ^Nil_State, gamepad: int, axis: Gamepad_Axis) -> f32 {return 0}

nil_set_gamepad_vibration :: proc(
	s: ^Nil_State,
	gamepad: int,
	left: f32,
	right: f32,
) {}

nil_open_url :: proc(s: ^Nil_State, url: string) -> bool {return false}
