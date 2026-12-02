#+build linux, windows, darwin
#+private package
#+vet explicit-allocators
package karl2d

import "base:runtime"

// The null platform runs karl2d without a window or a display server. Pair it
// with the nil render and audio backends for headless tests and servers:
//
//	-define:KARL2D_PLATFORM=null
//	-define:KARL2D_RENDER_BACKEND=nil
//	-define:KARL2D_AUDIO_BACKEND=nil
//
// It reports the requested screen size, a scale of 1, and no events. Every
// window operation is a no-op.
Null_State :: struct {
	using _:         Platform_State,
	width:           int,
	height:          int,
	window_mode:     Window_Mode,
	cursor_hidden:   bool,
	mouse_locked:    bool,
}

PLATFORM_NULL :: Platform_Interface {
	init = null_init,
	shutdown = null_shutdown,
	get_window_render_glue = null_get_window_render_glue,
	get_events = null_get_events,
	before_present = null_before_present,
	set_window_title = null_set_window_title,
	set_window_position = null_set_window_position,
	get_window_position = null_get_window_position,
	set_screen_size = null_set_screen_size,
	get_screen_width = null_get_screen_width,
	get_screen_height = null_get_screen_height,
	get_window_scale = null_get_window_scale,
	set_window_mode = null_set_window_mode,
	get_window_mode = null_get_window_mode,
	set_window_icon = null_set_window_icon,
	get_monitors = null_get_monitors,
	get_window_monitor = null_get_window_monitor,
	set_window_monitor = null_set_window_monitor,
	set_cursor_hidden = null_set_cursor_hidden,
	is_cursor_hidden = null_is_cursor_hidden,
	set_mouse_locked = null_set_mouse_locked,
	is_mouse_locked = null_is_mouse_locked,
	create_custom_cursor = null_create_custom_cursor,
	set_cursor = null_set_cursor,
	destroy_custom_cursor = null_destroy_custom_cursor,
	is_gamepad_active = null_is_gamepad_active,
	get_gamepad_axis = null_get_gamepad_axis,
	set_gamepad_vibration = null_set_gamepad_vibration,
	open_url = null_open_url,
}

null_init :: proc(
	s: ^Null_State,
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

null_shutdown :: proc(s: ^Null_State) {}

null_get_window_render_glue :: proc(s: ^Null_State) -> ^Window_Render_Glue {return nil}

null_get_events :: proc(s: ^Null_State, events: ^[dynamic]Event) {}

null_before_present :: proc(s: ^Null_State) {}

null_set_window_title :: proc(s: ^Null_State, title: string) {}

null_set_window_position :: proc(s: ^Null_State, x: int, y: int) {}

null_get_window_position :: proc(s: ^Null_State) -> Vec2 {return {}}

null_set_screen_size :: proc(s: ^Null_State, w, h: int) {
	s.width = w
	s.height = h
}

null_get_screen_width :: proc(s: ^Null_State) -> int {return s.width}

null_get_screen_height :: proc(s: ^Null_State) -> int {return s.height}

null_get_window_scale :: proc(s: ^Null_State) -> f32 {return 1}

null_set_window_mode :: proc(s: ^Null_State, window_mode: Window_Mode) {
	s.window_mode = window_mode
}

null_get_window_mode :: proc(s: ^Null_State) -> Window_Mode {return s.window_mode}

null_set_window_icon :: proc(s: ^Null_State, image: Image) -> bool {return false}

null_get_monitors :: proc(s: ^Null_State, allocator: runtime.Allocator) -> []Monitor_Info {
	return nil
}

null_get_window_monitor :: proc(s: ^Null_State) -> Monitor_Id {return Monitor_Id(0)}

null_set_window_monitor :: proc(s: ^Null_State, monitor: Monitor_Id) {}

null_set_cursor_hidden :: proc(s: ^Null_State, hidden: bool) {
	s.cursor_hidden = hidden
}

null_is_cursor_hidden :: proc(s: ^Null_State) -> bool {return s.cursor_hidden}

null_set_mouse_locked :: proc(s: ^Null_State, locked: bool) {
	s.mouse_locked = locked
}

null_is_mouse_locked :: proc(s: ^Null_State) -> bool {return s.mouse_locked}

null_create_custom_cursor :: proc(
	s: ^Null_State,
	image: Image,
	hotspot: [2]int,
) -> (
	Custom_Cursor,
	bool,
) {
	return {}, false
}

null_set_cursor :: proc(s: ^Null_State, cursor: Cursor) {}

null_destroy_custom_cursor :: proc(s: ^Null_State, custom_cursor: Custom_Cursor) {}

null_is_gamepad_active :: proc(s: ^Null_State, gamepad: int) -> bool {return false}

null_get_gamepad_axis :: proc(s: ^Null_State, gamepad: int, axis: Gamepad_Axis) -> f32 {return 0}

null_set_gamepad_vibration :: proc(
	s: ^Null_State,
	gamepad: int,
	left: f32,
	right: f32,
) {}

null_open_url :: proc(s: ^Null_State, url: string) -> bool {return false}
