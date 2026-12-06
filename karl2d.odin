#+vet explicit-allocators

package karl2d

import "base:runtime"
import "base:intrinsics"
import "core:mem"
import "log"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "core:fmt"
import "core:reflect"
import "core:time"
import "core:sync"
import "core:encoding/endian"

import fc "font_cache"
import ot "opentype"
import "vorbis"
import sc "shader_compiler"

import "core:image"
import "core:image/jpeg"
import "core:image/bmp"
import "core:image/png"
import "core:image/tga"
import "core:image/qoi"

import hm "core:container/handle_map"

//-----------------------------------------------//
// SETUP, WINDOW MANAGEMENT AND FRAME MANAGEMENT //
//-----------------------------------------------//

// Opens a window, initializes the renderer and starts up the audio systems.
//
// `screen_width` and `screen_height` refer to the resolution of the drawable area of the window.
// The window might be slightly larger due to borders and headers. The true width and height will be
// scaled up by the scaling setting in the operating system.
//
// Use the argument `options = { window_mode = .Borderless_Fullscreen }` to start the game in full-
// screen mode. Note that `screen_width` and `screen_height` don't apply to borderless fullscreen.
// It will use the full resolution of the desktop.
//
// Karl2D will use `allocator` for all dynamically allocated memory that is needed more than one
// frame. For single frame allocations the library uses an internal "frame allocator".
// The frame allocator is cleared when `update()` runs.
//
// The return value is a pointer to Karl2D's internal state. You can restore this state later using
// `set_internal_state()`. This is useful when doing hot reload, as the internal state pointer gets
// reset when the library is reloaded. You can safely ignore the return value if you have no such
// needs.
//
// THREAD INFO: The value of `audio_thread_logger` will be stored for later use by the audio thread.
// Make sure your logger is thread safe (the file/console loggers in Odin are).
//
// WARNING: Many procedures in Karl2D assume that this procedure has already been run. To be on the
// safe side, don't use any Karl2D procedures before running `init`. The only exception is
// `get_monitors`: It is guaranteed to be possible to call ahead of `init`.
init :: proc(
	screen_width: int,
	screen_height: int,
	window_title: string,
	options := Init_Options {},
	allocator := context.allocator,
	loc := #caller_location,
	audio_thread_logger := context.logger,
) -> ^State {
	assert(s == nil, "Don't call 'init' twice.")
	s = new(State, allocator, loc)
	s.allocator = allocator
	s.audio_thread_logger = audio_thread_logger

	// This is the same type of arena as the default temp allocator. This arena is for allocations
	// that have a lifetime of "one frame". They are valid until you call `present()`, at which
	// point the frame allocator is cleared.
	s.frame_allocator = runtime.arena_allocator(&s.frame_arena)
	frame_allocator = s.frame_allocator

	// `pf` is a global constant that contains the platform interface. We create the state some of
	// its procedures need here.
	pf_state, pf_state_err := new(Platform_State_Type, s.allocator)

	log.assertf(
		pf_state_err == nil,
		"Failed allocating memory for platform state: %v",
		pf_state_err,
	)

	s.pf_state = pf_state
	pf.init(s.pf_state, screen_width, screen_height, window_title, options, s.allocator)

	// Web has small icon because it doesn't ever show a bigger one.
	DEFAULT_ICON_SIZE :: 256 when ODIN_OS != .JS else 64
	default_icon := make_karl2d_icon(DEFAULT_ICON_SIZE, s.frame_allocator)
	pf.set_window_icon(s.pf_state, default_icon)

	// This is an OS-independent handle that we can pass to any rendering backend. It lets the
	// rendering backend draw into the window.
	window_render_glue := pf.get_window_render_glue(s.pf_state)

	// See `render_backend_chooser.odin` for how this is picked.
	s.rb = RENDER_BACKEND

	if s.rb.state_type != nil {
		rb_state_type := type_info_of(s.rb.state_type)

		rb_state_mem, rb_state_mem_err := mem.alloc(
			rb_state_type.size,
			rb_state_type.align,
			s.allocator,
		)

		log.assertf(
			rb_state_mem_err == nil,
			"Failed allocating memory for rendering backend: %v",
			rb_state_mem_err,
		)

		s.rb_state = (^Render_Backend_State)(rb_state_mem)
	}

	if options.fps_limit > 0 {
		when FPS_LIMIT_SUPPORTED {
			s.fps_limit_frame_duration = time.Second / time.Duration(options.fps_limit)
		} else {
			log.warn("Limiting the FPS is not supported on this platform.")
		}
	}

	s.depth_test = options.depth_test
	s.depth_range_min = options.depth_range_min
	s.depth_range_max = options.depth_range_max

	if !s.depth_test || (s.depth_range_min == 0 && s.depth_range_max == 0) {
		s.depth_range_min = DEPTH_RANGE_DEFAULT_MIN
		s.depth_range_max = DEPTH_RANGE_DEFAULT_MAX
	} else if s.depth_range_min == s.depth_range_max {
		log.errorf(
			"depth_range_min and depth_range_max must differ, both were %v. Using the default range.",
			s.depth_range_min,
		)
		s.depth_range_min = DEPTH_RANGE_DEFAULT_MIN
		s.depth_range_max = DEPTH_RANGE_DEFAULT_MAX
	}

	s.view_matrix = 1
	s.line_nudge = _LINE_NUDGE
	_update_projection_matrix()
	hm.dynamic_init(&s.textures, s.allocator)

	// Boot up the render backend. It will render into our previously created window.
	s.rb.init(
		s.rb_state,
		window_render_glue,
		pf.get_screen_width(s.pf_state),
		pf.get_screen_height(s.pf_state), 
		options,
		s.allocator,
	)

	// The vertex buffer is created in a render backend-independent way. It is passed to the
	// render backend each frame as part of `draw_current_batch()`.
	s.vertex_buffer_cpu = make([]u8, VERTEX_BUFFER_MAX, s.allocator, loc)

	// New draw calls are created when drawing settings change. One batch can have multiple draw
	// calls. See `draw_current_batch` to see how the draw calls are sent off to the rendering
	// backend.
	//
	// The arena is emptied when the draw calls array is emptied. It exists because draw calls cache
	// some shader constant values etc, those are put into the arena.
	s.batch_draw_calls = make([dynamic]Draw_Call, s.allocator, loc)
	batch_arena_err := runtime.arena_init(&s.batch_arena, BATCH_ARENA_BLOCK_SIZE, s.allocator, loc)
	log.assertf(batch_arena_err == nil, "Failed allocating batch arena: %v", batch_arena_err)
	s.batch_allocator = runtime.arena_allocator(&s.batch_arena)

	// The shapes drawing texture is sampled when any shape is drawn. This way we can use the same
	// shader for textured drawing and shape drawing. It's just a white box.
	white_rect: [16*16*4]u8
	slice.fill(white_rect[:], 255)
	shape_drawing_texture, shape_drawing_texture_ok := load_texture_from_bytes_raw(
		white_rect[:],
		16,
		16,
		.RGBA_8_Norm,
	)
	log.assertf(shape_drawing_texture_ok, "Failed loading shape drawing texture")
	set_texture_sampler(
		shape_drawing_texture,
		{ scale_up_filter = .Point, scale_down_filter = .Point },
	) 
	s.shape_drawing_texture = shape_drawing_texture

	default_shader_compiled, default_shader_errors, default_shader_ok := compile_shader_from_bytes(
		DEFAULT_VERTEX_SHADER,
		DEFAULT_FRAGMENT_SHADER,
		frame_allocator,
		vertex_filename = DEFAULT_VERTEX_SHADER_FILENAME,
		fragment_filename = DEFAULT_FRAGMENT_SHADER_FILENAME,
	)

	if !default_shader_ok {
		panic(
			format_shader_compile_errors(
				default_shader_errors,
				"Failed compiling default shader",
				frame_allocator,
			),
		)
	}
	
	s.default_shader, _, _ = load_shader(default_shader_compiled)
	s.current_shader = s.default_shader
	_update_batch_vertex_offsets()
	s.draw_call_changes = DRAW_CALL_CHANGE_ALL

	s.fonts = make([dynamic]Font_Data, s.allocator)
	fc.init_cache(&s.font_cache, s.allocator)
	default_font := load_dynamic_font_from_bytes(DEFAULT_FONT_DATA)
	log.assertf(default_font == FONT_DEFAULT, "Default font must be at index %i", FONT_DEFAULT)

	s.events = make([dynamic]Event, s.allocator)
	s.typed_runes = make([dynamic]rune, s.allocator)
	s.mouse_touch_emulation = .Touch_To_Mouse
	s.touch_to_mouse_id = TOUCH_TO_MOUSE_ID_NONE

	// Audio
	{
		mem.arena_init(
			&s.audio_thread_temp_allocator_arena,
			s.audio_thread_temp_allocator_buffer[:],
		)

		hm.dynamic_init(&s.audio_voices, s.allocator)
		hm.dynamic_init(&s.sounds, s.allocator)
		hm.dynamic_init(&s.audio_buffers, s.allocator)
		hm.dynamic_init(&s.audio_streams, s.allocator)
		hm.dynamic_init(&s.audio_buses, s.allocator)

		s.master_bus = {
			volume = 1,
			target_volume = 1,
		}

		ab_ok := _init_audio_backend(AUDIO_BACKEND)

		if !ab_ok {
			log.error("Failed initializing audio backend. Sounds will play silently through the 'nil audio backend'")
			nil_ab_ok := _init_audio_backend(AUDIO_BACKEND_NIL)
			log.ensure(nil_ab_ok, "Failed initializing nil audio backend state")
		}
	}

	return s
}

_init_audio_backend :: proc(ab: Audio_Backend_Interface) -> bool {
	log.ensure(ab.mix_chunk_size > 0)

	if ab.state_type != nil {
		ab_state_type := type_info_of(ab.state_type)

		ab_state_mem, ab_state_mem_err := mem.alloc(
			ab_state_type.size,
			ab_state_type.align,
			s.allocator,
		)

		if ab_state_mem_err != nil {
			log.errorf(
				"Failed allocating memory for audio backend state. Error: %v",
				ab_state_mem_err,
			)
			return false
		}

		s.ab_state = (^Audio_Backend_State)(ab_state_mem)
	}

	s.ab = ab

	if !s.ab.init(s.ab_state) {
		free(s.ab_state, s.allocator)
		s.ab = {}
		s.ab_state = nil
		return false
	}

	if s.ab.has_mixer_thread {
		log.ensure(
			s.ab.push_samples == nil &&
			s.ab.pushed_samples_remaining == nil,
		)
	} else {
		log.ensure(
			s.ab.push_samples != nil &&
			s.ab.pushed_samples_remaining != nil,
		)

		s.master_bus.chunk = make([][2]Audio_Sample, s.ab.mix_chunk_size, s.allocator)
	}

	return true
}

// Updates the internal state of the library. Call this early in the frame to make sure inputs and
// frame times are up-to-date.
//
// Returns a bool that says if the player has attempted to close the window. It's up to the
// application to decide if it wants to shut down or if it (for example) wants to show a 
// confirmation dialogue.
//
// Commonly used for creating the "main loop" of a game: `for k2.update() {}`
//
// To get more control over how the frame is set up, you can skip calling this proc and instead use
// the procs it calls directly:
//
//// for {
////     k2.reset_frame_allocator()
////     k2.calculate_frame_time()
////     k2.update_audio()
////     k2.process_events()
////     
////     k2.clear(k2.BLUE)
////     k2.present()
////     
////     if k2.close_window_requested() {
////         break
////     }
//// }
update :: proc() -> bool {
	assert_initialized()
	reset_frame_allocator()
	calculate_frame_time()
	update_audio()
	process_events()
	return !close_window_requested()
}

// Returns `true` if the user has pressed the close button on the window, or used a key stroke such
// as ALT+F4 on Windows. The application can decide if it wants to shut down or if it wants to show
// some kind of confirmation dialogue.
//
// Called by `update`, but can be called manually if you need more control.
close_window_requested :: proc() -> bool {
	assert_initialized()
	return s.close_window_requested
}

// Closes the window and cleans up Karl2D's internal state.
shutdown :: proc() {
	assert(s != nil, "You've called 'shutdown' without calling 'init' first")

	// Audio
	{
		s.ab.shutdown(s.ab_state)
		free(s.ab_state, s.allocator)
		delete(s.master_bus.chunk, s.allocator)
		hm.dynamic_destroy(&s.audio_streams)
		hm.dynamic_destroy(&s.audio_voices)
		hm.dynamic_destroy(&s.sounds)
		hm.dynamic_destroy(&s.audio_buffers)
		hm.dynamic_destroy(&s.audio_buses)
	}

	delete(s.events)
	_destroy_font(FONT_DEFAULT)
	destroy_texture(s.font_atlas_texture)
	fc.destroy_cache(&s.font_cache)
	destroy_texture(s.shape_drawing_texture)
	destroy_shader(s.default_shader)
	s.rb.shutdown(s.rb_state)
	delete(s.vertex_buffer_cpu, s.allocator)
	delete(s.batch_draw_calls)
	runtime.arena_destroy(&s.batch_arena)

	pf.shutdown(s.pf_state)

	delete(s.fonts)

	delete(s.typed_runes)
	hm.dynamic_destroy(&s.textures)

	a := s.allocator
	free(s.pf_state, a)
	free(s.rb_state, a)
	free(s, a)
	s = nil
}

// Clear the "screen" with the supplied color. By default this will clear your window. But if you
// have set a Render Texture using the `set_render_texture` procedure, then that Render Texture will
// be cleared instead.
clear :: proc(color: Color) {
	assert_initialized()
	draw_current_batch()
	s.rb.clear(s.rb_state, s.current_render_target, color)
}

// The library may do some internal allocations that have the lifetime of a single frame. Those
// allocations go into a Frame Allocator. This procedure empties that Frame Allocator.
//
// Called as part of `update`, but can be called manually if you need more control.
reset_frame_allocator :: proc() {
	assert_initialized()
	free_all(s.frame_allocator)
}

// Calculates how long the previous frame took and how long it has been since the application
// started. You can fetch the calculated values using `get_frame_time` and `get_time`.
//
// Called as part of `update`, but can be called manually if you need more control.
calculate_frame_time :: proc() {
	assert_initialized()
	now := time.tick_now()

	if s.prev_frame_tick != {} {
		since := time.tick_diff(s.prev_frame_tick, now)
		s.frame_time = f32(time.duration_seconds(since))
	}

	s.prev_frame_tick = now

	if s.start_time == {} {
		s.start_time = time.tick_now()
	}

	s.time = time.duration_seconds(time.tick_since(s.start_time))
}

@(private="package")
_reset_frame_time :: proc() {
	s.prev_frame_tick = time.tick_now()
}

// Present the graphics drawn on the screen to the player. Also known as "flipping the backbuffer":
// Call at end of frame to make everything you've drawn appear on the screen.
//
// When you draw using for example `draw_texture`, then that stuff is drawn to an invisible texture
// called a "backbuffer". This makes sure that we don't see half-drawn frames. So when you are happy
// with a frame and want to show it to the player, call this procedure.
//
// The FPS limit set using `set_fps_limit` is implemented in this procedure. It will use a
// combination of sleeps and busy looping to get to the target framerate. 
//
// WebGL note: WebGL does the backbuffer flipping automatically. But you should still call this to
// make sure that all rendering has been sent off to the GPU (as it calls `draw_current_batch()`).
present :: proc() {
	assert_initialized()
	draw_current_batch()
	pf.before_present(s.pf_state)
	s.rb.present(s.rb_state)

	when FPS_LIMIT_SUPPORTED {
		if s.fps_limit_frame_duration > 0 {
			next_present_tick := time.tick_add(s.last_present_tick, s.fps_limit_frame_duration)
			remaining := time.tick_diff(time.tick_now(), next_present_tick)

			// Sleep up to 2 ms within the target time.
			if remaining > 2*time.Millisecond {
				time.sleep(remaining - 2*time.Millisecond)
			}

			// Spin the last 2 ms, so we get good precision in the waiting.
			for time.tick_diff(time.tick_now(), next_present_tick) > 0 {}
		}
	}

	s.last_present_tick = time.tick_now()
}

// Process all events that have arrived from the platform APIs. This includes keyboard, mouse,
// gamepad and window events. This procedure processes and stores the information that procs like
// `key_went_down` need.
//
// Called by `update`, but can be called manually if you need more control.
process_events :: proc() {
	assert_initialized()
	s.key_went_up = {}
	s.key_went_down = {}
	s.key_repeat = {}
	s.mouse_button_went_up = {}
	s.mouse_button_went_down = {}
	s.gamepad_button_went_up = {}
	s.gamepad_button_went_down = {}
	s.mouse_delta = {}
	s.mouse_wheel_delta = 0
	s.mouse_wheel_delta_horizontal = 0

	// Drop touches that ended last frame, clear the per-frame flags on the rest.
	#reverse for &t, i in s.touches {
		if t.went_up {
			unordered_remove(&s.touches, i)
			continue
		}

		t.went_down = false
		t.delta = {}
	}

	runtime.clear(&s.events)
	runtime.clear(&s.typed_runes)
	pf.get_events(s.pf_state, &s.events)

	switch s.mouse_touch_emulation {
	case .None:

	case .Touch_To_Mouse:
		num_platform_events := len(s.events)
		touches_down := len(s.touches)

		for i in 0..<num_platform_events {
			#partial switch e in s.events[i] {
			case Event_Touch_Went_Down:
				if touches_down == 0 {
					s.touch_to_mouse_id = e.id
					append(&s.events, Event_Mouse_Teleported { position = e.position })
					append(&s.events, Event_Mouse_Button_Went_Down { button = .Left })
				}

				touches_down += 1

			case Event_Touch_Moved:
				if e.id == s.touch_to_mouse_id {
					append(&s.events, Event_Mouse_Move { position = e.position })
				}

			case Event_Touch_Went_Up:
				touches_down = max(touches_down - 1, 0)

				if e.id == s.touch_to_mouse_id {
					s.touch_to_mouse_id = TOUCH_TO_MOUSE_ID_NONE
					append(&s.events, Event_Mouse_Move { position = e.position })
					append(&s.events, Event_Mouse_Button_Went_Up { button = .Left })
				}

			case Event_Touch_Cancelled:
				touches_down = max(touches_down - 1, 0)

				if e.id == s.touch_to_mouse_id {
					s.touch_to_mouse_id = TOUCH_TO_MOUSE_ID_NONE
					append(&s.events, Event_Mouse_Button_Went_Up { button = .Left })
				}
			}
		}

	case .Mouse_To_Touch:
		num_platform_events := len(s.events)
		mouse_position := s.mouse_position
		touch_is_down := _find_touch(EMULATED_TOUCH_ID) != nil
		touch_ended_this_frame := false

		for i in 0..<num_platform_events {
			#partial switch e in s.events[i] {
			case Event_Mouse_Move:
				mouse_position = e.position

				if touch_is_down {
					append(&s.events, Event_Touch_Moved {
						id = EMULATED_TOUCH_ID,
						position = e.position,
					})
				}

			case Event_Mouse_Teleported:
				mouse_position = e.position

			case Event_Mouse_Button_Went_Down:
				if e.button == .Left && !touch_is_down && !touch_ended_this_frame {
					touch_is_down = true
					append(&s.events, Event_Touch_Went_Down {
						id = EMULATED_TOUCH_ID,
						position = mouse_position,
					})
				}

			case Event_Mouse_Button_Went_Up:
				if e.button == .Left && touch_is_down {
					touch_is_down = false
					touch_ended_this_frame = true
					append(&s.events, Event_Touch_Went_Up {
						id = EMULATED_TOUCH_ID,
						position = mouse_position,
					})
				}
			}
		}
	}

	for &event in s.events {
		switch &e in event {
		case Event_Close_Window_Requested:
			s.close_window_requested = true

		case Event_Key_Went_Down:
			s.key_went_down[e.key] = true
			s.key_is_held[e.key] = true

		case Event_Key_Went_Up:
			s.key_went_up[e.key] = true
			s.key_is_held[e.key] = false

		case Event_Key_Repeat:
			s.key_repeat[e.key] = true

		case Event_Mouse_Button_Went_Down:
			s.mouse_button_went_down[e.button] = true
			s.mouse_button_is_held[e.button] = true

		case Event_Mouse_Button_Went_Up:
			s.mouse_button_went_up[e.button] = true
			s.mouse_button_is_held[e.button] = false

		case Event_Typed_Rune:
			append(&s.typed_runes, e.typed)

		case Event_Mouse_Move:
			prev_pos := s.mouse_position
			s.mouse_position.x = e.position.x
			s.mouse_position.y = e.position.y

			s.mouse_delta += s.mouse_position - prev_pos

		case Event_Mouse_Teleported:
			s.mouse_position.x = e.position.x
			s.mouse_position.y = e.position.y

		case Event_Mouse_Wheel:
			s.mouse_wheel_delta = e.delta

		case Event_Mouse_Wheel_Horizontal:
			s.mouse_wheel_delta_horizontal = e.delta

		case Event_Touch_Went_Down:
			appended := append(&s.touches, Touch {
				id = e.id,
				position = e.position,
				went_down = true,
			})

			if appended == 0 {
				log.debugf("Dropped a touch, already tracking the maximum of %v touches", MAX_TOUCHES)
			}

		case Event_Touch_Moved:
			if t := _find_touch(e.id); t != nil {
				t.delta += e.position - t.position
				t.position = e.position
			}

		case Event_Touch_Went_Up:
			if t := _find_touch(e.id); t != nil {
				t.delta += e.position - t.position
				t.position = e.position
				t.went_up = true
			}

		case Event_Touch_Cancelled:
			if t := _find_touch(e.id); t != nil {
				// The position is left as it is. The Touch Cancelled event does not carry it, so we
				// reuse the position from the last frame.
				t.went_up = true
				t.cancelled = true
			}

		case Event_Gamepad_Button_Went_Down:
			if e.gamepad < MAX_GAMEPADS {
				s.gamepad_button_went_down[e.gamepad][e.button] = true
				s.gamepad_button_is_held[e.gamepad][e.button] = true
			}

		case Event_Gamepad_Button_Went_Up:
			if e.gamepad < MAX_GAMEPADS {
				s.gamepad_button_went_up[e.gamepad][e.button] = true
				s.gamepad_button_is_held[e.gamepad][e.button] = false
			}

		case Event_Screen_Resize:
			// Recorded draw calls were meant for the old swapchain size.
			draw_current_batch()
			s.rb.resize_swapchain(s.rb_state, e.width, e.height)
			_update_projection_matrix()

		case Event_Window_Focused:			

		case Event_Window_Unfocused:
			for k in Keyboard_Key {
				if s.key_is_held[k] {
					s.key_is_held[k] = false
					s.key_went_up[k] = true
				}
			}

			for b in Mouse_Button {
				if s.mouse_button_is_held[b] {
					s.mouse_button_is_held[b] = false
					s.mouse_button_went_up[b] = true
				}
			}

			for gp in 0..<MAX_GAMEPADS {
				for b in Gamepad_Button {
					if s.gamepad_button_is_held[gp][b] {
						s.gamepad_button_is_held[gp][b] = false
						s.gamepad_button_went_up[gp][b] = true
					}
				}
			}

			for &t in s.touches {
				if !t.went_up {
					t.went_up = true
					t.cancelled = true
				}
			}

			s.touch_to_mouse_id = TOUCH_TO_MOUSE_ID_NONE

		case Event_Window_Scale_Changed:
			draw_current_batch()
			s.rb.resize_swapchain(s.rb_state, e.screen_width, e.screen_height)
		}
	}
}

// Fetch a list of all events that happened this frame. Most games can use the `key_is_held`, 
// `mouse_button_went_down` etc procedures to check input state. But if you want a list of events
// instead, then you can use this. These events will also include things like "Window Focus" events
// and "Window Resize" events.
//
// Note: Gamepad axis movement (analogue sticks and analogue triggers) are _not_ events. Those can
// only be queried using `k2.get_gamepad_axis`.
//
// Warning: The returned slice is only valid during the current frame! You can make a clone of it
// using the `slice.clone` procedure (import `core:slice`).
get_events :: proc() -> []Event {
	assert_initialized()
	return s.events[:]
}

// Returns how many seconds the previous frame took. Often a tiny number such as 0.016 s.
//
// This value is updated when `calculate_frame_time()` runs (which is also called by `update()`).
get_frame_time :: proc() -> f32 {
	assert_initialized()
	return s.frame_time
}

// Returns how many seconds has elapsed since the game started. This is a `f64` number, giving good
// precision when the application runs for a long time.
//
// This value is updated when `calculate_frame_time()` runs (which is also called by `update()`).
get_time :: proc() -> f64 {
	assert_initialized()
	return s.time
}

// Enable or disable vertical sync. When `present` runs, vertical sync makes the game wait until the
// screen has refreshed. This avoids any "tearing" where you see two frames at once. Vertical sync
// effectively limits the framerate of your game to the refresh rate of your monitor.
//
// Vertical sync is enabled by default. It can be disabled when `init` is called using
// `options.disable_vsync = true`.
//
// WEB: Vertical sync is not possible to disable.
set_vsync :: proc(enabled: bool) {
	assert_initialized()
	s.rb.set_vsync(s.rb_state, enabled)
}

// Limit the game to not running any faster than a certain number of frames per second. Set `0` to
// disable FPS limit. The FPS limit is disabled by default. It can be set during `init` using
// `options.fps_limit`.
//
// The FPS limit is implemented by sleeping inside `k2.present()`. Since sleeps are not exact, it
// will sleep within 2 milliseconds of the target time and then "busy loop" the last 2 milliseconds.
//
// WEB: FPS limit is not available.
set_fps_limit :: proc(fps: int) {
	assert_initialized()

	when !FPS_LIMIT_SUPPORTED {
		log.warn("Limiting the FPS is not supported on this platform.")
		return
	}

	s.fps_limit_frame_duration = fps > 0 ? time.Second / time.Duration(fps) : 0
}

// Resize the drawing area of the window (the screen) to a new size. While the user cannot resize
// windows with `window_mode == .Windowed_Resizable`, this procedure is able to resize such windows.
set_screen_size :: proc(width: int, height: int) {
	assert_initialized()

	// Recorded draw calls were meant for the old screen size.
	draw_current_batch()
	pf.set_screen_size(s.pf_state, width, height)
	s.rb.resize_swapchain(
		s.rb_state,
		pf.get_screen_width(s.pf_state),
		pf.get_screen_height(s.pf_state),
	)
}

// Gets the width of the drawing area within the window.
get_screen_width :: proc() -> int {
	assert_initialized()
	return pf.get_screen_width(s.pf_state)
}

// Gets the height of the drawing area within the window.
get_screen_height :: proc() -> int  {
	assert_initialized()
	return pf.get_screen_height(s.pf_state)
}

// Gets the screen width and height as a 2D vector.
get_screen_size :: proc() -> Vec2 {
	assert_initialized()
	return {
		f32(pf.get_screen_width(s.pf_state)),
		f32(pf.get_screen_height(s.pf_state)),
	}
}

// Change the window title.
set_window_title :: proc(title: string) {
	assert_initialized()
	pf.set_window_title(s.pf_state, title)
}

// Moves the window.
//
// This does nothing for web builds.
set_window_position :: proc(x: int, y: int) {
	assert_initialized()
	pf.set_window_position(s.pf_state, x, y)
}

// Gets the window position in the same coordinate system used by `set_window_position`.
//
// This returns {} for web and Wayland builds.
get_window_position :: proc() -> Vec2 {
	assert_initialized()
	return pf.get_window_position(s.pf_state)
}

// Fetch the scale of the window. This usually comes from some DPI scaling setting in the OS.
// 1 means 100% scale, 1.5 means 150% etc.
//
// Karl2D does not do any automatic scaling. If you want a scaled resolution, then multiply the
// wanted resolution by the scale and send it into `set_screen_size`. You can use a camera and set
// the zoom to the window scale in order to make things the same percieved size.
get_window_scale :: proc() -> f32 {
	assert_initialized()
	return pf.get_window_scale(s.pf_state)
}

// Use to change between windowed mode, resizable windowed mode and fullscreen
set_window_mode :: proc(window_mode: Window_Mode) {
	assert_initialized()
	pf.set_window_mode(s.pf_state, window_mode)
}

// Fetch the most recent window mode, set by either `init` or `set_window_mode`.
get_window_mode :: proc() -> Window_Mode {
	assert_initialized()
	return pf.get_window_mode(s.pf_state)
}

// SPECIAL PROC: Can be used before `k2.init` has been executed.
//
// Get a list of all currently connected monitors. The `id` on each `Monitor_Info` can be used with
// `set_window_monitor`.
//
// Note the allocator parameter: The returned slice is allocated and also contains `name` fields
// that are allocated.
get_monitors :: proc(allocator := context.allocator) -> []Monitor_Info {
	return pf.get_monitors(s != nil ? s.pf_state : nil, allocator)
}

// Get the ID of the monitor that the game is currently displayed on. If the window spans several
// monitors, then the one it overlaps the most is used.
get_window_monitor :: proc() -> Monitor_Id {
	assert_initialized()
	return pf.get_window_monitor(s.pf_state)
}

// Move the window to some monitor. If the game is running in fullscreen, then the fullscreen window
// will be moved and properly resized.
//
// Get a list of all monitors using `get_monitors`.
set_window_monitor :: proc(monitor: Monitor_Id) {
	assert_initialized()
	pf.set_window_monitor(s.pf_state, monitor)
}

// Sets the icon shown in the titlebar and the OS's program switcher bar. Load the image using for
// example `k2.load_image_from_file`.
//
// The data of `image` is copied, so you can destroy it after running this.
//
// On web this modifies the icon shown on the tab.
//
// Returns `true` if the icon was set.
set_window_icon :: proc(image: Image) -> bool {
	assert_initialized()

	if image.width <= 0 || image.height <= 0 {
		log.error("Invalid icon image: height or width is zero or negative")
		return false
	}

	if len(image.pixels) != image.width*image.height {
		log.error("Invalid icon image: the pixels array is not of size image.width*image.height")
		return false
	}

	return pf.set_window_icon(s.pf_state, image)
}

// Flushes the current batch. A batch consists of a number of draw calls and a vertex buffer. This
// procedure sends all that off to the rendering backend for drawing. Normally, you do not need to
// call this procedure manually. It is done automatically when `present` or `clear` run. It can also
// happen when you destroy a resource such as a texture or shader that is used in the current
// batch.
//
// All the draw calls of a batch share a vertex buffer of VERTEX_BUFFER_MAX bytes. The shader
// dictates how big a vertex is. The maximum number of vertices in a batch is therefore
// `VERTEX_BUFFER_MAX / shader.vertex_size`. Running out of room flushes the batch automatically.
draw_current_batch :: proc() {
	if s.current_draw_call.vertex_count > 0 {
		append(&s.batch_draw_calls, s.current_draw_call)
	}

	if len(s.batch_draw_calls) > 0 {
		_update_font_atlas()
		s.rb.draw(
			s.rb_state,
			s.vertex_buffer_cpu[:s.vertex_buffer_cpu_used],
			s.batch_draw_calls[:],
		)
		runtime.clear(&s.batch_draw_calls)
	}

	// The draw calls have data that is allocated using the batch_allocator. It can now be cleared,
	// since all draw calls have been dispatched.
	s.current_draw_call = {}
	s.draw_call_changes = DRAW_CALL_CHANGE_ALL
	s.vertex_buffer_cpu_used = 0
	free_all(s.batch_allocator)
}

//-------//
// INPUT //
//-------//

// Returns true if a keyboard key went down between the current and the previous frame. Set when
// 'process_events' runs.
//
// If `allow_repeat` is true, then this also returns true for OS-generated key-repeat events (the
// same behavior a text editor wants when you hold down Backspace). The repeat rate and initial
// delay come from the operating system's keyboard settings.
key_went_down :: proc(key: Keyboard_Key, allow_repeat := false) -> bool {
	if s.key_went_down[key] {
		return true
	}

	if allow_repeat && s.key_repeat[key] {
		return true
	}

	return false
}

// Returns true if a keyboard key went up (was released) between the current and the previous frame.
// Set when 'process_events' runs.
key_went_up :: proc(key: Keyboard_Key) -> bool {
	return s.key_went_up[key]
}

// Returns true if a keyboard is currently being held down. Set when 'process_events' runs.
key_is_held :: proc(key: Keyboard_Key) -> bool {
	return s.key_is_held[key]
}

// Returns all the Unicode code points that were typed since the last frame, taking the current
// keyboard layout into account. Commonly used for text input fields.
//
// Warning: The returned slice is only valid during the current frame! You can make a clone of it
// using the `slice.clone` procedure (import `core:slice`).
get_typed_runes :: proc() -> []rune {
	return s.typed_runes[:]
}

// Returns all touches that were active during this frame. Touches that ended this frame are also
// included: They have `went_up` set to `true`.
//
// Note: The order of touches may vary from frame to frame. Use the `id` of a touch to identify it
// between frames.
//
// By default, touches cause left mouse button events to happen as well. This way, many mouse-
// controlled desktop games work on touch as well. Control that behavior using
// `set_mouse_touch_emulation`.
//
// Warning: The returned slice is only valid during the current frame!
get_touches :: proc() -> []Touch {
	assert_initialized()
	return s.touches[:]
}

// Controls if touches should cause mouse events, or if mouse events should cause touche events. Or
// if none of these things should happen. `k2.init` sets this to `.Touch_To_Mouse` by default so
// that desktop games have rudimentary functionality on touch screens.
//
// If your handles both touch and mouse input, then you want this set to `.None`.
set_mouse_touch_emulation :: proc(emulation: Mouse_Touch_Emulation) {
	assert_initialized()

	if emulation == s.mouse_touch_emulation {
		return
	}

	switch s.mouse_touch_emulation {
	case .None:

	case .Touch_To_Mouse:
		if s.touch_to_mouse_id != TOUCH_TO_MOUSE_ID_NONE {
			s.touch_to_mouse_id = TOUCH_TO_MOUSE_ID_NONE

			if s.mouse_button_is_held[.Left] {
				s.mouse_button_is_held[.Left] = false
				s.mouse_button_went_up[.Left] = true
			}
		}

	case .Mouse_To_Touch:
		if t := _find_touch(EMULATED_TOUCH_ID); t != nil && !t.went_up {
			t.went_up = true
			t.cancelled = true
		}
	}

	s.mouse_touch_emulation = emulation
}

@(deprecated="Use set_mouse_touch_emulation instead.")
set_touch_events_from_mouse :: proc(enabled: bool) {
	set_mouse_touch_emulation(enabled ? .Mouse_To_Touch : .None)
}

// Returns which modifiers are held. The possible values are `Control`, `Alt`, `Shift` and `Super`.
// You can check that an exact set of modifiers are held like so:
//
// `if k2.get_held_modifiers() == { .Control, Shift} {}`
//
// The above will only be true if left/right control are held and left/right shift are held. It will
// return false if any of the alt or super keys are held.
//
// This is useful for checking for held modifiers for hotkeys in user interfaces. If you want to
// associate an in-game action with a specific key such as Left Control, then it's better to just do
// `if k2.key_is_held(.Left_Control) {}`
get_held_modifiers :: proc() -> bit_set[Modifier] {
	res: bit_set[Modifier]

	if s.key_is_held[.Left_Control] || s.key_is_held[.Right_Control] {
		res += { .Control }
	}

	if s.key_is_held[.Left_Alt] || s.key_is_held[.Right_Alt] {
		res += { .Alt }
	}

	if s.key_is_held[.Left_Shift] || s.key_is_held[.Right_Shift] {
		res += { .Shift }
	}

	if s.key_is_held[.Left_Super] || s.key_is_held[.Right_Super] {
		res +=  { .Super }
	}

	return res
}

// Returns true if a mouse button went down between the current and the previous frame. Specify
// which mouse button using the `button` parameter.
//
// Set when 'process_events' runs.
mouse_button_went_down :: proc(button: Mouse_Button) -> bool {
	return s.mouse_button_went_down[button]
}

// Returns true if a mouse button went up (was released) between the current and the previous frame.
// Specify which mouse button using the `button` parameter.
//
// Set when 'process_events' runs.
mouse_button_went_up :: proc(button: Mouse_Button) -> bool {
	return s.mouse_button_went_up[button]
}

// Returns true if a mouse button is currently being held down. Specify which mouse button using the
// `button` parameter. Set when 'process_events' runs.
mouse_button_is_held :: proc(button: Mouse_Button) -> bool {
	return s.mouse_button_is_held[button]
}

// Returns how many clicks the mouse wheel has scrolled between the previous and current frame.
// Positive means scrolling up.
get_mouse_wheel_delta :: proc() -> f32 {
	return s.mouse_wheel_delta
}

// Returns how many clicks the horizontal mouse wheel has scrolled between the previous and current
// frame. Positive means scrolling right.
//
// A tilt wheel or a two-finger sideways swipe on a trackpad drives this one.
get_mouse_wheel_delta_horizontal :: proc() -> f32 {
	return s.mouse_wheel_delta_horizontal
}

// Returns the mouse position, measured from the top-left corner of the window.
get_mouse_position :: proc() -> Vec2 {
	return s.mouse_position
}

// Returns how many pixels the mouse moved between the previous and the current frame.
get_mouse_delta :: proc() -> Vec2 {
	return s.mouse_delta
}

// Locks the mouse within the window. While the mouse is locked, you should no longer use
// get_mouse_position, as it may have weird/static values. Instead, use get_mouse_delta to fetch how
// much the mouse have been moved.
//
// On some platforms the mouse is just stuck at a specific point. On other platforms it may be
// teleported back to the center of the window on each frame.
//
// This call does not hide the cursor, do that separately using `set_cursor_hidden`.
//
// If the window loses focus, then the mouse may get unlocked. You can query the current lock
// status using `is_mouse_locked`, which should take into account if the OS has unlocked it for you
set_mouse_locked :: proc(locked: bool) {
	pf.set_mouse_locked(s.pf_state, locked)
}

// Returns true if the mouse is currently locked. Note that the mouse can get unlocked by the OS,
// even though you previously called `set_mouse_locked(true)`. Therefore, it's best to check the
// current status using this procedure and then lock the mouse if needed.
is_mouse_locked :: proc() -> bool {
	return pf.is_mouse_locked(s.pf_state)
}

@(deprecated="Use set_mouse_locked instead")
set_cursor_locked :: proc(locked: bool) {
	set_mouse_locked(locked)
}

@(deprecated="Use is_mouse_locked instead")
is_cursor_locked :: proc() -> bool {
	return is_mouse_locked()
}

// Returns true if a gamepad with the supplied index is connected. The parameter should be a value
// between 0 and MAX_GAMEPADS.
is_gamepad_active :: proc(gamepad: Gamepad_Index) -> bool {
	return pf.is_gamepad_active(s.pf_state, gamepad)
}

// Returns true if a gamepad button went down between the previous and the current frame.
gamepad_button_went_down :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= MAX_GAMEPADS {
		return false
	}

	return s.gamepad_button_went_down[gamepad][button]
}

// Returns true if a gamepad button went up (was released) between the previous and the current
// frame.
gamepad_button_went_up :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= MAX_GAMEPADS {
		return false
	}

	return s.gamepad_button_went_up[gamepad][button]
}

// Returns true if a gamepad button is currently held down.
//
// The "trigger buttons" on some gamepads also have an analogue "axis value" associated with them.
// Fetch that value using `get_gamepad_axis()`.
gamepad_button_is_held :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= MAX_GAMEPADS {
		return false
	}

	return s.gamepad_button_is_held[gamepad][button]
}

// Returns the value of analogue gamepad axes such as the thumbsticks and trigger buttons. The value
// is in the range -1 to 1 for sticks and 0 to 1 for trigger buttons.
get_gamepad_axis :: proc(gamepad: Gamepad_Index, axis: Gamepad_Axis) -> f32 {
	return pf.get_gamepad_axis(s.pf_state, gamepad, axis)
}

// Set the left and right vibration motor speed. The range of left and right is 0 to 1. Note that on
// most gamepads, the left motor is "low frequency" and the right motor is "high frequency". They do
// not vibrate with the same speed.
set_gamepad_vibration :: proc(gamepad: Gamepad_Index, left: f32, right: f32) {
	pf.set_gamepad_vibration(s.pf_state, gamepad, left, right)
}

//---------//
// DRAWING //
//---------//

// Draw a colored rectangle. The rectangles have their (x, y) position in the top-left corner of the
// rectangle.
//
// Optional parameters:
// - origin: The point to rotate around, also offsets the position of the rect. If the origin is
//   `(0, 0)`, then the rectangle rotates around the top-left corner of the rectangle. If it is
//   `(rect.w/2, rect.h/2)` then the rectangle rotates around its center.
// - rotation: The rotation to apply, in radians
draw_rect :: proc(rect: Rect, color: Color, origin: Vec2 = {}, rotation: f32 = 0) {
	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 6)
	tl, tr, bl, br: Vec2

	// Rotation adapted from Raylib's "DrawTexturePro"
	if rotation == 0 {
		x := rect.x - origin.x
		y := rect.y - origin.y
		tl = { x,          y }
		tr = { x + rect.w, y }
		bl = { x,          y + rect.h }
		br = { x + rect.w, y + rect.h }
	} else {
		sin_rot := math.sin(rotation)
		cos_rot := math.cos(rotation)
		x := rect.x
		y := rect.y
		dx := -origin.x
		dy := -origin.y

		tl = {
			x + dx * cos_rot - dy * sin_rot,
			y + dx * sin_rot + dy * cos_rot,
		}

		tr = {
			x + (dx + rect.w) * cos_rot - dy * sin_rot,
			y + (dx + rect.w) * sin_rot + dy * cos_rot,
		}

		bl = {
			x + dx * cos_rot - (dy + rect.h) * sin_rot,
			y + dx * sin_rot + (dy + rect.h) * cos_rot,
		}

		br = {
			x + (dx + rect.w) * cos_rot - (dy + rect.h) * sin_rot,
			y + (dx + rect.w) * sin_rot + (dy + rect.h) * cos_rot,
		}
	}

	positions := [6]Vec2 { tl, tr, br, tl, br, bl }
	uvs := [6]Vec2 { {0, 0}, {1, 0}, {1, 1}, {0, 0}, {1, 1}, {0, 1} }
	batch_vertices(positions[:], uvs[:], color)
}

// Creates a rectangle from a position and a size and draws it using the specified color.
//
// Optional parameters:
// - origin: The point to rotate around, also offsets the position of the rect. If the origin is
//   `(0, 0)`, then the rectangle rotates around the top-left corner of the rectangle. If it is
//   `(rect.w/2, rect.h/2)` then the rectangle rotates around its center.
// - rotation: The rotation to apply, in radians
draw_rect_vec :: proc(
	position: Vec2,
	size: Vec2,
	color: Color,
	origin: Vec2 = {},
	rotation: f32 = 0,
) {
	draw_rect(rect_from_pos_size(position, size), color, origin, rotation)
}

@(deprecated="Use draw_rect instead")
draw_rect_ex :: proc(r: Rect, origin: Vec2, rot: f32, c: Color) {
	draw_rect(r, c, origin, rot)
}

// Draw the outline of a rectangle with a specific thickness.
//
// The outline can be inside, outside or centered on the edge of the rectangle, choose which with
// `placement`. The default is inside.
draw_rect_outline :: proc(
	rect: Rect,
	thickness: f32,
	color: Color,
	placement := Outline_Placement.Inside,
	origin: Vec2 = {},
	rotation: f32 = 0,
) {
	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 24)

	outer: f32
	inner: f32

	switch placement {
	case .Inside:
		outer = 0
		inner = thickness
	case .Center:
		outer = -thickness/2
		inner = thickness/2
	case .Outside:
		outer = -thickness
		inner = 0
	}

	inner_x := min(inner, rect.w/2)
	inner_y := min(inner, rect.h/2)

	points := [8]Vec2 {
		{ outer, outer },
		{ rect.w - outer, outer },
		{ rect.w - outer, rect.h - outer },
		{ outer, rect.h - outer },
		{ inner_x, inner_y },
		{ rect.w - inner_x, inner_y },
		{ rect.w - inner_x, rect.h - inner_y },
		{ inner_x, rect.h - inner_y },
	}

	if rotation == 0 {
		for &p in points {
			p = {rect.x, rect.y} + p - origin
		}
	} else {
		sin_rot := math.sin(rotation)
		cos_rot := math.cos(rotation)

		for &p in points {
			d := p - origin
			p = {
				rect.x + d.x * cos_rot - d.y * sin_rot,
				rect.y + d.x * sin_rot + d.y * cos_rot,
			}
		}
	}

	positions: [24]Vec2
	uvs: [24]Vec2

	for side in 0..<4 {
		next := (side + 1) % 4
		positions[side*6 + 0] = points[side]
		positions[side*6 + 1] = points[next]
		positions[side*6 + 2] = points[4 + next]
		positions[side*6 + 3] = points[side]
		positions[side*6 + 4] = points[4 + next]
		positions[side*6 + 5] = points[4 + side]
	}

	batch_vertices(positions[:], uvs[:], color)
}

// Like `draw_rect_outline` but the position and size of the rectangle come as two parameters.
draw_rect_outline_vec :: proc(
	position: Vec2,
	size: Vec2,
	thickness: f32,
	color: Color,
	placement := Outline_Placement.Inside,
	origin: Vec2 = {},
	rotation: f32 = 0,
) {
	draw_rect_outline(
		rect_from_pos_size(position, size),
		thickness,
		color,
		placement,
		origin,
		rotation,
	)
}

// Draw rectangle with rounded edges
// Segments represents how many triangles the corners will have multiplied by 2
draw_rect_rounded::proc(rec: Rect, roundness: f32, c: Color, origin: Vec2 = 0, rot: f32 = 0, segments: int = 3,) {
	roundness := roundness
	segments := segments * 2

	if roundness <= 0 { // if not a rounded rectangle will just draw a regular rect
		draw_rect_ex(rec, origin, rot, c)
		return
	}
	// (6 * segments * 4) 6 is the number of verts in a segment. 4 is the number of corners
	// (6*5) 6 is the number of verts in a quad. 5 is the number of quads
	vert_count:=(6 * segments * 4)+(6*5)
	if s.vertex_buffer_cpu_used + s.batch_shader.vertex_size * vert_count > len(s.vertex_buffer_cpu) {
		draw_current_batch()
	}
	if s.batch_texture != s.shape_drawing_texture {
		draw_current_batch()
	}
	s.batch_texture = s.shape_drawing_texture
	
	
	if roundness >= 1 {// clamps the roundness value to 1
		roundness = 1
	}
	
	// Calculate corner radius
	radius:f32
	if rec.w > rec.h {
		radius = (rec.h * roundness) / 2
	}else{
		radius = (rec.w * roundness) / 2
	}

	if radius <= 0 {
		return
	}
	
	stepLength:f32 = 90 / cast(f32)segments

	// Diagram points and part of the math was adapted from Raylib's "DrawRectangleRounded"
	/*
	Quick sketch to make sense of all of this,
	there are 9 parts to draw, also mark the 12 points we'll use
	      P0____________________P1
	      /|                    |\
	     /1|          2         |3\
	 P7 /__|____________________|__\ P2
	   |   |P8                P9|   |
	   | 8 |          9         | 4 |
	   | __|____________________|__ |
	 P6 \  |P11              P10|  / P3
	     \7|          6         |5/
	      \|____________________|/
	      P5                    P4
	*/
	// Coordinates of the 12 points that define the rounded rect
	// These cords are in locale space {0,0}
	point:[12]Vec2
	point = {
		{ radius,			0},					// P0
		{(rec.w) - radius,	0},					// P1
		{ rec.w,			radius},			// P2
		{ rec.w,			(rec.h) - radius},	// P3
		{(rec.w) - radius,	rec.h},				// P4
		{ radius,			rec.h},				// P5
		{ 0,				(rec.h) - radius},	// P6
		{ 0,				radius},			// P7
		{ radius,			radius},			// P8
		{(rec.w) - radius,	radius},			// P9
		{(rec.w) - radius,	(rec.h) - radius},	// P10
		{ radius,			(rec.h) - radius},	// P11
	}
	
	centers:[4]Vec2= { point[8], point[9], point[10], point[11] }// The center of the 4 rounded corners
	angles:[4]f32 = { 180, 270, 0, 90 }
	tl, tr, bl, br :Vec2
	
	// Shifts all of the points "Pos and Origin"
	// If rot != 0 then it will rotate them as well
	if rot == 0 {
		xy :Vec2= {rec.x,rec.y}
		for &p in point{// this shifts all of the points to the correct pos
			p += xy
			p += -origin
		}
	}else{
		sin_rot := math.sin(rot)
		cos_rot := math.cos(rot)
		x := rec.x
		y := rec.y
		dx := -origin.x
		dy := -origin.y
		// this shifts all of the points to the correct pos and rotates it
		for &p in point{
			p = {
				x + (dx + p.x) * cos_rot - (dy + p.y) * sin_rot,
				y + (dx + p.x) * sin_rot + (dy + p.y) * cos_rot,
			}
		}
	}
	
	// Draw all the 4 corners: 
	// [1] Upper Left Corner, 
	// [3] Upper Right Corner, 
	// [5] Lower Right Corner, 
	// [7] Lower Left Corner
	for k :int= 0; k < 4; k+=1 {
		angle :f32= angles[k]
		center :Vec2= centers[k]
		// NOTE: Every QUAD actually represents two segments
		for i := 0; i < segments/2; i+=1 {
			// Shifts all of the points "Pos and Origin"
			// if rot != 0 then it will rotate them as well
			// It will then draw the corners
			if rot == 0 {
				x := center.x + rec.x - origin.x
				y := center.y + rec.y - origin.y
				tl = { x,y }
				tr = { 
					x + math.cos_f32((math.PI/180)*(angle + stepLength*2))*radius,
					y + math.sin_f32((math.PI/180)*(angle + stepLength*2))*radius,
				}
				bl = {
					x + math.cos_f32((math.PI/180)*(angle + stepLength))*radius,
					y + math.sin_f32((math.PI/180)*(angle + stepLength))*radius,
				}
				br = {
					x + math.cos_f32((math.PI/180)*angle)*radius,
					y + math.sin_f32((math.PI/180)*angle)*radius,
				}
			} else {
				sin_rot := math.sin(rot)
				cos_rot := math.cos(rot)
				x := rec.x
				y := rec.y
				dx := center.x - origin.x
				dy := center.y - origin.y
				
				tl = {
					x + (dx) * cos_rot - (dy) * sin_rot,
					y + (dx) * sin_rot + (dy) * cos_rot,
				}
				
				tr_cos_rot := math.cos_f32((math.PI/180)*(angle + stepLength*2))*radius
				tr_sin_rot := math.sin_f32((math.PI/180)*(angle + stepLength*2))*radius
				tr = {
					x + (dx + tr_cos_rot) * cos_rot - (dy + tr_sin_rot) * sin_rot,
					y + (dx + tr_cos_rot) * sin_rot + (dy + tr_sin_rot) * cos_rot,
				}
				
				bl_cos_rot := math.cos_f32((math.PI/180)*(angle + stepLength))*radius
				bl_sin_rot := math.sin_f32((math.PI/180)*(angle + stepLength))*radius
				bl = {
					x + (dx + bl_cos_rot) * cos_rot - (dy + bl_sin_rot) * sin_rot,
					y + (dx + bl_cos_rot) * sin_rot + (dy + bl_sin_rot) * cos_rot,
				}
				
				br_cos_rot := math.cos_f32((math.PI/180)*angle)*radius
				br_sin_rot := math.sin_f32((math.PI/180)*angle)*radius
				br = {
					x + (dx + br_cos_rot) * cos_rot - (dy + br_sin_rot) * sin_rot,
					y + (dx + br_cos_rot) * sin_rot + (dy + br_sin_rot) * cos_rot,
				}
			}
			batch_vertex(tl, {0, 0}, c)
			batch_vertex(br, {1, 0}, c)
			batch_vertex(bl, {1, 1}, c)
			
			batch_vertex(tl, {0, 0}, c)
			batch_vertex(tr, {1, 1}, c)
			batch_vertex(bl, {0, 1}, c)

			angle += (stepLength*2)
		}
	}
	// [2] Upper Rectangle
	tl = point[0]
	tr = point[8]
	bl = point[1]
	br = point[9]
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(tr, {1, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(bl, {0, 1}, c)

	// [4] Right Rectangle
	tl = point[2]
	tr = point[9]
	bl = point[3]
	br = point[10]
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(tr, {1, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(bl, {0, 1}, c)

	// [6] Bottom Rectangle
	tl = point[11]
	tr = point[5]
	bl = point[10]
	br = point[4]
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(tr, {1, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(bl, {0, 1}, c)

	// [8] Left Rectangle 
	tl = point[7]
	tr = point[6]
	bl = point[8]
	br = point[11]
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(tr, {1, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(bl, {0, 1}, c)

	// [9] Middle Rectangle
	tl = point[8]
	tr = point[11]
	bl = point[9]
	br = point[10]
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(tr, {1, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(tl, {0, 0}, c)
	batch_vertex(br, {1, 1}, c)
	batch_vertex(bl, {0, 1}, c)
}


// Draw a circle with a certain center and radius. Note the `segments` parameter: This circle is not
// perfect! It is drawn using a number of "cake segments".
draw_circle :: proc(center: Vec2, radius: f32, color: Color, segments := 16) {
	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 3*segments)

	prev := center + {radius, 0}
	for s in 1..=segments {
		sr := (f32(s)/f32(segments)) * 2*math.PI
		rot := linalg.matrix2_rotate(sr)
		p := center + rot * Vec2{radius, 0}

		positions := [3]Vec2 { prev, p, center }
		uvs := [3]Vec2 { {0, 0}, {1, 0}, {1, 1} }
		batch_vertices(positions[:], uvs[:], color)

		prev = p
	}
}

// Draw the outline of a circle. Like `draw_circle` but only a ring of `thickness` is drawn.
//
// The outline's placement can be inside, outside or centered on the edge of the circle, choose
// using `placement`. The default is inside.
draw_circle_outline :: proc(
	center: Vec2,
	radius: f32,
	thickness: f32,
	color: Color,
	placement := Outline_Placement.Inside,
	segments := 16,
) {
	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 6*segments)

	outer_radius: f32
	inner_radius: f32

	switch placement {
	case .Inside:
		outer_radius = radius
		inner_radius = radius - thickness
	case .Center:
		outer_radius = radius + thickness/2
		inner_radius = radius - thickness/2
	case .Outside:
		outer_radius = radius + thickness
		inner_radius = radius
	}

	inner_radius = max(inner_radius, 0)

	prev_dir := Vec2{1, 0}
	for s in 1..=segments {
		sr := (f32(s)/f32(segments)) * 2*math.PI
		dir := linalg.matrix2_rotate(sr) * Vec2{1, 0}

		prev_outer := center + prev_dir * outer_radius
		prev_inner := center + prev_dir * inner_radius
		cur_outer := center + dir * outer_radius
		cur_inner := center + dir * inner_radius

		positions := [6]Vec2 { prev_outer, cur_outer, cur_inner, prev_outer, cur_inner, prev_inner }
		uvs: [6]Vec2
		batch_vertices(positions[:], uvs[:], color)

		prev_dir = dir
	}
}

// Draws a line from `start` to `end` of a certain thickness.
draw_line :: proc(start: Vec2, end: Vec2, thickness: f32, color: Color) {
	d := end - start
	major := max(abs(d.x), abs(d.y))
	n := Vec2{0, thickness * 0.5}
	cap := Vec2{max(0.5, thickness * 0.5), 0}

	if major > 0 {
		length := linalg.length(d)
		n = Vec2{-d.y, d.x} * (thickness * 0.5 / length)
		cap = d * max(0.5 / major, thickness * 0.5 / length)
	}

	a := start + 0.5 - cap + s.line_nudge
	b := end + 0.5 + cap + s.line_nudge

	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 6)
	positions := [6]Vec2 { a + n, b + n, b - n, a + n, b - n, a - n }
	uvs := [6]Vec2 { {0, 0}, {1, 0}, {1, 1}, {0, 0}, {1, 1}, {0, 1} }
	batch_vertices(positions[:], uvs[:], color)
}

// Draws a series of lines that connects the supplied points. Pass `closed = true` in order to
// make the last point return to the first one.
draw_line_strip :: proc(points: []Vec2, thickness: f32, color: Color, closed := false) {
	count := len(points)

	if count == 0 {
		return
	}

	if count == 1 {
		draw_line(points[0], points[0], thickness, color)
		return
	}

	Joint :: struct {
		in_left, in_right: Vec2,
		out_left, out_right: Vec2,
		bevel: bool,
		bevel_tri: [3]Vec2,
		bevel_uvs: [3]Vec2,
	}

	half := thickness * 0.5
	segment_count := closed ? count : count - 1

	joint :: proc(points: []Vec2, i: int, half: f32, closed: bool) -> Joint {
		count := len(points)
		cur := points[i] + 0.5 + s.line_nudge
		has_prev := closed || i > 0
		has_next := closed || i < count - 1
		d_in: Vec2
		d_out: Vec2

		if has_prev {
			prev := i == 0 ? count - 1 : i - 1
			d_in = points[i] - points[prev]
		}

		if has_next {
			next := i == count - 1 ? 0 : i + 1
			d_out = points[next] - points[i]
		}

		len_in := linalg.length(d_in)
		len_out := linalg.length(d_out)

		if len_in == 0 && len_out == 0 {
			d_out = {1, 0}
			len_out = 1
		}

		if len_in == 0 {
			d_in = d_out
			len_in = len_out
			has_prev = false
		}

		if len_out == 0 {
			d_out = d_in
			len_out = len_in
			has_next = false
		}

		dir_in := d_in * (1 / len_in)
		dir_out := d_out * (1 / len_out)
		n_in := Vec2{-dir_in.y, dir_in.x}
		n_out := Vec2{-dir_out.y, dir_out.x}
		res: Joint

		if !has_prev {
			cap := d_out * max(0.5 / max(abs(d_out.x), abs(d_out.y)), half / len_out)
			res.out_left = cur - cap + n_out * half
			res.out_right = cur - cap - n_out * half
			res.in_left = res.out_left
			res.in_right = res.out_right
			return res
		}

		if !has_next {
			cap := d_in * max(0.5 / max(abs(d_in.x), abs(d_in.y)), half / len_in)
			res.in_left = cur + cap + n_in * half
			res.in_right = cur + cap - n_in * half
			res.out_left = res.in_left
			res.out_right = res.in_right
			return res
		}

		m := n_in + n_out
		m_len := linalg.length(m)
		cos_half := m_len * 0.5

		if cos_half >= 0.25 {
			miter := m * (half / (m_len * cos_half))
			res.in_left = cur + miter
			res.in_right = cur - miter
			res.out_left = res.in_left
			res.out_right = res.in_right
			return res
		}

		inner_side: f32 = dir_in.x * dir_out.y - dir_in.y * dir_out.x > 0 ? 1 : -1
		outer_in := cur - n_in * (half * inner_side)
		outer_out := cur - n_out * (half * inner_side)
		inner_in := cur + n_in * (half * inner_side)
		inner_out := cur + n_out * (half * inner_side)
		pivot := cur

		if cos_half > 0 && half / cos_half <= min(len_in, len_out) {
			inner_in = cur + m * (half * inner_side / (m_len * cos_half))
			inner_out = inner_in
			pivot = inner_in
		}

		if inner_side > 0 {
			res.in_left = inner_in
			res.out_left = inner_out
			res.in_right = outer_in
			res.out_right = outer_out
		} else {
			res.in_right = inner_in
			res.out_right = inner_out
			res.in_left = outer_in
			res.out_left = outer_out
		}

		outer_v: f32 = inner_side > 0 ? 1 : 0
		res.bevel = true
		res.bevel_tri = { pivot, outer_in, outer_out }
		res.bevel_uvs = { {1, 1 - outer_v}, {1, outer_v}, {1, outer_v} }
		return res
	}

	tex := hm.get(&s.textures, s.shape_drawing_texture)
	uvs := [6]Vec2 { {0, 0}, {1, 0}, {1, 1}, {0, 0}, {1, 1}, {0, 1} }

	start := joint(points, 0, half, closed)

	for seg in 0..<segment_count {
		i0 := seg
		i1 := seg == count - 1 ? 0 : seg + 1
		end := joint(points, i1, half, closed)

		if points[i0] == points[i1] {
			start = end
			continue
		}

		_begin_textured_draw(tex, end.bevel ? 9 : 6)
		positions := [6]Vec2 {
			start.out_left, end.in_left, end.in_right,
			start.out_left, end.in_right, start.out_right,
		}
		batch_vertices(positions[:], uvs[:], color)

		if end.bevel {
			batch_vertices(end.bevel_tri[:], end.bevel_uvs[:], color)
		}

		start = end
	}
}

// Draws a triangle using three vertices. The order of the vertices does not matter: Clockwise and
// counter-clockwise triangles will give the same result.
draw_triangle :: proc(vertices: [3]Vec2, c: Color) {
	_begin_textured_draw(hm.get(&s.textures, s.shape_drawing_texture), 3)
	positions := vertices
	uvs := [3]Vec2 { {0, 0}, {1, 1}, {0, 1} }
	batch_vertices(positions[:], uvs[:], c)
}

// Draw a texture at a position. The top-left corner of the texture will end up at the position.
//
// Optional parameters:
// - origin: An offset for the position, and also the point to rotate around.
// - rotation: Measured in radians. Rotates around the top-left corner, plus any `origin` shift.
// - tint: A color to apply to the texture, in a multiplicative way. WHITE means no tinting.
//
// If you want to rotate around the middle of the texture, then try this:
//
//// middle := k2.rect_middle(k2.get_texture_rect(tex))
//// draw_texture(tex, pos + middle, middle, rot)
//
// The texture is fed into the active shader. Everything drawn in a single draw call must therefore
// use the same texture. Drawing with a new texture starts a new draw call. Put several images into
// one big texture, an atlas, to get fewer draw calls.
draw_texture :: proc(
	texture: Texture,
	position: Vec2,
	origin: Vec2 = {},
	rotation: f32 = 0,
	tint := WHITE,
) {
	tex := _get_texture_or_error(
		texture,
		"Trying to draw invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	source := Rect {
		0, 0,
		f32(tex.width), f32(tex.height),
	}

	dest := Rect {
		position.x, position.y,
		source.w, source.h,
	}

	_draw_texture_fit(
		tex,
		source,
		dest,
		origin,
		rotation,
		tint,
	)
}

// Draw a texture at a position, but only draw the region specified by the `source` rectangle. The
// `source` rectangle is specified in pixel coordinates. You can flip the texture by using negative
// width/height in `source`.
//
// Optional parameters:
// - origin: An offset for the position, and also the point to rotate around.
// - rotation: Measured in radians. Rotates around the top-left corner, plus any `origin` shift.
// - tint: A color to apply to the texture, in a multiplicative way. WHITE means no tinting.
draw_texture_rect :: proc(
	texture: Texture,
	source: Rect,
	position: Vec2,
	origin: Vec2 = {},
	rotation: f32 = 0,
	tint := WHITE,
) {
	tex := _get_texture_or_error(
		texture,
		"Trying to draw invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	dest := Rect {
		position.x, position.y,
		source.w, source.h,
	}

	_draw_texture_fit(
		tex,
		source,
		dest,
		origin,
		rotation,
		tint,
	)
}

// Draw a texture by selecting a `source` rectangle and fitting it into a `dest` (destination)
// rectangle. `source` is measured in texture-space pixels and `dest` is measured in world-space
// pixels. You can flip the texture by using negative width/height for the `source` rectangle.
//
// Optional parameters:
// - origin: An offset for the dest rectangle, and also the point to rotate around.
// - rotation: Measured in radians. Rotates around the top-left corner, plus any `origin` shift.
// - tint: A color to apply to the texture, in a multiplicative way. WHITE means no tinting.
draw_texture_fit :: proc(
	texture: Texture,
	source: Rect,
	dest: Rect,
	origin: Vec2 = {},
	rotation: f32 = 0,
	tint := WHITE,
) {
	tex := _get_texture_or_error(
		texture,
		"Trying to draw invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	_draw_texture_fit(tex, source, dest, origin, rotation, tint)
}

_draw_texture_fit :: proc(
	tex: ^Texture_Object,
	source: Rect,
	dest: Rect,
	origin: Vec2,
	rotation: f32,
	tint: Color,
) {
	if tex == nil {
		return
	}

	if !_begin_textured_draw(tex, 6) {
		return
	}

	flip_x: bool

	// Texture pixels are stored top-down, but a flipped `dest` grows upwards, so the texture has to
	// be sampled bottom-up to come out the right way round.
	flip_y := _camera_flip_y()

	source := source
	dest := dest

	if source.w < 0 {
		flip_x = true
		source.w = -source.w
	}

	if source.h < 0 {
		flip_y = !flip_y
		source.h = -source.h
	}
	
	if tex.flip_y {
		flip_y = !flip_y
		source.y = f32(tex.height) - source.h - source.y
	}

	if dest.w < 0 {
		dest.w *= -1
	}

	if dest.h < 0 {
		dest.h *= -1
	}

	tl, tr, bl, br: Vec2

	// Rotation adapted from Raylib's "DrawTexturePro"
	if rotation == 0 {
		x := dest.x - origin.x
		y := dest.y - origin.y
		tl = { x,         y }
		tr = { x + dest.w, y }
		bl = { x,         y + dest.h }
		br = { x + dest.w, y + dest.h }
	} else {
		sin_rot := math.sin(rotation)
		cos_rot := math.cos(rotation)
		x := dest.x
		y := dest.y
		dx := -origin.x
		dy := -origin.y

		tl = {
			x + dx * cos_rot - dy * sin_rot,
			y + dx * sin_rot + dy * cos_rot,
		}

		tr = {
			x + (dx + dest.w) * cos_rot - dy * sin_rot,
			y + (dx + dest.w) * sin_rot + dy * cos_rot,
		}

		bl = {
			x + dx * cos_rot - (dy + dest.h) * sin_rot,
			y + dx * sin_rot + (dy + dest.h) * cos_rot,
		}

		br = {
			x + (dx + dest.w) * cos_rot - (dy + dest.h) * sin_rot,
			y + (dx + dest.w) * sin_rot + (dy + dest.h) * cos_rot,
		}
	}
	
	ts := Vec2{f32(tex.width), f32(tex.height)}

	up := Vec2{source.x, source.y} / ts
	us := Vec2{source.w, source.h} / ts
	
	c := tint

	uv0 := up
	uv1 := up + {us.x, 0}
	uv2 := up + us
	uv3 := up
	uv4 := up + us
	uv5 := up + {0, us.y}

	if flip_x {
		uv0.x += us.x
		uv1.x -= us.x
		uv2.x -= us.x
		uv3.x += us.x
		uv4.x -= us.x
		uv5.x += us.x
	}

	if flip_y {
		uv0.y += us.y
		uv1.y += us.y
		uv2.y -= us.y
		uv3.y += us.y
		uv4.y -= us.y
		uv5.y -= us.y		
	}

	positions := [6]Vec2 { tl, tr, br, tl, br, bl }
	uvs := [6]Vec2 { uv0, uv1, uv2, uv3, uv4, uv5 }
	batch_vertices(positions[:], uvs[:], c)
}

@(deprecated="Use draw_texture_rect instead")
draw_texture_section :: proc(
	texture: Texture,
	source: Rect,
	position: Vec2,
	origin: Vec2 = {},
	rotation: f32 = 0,
	tint := WHITE,
) {
	draw_texture_rect(texture, source, position, origin, rotation, tint)
}

@(deprecated="Use draw_texture_fit instead")
draw_texture_ex :: proc(tex: Texture, src: Rect, dst: Rect, origin: Vec2, rotation: f32, tint := WHITE) {
	draw_texture_fit(tex, src, dst, origin, rotation, tint)
}

// Measures how much space some text of a certain size will use on the screen. Will use the default
// font unless you specify a custom font.
measure_text :: proc(text: string, font_size: f32, font: Font = FONT_DEFAULT) -> Vec2 {
	if font < 0 || int(font) >= len(s.fonts) {
		return {}
	}

	font_object := s.fonts[font]

	switch font_object.type {
	case .Static:
		return measure_text_static(text, font_size, font)

	case .Dynamic:
		return measure_text_dynamic(text, font_size, font)
	}

	return {}

	// ----------

	measure_text_static :: proc(text: string, font_size: f32, font: Font) -> Vec2 {
		w: f32
		line_w: f32

		if font < 0 || int(font) >= len(s.fonts) {
			return {}
		}

		font_object := &s.fonts[font]
		scl := font_size / font_object.static_font_size
		num_linebreaks := 0

		for c in text {
			if c == '\r' {
				continue
			}

			if c == '\n' {
				if line_w > w {
					w = line_w
				}

				line_w = 0
				num_linebreaks += 1
				continue
			}

			if c == '\t' {
				line_w += font_size * 2
				continue
			}
			
			g: ^Font_Baked_Glyph

			for &r in font_object.static_glyph_ranges {
				if c >= r.start && c < r.end {
					g = &font_object.static_glyphs[r.start_idx + int(c - r.start)]
					break
				}
			}

			if g != nil {
				line_w += g.advance*scl
			} else {
				line_w += font_size * 0.5
			}
		}

		// Check last line
		if line_w > w {
			w = line_w
		}

		h := f32(num_linebreaks + 1) * font_object.static_line_spacing * scl

		return {
			w,
			h,
		}
	}

	measure_text_dynamic :: proc(text: string, font_size: f32, font: Font) -> Vec2 {
		if font < 0 || int(font) >= len(s.fonts) {
			return {}
		}

		font_object := &s.fonts[font]

		if len(font_object.dynamic_font.data) == 0 {
			return {}
		}

		render_size := _font_render_size(font_size)
		size := fc.measure(&font_object.dynamic_font, text, render_size)

		return size * (font_size / f32(render_size))
	}

}

@(deprecated="Use measure_text(text, font_size, font) instead")
measure_text_ex :: proc(font_handle: Font, text: string, font_size: f32) -> Vec2 {
	return measure_text(text, font_size, font_handle)
}

// Draw text at a position, with a size and color. The position is the top-left position of the
// text. If you've set a camera using `set_camera`, then the font size will be internally scaled
// so that the text appear sharp.
//
// Optional parameters:
// - font: The font to use, uses a default font if none is specified.
// - origin: The origin relative to the top-left position of the text. Used when rotating the text.
// - rotation: Rotating to apply to the text, measured in radians.
draw_text :: proc(
	text: string,
	position: Vec2,
	font_size: f32,
	color: Color,
	font := FONT_DEFAULT,
	origin: Vec2 = {},
	rotation: f32 = 0,
) {
	if font < 0 || int(font) >= len(s.fonts) {
		return
	}

	font_object := &s.fonts[font]

	switch font_object.type {
	case .Static:
		draw_text_static(
			text,
			position,
			font_size,
			color,
			font,
			origin,
			rotation,
		)

	case .Dynamic:
		draw_text_dynamic(
			text,
			position,
			font_size,
			color,
			font,
			origin,
			rotation,
		)
	}

	// ----------

	draw_text_static :: proc(
		text: string,
		position: Vec2,
		font_size: f32,
		color: Color,
		font := FONT_DEFAULT,
		origin: Vec2 = {},
		rotation: f32 = 0,
	) {
		// TODO: Add kerning.

		if font < 0 || int(font) >= len(s.fonts) {
			return
		}

		font_object := &s.fonts[font]

		// Laid out top-down: `char_offset` walks right along a line and down between lines, matching
		// the offsets opentype baked into the glyphs.
		char_offset: Vec2
		scl := font_size / font_object.static_font_size

		// Where the top of the text block is. The glyph offsets are measured down from it. With
		// flipped Y `position` is the bottom-left corner of the block, so the top is a whole block
		// higher. The height must agree with what `measure_text_static` reports.
		y_up := _camera_flip_y()
		block_top := position.y

		if y_up {
			block_top += f32(count_text_lines(text))*font_object.static_line_spacing*scl
		}

		for c in text {
			if c == '\r' {
				continue
			}

			if c == '\n' {
				char_offset.x = 0 
				char_offset.y += font_object.static_line_spacing * scl
				continue
			}

			if c == '\t' {
				char_offset.x += font_size * 2
				continue
			}

			g: ^Font_Baked_Glyph

			for &r in font_object.static_glyph_ranges {
				if c >= r.start && c < r.end {
					g = &font_object.static_glyphs[r.start_idx + int(c - r.start)]
					break
				}
			}

			if g != nil {
				src := g.rect
				w := src.w * scl
				h := src.h * scl

				// `g.offset` is opentypes's top-down offset from the top of the line to the top of
				// the glyph bitmap. It is what makes descenders hang below the baseline, so it
				// counts down from the top of the block whichever way the Y axis points.
				offset_from_top := char_offset.y + g.offset.y*scl
				glyph_y := y_up ? block_top - offset_from_top - h : block_top + offset_from_top

				glyph_x := position.x + char_offset.x + g.offset.x*scl

				// The destination stays at `position` for every glyph and the per-glyph offset is
				// folded into the origin instead. That way `rotation` pivots the whole text block
				// around `position` rather than each glyph around itself.
				dst := Rect { position.x, position.y, w, h }
				char_origin := origin + position - { glyph_x, glyph_y }

				draw_texture_fit(
					font_object.static_atlas,
					src,
					dst,
					char_origin,
					rotation,
					color,
				)

				char_offset.x += g.advance*scl
			} else {
				invalid_rect_size := Vec2 {font_size*0.5, font_size*0.5}
				offset_from_top := char_offset.y + invalid_rect_size.y/2

				invalid_rect_y := y_up \
					? block_top - offset_from_top - invalid_rect_size.y \
					: block_top + offset_from_top

				invalid_rect := Rect {
					position.x + char_offset.x, invalid_rect_y,
					invalid_rect_size.x, invalid_rect_size.y,
				}

				draw_rect(invalid_rect, RED)

				char_offset.x += invalid_rect_size.x
			}
		}
	}

	draw_text_dynamic :: proc(
		text: string,
		position: Vec2,
		font_size: f32,
		color: Color,
		font := FONT_DEFAULT,
		origin: Vec2 = {},
		rotation: f32 = 0,
	) {
		if font < 0 || int(font) >= len(s.fonts) {
			return
		}

		font_object := &s.fonts[font]

		if len(font_object.dynamic_font.data) == 0 {
			return
		}

		// `_font_render_size` will scale the font size by the camera zoom and round it to nearest
		// pixel size. We'll use `inv_render_scale` further down to cancel out the scale, since the
		// scaling happens in the camera.
		render_size := _font_render_size(font_size)
		inv_render_scale := font_size / f32(render_size)
		_sync_font_atlas_texture()
		set_texture_filter(s.font_atlas_texture, font_object.options.filter)

		y_up := _camera_flip_y()
		block_top := position.y

		// In Y up mode the top of the text block is offset by its total height.
		if y_up {
			block_top += f32(count_text_lines(text))*font_size
		}

		// The font_cache iterator will go through the text and lay the letters out.
		it := fc.place_text_iterator_init(text, render_size, s.time)

		for {
			placed, place_res := fc.place_text_iterate(
				&s.font_cache,
				&font_object.dynamic_font,
				&it,
			)

			if place_res == .Done {
				break
			}

			if place_res == .No_Room {
				draw_current_batch()

				if !fc.make_room(&s.font_cache, s.time) {
					break
				}

				_sync_font_atlas_texture()
				continue
			}

			if placed.width == 0 {
				continue
			}

			src := Rect {
				f32(placed.atlas_x), f32(placed.atlas_y),
				f32(placed.width), f32(placed.height),
			}

			// Unscale quad positions from render-size space back to text-local world units.
			offset_from_left := placed.x * inv_render_scale
			offset_from_top := placed.y * inv_render_scale
			glyph_w := f32(placed.width) * inv_render_scale
			glyph_h := f32(placed.height) * inv_render_scale

			glyph_y := y_up ? block_top - offset_from_top - glyph_h : block_top + offset_from_top

			glyph_x := position.x + offset_from_left

			// As in `draw_text_static`: keep the destination at `position` and fold the per-glyph
			// offset into the origin, so that `rotation` pivots the block and not each glyph.
			dst := Rect { position.x, position.y, glyph_w, glyph_h }
			char_origin := origin + position - { glyph_x, glyph_y }

			draw_texture_fit(
				s.font_atlas_texture,
				src,
				dst,
				char_origin,
				rotation,
				color,
			)
		}
	}

}

@(deprecated="Use draw_text instead")
draw_text_ex :: proc(font_handle: Font, text: string, pos: Vec2, font_size: f32, color := BLACK) {
	draw_text(text, pos, font_size, color, font_handle)
}

//--------------------//
// TEXTURE MANAGEMENT //
//--------------------//

// Create a blank texture of some size. `format` is the format the texture will have on the GPU.
//
// `mip_levels` must be in the range between `1` and `get_max_mip_levels(width, height)`. Each mip
// level is a smaller and smaller version of the texture. It helps with avoiding artifacts when
// drawing the texture scaled down. `mip_levels := 1` means that no extra levels except the "full
// size texture" are created.
//
// The second return value is `true` if the texture was created correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Texture` will still be
// possible to use, but it won't draw anything.
create_texture :: proc(
	width: int,
	height: int,
	format: Pixel_Format,
	mip_levels := 1,
) -> (Texture, bool) #optional_ok {
	max_mip_levels := get_max_mip_levels(width, height)

	if mip_levels < 1 || mip_levels > max_mip_levels {
		log.errorf(
			"Invalid mip level count %v for a %v x %v texture, it must be between 1 and %v",
			mip_levels,
			width,
			height,
			max_mip_levels,
		)

		return TEXTURE_NONE, false
	}

	if mip_levels > MAX_MIP_LEVELS {
		log.errorf("Too many mip levels: %v, the maximum is %v", mip_levels, MAX_MIP_LEVELS)
		return TEXTURE_NONE, false
	}

	h, h_ok := s.rb.create_texture(s.rb_state, width, height, format, mip_levels)

	if !h_ok {
		log.errorf(
			"Failed creating texture with dimensions %v x %v and pixel format %v",
			width,
			height,
			format,
		)

		return TEXTURE_NONE, false
	}

	texture, add_err := hm.add(&s.textures, {
		rb_texture = h,
		width = width,
		height = height,
		format = format,
		mip_levels = mip_levels,
	})

	if add_err != nil {
		log.errorf("Failed creating texture. Error: %v", add_err)
		s.rb.destroy_texture(s.rb_state, h)
		return TEXTURE_NONE, false
	}

	return texture, true
}

// Load a texture from disk and upload it to the GPU so you can draw it to the screen.
// Supports PNG, BMP, TGA and baseline PNG. Note that progressive PNG files are not supported!
//
// The `options` parameter can be used to specify things such as premultiplication of alpha and
// mipmap options.
//
// The second return value is `true` if the texture was loaded correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Texture` will still be
// possible to use, but it won't draw anything.
load_texture_from_file :: proc(
	filename: string,
	options: Load_Texture_Options = {},
) -> (Texture, bool) #optional_ok {
	data, data_ok := read_entire_file(filename, frame_allocator)

	if !data_ok {
		log.errorf("Failed loading texture %s", filename)
		return {}, false
	}

	load_options := image.Options {
		.alpha_add_if_missing,
	}

	if options.premultiply_alpha {
		load_options += { .alpha_premultiply }
	}

	img, img_err := image.load_from_bytes(data, options = load_options, allocator = s.frame_allocator)

	if img_err != nil {
		log.errorf("Error loading texture '%v': %v", filename, img_err)
		return {}, false
	}

	raw_options := options
	raw_options.premultiply_alpha = false
	return load_texture_from_bytes_raw(img.pixels[:], img.width, img.height, .RGBA_8_Norm, raw_options)
}

// Load a texture from a byte slice and upload it to the GPU so you can draw it to the screen.
// Supports PNG, BMP, TGA and baseline PNG. Note that progressive PNG files are not supported!
//
// The `options` parameter can be used to specify things such as premultiplication of alpha and
// mipmap options.
//
// The second return value is `true` if the texture was loaded correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Texture` will still be
// possible to use, but it won't draw anything.
load_texture_from_bytes :: proc(
	bytes: []u8,
	options: Load_Texture_Options = {},
) -> (Texture, bool) #optional_ok {
	load_options := image.Options {
		.alpha_add_if_missing,
	}

	if options.premultiply_alpha {
		load_options += { .alpha_premultiply }
	}

	img, img_err := image.load_from_bytes(bytes, options = load_options, allocator = s.frame_allocator)

	if img_err != nil {
		log.errorf("Error loading texture: %v", img_err)
		return {}, false
	}

	raw_options := options
	raw_options.premultiply_alpha = false
	return load_texture_from_bytes_raw(img.pixels[:], img.width, img.height, .RGBA_8_Norm, raw_options)
}

// Load raw texture data. You need to specify the data, size and format of the texture yourself.
// This assumes that there is no header in the data. If your data has a header (you read the data
// from a file on disk), then please use `load_texture_from_bytes` instead.
//
// The `options` parameter can be used to specify things such as premultiplication of alpha and
// mipmap options.
//
// The second return value is `true` if the texture was loaded correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Texture` will still be
// possible to use, but it won't draw anything.
load_texture_from_bytes_raw :: proc(
	bytes: []u8,
	width: int,
	height: int,
	format: Pixel_Format,
	options: Load_Texture_Options = {},
) -> (Texture, bool) #optional_ok {
	expected_size := width * height * pixel_format_size(format)

	if len(bytes) != expected_size {
		log.errorf(
			"Expected %v bytes for a %v x %v texture with pixel format %v, got %v",
			expected_size,
			width,
			height,
			format,
			len(bytes),
		)

		return TEXTURE_NONE, false
	}

	pixel_bytes := bytes

	if options.premultiply_alpha {
		#partial switch format {
		case .RGBA_8_Norm:
			pixel_bytes = slice.clone(bytes, frame_allocator)

			for i := 0; i + 3 < len(pixel_bytes); i += 4 {
				alpha := u32(pixel_bytes[i + 3])
				pixel_bytes[i] = u8((u32(pixel_bytes[i]) * alpha + 127) / 255)
				pixel_bytes[i + 1] = u8((u32(pixel_bytes[i + 1]) * alpha + 127) / 255)
				pixel_bytes[i + 2] = u8((u32(pixel_bytes[i + 2]) * alpha + 127) / 255)
			}

		case .RGBA_32_Float:
			pixel_bytes = slice.clone(bytes, frame_allocator)
			pixel_floats := slice.reinterpret([]f32, pixel_bytes)

			for i := 0; i + 3 < len(pixel_floats); i += 4 {
				alpha := pixel_floats[i + 3]
				pixel_floats[i] *= alpha
				pixel_floats[i + 1] *= alpha
				pixel_floats[i + 2] *= alpha
			}

		case:
			log.errorf("The premultiply_alpha option requires a pixel format with alpha, got %v", format)
			return TEXTURE_NONE, false
		}
	}

	if options.mip_levels != 0 && !options.generate_mipmap {
		log.errorf("mip_levels is %v, but generate_mipmap is false", options.mip_levels)
		return TEXTURE_NONE, false
	}

	mip_levels := 1

	if options.generate_mipmap {
		max_mip_levels := get_max_mip_levels(width, height)
		mip_levels = options.mip_levels == 0 ? max_mip_levels : options.mip_levels

		if mip_levels < 1 || mip_levels > max_mip_levels {
			log.errorf(
				"Invalid mip level count %v for a %v x %v texture, it must be between 1 and %v",
				mip_levels,
				width,
				height,
				max_mip_levels,
			)

			return TEXTURE_NONE, false
		}
	}

	if mip_levels > MAX_MIP_LEVELS {
		log.errorf("Too many mip levels: %v, the maximum is %v", mip_levels, MAX_MIP_LEVELS)
		return TEXTURE_NONE, false
	}

	levels: [MAX_MIP_LEVELS][]u8
	levels[0] = pixel_bytes

	backend_tex, backend_tex_ok := s.rb.load_texture(
		s.rb_state,
		levels[:mip_levels],
		width,
		height,
		format,
	)

	if !backend_tex_ok {
		log.errorf(
			"Failed loading texture with dimensions %v x %v and pixel format %v",
			width,
			height,
			format,
		)

		return TEXTURE_NONE, false
	}

	if mip_levels > 1 && !s.rb.generate_mipmap(s.rb_state, backend_tex) {
		s.rb.destroy_texture(s.rb_state, backend_tex)
		return TEXTURE_NONE, false
	}

	texture, add_err := hm.add(&s.textures, {
		rb_texture = backend_tex,
		width = width,
		height = height,
		format = format,
		mip_levels = mip_levels,
	})

	if add_err != nil {
		log.errorf("Failed loading texture. Error: %v", add_err)
		s.rb.destroy_texture(s.rb_state, backend_tex)
		return TEXTURE_NONE, false
	}

	return texture, true
}

// Create a GPU texture from an image stored in RAM. There are currently no procedures to manipulate
// the image. However, you can create an `Image` struct manually and fill out the data as needed.
//
// The `options` parameter can be used to specify things such as premultiplication of alpha and
// mipmap options.
//
// The second return value is `true` if the texture was loaded correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Texture` will still be
// possible to use, but it won't draw anything.
load_texture_from_image :: proc(
	image: Image,
	options: Load_Texture_Options = {},
) -> (Texture, bool) #optional_ok {
	if image.width == 0 || image.height == 0 {
		log.error("Invalid image: Height or width is zero")
		return {}, false
	}

	if len(image.pixels) != (image.width*image.height) {
		log.error("Invalid image: the pixels array is not of size image.width*image.height")
		return TEXTURE_NONE, false
	}

	return load_texture_from_bytes_raw(
		slice.reinterpret([]u8, image.pixels[:]),
		image.width,
		image.height,
		.RGBA_8_Norm,
		options,
	)
}

// Create a texture with a mipmap from a series of images. The first image in the slice is the full
// size of the texture. That texture is referred to as "mip level 0". Each image provided after that
// is smaller than the previous, and must have a specific size. The size is given by
// `get_mip_level_width`/`get_mip_level_height`.
load_texture_from_mipmap_images :: proc(images: []Image) -> (Texture, bool) #optional_ok {
	if len(images) == 0 {
		log.error("Invalid mipmap images: The slice is empty")
		return TEXTURE_NONE, false
	}

	for img, level in images {
		if img.width == 0 || img.height == 0 {
			log.errorf("Invalid mipmap image at level %v: Height or width is zero", level)
			return TEXTURE_NONE, false
		}

		if len(img.pixels) != (img.width*img.height) {
			log.errorf(
				"Invalid mipmap image at level %v: the pixels array is not of size image.width*image.height",
				level,
			)

			return TEXTURE_NONE, false
		}

		if level == 0 {
			continue
		}

		prev := images[level - 1]

		if prev.width == 1 && prev.height == 1 {
			log.errorf("Invalid mipmap image at level %v: The previous level is already 1 x 1", level)
			return TEXTURE_NONE, false
		}

		expected_width := max(prev.width / 2, 1)
		expected_height := max(prev.height / 2, 1)

		if img.width != expected_width || img.height != expected_height {
			log.errorf(
				"Invalid mipmap image at level %v: Size is %v x %v, expected %v x %v",
				level,
				img.width,
				img.height,
				expected_width,
				expected_height,
			)

			return TEXTURE_NONE, false
		}
	}

	if len(images) > MAX_MIP_LEVELS {
		log.errorf("Too many mip levels: %v, the maximum is %v", len(images), MAX_MIP_LEVELS)
		return TEXTURE_NONE, false
	}

	width := images[0].width
	height := images[0].height
	mip_levels := len(images)
	levels: [MAX_MIP_LEVELS][]u8

	for img, level in images {
		levels[level] = slice.reinterpret([]u8, img.pixels)
	}

	backend_tex, backend_tex_ok := s.rb.load_texture(
		s.rb_state,
		levels[:mip_levels],
		width,
		height,
		.RGBA_8_Norm,
	)

	if !backend_tex_ok {
		log.errorf("Failed loading texture with dimensions %v x %v", width, height)
		return TEXTURE_NONE, false
	}

	texture, add_err := hm.add(&s.textures, {
		rb_texture = backend_tex,
		width = width,
		height = height,
		format = .RGBA_8_Norm,
		mip_levels = mip_levels,
	})

	if add_err != nil {
		log.errorf("Failed loading texture. Error: %v", add_err)
		s.rb.destroy_texture(s.rb_state, backend_tex)
		return TEXTURE_NONE, false
	}

	return texture, true
}

// Returns true if the texture is alive and possible to use. `TEXTURE_NONE` or a destroyed texture
// will return `false`.
is_texture_valid :: proc(texture: Texture) -> bool {
	return hm.is_valid(&s.textures, texture)
}

// Get a rectangle that spans the whole texture. Coordinates will be (x, y) = (0, 0) and size
// (w, h) = (texture_width, texture_height).
//
// Returns a zeroed rect for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_rect :: proc(texture: Texture) -> Rect {
	tex := _get_texture_or_error(
		texture,
		"Trying to fetch rect of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return {}
	}

	return {
		0, 0,
		f32(tex.width), f32(tex.height),
	}
}

// Get the pixel width of a texture.
//
// Returns a zero width for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_width :: proc(texture: Texture) -> int {
	tex := _get_texture_or_error(
		texture,
		"Trying to fetch width of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return 0
	}

	return tex.width
}

// Get the pixel height of a texture.
//
// Returns a zero height for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_height :: proc(texture: Texture) -> int {
	tex := _get_texture_or_error(
		texture,
		"Trying to fetch height of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return 0
	}

	return tex.height
}

// Get the (width, height) of a texture, as a Vec2.
//
// Note that while `get_texture_width/height` returns `int`, while this procedure returns `Vec2`,
// which is `[2]f32`. In other words, this procedure gives floats instead of ints.
//
// Returns a zero Vec2 for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_size :: proc(texture: Texture) -> Vec2 {
	tex := _get_texture_or_error(
		texture,
		"Trying to fetch size of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return {}
	}

	return { f32(tex.width), f32(tex.height) }
}

// Update a texture with new pixels. `bytes` is the new pixel data. `rect` is the rectangle in
// `texture` where the new pixels should end up. `pitch` is the number of bytes between the start of
// two rows, the default of `0` means that the rows are tightly packed.
//
// `mip_level` is only relevant if you've created the texture with more than one mip level. In that
// case it is the index of the mip level you want to update. Note that the `rect` needs to be
// smaller for higher mip levels. Get the size for a specific mip level using `get_mip_level_width`
// and `get_mip_level_height`.
update_texture :: proc(
	texture: Texture,
	bytes: []u8,
	rect: Rect,
	pitch := 0,
	mip_level := 0,
) -> bool {
	tex := _get_texture_or_error(
		texture,
		"Trying to update invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return false
	}

	if mip_level < 0 || mip_level >= tex.mip_levels {
		log.errorf(
			"Trying to update mip level %v of texture %v, which has %v mip levels",
			mip_level,
			texture,
			tex.mip_levels,
		)

		return false
	}

	level_width := get_mip_level_width(tex.width, mip_level)
	level_height := get_mip_level_height(tex.height, mip_level)
	x := int(rect.x)
	y := int(rect.y)
	w := int(rect.w)
	h := int(rect.h)

	if x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > level_width || y + h > level_height {
		log.errorf(
			"Trying to update texture %v with rect %v, which does not fit inside mip level %v of size %v x %v",
			texture,
			rect,
			mip_level,
			level_width,
			level_height,
		)

		return false
	}

	pixel_size := pixel_format_size(tex.format)
	row_size := w * pixel_size
	row_pitch := pitch == 0 ? row_size : pitch

	if row_pitch < row_size {
		log.errorf("Trying to update texture %v with pitch %v, which is less than the row size %v", texture, pitch, row_size)
		return false
	}

	required_size := row_pitch * (h - 1) + row_size

	if len(bytes) < required_size {
		log.errorf(
			"Trying to update texture %v with %v bytes, but the rect and pitch require %v bytes",
			texture,
			len(bytes),
			required_size,
		)

		return false
	}

	// Recorded draw calls may still be waiting to use the old pixels.
	if _is_texture_used_in_batch(tex) {
		draw_current_batch()
	}

	return s.rb.update_texture(s.rb_state, tex.rb_texture, bytes, rect, pitch, mip_level)
}

// Generate mipmap for a texture. This requires that the texture was created with at least 2 mip
// levels. See the `mip_levels` parameter of `create_texture` and the `mip_levels` option in
// `Load_Texture_Options`.
generate_mipmap :: proc(texture: Texture) -> bool {
	tex := _get_texture_or_error(
		texture,
		"Trying to generate mipmap for invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return false
	}

	if tex.mip_levels < 2 {
		log.errorf("Trying to generate mipmap for texture %v, which has no mip levels", texture)
		return false
	}

	needs_draw_batch := _is_texture_used_in_batch(tex)

	// We can't check if this texture is related to a render target because the render target set
	// has no texture to check against. Perhaps we can change render targets in the draw call so
	// that they have a texture. Or put render textures behind a handle and use that.
	if s.current_draw_call.render_target != RENDER_TARGET_NONE {
		needs_draw_batch = true
	}
	for &dc in s.batch_draw_calls {
		if dc.render_target != RENDER_TARGET_NONE {
			needs_draw_batch = true
		}
	}

	if needs_draw_batch {
		draw_current_batch()
	}

	return s.rb.generate_mipmap(s.rb_state, tex.rb_texture)
}

// Given the width of the first mip level, get the width of a smaller one. The first mip level is
// equivalent to the full width of the texture.
get_mip_level_width :: proc(level_0_width: int, mip_level: int) -> int {
	return max(level_0_width >> uint(mip_level), 1)
}

// Given the height of the first mip level, get the height of a smaller one. The first mip level is
// equivalent to the full height of the texture.
get_mip_level_height :: proc(level_0_height: int, mip_level: int) -> int {
	return max(level_0_height >> uint(mip_level), 1)
}

// Tells you how many images a full mipmap chain can maximally contain.
get_max_mip_levels :: proc(width: int, height: int) -> int {
	levels := 1
	size := max(width, height)

	for size > 1 {
		size /= 2
		levels += 1
	}

	return levels
}

// How many mipmap levels a texture was created with.
get_texture_mip_levels :: proc(texture: Texture) -> int {
	tex := _get_texture_or_error(
		texture,
		"Trying to get mip levels of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return 0
	}

	return tex.mip_levels
}

// Destroy a texture, freeing up any memory it has used on the GPU.
destroy_texture :: proc(texture: Texture) {
	tex := _get_texture_or_error(
		texture,
		"Trying to destroy invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	if _is_texture_used_in_batch(tex) {
		draw_current_batch()
	}

	s.rb.destroy_texture(s.rb_state, tex.rb_texture)
	hm.remove(&s.textures, texture)
}

// Controls how a texture should be filtered. You can choose "point" or "linear" filtering. Which
// means "pixly" or "smooth". This filter will be used for up and down-scaling as well as for mipmap
// scaling. If you want to control up-, down- and mipmap-scaling separately, then use
// `set_texture_sampler`.
set_texture_filter :: proc(t: Texture, filter: Texture_Filter) {
	tex := _get_texture_or_error(
		t,
		"Trying to set filter of invalid texture with handle %v",
		t,
	)

	if tex == nil {
		return
	}

	prev_sampler := tex.sampler
	prev_sampler_overrides := tex.sampler_overrides
	tex.sampler.scale_up_filter = filter
	tex.sampler.scale_down_filter = filter
	tex.sampler.mip_filter = filter
	tex.sampler_overrides += { .Scale_Up_Filter, .Scale_Down_Filter, .Mip_Filter }

	if tex.sampler != prev_sampler || tex.sampler_overrides != prev_sampler_overrides {
		s.draw_call_changes += { .Textures }
	}
}

@(deprecated="Use set_texture_sampler instead")
set_texture_filter_ex :: proc(
	texture: Texture,
	scale_down_filter: Texture_Filter,
	scale_up_filter: Texture_Filter,
	mip_filter: Texture_Filter,
) {
	tex := _get_texture_or_error(
		texture,
		"Trying to set filter of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	prev_sampler := tex.sampler
	prev_sampler_overrides := tex.sampler_overrides
	tex.sampler.scale_down_filter = scale_down_filter
	tex.sampler.scale_up_filter = scale_up_filter
	tex.sampler.mip_filter = mip_filter
	tex.sampler_overrides += { .Scale_Down_Filter, .Scale_Up_Filter, .Mip_Filter }

	if tex.sampler != prev_sampler || tex.sampler_overrides != prev_sampler_overrides {
		s.draw_call_changes += { .Textures }
	}
}

// The the texture wrap mode of the texture. This controls what happens if you try to draw pixels
// from an area that falls outside the texture. For example, if you supply a `source` rect to the
// `draw_texture_rect` procedure that is bigger than the texture, then the wrapping mode decides how
// that is handled.
//
// This sets the same texture wrap mode in both the X and Y direction of the texture. If you use the
// more advanced `set_texture_sampler` procedure, then you can control the directions separately.
set_texture_wrap :: proc(texture: Texture, wrap: Texture_Wrap) {
	tex := _get_texture_or_error(
		texture,
		"Trying to set wrap of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	prev_sampler := tex.sampler
	prev_sampler_overrides := tex.sampler_overrides
	tex.sampler.wrap_x = wrap
	tex.sampler.wrap_y = wrap
	tex.sampler_overrides += { .Wrap_X, .Wrap_Y }

	if tex.sampler != prev_sampler || tex.sampler_overrides != prev_sampler_overrides {
		s.draw_call_changes += { .Textures }
	}
}

// Set the sampler to use for this texture. The sampler contains information about how to filter and
// wrap the texture. Any `draw_texture_*` calls after this will use these settings. You can change
// the settings after a `draw_texture_*` call, the sampler is copied into the queued draw call.
//
// This is an "advanced" version of `set_texture_filter` and `set_texture_wrap`. Using it you can
// set wrap settings in x and y direction separately. You can also set filtering options for both
// scaling up and scaling down.
//
// Pass `nil` to make the texture use the default sampler, see `set_default_texture_sampler`.
set_texture_sampler :: proc(texture: Texture, sampler: Maybe(Texture_Sampler)) {
	tex := _get_texture_or_error(
		texture,
		"Trying to set sampler of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return
	}

	prev_sampler := tex.sampler
	prev_sampler_overrides := tex.sampler_overrides

	if smp, smp_ok := sampler.?; smp_ok {
		tex.sampler = smp
		tex.sampler_overrides = {
			.Scale_Down_Filter,
			.Scale_Up_Filter,
			.Mip_Filter,
			.Wrap_X,
			.Wrap_Y,
			.Wrap_Border_Color,
		}
	} else {
		tex.sampler = {}
		tex.sampler_overrides = {}
	}

	if tex.sampler != prev_sampler || tex.sampler_overrides != prev_sampler_overrides {
		s.draw_call_changes += { .Textures }
	}
}

// Returns the sampler a texture would use if it was drawn right now.
get_texture_sampler :: proc(texture: Texture) -> Texture_Sampler {
	tex := _get_texture_or_error(
		texture,
		"Trying to get sampler of invalid texture with handle %v",
		texture,
	)

	if tex == nil {
		return s.default_texture_sampler
	}

	return _get_texture_sampler(tex)
}

_get_texture_sampler :: proc(tex: ^Texture_Object) -> Texture_Sampler {
	sampler := s.default_texture_sampler

	if .Scale_Down_Filter in tex.sampler_overrides {
		sampler.scale_down_filter = tex.sampler.scale_down_filter
	}

	if .Scale_Up_Filter in tex.sampler_overrides {
		sampler.scale_up_filter = tex.sampler.scale_up_filter
	}

	if .Mip_Filter in tex.sampler_overrides {
		sampler.mip_filter = tex.sampler.mip_filter
	}

	if .Wrap_X in tex.sampler_overrides {
		sampler.wrap_x = tex.sampler.wrap_x
	}

	if .Wrap_Y in tex.sampler_overrides {
		sampler.wrap_y = tex.sampler.wrap_y
	}

	if .Wrap_Border_Color in tex.sampler_overrides {
		sampler.wrap_border_color = tex.sampler.wrap_border_color
	}

	return sampler
}

// Set the default texture sampler that is used when the sampler of a texture hasn't been overridden
// using `set_texture_filter`, `set_texture_wrap` or `set_texture_sampler`.
//
// If you run `set_texture_sampler(tex, nil)`, then the texture will use this sampler.
set_default_texture_sampler :: proc(sampler: Texture_Sampler) {
	if sampler != s.default_texture_sampler {
		s.default_texture_sampler = sampler
		s.draw_call_changes += { .Textures }
	}
}

// Return the default texture sampler. It gets a default value during `init`, but may after that
// have been changed using `set_default_texture_sampler`.
get_default_texture_sampler :: proc() -> Texture_Sampler {
	return s.default_texture_sampler
}

_get_texture_or_error :: proc(
	texture: Texture,
	$error_fmt: string,
	error_args: ..any,
	loc := #caller_location,
) -> ^Texture_Object {
	tex := hm.get(&s.textures, texture)

	if tex == nil {
		if texture != TEXTURE_NONE {
			log.errorf(error_fmt, ..error_args, location = loc)
		}

		return nil
	}

	return tex
}

//--------//
// IMAGES //
//--------//

// Load an image from disk into RAM. Supports the same formats as `load_texture_from_file`. The
// image is always RGBA8 with straight (non-premultiplied) alpha. The `pixels` field in the returned
// `Image` is allocated using `allocator`.
//
// Use `destroy_image` when you are done with it, or deallocate the `pixels` field with the same
// allocator that was used to load the image.
//
// The second return value is `true` if the image was loaded correctly. In case of failure the
// returned `Imgae` can still be used, but it's like an empty image of no size.
load_image_from_file :: proc(
	filename: string,
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> (Image, bool) #optional_ok {
	data, data_ok := read_entire_file(filename, temp_allocator)

	if !data_ok {
		log.errorf("Failed loading image %s", filename)
		return {}, false
	}

	return load_image_from_bytes(data, allocator, temp_allocator)
}

// Like `load_image_from_file` but take an slice of bytes instead of a filename.
load_image_from_bytes :: proc(
	bytes: []u8,
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> (Image, bool) #optional_ok {
	img, img_err := image.load_from_bytes(
		bytes,
		options = {.alpha_add_if_missing},
		allocator = temp_allocator,
	)

	if img_err != nil {
		log.errorf("Error loading image: %v", img_err)
		return {}, false
	}

	if img.channels == 3 {
		image.alpha_add_if_missing(img)
	}

	if img.depth != 8 || img.channels != 4 {
		log.errorf(
			"Error loading image: expected 8-bit RGBA, got %v-bit with %v channels",
			img.depth, img.channels,
		)
		image.destroy(img, temp_allocator)
		return {}, false
	}

	pixels := make([]Color, img.width*img.height, allocator)
	copy(pixels, slice.reinterpret([]Color, img.pixels[:]))

	res := Image {
		pixels = pixels,
		width = img.width,
		height = img.height,
	}

	image.destroy(img, temp_allocator)
	return res, true
}

// Load the current contents of the screen into an image. This will ask the GPU to read back the
// contents. It may not be particulary fast. It can be used to create "screenshots".
//
// This will cause the current batch to be drawn before the screen is read.
//
// The image is allocated using `allocator`, destroy it using `destroy_image`.
load_image_from_screen :: proc(allocator := context.allocator) -> (Image, bool) #optional_ok {
	img := create_image(get_screen_width(), get_screen_height(), allocator)
	draw_current_batch()

	if !s.rb.read_backbuffer(s.rb_state, slice.reinterpret([]u8, img.pixels)) {
		log.error("Failed loading image from screen")
		destroy_image(img, allocator)
		return {}, false
	}

	return img, true
}

// Load the contents of a render texture into an image. On some render backends, this may can be an
// expensive operation.
//
// You can use this to get an image of any texture by first drawing that texture into a render
// texture and then running this procedure.
//
// The image is allocated using `allocator`, destroy it using `destroy_image`.
load_image_from_render_texture :: proc(
	rt: Render_Texture,
	allocator := context.allocator,
	mip_level := 0,
) -> (Image, bool) #optional_ok {
	tex := _get_texture_or_error(
		rt.texture,
		"Trying to load image from invalid render texture with handle %v",
		rt.texture,
	)

	if tex == nil {
		return {}, false
	}

	if mip_level < 0 || mip_level >= tex.mip_levels {
		log.errorf(
			"Failed loading image from render texture: Mip level %v is not in range 0..<%v",
			mip_level,
			tex.mip_levels,
		)
		return {}, false
	}

	width := max(tex.width >> uint(mip_level), 1)
	height := max(tex.height >> uint(mip_level), 1)
	draw_current_batch()
	floats := make([]f32, width*height*4, s.frame_allocator)

	if !s.rb.read_render_texture(s.rb_state, tex.rb_texture, mip_level, width, height, floats) {
		log.error("Failed loading image from render texture")
		return {}, false
	}

	img := create_image(width, height, allocator)

	for y in 0..<height {
		src_y := tex.flip_y ? height - 1 - y : y

		for x in 0..<width {
			f := floats[(src_y*width + x)*4:][:4]

			img.pixels[y*width + x] = {
				u8(clamp(f[0], 0, 1)*255 + 0.5),
				u8(clamp(f[1], 0, 1)*255 + 0.5),
				u8(clamp(f[2], 0, 1)*255 + 0.5),
				u8(clamp(f[3], 0, 1)*255 + 0.5),
			}
		}
	}

	return img, true
}

// Create an image of size width * height. This is a CPU-side image. It's essentially just an array
// of pixels.
//
// The `pixels` slice inside the return value is allocated using `allocator`.
//
// Destroy the return value using `destroy_image` when you no longer need it, alternatively just
// deallocate the `pixels` slice within the return value.
create_image :: proc(
	width: int,
	height: int,
	allocator := context.allocator,
) -> Image {
	pixels := make([]Color, width*height, allocator)

	return {
		pixels = pixels,
		width = width,
		height = height,
	}
}

// Destroy an image previously loaded using `create_image`, `load_image_from_file` or
// `load_image_from_bytes`. You can also just delete `img.pixels` yourself.
destroy_image :: proc(img: Image, allocator := context.allocator) {
	delete(img.pixels, allocator)
}

// Get a single pixel color from the image, at position (x, y).
image_get_pixel :: proc(img: Image, x: int, y: int) -> Color {
	if x < 0 || y < 0 || x >= img.width || y >= img.height {
		return {}
	}

	return img.pixels[y*img.width + x]
}

// Set a single pixel color at position (x, y).
image_set_pixel :: proc(img: Image, x: int, y: int, color: Color) {
	if x < 0 || y < 0 || x >= img.width || y >= img.height {
		return
	}

	img.pixels[y*img.width + x] = color
}

// Fill the entire image with a color
image_fill :: proc(img: Image, color: Color) {
	image_fill_rect(img, get_image_rect(img), color)
}

// Fill a rectangle within the image with a color. The origin of the image is the upper-left corner.
image_fill_rect :: proc(img: Image, rect: Rect, color: Color) {
	x0 := max(int(rect.x), 0)
	y0 := max(int(rect.y), 0)
	x1 := min(int(rect.x + rect.w), img.width)
	y1 := min(int(rect.y + rect.h), img.height)

	if x0 >= x1 || y0 >= y1 {
		return
	}

	for y in y0..<y1 {
		slice.fill(img.pixels[y*img.width + x0:y*img.width + x1], color)
	}
}

// Copy the image `src` into `dst` at position `dst_pos`.
image_blit :: proc(dst: Image, dst_pos: Vec2, src: Image) {
	image_blit_rect(dst, dst_pos, src, {0, 0, f32(src.width), f32(src.height)})
}

// Copy a part of image `src` into `dst`. The part of `src` is defined by `src_rect`. The position
// in `dst` is `dst_pos`.
image_blit_rect :: proc(dst: Image, dst_pos: Vec2, src: Image, src_rect: Rect) {
	sx0 := int(src_rect.x)
	sy0 := int(src_rect.y)
	sx1 := int(src_rect.x + src_rect.w)
	sy1 := int(src_rect.y + src_rect.h)
	dx := int(dst_pos.x) - sx0
	dy := int(dst_pos.y) - sy0

	cx0 := max(sx0, 0, -dx)
	cy0 := max(sy0, 0, -dy)
	cx1 := min(sx1, src.width, dst.width - dx)
	cy1 := min(sy1, src.height, dst.height - dy)

	if cx0 >= cx1 || cy0 >= cy1 {
		return
	}

	for y in cy0..<cy1 {
		src_row := src.pixels[y*src.width + cx0:y*src.width + cx1]
		dst_start := (y + dy)*dst.width + cx0 + dx
		copy(dst.pixels[dst_start:dst_start + len(src_row)], src_row)
	}
}

// Copy a part of image `src` into `dst`. The part of `src` is defined by `src_rect` and it will be
// copied into `dst` as defined by `dst_rect`. This will rescale the image (point filtering) if
// `dst_rect` and `src_rect` differ in size.
image_blit_fit :: proc(dst: Image, dst_rect: Rect, src: Image, src_rect: Rect) {
	if dst_rect.w <= 0 || dst_rect.h <= 0 {
		return
	}

	x0 := max(int(dst_rect.x), 0)
	y0 := max(int(dst_rect.y), 0)
	x1 := min(int(dst_rect.x + dst_rect.w), dst.width)
	y1 := min(int(dst_rect.y + dst_rect.h), dst.height)
	scale_x := src_rect.w / dst_rect.w
	scale_y := src_rect.h / dst_rect.h

	for y in y0..<y1 {
		sy := int(math.floor(src_rect.y + (f32(y) - dst_rect.y + 0.5)*scale_y))

		if sy < 0 || sy >= src.height {
			continue
		}

		for x in x0..<x1 {
			sx := int(math.floor(src_rect.x + (f32(x) - dst_rect.x + 0.5)*scale_x))

			if sx < 0 || sx >= src.width {
				continue
			}

			dst.pixels[y*dst.width + x] = src.pixels[sy*src.width + sx]
		}
	}
}

// Get the full rectangle that spans the image.
get_image_rect :: proc(img: Image) -> Rect {
	return {
		0, 0,
		f32(img.width), f32(img.height),
	}
}

// Save an image to a file on disk. Choose the file format (PNG, JPG etc) using `format`.
//
// The extension of `filename` is irrelevant. `format` is always used.
save_image_to_file :: proc(
	img: Image,
	filename: string,
	format: Image_File_Format,
	temp_allocator := context.temp_allocator,
) -> bool {
	data, data_ok := save_image_to_bytes(img, format, temp_allocator, temp_allocator)

	if !data_ok {
		return false
	}

	return write_entire_file(filename, data)
}

// Save an image to a byte slice. Choose format using `format`. The byte slice is a complete image
// that could be written straight to a file on disk.
save_image_to_bytes :: proc(
	img: Image,
	format: Image_File_Format,
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> ([]u8, bool) #optional_ok {
	ci := image.Image {
		width = img.width,
		height = img.height,
		channels = 4,
		depth = 8,
	}

	ci.pixels = make([dynamic]u8, len(img.pixels)*4, temp_allocator)
	copy(ci.pixels[:], slice.reinterpret([]u8, img.pixels))
	out := make([dynamic]u8, allocator)
	err: image.Error

	switch format {
	case .PNG:
		err = png.save_to_buffer(&out, &ci, allocator = temp_allocator)
	case .QOI:
		err = qoi.save_to_buffer(&out, &ci, allocator = temp_allocator)
	case .TGA:
		err = tga.save_to_buffer(&out, &ci, allocator = temp_allocator)
	case .BMP:
		err = bmp.save_to_buffer(&out, &ci, allocator = temp_allocator)
	case .JPEG:
		err = jpeg.save_to_buffer(&out, &ci, allocator = temp_allocator)
	}

	delete(ci.pixels)

	if err != nil {
		log.errorf("Failed saving image as %v: %v", format, err)
		delete(out)
		return {}, false
	}

	return out[:], true
}

//-------//
// AUDIO //
//-------//

// Play an audio clip with the supplied settings. Audio clips are loaded using
// `load_audio_clip_from_file`, `load_audio_clip_from_bytes` and `load_audio_clip_from_bytes_raw`.
//
// Pass `bus` to play the sound on an audio bus. It plays on the master bus by default.
//
// This is for "fire-and-forget" type of sounds that you do not need to control after they have
// started. The audio clip will play until it ends. If you need control as the clip plays, then use
// `create_sound`, `play_sound` and the other `set_sound_xxx` procedures to control it.
//
// You cannot loop audio clips using this procedure, since you would have no way to stop them. For
// looping audio clips, use a Sound.
play_audio_clip :: proc(
	clip: Audio_Clip,
	volume: f32 = 1,
	pan: f32 = 0,
	pitch: f32 = 1,
	bus: Audio_Bus = AUDIO_BUS_MASTER,
) {
	sync.mutex_guard(&s.audio_mutex)

	audio_buffer_object := hm.get(&s.audio_buffers, Audio_Buffer(clip))

	if audio_buffer_object == nil {
		log.error("Cannot play audio clip, audio clip does not exist.")
		return
	}

	if bus != AUDIO_BUS_MASTER && hm.get(&s.audio_buses, bus) == nil {
		log.error("Cannot play audio clip, audio bus does not exist.")
		return
	}

	audio_voice_object := Audio_Voice_Object {
		buffer = Audio_Buffer(clip),
		volume = clamp(volume, 0, 1),
		target_volume = clamp(volume, 0, 1),
		pan = clamp(pan, -1, 1),
		target_pan = clamp(pan, -1, 1),
		pitch = max(pitch, 0.01),
		bus = bus,
		source = clip,
	}

	_, add_err := hm.add(&s.audio_voices, audio_voice_object)

	if add_err != nil {
		log.errorf("Failed playing audio clip. Error: %v", add_err)
	}
}

// Returns how many seconds long this audio clip is. Returns `0` if the audio clip has been
// destroyed.
get_audio_clip_duration :: proc(clip: Audio_Clip) -> f32 {
	sync.mutex_guard(&s.audio_mutex)
	ab := hm.get(&s.audio_buffers, Audio_Buffer(clip))

	if ab == nil {
		return 0
	}

	return f32(len(ab.samples) / ab.channels) / f32(ab.sample_rate)
}

// How many playing instances there are of this clip. Useful for limiting how many overlapping
// sounds you start from the same clip. This counts playback started both using `play_audio_clip`
// and `play_sound`. Paused sounds are also included, this procedures counts how many times an audio
// clip is referenced in the mixer.
count_audio_clip_instances :: proc(clip: Audio_Clip) -> int {
	sync.mutex_guard(&s.audio_mutex)
	count: int

	for it := hm.dynamic_iterator_make(&s.audio_voices); vo, _ in hm.dynamic_iterate(&it) {
		if vo.buffer == Audio_Buffer(clip) && vo.play_state != .Stopped {
			count += 1
		}
	}

	return count
}

@(deprecated="Use count_audio_clip_instances instead")
get_num_sounds_playing_clip :: proc(clip: Audio_Clip) -> int {
	return count_audio_clip_instances(clip)
}

// Create a `Sound` from an `Audio_Clip` using supplied settings. A Sound is a persistent thing that
// can be used to modify the playback settings of an audio clip as it is playing. It can also be
// used to loop audio clips. Sounds remember the settings you set on them, both when playing and not
// playing.
//
// Start playing the Sound using `play_sound`. Destroy the Sound using `destroy_sound` when you no
// longer need it. There are procedures named `set_sound_xxx` to control the settings of the sound.
create_sound :: proc(
	clip: Audio_Clip,
	volume: f32 = 1,
	pan: f32 = 0,
	pitch: f32 = 1,
	loop := false,
	bus: Audio_Bus = AUDIO_BUS_MASTER,
) -> Sound {
	sync.mutex_guard(&s.audio_mutex)

	if hm.get(&s.audio_buffers, Audio_Buffer(clip)) == nil {
		log.error("Cannot create sound, audio clip does not exist.")
		return SOUND_NONE
	}

	if bus != AUDIO_BUS_MASTER && hm.get(&s.audio_buses, bus) == nil {
		log.error("Cannot create sound, audio bus does not exist.")
		return SOUND_NONE
	}

	so := Sound_Object {
		clip = clip,
		volume = clamp(volume, 0, 1),
		pan = clamp(pan, -1, 1),
		pitch = max(pitch, 0.01),
		loop = loop,
		bus = bus,
	}

	sound, add_err := hm.add(&s.sounds, so)

	if add_err != nil {
		log.errorf("Failed creating sound. Error: %v", add_err)
		return SOUND_NONE
	}

	return sound
}

// Destroy a Sound previously created using `create_sound`. This does not destroy the Audio_Clip
// that was used to create the Sound.
//
// Note: Running `destroy_audio_clip` will destroy all sounds that reference that audio clip.
destroy_sound :: proc(sound: Sound) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	hm.remove(&s.audio_voices, so.voice)
	hm.remove(&s.sounds, sound)
}

// Play a Sound. It will be played with the settings of the sound. The settings come from both 
// `create_sound` as well as any changes that come from `set_sound_xxx`.
//
// A Sound that is already playing will restart.
play_sound :: proc(sound: Sound) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	vo := hm.get(&s.audio_voices, so.voice)

	if vo != nil && (vo.play_state == .Paused || vo.play_state == .Pausing) {
		vo.play_state = .Playing
		return
	}

	if vo != nil && vo.play_state != .Stopped {
		vo.play_state = .Stopping
	}

	offset := 0
	volume := so.volume

	if so.seek_requested {
		offset = so.seek_offset

		// Since we have jumped into the middle of the sound, hopping from no sound to some sound
		// causes wave discontinuities, heard as a pop. The mixer will fade in the sound since
		// `target_volume` will be set to the correct volume. This will happen over ~30 ms.
		volume = 0
		so.seek_requested = false
	}

	audio_voice_object := Audio_Voice_Object {
		buffer = Audio_Buffer(so.clip),
		volume = volume,
		target_volume = so.volume,
		pan = so.pan,
		target_pan = so.pan,
		pitch = so.pitch,
		offset = offset,
		loop = so.loop,
		bus = so.bus,
		source = sound,
	}

	add_err: runtime.Allocator_Error
	so.voice, add_err = hm.add(&s.audio_voices, audio_voice_object)

	if add_err != nil {
		log.errorf("Failed playing sound. Error: %v", add_err)
	}
}

// Stop a playing Sound. This will remove its playback state from the mixer. It'll remember the last
// settings it was played with for when `play_sound` runs again.
stop_sound :: proc(sound: Sound) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	so.seek_requested = false

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		if vo.play_state == .Paused {
			vo.play_state = .Stopped
		} else if vo.play_state != .Stopped {
			vo.play_state = .Stopping
		}
	}
}

// Pauses a playing sound. Use `play_sound` to resume. You can check the paused state using
// `sound_is_paused`, or check if a sound is playing and non-paused using `sound_is_playing`.
pause_sound :: proc(sound: Sound) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil && vo.play_state == .Playing {
		vo.play_state = .Pausing
	}
}

@(deprecated="Use pause_sound and play_sound instead")
set_sound_paused :: proc(sound: Sound, paused: bool) {
	if paused {
		pause_sound(sound)
	} else if sound_is_paused(sound) {
		play_sound(sound)
	}
}

// Returns true if the sound is playing. Returns false if the sound is paused.
sound_is_playing :: proc(sound: Sound) -> bool {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return false
	}

	vo := hm.get(&s.audio_voices, so.voice)
	return vo != nil && vo.play_state == .Playing
}

// Returns true if the sound is currently playing, but it is in a paused state.
sound_is_paused :: proc(sound: Sound) -> bool {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return false
	}

	vo := hm.get(&s.audio_voices, so.voice)
	return vo != nil && (vo.play_state == .Paused || vo.play_state == .Pausing)
}

// Set the volume of a sound. Range: 0 to 1.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_volume :: proc(sound: Sound, volume: f32) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	so.volume = clamp(volume, 0, 1)

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		vo.target_volume = so.volume
	}
}

// Set the pan of a sound. Range: -1 to 1, where -1 is full left, 0 is center and 1 is full right.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_pan :: proc(sound: Sound, pan: f32) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	so.pan = clamp(pan, -1, 1)

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		vo.target_pan = so.pan
	}
}

// Set the pitch of a sound. Range: 0.01 and up, where 1 is the default. Pitch 2 makes the sound
// play twice as fast, which also makes it sound higher pitched.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_pitch :: proc(sound: Sound, pitch: f32) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	so.pitch = max(pitch, 0.01)

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		vo.pitch = so.pitch
	}
}

// Move the sound to another spot in its audio. `seconds` is measured from the start of the audio.
// Use `get_sound_duration` to find out how long the sound is.
//
// The seek will happen during the next mixing pass. It happens by quickly fading out the sound,
// moving to the new position and then fading it back in. This avoids any pops in the sound due to
// audio wave discontinuities.
//
// If you set the time for a non-playing or paused sound, then they will start from there when
// played.
set_sound_time :: proc(sound: Sound, seconds: f32) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	ab := hm.get(&s.audio_buffers, Audio_Buffer(so.clip))

	if ab == nil {
		return
	}

	total_frames := len(ab.samples) / ab.channels
	target_frame := int(seconds * f32(ab.sample_rate))
	so.seek_requested = true
	so.seek_offset = clamp(target_frame, 0, total_frames) * ab.channels
}

// Get how far into its audio the sound currently is, in seconds. A looping sound goes back to 0
// each time it starts over. Returns 0 if the sound doesn't exist.
get_sound_time :: proc(sound: Sound) -> f32 {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return 0
	}

	ab := hm.get(&s.audio_buffers, Audio_Buffer(so.clip))

	if ab == nil {
		return 0
	}

	if so.seek_requested {
		return f32(so.seek_offset / ab.channels) / f32(ab.sample_rate)
	}

	vo := hm.get(&s.audio_voices, so.voice)

	if vo == nil {
		return 0
	}

	return f32(vo.offset / ab.channels) / f32(ab.sample_rate)
}

// Get the duration of the sound's audio, in seconds. Use it together with `get_sound_time` to show
// how far into a sound you are. Returns 0 if the sound doesn't exist.
get_sound_duration :: proc(sound: Sound) -> f32 {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return 0
	}

	ab := hm.get(&s.audio_buffers, Audio_Buffer(so.clip))

	if ab == nil {
		return 0
	}

	return f32(len(ab.samples) / ab.channels) / f32(ab.sample_rate)
}

@(deprecated="Use get_sound_duration instead")
get_sound_length :: proc(sound: Sound) -> f32 {
	return get_sound_duration(sound)
}

// Make a sound loop when it reaches the end.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_loop :: proc(sound: Sound, loop: bool) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	so.loop = loop

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		vo.loop = loop
	}
}

// Route a sound into an audio bus. Pass `AUDIO_BUS_MASTER` for the master bus.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_bus :: proc(sound: Sound, bus: Audio_Bus) {
	sync.mutex_guard(&s.audio_mutex)
	so := hm.get(&s.sounds, sound)

	if so == nil {
		return
	}

	if bus != AUDIO_BUS_MASTER && hm.get(&s.audio_buses, bus) == nil {
		log.error("Cannot set bus, audio bus does not exist.")
		return
	}

	so.bus = bus

	if vo := hm.get(&s.audio_voices, so.voice); vo != nil {
		vo.bus = bus
	}
}

// Returns how many `Sound` objects there are that refer to the same audio clip.
count_sounds_from_clip :: proc(clip: Audio_Clip) -> int {
	sync.mutex_guard(&s.audio_mutex)
	count: int

	for it := hm.dynamic_iterator_make(&s.sounds); so, _ in hm.dynamic_iterate(&it) {
		if so.clip == clip {
			count += 1
		}
	}

	return count
}

// Load an audio file from disk. Returns an `Audio_Clip` which can be played using `play_audio_clip`
//
// Supports WAV and OGG files.
//
// The second return value is `true` if the audio clip was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Clip` will
// still be possible to use, but it won't play anything.
load_audio_clip_from_file :: proc(filename: string) -> (Audio_Clip, bool) #optional_ok {
	data, data_ok := read_entire_file(filename, frame_allocator)

	if !data_ok {
		log.errorf("Failed to load audio clip from file '%v'", filename)
		return AUDIO_CLIP_NONE, false
	}

	return load_audio_clip_from_bytes(data)
}

// Load an audio file from some pre-loaded memory (can be loaded using `#load("sound.wav")`).
// Returns an `Audio_Clip` which can be played using `play_audio_clip`.
//
// Supports WAV and OGG format. Note that `bytes` need to contain the FULL FILE, including any
// headers. If you rather load raw audio data directly som samples, then please use
// `load_audio_clip_from_bytes_raw`.
//
// The second return value is `true` if the audio clip was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Clip` will
// still be possible to use, but it won't play anything.
load_audio_clip_from_bytes :: proc(bytes: []u8) -> (_clip: Audio_Clip, _ok: bool) #optional_ok {
	audio_buffer_object: Audio_Buffer_Object
	audio_buffer_object_ok: bool

	if len(bytes) >= 4 && string(bytes[:4]) == "OggS" {
		audio_buffer_object, audio_buffer_object_ok = _load_audio_buffer_from_ogg(bytes)
	} else {
		audio_buffer_object, audio_buffer_object_ok = _load_audio_buffer_from_wav(bytes)
	}

	if !audio_buffer_object_ok {
		return
	}

	sync.mutex_guard(&s.audio_mutex)
	audio_buffer, audio_buffer_add_error := hm.add(&s.audio_buffers, audio_buffer_object)

	if audio_buffer_add_error != nil {
		log.errorf("Failed to load audio clip. Error: %v", audio_buffer_add_error)
		delete(audio_buffer_object.samples, s.allocator)
		return
	}

	return Audio_Clip(audio_buffer), true
}

_load_audio_buffer_from_ogg :: proc(
	bytes: []u8,
) -> (
	_audio_buffer_object: Audio_Buffer_Object,
	_ok: bool,
) {
	decoder, bytes_used, decoder_err := vorbis.create_decoder(
		bytes,
		frame_allocator,
		frame_allocator,
	)

	if decoder_err != .None {
		log.errorf("Failed loading audio clip from ogg data. Error: %v", decoder_err)
		return
	}

	num_samples := vorbis.total_frames(bytes) * decoder.channels

	if num_samples == 0 {
		log.error("Failed loading audio clip from ogg data. It contains no samples.")
		vorbis.destroy_decoder(&decoder)
		return
	}

	samples := make([]Audio_Sample, num_samples, s.allocator)
	num_decoded := 0
	offset := bytes_used

	for num_decoded < num_samples {
		used, decoded, decode_err := vorbis.decode_chunk(&decoder, bytes[offset:])
		offset += used

		if decode_err != .None {
			break
		}

		num_decoded += copy(samples[num_decoded:], decoded)
	}

	if num_decoded != num_samples {
		log.warnf(
			"Decoded %v of the %v samples the ogg data says it has. The end of the audio " +
			"clip will be silent.",
			num_decoded,
			num_samples,
		)
	}

	audio_buffer_object := Audio_Buffer_Object {
		sample_rate = decoder.sample_rate,
		samples = samples,
		channels = decoder.channels,
	}

	vorbis.destroy_decoder(&decoder)
	return audio_buffer_object, true
}

_load_audio_buffer_from_wav :: proc(
	bytes: []u8,
) -> (
	_audio_buffer_object: Audio_Buffer_Object,
	_ok: bool,
) {
	// A WAV file is a RIFF file: A 12 byte header followed by any number of chunks.
	if len(bytes) < 12 {
		log.error("Invalid audio file: Too small to contain a RIFF header")
		return
	}

	if string(bytes[:4]) != "RIFF" {
		log.error("Unsupported audio file format. Only wav and ogg are supported.")
		return
	}

	riff_size, _ := endian.get_u32(bytes[4:8], .Little)

	if string(bytes[8:12]) != "WAVE" {
		log.error("Invalid wav file: Not WAVE format")
		return
	}

	// `riff_size` counts everything after itself. Some programs write a size that doesn't match the
	// file, so use it to cut away trailing junk but never trust it over the size of the buffer.
	chunks_end := len(bytes)

	if riff_end := int(riff_size) + 8; riff_end >= 12 && riff_end < chunks_end {
		chunks_end = riff_end
	}

	chunks := bytes[12:chunks_end]

	sample_rate: int
	samples: []u8
	channels: Audio_Channels
	format: Raw_Audio_Format
	has_fmt: bool
	has_data: bool

	// Each chunk contains:
	// - A four character id
	// - The size of its content
	// - The content itself.
	//
	// We only look at "fmt " and "data". Chunks of other ID carry things such as metadata and loop
	// points, which we don't use.
	for len(chunks) >= 8 {
		chunk_id := string(chunks[:4])
		chunk_size, _ := endian.get_u32(chunks[4:8], .Little)
		content := chunks[8:]

		if u64(chunk_size) < u64(len(content)) {
			content = content[:chunk_size]
		}

		switch chunk_id {
		case "fmt ":
			// The values the `audio_format` field below can have. Extensible means that the real
			// format is in a GUID at the end of the chunk. Recording programs tend to use it for
			// anything with more than 16 bits per sample.
			WAV_FORMAT_PCM :: 1
			WAV_FORMAT_FLOAT :: 3
			WAV_FORMAT_EXTENSIBLE :: 0xfffe

			// The fmt chunk is at least 16 bytes:
			//
			//	audio_format:    u16
			//	num_channels:    u16
			//	sample_rate:     u32
			//	byte_per_sec:    u32 // sample_rate * byte_per_bloc
			//	byte_per_bloc:   u16 // (num_channels * bits_per_sample) / 8
			//	bits_per_sample: u16
			if len(content) < 16 {
				log.errorf("Invalid wav fmt chunk: Size is %v, expected at least 16", len(content))
				return
			}

			audio_format, _ := endian.get_u16(content[0:2], .Little)
			num_channels, _ := endian.get_u16(content[2:4], .Little)
			fmt_sample_rate, _ := endian.get_u32(content[4:8], .Little)
			bits_per_sample, _ := endian.get_u16(content[14:16], .Little)

			// Those 16 bytes can be followed by an extension: A u16 with the size of the
			// extension, and for the extensible format also 6 bytes of extra channel information
			// and a 16 byte sub format GUID. The first two bytes of that GUID are the real
			// `audio_format`. We skip the rest: The channel mask in it only matters for more
			// channels than we support.
			if audio_format == WAV_FORMAT_EXTENSIBLE {
				if len(content) < 26 {
					log.errorf("Invalid wav fmt chunk: Size is %v, too small for an extensible " +
						"sub format", len(content))
					return
				}

				audio_format, _ = endian.get_u16(content[24:26], .Little)
			}

			if fmt_sample_rate == 0 {
				log.error("Invalid wav fmt chunk: Sample rate is zero")
				return
			}

			switch num_channels {
			case 1:
				channels = .Mono
			case 2:
				channels = .Stereo
			case:
				log.errorf("Unsupported number of channels in wav fmt chunk: %v", num_channels)
				return
			}

			switch audio_format {
			case WAV_FORMAT_PCM:
				switch bits_per_sample {
				case 8:
					format = .Integer8
				case 16:
					format = .Integer16
				case 24:
					format = .Integer24
				case 32:
					format = .Integer32
				case:
					log.errorf("Unsupported bits per sample in wav fmt chunk: %v", bits_per_sample)
					return
				}

			case WAV_FORMAT_FLOAT:
				switch bits_per_sample {
				case 32:
					format = .Float32
				case 64:
					format = .Float64
				case:
					log.errorf(
						"Unsupported bits per sample in float wav fmt chunk: %v",
						bits_per_sample,
					)
					return
				}

			case:
				log.errorf("Unsupported format in wav fmt chunk: %v", audio_format)
				return
			}

			sample_rate = int(fmt_sample_rate)
			has_fmt = true

		case "data":
			samples = content
			has_data = true
		}

		// Content is padded to an even number of bytes. The pad byte isn't part of the size.
		next := 8 + len(content) + (len(content) & 1)

		if next >= len(chunks) {
			break
		}

		chunks = chunks[next:]
	}

	if !has_fmt {
		log.error("Invalid wav file: No fmt chunk")
		return
	}

	if !has_data {
		log.error("Invalid wav file: No data chunk")
		return
	}

	return _load_audio_buffer_from_raw_samples(samples, format, sample_rate, channels), true
}

// Load an audio clip from some raw audio data. You need to specify the data, format and sample
// rate of the sound yourself. This assumes that there is no header in the data. If your data has a
// header (for example, you read a whole WAV file from disk), then please use
// `load_audio_clip_from_bytes` instead.
//
// The second return value is `true` if the audio clip was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Clip` will
// still be possible to use, but it won't play anything.
load_audio_clip_from_bytes_raw :: proc(
	bytes: []u8,
	format: Raw_Audio_Format,
	sample_rate: int,
	channels: Audio_Channels,
) -> (Audio_Clip, bool) #optional_ok {
	audio_buffer_object := _load_audio_buffer_from_raw_samples(bytes, format, sample_rate, channels)

	sync.mutex_guard(&s.audio_mutex)
	audio_buffer, audio_buffer_add_error := hm.add(&s.audio_buffers, audio_buffer_object)

	if audio_buffer_add_error != nil {
		log.errorf("Failed to load audio clip. Error: %v", audio_buffer_add_error)
		delete(audio_buffer_object.samples, s.allocator)
		return AUDIO_CLIP_NONE, false
	}

	return Audio_Clip(audio_buffer), true
}

_load_audio_buffer_from_raw_samples :: proc(
	bytes: []u8,
	format: Raw_Audio_Format,
	sample_rate: int,
	channels: Audio_Channels,
) -> Audio_Buffer_Object {
	samples: []Audio_Sample

	switch format{
	case .Integer8:
		samples_u8 := bytes
		samples = make([]Audio_Sample, len(samples_u8), s.allocator)

		for idx in 0..<len(samples) {
			samples[idx] = (f32(samples_u8[idx]) - 128.0) / 128.0
		}

	case .Integer16:
		samples_i16 := slice.reinterpret([]i16, bytes)
		samples = make([]Audio_Sample, len(samples_i16), s.allocator)

		for idx in 0..<len(samples) {
			samples[idx] = f32(samples_i16[idx]) / f32(max(i16))
		}

	case .Integer24:
		// There is no 24 bit integer type, so shift each sample up into the top of an i32. That
		// makes the same division as for 32 bit samples work.
		num_samples := len(bytes)/3
		samples = make([]Audio_Sample, num_samples, s.allocator)

		for idx in 0..<num_samples {
			b := bytes[idx*3:]
			sample := i32(u32(b[0]) << 8 | u32(b[1]) << 16 | u32(b[2]) << 24)
			samples[idx] = f32(sample) / f32(max(i32))
		}

	case .Integer32:
		samples_i32 := slice.reinterpret([]i32, bytes)
		samples = make([]Audio_Sample, len(samples_i32), s.allocator)

		for idx in 0..<len(samples) {
			samples[idx] = f32(samples_i32[idx]) / f32(max(i32))
		}

	case .Float32:
		samples = slice.clone(slice.reinterpret([]Audio_Sample, bytes), s.allocator)

	case .Float64:
		samples_f64 := slice.reinterpret([]f64, bytes)
		samples = make([]Audio_Sample, len(samples_f64), s.allocator)

		for idx in 0..<len(samples) {
			samples[idx] = Audio_Sample(samples_f64[idx])
		}
	}

	audio_buffer_object := Audio_Buffer_Object {
		sample_rate = sample_rate,
		samples = samples,
		channels = channels == .Stereo ? 2 : 1,
	}

	return audio_buffer_object
}

// Destroy an audio clip previously loaded using `load_audio_clip_from_xxx`. Stops any currently
// playing instances of this clip. Destroys `Sound`s created using `create_sound` that use this clip
destroy_audio_clip :: proc(clip: Audio_Clip)  {
	sync.mutex_guard(&s.audio_mutex)
	buffer := Audio_Buffer(clip)
	audio_buffer_object := hm.get(&s.audio_buffers, buffer)

	if audio_buffer_object == nil {
		log.debug("Tried to destroy non-existing audio clip")
		return
	}

	for it := hm.dynamic_iterator_make(&s.audio_voices); vo, vo_handle in hm.dynamic_iterate(&it) {
		if vo.buffer == buffer {
			hm.remove(&s.audio_voices, vo_handle)
		}
	}

	for it := hm.dynamic_iterator_make(&s.sounds); so, so_handle in hm.dynamic_iterate(&it) {
		if so.clip == clip {
			hm.remove(&s.sounds, so_handle)
		}
	}

	delete(audio_buffer_object.samples, s.allocator)
	hm.remove(&s.audio_buffers, buffer)
}

// Load an audio stream from a file on disk. This is often used for playing music. An audio stream
// only loads a small part of the file at a time. As the file is played, new parts are streamed into
// memory. Start playing the stream using `play_audio_stream`.
//
// Supported file formats: ogg
//
// Audio streams do not stream in data automatically from the disk. You need to call
// `update_audio_stream` every frame to stream in the new data.
//
// The second return value is `true` if the audio stream was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Stream` will
// still be possible to use, but it won't play anything.
load_audio_stream_from_file :: proc(
	filename: string,
) -> (
	_stream: Audio_Stream,
	_ok: bool,
) #optional_ok {
	f, f_err := file_open(filename)

	if f_err != nil {
		log.errorf("Failed opening file %v. Error: %v", filename, f_err)
		return
	}

	buf := make([dynamic]u8, frame_allocator)
	read_buf: [256]u8
	nbytes_read, read_err := file_read(f, read_buf[:])

	if read_err != nil {
		log.errorf("Failed reading from audio stream file %v. Error: %v", filename, read_err)

		if close_err := file_close(f); close_err != nil {
			log.errorf("Failed closing file. Error: %v", close_err)
		}
		
		return
	}

	append(&buf, ..read_buf[:nbytes_read])
	decoder: vorbis.Decoder

	// This loop tries to read in just enough from the file so that it has enough info to play it.
	// `vorbis.create_decoder` returns an error if it needs more data, in which case the the loop
	// might continue.
	for {
		consumed: int
		decoder_err: vorbis.Error
		decoder, consumed, decoder_err = vorbis.create_decoder(buf[:], s.allocator, frame_allocator)

		if decoder_err == .None {
			// The file was properly loaded!
			_, seek_err := file_seek(f, i64(consumed), .Start)

			if seek_err != nil {
				log.errorf("Failed seeking in audio stream file %v. Error: %v", filename, seek_err)
				file_close(f)
				vorbis.destroy_decoder(&decoder)
				return
			}

			break
		} else if decoder_err == .Need_More_Data {
			// Read in more data from the file so that maybe `vorbis.create_decoder` succeeds next
			// iteration.
			nbytes_read, read_err = file_read(f, read_buf[:])

			if read_err != nil {
				log.errorf("Failed reading from audio stream file %v. Error: %v", filename, read_err)
				file_close(f)
				return
			}

			if nbytes_read == 0 {
				log.errorf("Failed to load audio stream. Reached end of file before stream could be loaded.")
				file_close(f)
				return
			}

			append(&buf, ..read_buf[:nbytes_read])
		} else {
			log.errorf("Failed to load audio stream. Error: %v", decoder_err)
			file_close(f)
			return
		}
	}

	audio_buffer := Audio_Buffer_Object {
		sample_rate = decoder.sample_rate,
		samples = make([]Audio_Sample, AUDIO_STREAM_BUFFER_SIZE, s.allocator),
		channels = decoder.channels,
	}

	total_samples := _ogg_file_total_frames(f) * decoder.channels
	sync.mutex_guard(&s.audio_mutex)

	audio_buffer_handle, audio_buffer_handle_add_err := hm.add(&s.audio_buffers, audio_buffer)

	if audio_buffer_handle_add_err != nil {
		log.errorf("Failed to load audio stream. Error: %v", audio_buffer_handle_add_err)
		
		if close_err := file_close(f); close_err != nil {
			log.errorf("Failed closing file. Error: %v", close_err)
		}

		delete(audio_buffer.samples, s.allocator)
		vorbis.destroy_decoder(&decoder)
		return
	}

	asd := Audio_Stream_Data {
		mode = .From_File,
		file = f,
		vorbis = decoder,
		buffer = audio_buffer_handle,
		total_samples = total_samples,
		file_read_buf = make([]u8, AUDIO_STREAM_READ_BUF_SIZE, s.allocator),
		volume = 1,
		pitch = 1,
	}

	stream, stream_add_err := hm.add(&s.audio_streams, asd)

	if stream_add_err != nil {
		log.errorf("Failed to create audio stream from file. Error: %v", stream_add_err)
		file_close(asd.file)
		delete(asd.file_read_buf, s.allocator)
		delete(audio_buffer.samples, s.allocator)
		hm.remove(&s.audio_buffers, audio_buffer_handle)
		vorbis.destroy_decoder(&decoder)
		return
	}

	return stream, true
}

// Load an audio stream from a byte slice that is completely in memory. This makes it possible to
// have an encoded audio file in memory and decode it, a small bit a time.
//
// The `bytes` parameter is NOT copied. Do not deallocate that memory while the stream is playing.
//
// Supported formats: ogg
//
// Audio streams do not stream in data automatically from the source. You need to call
// `update_audio_stream` every frame to stream in the new data.
//
// This procedure is useful in some specific cases. One such case is web builds. Web builds don't
// support `load_audio_stream_from_file` since they don't have a file system. Instead, you can do
// `k2.load_audio_stream_from_bytes(#load("some_music.ogg"))` to embed the whole ogg file in the
// `.wasm` file.
//
// Another use case is if you're making a desktop game and you want to embed all the assets in the
// executable (so the game is a single file). In that case you could also use `#load` to fetch the
// file and then send it into this procedure.
//
// Note that this procedure wants the encoded file, for example an ogg file just like it was on
// disk. For normal sounds there is a `load_audio_clip_from_bytes_raw` procedure where you just send
// in the samples. There is no such procedure for audio streams since the whole idea is to stream an
// encoded file into memory without having to decode the whole thing first.
//
// The second return value is `true` if the audio stream was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Stream` will
// still be possible to use, but it won't play anything.
load_audio_stream_from_bytes :: proc(
	bytes: []u8,
) -> (
	_stream: Audio_Stream,
	_ok: bool,
) #optional_ok {
	decoder, bytes_used, decoder_err := vorbis.create_decoder(bytes, s.allocator, frame_allocator)

	if decoder_err != .None {
		log.errorf("Failed opening audio stream from bytes. Error: %v", decoder_err)
		return
	}

	audio_buffer := Audio_Buffer_Object {
		sample_rate = decoder.sample_rate,
		samples = make([]Audio_Sample, AUDIO_STREAM_BUFFER_SIZE, s.allocator),
		channels = decoder.channels,
	}

	sync.mutex_guard(&s.audio_mutex)

	audio_buffer_handle, audio_buffer_handle_add_err := hm.add(&s.audio_buffers, audio_buffer)

	if audio_buffer_handle_add_err != nil {
		log.errorf("Failed to load audio stream. Error: %v", audio_buffer_handle_add_err)
		delete(audio_buffer.samples, s.allocator)
		vorbis.destroy_decoder(&decoder)
		return
	}

	asd := Audio_Stream_Data {
		mode = .From_Bytes,
		bytes = bytes,
		vorbis = decoder,
		buffer = audio_buffer_handle,
		bytes_offset = bytes_used,
		total_samples = vorbis.total_frames(bytes) * decoder.channels,
		volume = 1,
		pitch = 1,
	}

	stream, stream_add_err := hm.add(&s.audio_streams, asd)

	if stream_add_err != nil {
		log.errorf("Failed to create audio stream from bytes. Error: %v", stream_add_err)
		delete(audio_buffer.samples, s.allocator)
		hm.remove(&s.audio_buffers, audio_buffer_handle)
		vorbis.destroy_decoder(&decoder)
		return
	}

	return stream, true
}

// Destroy an audio stream previously loaded using `load_audio_stream_from_file` or
// `load_audio_stream_from_bytes`. This cleans up some internal state and closes file handles.
//
// If you created the stream using `load_audio_stream_from_bytes`, then this procedure will NOT
// deallocate the bytes that you sent into that procedure.
destroy_audio_stream :: proc(stream: Audio_Stream) {
	sync.mutex_guard(&s.audio_mutex)

	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		log.error("Trying to destroy invalid audio stream. It may already be destroyed, or the handle may be invalid.")
		return
	}

	sync.mutex_lock(&sd.decode_mutex)

	hm.remove(&s.audio_voices, sd.voice)

	if ab := hm.get(&s.audio_buffers, sd.buffer); ab != nil {
		delete(ab.samples, s.allocator)
		hm.remove(&s.audio_buffers, sd.buffer)
	}

	switch sd.mode {
	case .From_File:
		file_close(sd.file)
		delete(sd.file_read_buf, s.allocator)
	case .From_Bytes:
		// don't free the bytes, they are owned by the game
	}

	vorbis.destroy_decoder(&sd.vorbis)
	sync.mutex_unlock(&sd.decode_mutex)
	hm.remove(&s.audio_streams, stream)
}

// Streams in new audio data from the audio stream. You need to call this regularly for the stream
// to not run out of data.
//
// THREAD SAFE: One thread per stream may call this. That way you can create a "music thread" that
// is immune to both in-game stalls and external stalls, such as the window being moved.
update_audio_stream :: proc(stream: Audio_Stream) {
	sync.mutex_lock(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		sync.mutex_unlock(&s.audio_mutex)
		log.error("Trying to update destroyed audio stream")
		return
	}

	voice := sd.voice
	vo := hm.get(&s.audio_voices, voice)

	if vo == nil || vo.play_state == .Stopped {
		sync.mutex_unlock(&s.audio_mutex)
		return
	}

	abo := hm.get(&s.audio_buffers, sd.buffer)

	if abo == nil {
		hm.remove(&s.audio_voices, voice)
		sync.mutex_unlock(&s.audio_mutex)
		log.error("Trying to update audio stream with destroyed buffer")
		return
	}

	// We fetch this while guarded by audio_mutex, we'll use them during the seeking & decode.
	play_offset := vo.offset % len(abo.samples)
	loop := sd.loop
	seeking := sd.seek_requested && vo.volume == 0
	seek_seconds := sd.seek_seconds
	cursor := sd.cursor

	if sd.end_reached && !seeking {
		sync.mutex_unlock(&s.audio_mutex)
		return
	}

	sync.mutex_lock(&sd.decode_mutex)
	sync.mutex_unlock(&s.audio_mutex)

	stream_ok := true

	if seeking {

		target_frame := int(seek_seconds * f32(abo.sample_rate))

		switch sd.mode {
		case .From_Bytes:
			landed: int
			sd.bytes_offset, landed = vorbis.find_seek_point(&sd.vorbis, sd.bytes, target_frame)
			vorbis.force_resync(&sd.vorbis, target_frame)
			cursor.decode_cursor = landed * abo.channels
			cursor.seek_discard = (target_frame - landed) * abo.channels

		case .From_File:
			target := target_frame * abo.channels

			// A short step forwards is cheapest to do by decoding the samples in between and
			// throwing them away, which is what `seek_discard` makes `_decode_audio_stream` do.
			if target >= cursor.decode_cursor &&
			   target - cursor.decode_cursor <= 2 * abo.sample_rate * abo.channels {
				cursor.seek_discard = target - cursor.decode_cursor
				break
			}

			// Anything longer is done by seeking the file itself.
			if landed := _seek_file_stream(sd, abo^, target_frame); landed >= 0 {
				cursor.decode_cursor = landed * abo.channels
				cursor.seek_discard = target - cursor.decode_cursor
				break
			}

			// The file could not be searched, so go back to the start and decode from there.
			restart_offset := i64(vorbis.restart(&sd.vorbis))

			if _, seek_err := file_seek(sd.file, restart_offset, .Start); seek_err != nil {
				log.errorf("Failed seeking in audio stream file. Stopping it. Error: %v", seek_err)
				stream_ok = false
				break
			}

			sd.file_read_buf_len = 0
			sd.file_read_buf_offset = 0
			cursor.decode_cursor = 0
			cursor.seek_discard = target
		}

		slice.zero(abo.samples)
		cursor.buffer_write_pos = play_offset
	}

	post_decode_cursor: Audio_Stream_Cursor
	end_reached: bool

	if stream_ok {
		post_decode_cursor, end_reached, stream_ok = _decode_audio_stream(
			sd,
			abo,
			cursor,
			play_offset,
			loop,
		)
	}

	sync.mutex_unlock(&sd.decode_mutex)
	sync.mutex_lock(&s.audio_mutex)

	if !stream_ok {
		hm.remove(&s.audio_voices, voice)
		sync.mutex_unlock(&s.audio_mutex)
		return
	}

	// Refetch `sd` since it may have changed since last audio_mutex lock.
	if sd = hm.get(&s.audio_streams, stream); sd != nil && sd.voice == voice {
		sd.cursor = post_decode_cursor

		if seeking {
			sd.end_reached = false

			if vo = hm.get(&s.audio_voices, voice); vo != nil {
				vo.offset = play_offset
				vo.offset_fraction = 0
			}
		}

		if end_reached && !sd.loop {
			sd.end_reached = true
		}

		// We check if the seek_seconds is still the same, in case someone has put in a new seek.
		// Remember, this proc _can_ run on a thread.
		if seeking && sd.seek_seconds == seek_seconds {
			sd.seek_requested = false
		}
	}

	sync.mutex_unlock(&s.audio_mutex)
}

_decode_audio_stream :: proc(
	sd: ^Audio_Stream_Data,
	ab: ^Audio_Buffer_Object,
	cursor: Audio_Stream_Cursor,
	play_offset: int,
	loop: bool,
) -> (
	_post_decode_cursor: Audio_Stream_Cursor,
	_end_reached: bool,
	_ok: bool,
) {
	// A pending seek throws away decoded samples instead of writing them, until the decoder has
	// caught up to the target position.
	write :: proc(ab: ^Audio_Buffer_Object, cursor: ^Audio_Stream_Cursor, chunk: []f32) -> int {
		discard := clamp(cursor.seek_discard, 0, len(chunk))
		cursor.seek_discard -= discard
		cursor.decode_cursor += len(chunk)
		src := chunk[discard:]
		first := min(len(src), len(ab.samples) - cursor.buffer_write_pos)
		copy(ab.samples[cursor.buffer_write_pos:], src[:first])
		copy(ab.samples, src[first:])
		cursor.buffer_write_pos = (cursor.buffer_write_pos + len(src)) % len(ab.samples)
		return len(src)
	}

	cursor := cursor
	buffered := (cursor.buffer_write_pos - play_offset + len(ab.samples)) % len(ab.samples)
	decoded := 0
	decoded_at_last_rewind := -1

	switch sd.mode {
	case .From_File:
		for buffered + decoded < AUDIO_STREAM_BUFFER_SIZE / 2 {
			bytes_used, chunk, decode_err := vorbis.decode_chunk(
				&sd.vorbis,
				sd.file_read_buf[sd.file_read_buf_offset:sd.file_read_buf_len],
			)

			sd.file_read_buf_offset += bytes_used

			if decode_err == .Need_More_Data {

				copy(
					sd.file_read_buf[:],
					sd.file_read_buf[sd.file_read_buf_offset:sd.file_read_buf_len],
				)
				sd.file_read_buf_len -= sd.file_read_buf_offset
				sd.file_read_buf_offset = 0
				space := len(sd.file_read_buf) - sd.file_read_buf_len

				if space == 0 {
					log.error("Cannot decode audio stream, an ogg page is too big. Stopping it.")
					return
				}

				to_read := min(space, AUDIO_STREAM_READ_SIZE)
				read, read_err := file_read(
					sd.file,
					sd.file_read_buf[sd.file_read_buf_len:sd.file_read_buf_len + to_read],
				)
				sd.file_read_buf_len += read

				if read_err != nil {
					if read_err == .EOF {
						if loop {
							if decoded == decoded_at_last_rewind {
								log.error("Audio stream contains no audio samples. Stopping it.")
								return
							}

							decoded_at_last_rewind = decoded
							restart_offset := i64(vorbis.restart(&sd.vorbis))
							_, seek_err := file_seek(sd.file, restart_offset, .Start)

							if seek_err != nil {
								log.errorf("Failed seeking in audio stream file. Stopping it. Error: %v", seek_err)
								return
							}

							sd.file_read_buf_len = 0
							sd.file_read_buf_offset = 0
							cursor.decode_cursor = 0

							// A discard larger than the file would otherwise spin forever.
							cursor.seek_discard = 0

							continue
						} else {
							return cursor, true, true
						}
					} else {
						log.errorf("Failed reading from audio stream file. Error: %v", read_err)
						return
					}
				}
			} else if decode_err != .None {
				log.error("Invalid vorbis")
				return
			} else {
				decoded += write(ab, &cursor, chunk)
			}
		}
	case .From_Bytes:
		for buffered + decoded < AUDIO_STREAM_BUFFER_SIZE / 2 {
			bytes_used, chunk, decode_err := vorbis.decode_chunk(
				&sd.vorbis,
				sd.bytes[sd.bytes_offset:],
			)

			sd.bytes_offset += bytes_used

			if decode_err == .Need_More_Data {
				if loop {
					if decoded == decoded_at_last_rewind {
						log.error("Audio stream contains no audio samples. Stopping it.")
						return
					}

					decoded_at_last_rewind = decoded

					sd.bytes_offset = vorbis.restart(&sd.vorbis)
					cursor.decode_cursor = 0

					// A discard larger than the file would otherwise spin forever.
					cursor.seek_discard = 0

					continue
				} else {
					// The second `true` means that the end of the stream was reached and that we are
					// not going to loop again.
					return cursor, true, true
				}
			}

			if decode_err != .None {
				log.error("Invalid vorbis")
				return
			}

			decoded += write(ab, &cursor, chunk)
		}
	}

	return cursor, false, true
}

_audio_stream_buffered_samples :: proc(
	sd: ^Audio_Stream_Data,
	vo: ^Audio_Voice_Object,
	buffer_len: int,
) -> int {
	return (sd.cursor.buffer_write_pos - vo.offset % buffer_len + buffer_len) % buffer_len
}

// Start playing an audio stream. If the stream is already playing, then it is restarted. If it is
// paused, then it continues playing.
//
// An audio stream can only be played once at a time, since the stream contains the decoder state.
//
// Don't forget to call `update_audio_stream` every frame in order to stream in new data.
play_audio_stream :: proc(stream: Audio_Stream) {
	sync.mutex_lock(&s.audio_mutex)

	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		sync.mutex_unlock(&s.audio_mutex)
		log.error("Cannot play audio stream, stream does not exist.")
		return
	}

	vo := hm.get(&s.audio_voices, sd.voice)

	if vo != nil && (vo.play_state == .Paused || vo.play_state == .Pausing) {
		vo.play_state = .Playing
		sync.mutex_unlock(&s.audio_mutex)
		return
	}

	if vo != nil && (vo.play_state == .Playing || vo.play_state == .Stopping) {
		vo.play_state = .Playing

		if !sd.seek_requested {
			sd.seek_requested = true
			sd.seek_seconds = 0
		}

		sync.mutex_unlock(&s.audio_mutex)
		return
	}

	hm.remove(&s.audio_voices, sd.voice)
	ab := hm.get(&s.audio_buffers, sd.buffer)

	if ab == nil {
		sync.mutex_unlock(&s.audio_mutex)
		log.error("Cannot play audio stream, its buffer does not exist.")
		return
	}

	loop := sd.loop
	seeking := sd.seek_requested
	sync.mutex_lock(&sd.decode_mutex)
	sync.mutex_unlock(&s.audio_mutex)

	stream_ok := true

	switch sd.mode {
	case .From_File:
		restart_offset := i64(vorbis.restart(&sd.vorbis))

		if _, seek_err := file_seek(sd.file, restart_offset, .Start); seek_err != nil {
			log.errorf("Failed seeking in audio stream file. Cannot play it. Error: %v", seek_err)
			stream_ok = false
			break
		}

		sd.file_read_buf_len = 0
		sd.file_read_buf_offset = 0

	case .From_Bytes:
		sd.bytes_offset = vorbis.restart(&sd.vorbis)
	}

	post_decode_cursor: Audio_Stream_Cursor
	end_reached: bool

	// Decode into the buffer before returning, so that there is something to play right away. Do
	// not do this if we are seeking, as new stuff will be decoded when we've seeked anyways.
	if stream_ok && !seeking {
		post_decode_cursor, end_reached, stream_ok = _decode_audio_stream(sd, ab, {}, 0, loop)
	}

	sync.mutex_unlock(&sd.decode_mutex)

	if !stream_ok {
		return
	}

	sync.mutex_guard(&s.audio_mutex)
	sd.cursor = post_decode_cursor
	sd.end_reached = end_reached

	audio_voice_object := Audio_Voice_Object {
		buffer = sd.buffer,

		// `0` volume because the seeking will ramp it up once it has found the correct spot during
		// `update_audio_stream`.
		volume = seeking ? 0 : sd.volume,

		target_volume = sd.volume,
		pan = sd.pan,
		target_pan = sd.pan,
		pitch = sd.pitch,
		bus = sd.bus,
		source = stream,

		// This means that we are looping the buffer itself. We will use this buffer as a circular
		// buffer, filling it with samples as we stream in more. Thus it needs to be looped to not
		// stop when the end of the circular buffer is reached.
		loop = true,
	}

	add_err: runtime.Allocator_Error
	sd.voice, add_err = hm.add(&s.audio_voices, audio_voice_object)

	if add_err != nil {
		log.errorf("Failed playing audio stream. Error: %v", add_err)
	}
}

// Pause an audio stream previously started using `play_audio_stream`. Resume it using
// `play_audio_stream`.
pause_audio_stream :: proc(stream: Audio_Stream) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil && vo.play_state == .Playing {
		vo.play_state = .Pausing
	}
}

// Stop an audio stream previously started using `play_audio_stream`. This will rewind the audio
// stream to the start. Stopping a paused stream silently rewinds it to the start.
stop_audio_stream :: proc(stream: Audio_Stream) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	sd.seek_requested = false

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil {
		if vo.play_state == .Paused {
			vo.play_state = .Stopped
		} else if vo.play_state != .Stopped {
			vo.play_state = .Stopping
		}
	}
}

// Returns true if the audio stream is currently playing. Returns false if it is paused.
audio_stream_is_playing :: proc(stream: Audio_Stream) -> bool {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return false
	}

	vo := hm.get(&s.audio_voices, sd.voice)
	return vo != nil && vo.play_state == .Playing
}

// Returns true if the audio stream is paused. A stopped audio stream is not paused.
audio_stream_is_paused :: proc(stream: Audio_Stream) -> bool {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return false
	}

	vo := hm.get(&s.audio_voices, sd.voice)
	return vo != nil && (vo.play_state == .Paused || vo.play_state == .Pausing)
}

// Set the volume of an audio stream. Range: [0, 1].
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_volume :: proc(stream: Audio_Stream, volume: f32) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	sd.volume = clamp(volume, 0, 1)

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil {
		vo.target_volume = sd.volume
	}
}

// Set the pan of an audio stream. Range [-1, 1].
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_pan :: proc(stream: Audio_Stream, pan: f32) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	sd.pan = clamp(pan, -1, 1)

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil {
		vo.target_pan = sd.pan
	}
}

// Set the pitch of an audio stream. Range is `[0.01, inf)`.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_pitch :: proc(stream: Audio_Stream, pitch: f32) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	sd.pitch = max(pitch, 0.01)

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil {
		vo.pitch = sd.pitch
	}
}

// Sets a stream to loop back to the start when it finishes playing.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_loop :: proc(stream: Audio_Stream, loop: bool) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	sd.loop = loop

	if loop {
		sd.end_reached = false
	}
}

// Move the stream to some other bus. The bus may have playback settings of its own that are then
// applied to the stream.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_bus :: proc(stream: Audio_Stream, bus: Audio_Bus) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	if bus != AUDIO_BUS_MASTER && hm.get(&s.audio_buses, bus) == nil {
		log.error("Cannot set bus, audio bus does not exist.")
		return
	}

	sd.bus = bus

	if vo := hm.get(&s.audio_voices, sd.voice); vo != nil {
		vo.bus = bus
	}
}

// Move the stream to another spot in its audio. `seconds` is measured from the start of the
// streamed file. Use `get_audio_stream_duration` to find out how long the sound is.
//
// If you set the time while a stream is paused or stopped, then it will start from that time when
// played.
set_audio_stream_time :: proc(stream: Audio_Stream, seconds: f32) {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return
	}

	ab := hm.get(&s.audio_buffers, sd.buffer)

	if ab == nil {
		return
	}

	wanted_seconds := max(seconds, 0)
	duration := f32(sd.total_samples / ab.channels) / f32(ab.sample_rate)

	if duration > 0 {
		wanted_seconds = min(wanted_seconds, duration)
	}

	sd.seek_requested = true
	sd.seek_seconds = wanted_seconds
}

// Get how far into the streamed file the stream currently is playing from, in seconds. A looping
// stream goes back to 0 each time it starts over.
//
// If you use `set_audio_stream_time` but the audio streaming system hasn't had time to seek to that
// time yet, then that time will still be reported as the "current" time.
get_audio_stream_time :: proc(stream: Audio_Stream) -> f32 {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return 0
	}

	ab := hm.get(&s.audio_buffers, sd.buffer)

	if ab == nil {
		return 0
	}

	// A seek is pending, just return where it is going.
	if sd.seek_requested {
		return sd.seek_seconds
	}

	vo := hm.get(&s.audio_voices, sd.voice)

	if vo == nil {
		return 0
	}

	// How many decoded samples are still sitting unplayed in the circular staging buffer.
	position := sd.cursor.decode_cursor - _audio_stream_buffered_samples(sd, vo, len(ab.samples))

	// A looping stream starts decoding the beginning of the file again before the listener has
	// heard the end of it, since the end is still sitting in the buffer. Count back into the
	// previous time round, so that the last bit of the audio is reported instead of jumping to
	// the start early.
	for position < 0 && sd.total_samples > 0 {
		position += sd.total_samples
	}

	return f32(max(position, 0) / ab.channels) / f32(ab.sample_rate)
}

// Returns how many seconds long the streamed file is.
get_audio_stream_duration :: proc(stream: Audio_Stream) -> f32 {
	sync.mutex_guard(&s.audio_mutex)
	sd := hm.get(&s.audio_streams, stream)

	if sd == nil {
		return 0
	}

	ab := hm.get(&s.audio_buffers, sd.buffer)

	if ab == nil {
		return 0
	}

	return f32(sd.total_samples / ab.channels) / f32(ab.sample_rate)
}

// Create an audio bus: A group of sounds that are mixed together before they reach the master bus.
// Route sounds into it using `set_sound_bus`, or the `bus` parameter of `play_audio_clip` or
// `set_audio_stream_bus`.
//
// A new bus has volume 1, pan 0 and no effect. That makes it a passthrough: Playing a sound on a
// fresh bus sounds exactly like playing it on the master bus, until you change something.
create_audio_bus :: proc() -> Audio_Bus {
	assert(s.ab.mix_chunk_size > 0)

	abo := Audio_Bus_Object {
		volume = 1,
		target_volume = 1,
		chunk = make([][2]Audio_Sample, s.ab.mix_chunk_size, s.allocator),
	}

	sync.mutex_guard(&s.audio_mutex)
	bus, add_err := hm.add(&s.audio_buses, abo)

	if add_err != nil {
		log.errorf("Failed creating audio bus. Error: %v", add_err)
		delete(abo.chunk, s.allocator)

		// The master bus always exists, so anything routed to this handle still plays.
		return AUDIO_BUS_MASTER
	}

	return bus
}

// Destroy an audio bus. Everything playing on this bus will start playing on the master bus.
destroy_audio_bus :: proc(bus: Audio_Bus) {
	sync.mutex_guard(&s.audio_mutex)
	if bus == AUDIO_BUS_MASTER {
		log.error("Cannot destroy audio bus, the master bus cannot be destroyed.")
		return
	}

	abo := hm.get(&s.audio_buses, bus)

	if abo == nil {
		log.error("Cannot destroy audio bus, audio bus does not exist.")
		return
	}

	// Move everything that points at this bus over to the master bus. We do it here, and not by
	// letting the mixer notice that the bus is gone, so that the mixer never has to deal with a bus
	// handle that doesn't resolve.

	for it := hm.dynamic_iterator_make(&s.audio_voices); audio_voice_object, _ in hm.dynamic_iterate(&it) {
		if audio_voice_object.bus == bus {
			audio_voice_object.bus = AUDIO_BUS_MASTER
		}
	}

	for it := hm.dynamic_iterator_make(&s.audio_streams); sd, _ in hm.dynamic_iterate(&it) {
		if sd.bus == bus {
			sd.bus = AUDIO_BUS_MASTER
		}
	}

	for it := hm.dynamic_iterator_make(&s.sounds); so, _ in hm.dynamic_iterate(&it) {
		if so.bus == bus {
			so.bus = AUDIO_BUS_MASTER
		}
	}

	delete(abo.chunk, s.allocator)

	hm.remove(&s.audio_buses, bus)
}

// Set the volume of an audio bus. Range: 0 to 1. Everything mixed into the bus is scaled by this.
//
// This works on `AUDIO_BUS_MASTER` as well, which is how you set the master volume of your game.
set_audio_bus_volume :: proc(bus: Audio_Bus, volume: f32) {
	sync.mutex_guard(&s.audio_mutex)
	bus_object := bus == AUDIO_BUS_MASTER ? &s.master_bus : hm.get(&s.audio_buses, bus)

	if bus_object == nil {
		log.error("Cannot set audio bus volume, audio bus does not exist.")
		return
	}

	bus_object.target_volume = clamp(volume, 0, 1)
}

// Set the pan of an audio bus. Range: -1 to 1, where -1 is full left, 0 is center and 1 is full
// right.
//
// This is a balance control: It turns the opposite side down. The pan of a sound works
// differently: It moves the sound between the left and right speakers while keeping the overall
// loudness the same. A bus is already a finished stereo mix, and a bus at pan 0 has to leave it
// exactly as it is.
set_audio_bus_pan :: proc(bus: Audio_Bus, pan: f32) {
	sync.mutex_guard(&s.audio_mutex)
	bus_object := bus == AUDIO_BUS_MASTER ? &s.master_bus : hm.get(&s.audio_buses, bus)

	if bus_object == nil {
		log.error("Cannot set audio bus pan, audio bus does not exist.")
		return
	}

	bus_object.target_pan = clamp(pan, -1, 1)
}

// Set an effect to run on everything that is mixed into the bus. This is how you apply your own
// audio processing, such as a filter, to a whole group of sounds at once.
//
// `user_data` is handed to the effect when it runs. Put whatever state your effect needs there:
// The effect is called once per mixed chunk, so anything it wants to remember between the chunks
// has to live in `user_data`. Pass `nil` as `effect` to remove the effect.
//
// See `Audio_Effect_Proc` for what the effect is given and what it is allowed to do.
set_audio_bus_effect :: proc(bus: Audio_Bus, effect: Audio_Effect_Proc, user_data: rawptr = nil) {
	sync.mutex_guard(&s.audio_mutex)
	bus_object := bus == AUDIO_BUS_MASTER ? &s.master_bus : hm.get(&s.audio_buses, bus)

	if bus_object == nil {
		log.error("Cannot set audio bus effect, audio bus does not exist.")
		return
	}

	bus_object.effect = effect
	bus_object.effect_user_data = user_data
}

@(deprecated="Use k2.update_audio() instead")
update_audio_mixer :: proc() {
	update_audio()
}

// This procedure runs the audio mixer and does some audio housekeeping. For platforms that have an
// audio thread, the mixer does not run here, it is run from those threads instead.
//
// This procedure is run automatically by `update`. You normally don't have to call it.
//
// Note that you should always call this once a frame, be it through `update` or manually. It is
// responsible for removing voices (the playback state of clips, sounds and streams) that have
// finished playing.
update_audio :: proc() {
	if sync.mutex_guard(&s.audio_mutex) {
		voices_iter := hm.dynamic_iterator_make(&s.audio_voices)
		for vo, vo_handle in hm.dynamic_iterate(&voices_iter) {
			if vo.play_state == .Stopped {
				hm.remove(&s.audio_voices, vo_handle)
			}
		}
	}

	// If the platform has mixer thread then `_mix_audio_into_buffer` will be called from that
	// thread instead.
	if !s.ab.has_mixer_thread {
		assert(
			s.ab.push_samples != nil && s.ab.pushed_samples_remaining != nil,
			"Audio backend that does not mix itself must accept samples through `push_samples` and also implement `pushed_samples_remaining`",
		)

		// Sometimes the mixing will fall behind due to a big stall. It will therefore try to mix up
		// to 8 chunks in one go. This is more of a fail-safe than normal operation.
		MAX_CHUNKS_PER_UPDATE :: 8

		master_bus_chunk := s.master_bus.chunk[:]

		for _ in 0..<MAX_CHUNKS_PER_UPDATE {
			// If the sample rate of the backend is 44100 samples/second and s.ab.mix_chunk_size is
			// 1400 samples, then this procedure will only run roughly 44100/1400 = 31 times per
			// second. This gives a latency of up to (1.5 * (44100/1400)) = 47 milliseconds.
			//
			// Note that s.ab.mix_chunk_size varies from audio backend to audio backend.
			if s.ab.pushed_samples_remaining(s.ab_state) > (3 * s.ab.mix_chunk_size)/2 {
				break
			}

			_mix_audio_into_buffer(master_bus_chunk[:])
			s.ab.push_samples(s.ab_state, master_bus_chunk[:])
		}
	}
}

// This procedure implements a custom software audio mixer. It will write the mixed samples into
// `buffer`. You can see everything regarding how audio is mixed in this procedure.
//
// This procedure gets called in two different ways:
// 1. If the platform has an audio thread, then the audio thread calls this procedure (see the
//    `audio_backend_` files).
// 2. If the platform has no audio thread, then this is called by `update_audio`. An example of such
//    a platform is Web.
//
// This procedure never allocates using `context.allocator` and only uses `context.temp_allocator`
// for non-crucial logging formatting. If called from an audio thread, then that thread must use
// `context = _audio_thread_context()`.
_mix_audio_into_buffer :: proc(buffer: [][2]Audio_Sample) {
	if s.ab.has_mixer_thread {
		assert(context.user_index == _AUDIO_THREAD_CONTEXT_MARKER)
	}

	assert(len(buffer) == s.ab.mix_chunk_size)
	sync.mutex_guard(&s.audio_mutex)

	// `buffer` is where the final mix should go. The final mix is the master bus.
	master_bus_chunk := buffer

	// The chunk may contain old mixed data, so clear it.
	slice.zero(master_bus_chunk)

	// The buses have a chunk each, which the voices routed to that bus are mixed into. Those hold
	// the previous chunk's mix, so they need zeroing too.
	for it := hm.dynamic_iterator_make(&s.audio_buses); bus, _ in hm.dynamic_iterate(&it) {
		slice.zero(bus.chunk[:])
	}

	audio_mix :: proc(
		dest: [][2]Audio_Sample,
		source: []Audio_Sample,
		source_channels: int,
		interpolate: bool,
		dest_source_ratio: f32,
		dest_num_to_write: int,
		source_fractional_offset: f32,
		volume_start: f32,
		volume_end: f32,
		pan_start: [2]f32,
		pan_end: [2]f32,
	) -> int {
		Audio_Mix_Kind :: enum {
			Mono,
			Stereo,
			Mono_Interpolate,
			Stereo_Interpolate,
		}

		kind: Audio_Mix_Kind

		if source_channels == 1 && !interpolate {
			kind = .Mono
		} else if source_channels == 2 && !interpolate {
			kind = .Stereo
		} else if source_channels == 1 && interpolate {
			kind = .Mono_Interpolate
		} else if source_channels == 2 && interpolate {
			kind = .Stereo_Interpolate
		} else {
			log.error("Invalid combination of source channels and interpolate in add procedure")
			return 0
		}

		switch kind {
		case .Mono:
			n := dest_num_to_write

			if n > len(source) {
				n = len(source)
			}

			for samp_idx in 0..<n {
				// Note that this uses `dest_num_to_write` and not `n`: The ramps run across the whole
				// chunk. If we run out of samples early then only part of the ramp is used here,
				// and the caller carries it on from there.
				t := f32(samp_idx) / f32(dest_num_to_write)
				volume := math.lerp(volume_start, volume_end, t)
				pan := linalg.lerp(pan_start, pan_end, t)

				dest[samp_idx].x += pan.x * source[samp_idx] * volume
				dest[samp_idx].y += pan.y * source[samp_idx] * volume
			}

			return n
		case .Stereo:
			source_stereo := slice.reinterpret([][2]Audio_Sample, source)
			n := dest_num_to_write

			if n > len(source_stereo) {
				n = len(source_stereo)
			}

			for samp_idx in 0..<n {
				// Note that this uses `dest_num_to_write` and not `n`: The ramps run across the whole
				// chunk. If we run out of samples early then only part of the ramp is used here,
				// and the caller carries it on from there.
				t := f32(samp_idx) / f32(dest_num_to_write)
				volume := math.lerp(volume_start, volume_end, t)
				pan := linalg.lerp(pan_start, pan_end, t)

				dest[samp_idx] += pan * source_stereo[samp_idx] * volume
			}

			return n

		case .Mono_Interpolate:
			dest_idx: int

			for ; dest_idx < dest_num_to_write; dest_idx += 1 {
				src_pos := source_fractional_offset + f32(dest_idx) * dest_source_ratio
				src_idx := int(src_pos)
				
				if src_idx >= len(source) {
					break
				}

				src_next := min(src_idx + 1, len(source) - 1)
				frac := src_pos - f32(src_idx)

				prev_val := source[src_idx]
				cur_val := source[src_next]

				t := f32(dest_idx) / f32(dest_num_to_write)
				volume := math.lerp(volume_start, volume_end, t)
				pan := linalg.lerp(pan_start, pan_end, t)

				dest[dest_idx].x += pan.x * linalg.lerp(prev_val, cur_val, frac) * volume
				dest[dest_idx].y += pan.y * linalg.lerp(prev_val, cur_val, frac) * volume
			}

			return dest_idx

		case .Stereo_Interpolate:
			source_stereo := slice.reinterpret([][2]Audio_Sample, source)
			dest_idx: int

			for ; dest_idx < dest_num_to_write; dest_idx += 1 {
				src_pos := source_fractional_offset + f32(dest_idx) * dest_source_ratio
				src_idx := int(src_pos)
				
				if src_idx >= len(source_stereo) {
					break
				}

				src_next := min(src_idx + 1, len(source_stereo) - 1)
				frac := src_pos - f32(src_idx)

				prev_val := source_stereo[src_idx]
				cur_val := source_stereo[src_next]

				t := f32(dest_idx) / f32(dest_num_to_write)
				volume := math.lerp(volume_start, volume_end, t)
				pan := linalg.lerp(pan_start, pan_end, t)

				dest[dest_idx] += pan * linalg.lerp(prev_val, cur_val, frac) * volume
			}

			return dest_idx
		}

		return 0
	}

	// Used for the smooth adjustment of volume and pan, both for the playing voices below and for
	// the buses further down.

	move_towards :: proc(current: f32, target: f32, delta: f32) -> f32 {
		if abs(target - current) < delta {
			return target
		}

		dir := math.sign(target - current)
		return current + dir * delta
	}

	mix_chunk_size := s.ab.mix_chunk_size

	RAMP_TIME :: 0.03
	adjust_parameter_delta := f32(mix_chunk_size) / (RAMP_TIME * AUDIO_MIX_SAMPLE_RATE)

	for voices_iter := hm.iterator_make(&s.audio_voices); vo, _ in hm.iterate(&voices_iter) {
		if vo.play_state == .Stopped || vo.play_state == .Paused {
			continue
		}

		data := hm.get(&s.audio_buffers, vo.buffer)

		if data == nil {
			vo.play_state = .Stopped
			continue
		}

		if vo.volume == 0 {
			if vo.play_state == .Pausing {
				vo.play_state = .Paused
				continue
			}

			if vo.play_state == .Stopping {
				vo.play_state = .Stopped
				continue
			}
		}

		volume_target := vo.play_state == .Playing ? vo.target_volume : 0
		seek_pending: bool
		sd: ^Audio_Stream_Data
		stream_buffered: int

		switch src in vo.source {
		case Audio_Clip:

		case Sound:
			so := hm.get(&s.sounds, src)

			if so != nil && so.voice == vo.handle && so.seek_requested {
				if vo.volume == 0 {
					vo.offset = so.seek_offset
					vo.offset_fraction = 0
					so.seek_requested = false
				} else {
					seek_pending = true
					volume_target = 0
				}
			}

		case Audio_Stream:
			sd = hm.get(&s.audio_streams, src)

			if sd == nil {
				vo.play_state = .Stopped
				continue
			}

			if sd.seek_requested {
				volume_target = 0
			}

			stream_buffered = _audio_stream_buffered_samples(sd, vo, len(data.samples))

			// For streams that do not loop, this is how they are stopped. We are waiting until
			// there is nothing left to play on them.
			if stream_buffered == 0 {
				if sd.end_reached && !sd.seek_requested {
					vo.play_state = .Stopped
				}

				continue
			}
		}

		// The slice of samples to write into. `buffer` is used for the master bus.
		dest := master_bus_chunk

		if vo.bus != AUDIO_BUS_MASTER {
			if bus := hm.get(&s.audio_buses, vo.bus); bus != nil {
				dest = bus.chunk[:]
			}
		}

		pitch := max(vo.pitch, 0.01)

		// Before we get to the mixing we smoothly adjust volume and pan. We do this to avoid clicks
		// in the audio. The clicks happen because abrupt changes cause discontinuities in the audio
		// waveform. Understand: Sound does not happen because the waveform has a high value, it
		// happens because there is a sudden change in the waveform. Bigger change, bigger sound.

		volume_start := clamp(vo.volume, 0, 1)
		
		// We can't just use the `volume_end` value for the volume. We are going to mix in
		// `mix_chunk_size` number of samples. We'd still get clicks in the audio if we hopped
		// to the ending volume. Instead, we calculate what the first sample should use and what
		// the last one should use. Then we feed those into the `audio_mix` procedure. It will lerp
		// across the range as it is mixing in the samples.

		volume_end := clamp(
			move_towards(vo.volume, volume_target, adjust_parameter_delta),
			0,
			1,
		)

		vo.volume = volume_end
		
		pan_start := clamp(vo.pan, -1, 1)
		pan_end := clamp(move_towards(vo.pan, vo.target_pan, adjust_parameter_delta), -1, 1)
		vo.pan = pan_end
		
		// Use cos/sine to get a constant-power audio curve.
		pan_stereo_start := [2]f32 {
			math.cos((pan_start + 1) * math.PI / 4),
			math.sin((pan_start + 1) * math.PI / 4),
		}

		pan_stereo_end := [2]f32 {
			math.cos((pan_end + 1) * math.PI / 4),
			math.sin((pan_end + 1) * math.PI / 4),
		}

		interpolate := data.sample_rate != AUDIO_MIX_SAMPLE_RATE || pitch != 1
		source_dest_ratio: f32 = 1
		
		if interpolate {
			source_dest_ratio = (pitch * f32(data.sample_rate)) / f32(AUDIO_MIX_SAMPLE_RATE)
		}

		// Tells us how many samples we can maximally mix in. This will be modified several times
		// below.
		source_end := len(data.samples)

		if sd != nil {
			source_end = min(source_end, vo.offset + stream_buffered)
		}

		offset_before_mix := vo.offset

		num_mixed := audio_mix(
			dest,
			data.samples[vo.offset:source_end],
			data.channels,
			interpolate,
			source_dest_ratio,
			s.ab.mix_chunk_size,
			vo.offset_fraction,
			volume_start,
			volume_end,
			pan_stereo_start,
			pan_stereo_end,
		)
		
		if interpolate {
			num_mixed_f32 := f32(num_mixed) * source_dest_ratio
			fraction_advance := vo.offset_fraction + num_mixed_f32

			// The fraction advance may become larger than 1, in which case the offset needs to eat
			// the integer part.
			vo.offset += int(fraction_advance) * data.channels
			vo.offset = min(vo.offset, len(data.samples))
			vo.offset_fraction = linalg.fract(fraction_advance)
		} else {
			vo.offset += num_mixed * data.channels
			vo.offset_fraction = 0
		}

		vo.offset = min(vo.offset, source_end)
		consumed := vo.offset - offset_before_mix

		// We didn't mix all the samples! This means that we reached the end of the buffer. For
		// audio streams it can mean that we've caught up with the decoded data, in that case
		// `update_audio_stream` will refill it.
		if num_mixed < mix_chunk_size {
			if source_end < len(data.samples) {
				continue
			}

			if vo.loop {
				vo.offset = 0
				vo.offset_fraction = 0

				// The voice looped. Make sure to mix in the remaining samples from the start of the
				// voice!
				mixed_before_loop := num_mixed
				overflow := mix_chunk_size - mixed_before_loop

				// Carry the volume and pan ramps on from where the first part of the chunk got to.
				// Starting them over would jump the volume back up in the middle of the chunk,
				// which is heard as a click.
				split := f32(mixed_before_loop) / f32(mix_chunk_size)
				volume_split := math.lerp(volume_start, volume_end, split)
				pan_stereo_split := linalg.lerp(pan_stereo_start, pan_stereo_end, split)

				source_end = len(data.samples)

				if sd != nil {
					source_end = min(source_end, stream_buffered - consumed)
				}

				num_mixed = audio_mix(
					dest[mixed_before_loop:],
					data.samples[vo.offset:source_end],
					data.channels,
					interpolate,
					source_dest_ratio,
					overflow,
					vo.offset_fraction,
					volume_split,
					volume_end,
					pan_stereo_split,
					pan_stereo_end,
				)
				
				if interpolate {
					num_mixed_f32 := f32(num_mixed) * source_dest_ratio
					fraction_advance := vo.offset_fraction + num_mixed_f32

					// The fraction advance may become larger than 1, in which case the offset needs to eat
					// the integer part.
					vo.offset += int(fraction_advance) * data.channels
					vo.offset = min(vo.offset, len(data.samples))
					vo.offset_fraction = linalg.fract(fraction_advance)
				} else {
					vo.offset += num_mixed * data.channels
					vo.offset_fraction = 0
				}

				vo.offset = min(vo.offset, source_end)
			} else if !seek_pending {
				vo.play_state = .Stopped
			}
		}
	}

	// BUSES
	//
	// The voices routed to a bus have been mixed into that bus's chunk. Now run the effect of each
	// bus on its chunk and mix the chunk into the master bus, which is the `out` slice.

	for it := hm.dynamic_iterator_make(&s.audio_buses); bus, _ in hm.dynamic_iterate(&it) {
		// The effect runs even when the bus is silent. Effects tend to keep state, such as a filter
		// or an echo. Skipping them while silent would leave that state behind, and it would jump
		// once the bus is turned back up.
		if bus.effect != nil {
			bus.effect(bus.chunk[:], bus.effect_user_data)
		}

		volume_start := bus.volume
		volume_end := move_towards(volume_start, bus.target_volume, adjust_parameter_delta)
		bus.volume = volume_end

		pan_start := bus.pan
		pan_end := move_towards(pan_start, bus.target_pan, adjust_parameter_delta)
		bus.pan = pan_end

		if volume_start == 0 && volume_end == 0 {
			continue
		}

		// The pan of a bus is a balance: It turns the opposite side down. The playing voices use a
		// constant-power curve instead, but that curve scales both channels by 0.707 in the middle.
		// A bus that has not been touched has to leave the mix exactly as it is.
		gain_start := [2]f32 {
			volume_start * min(1, 1 - pan_start),
			volume_start * min(1, 1 + pan_start),
		}

		gain_end := [2]f32 {
			volume_end * min(1, 1 - pan_end),
			volume_end * min(1, 1 + pan_end),
		}

		for samp_idx in 0..<mix_chunk_size {
			t := f32(samp_idx) / f32(mix_chunk_size)
			master_bus_chunk[samp_idx] += bus.chunk[samp_idx] * linalg.lerp(gain_start, gain_end, t)
		}
	}

	// MASTER BUS
	//
	// Everything is in `master_bus_chunk` now. Apply any effects, volume and panning to the master.

	master := &s.master_bus

	if master.effect != nil {
		master.effect(buffer, master.effect_user_data)
	}

	volume_start := master.volume
	volume_end := move_towards(volume_start, master.target_volume, adjust_parameter_delta)
	master.volume = volume_end

	pan_start := master.pan
	pan_end := move_towards(pan_start, master.target_pan, adjust_parameter_delta)
	master.pan = pan_end

	// A game that never touches the master bus shouldn't pay for it.
	if volume_start != 1 || volume_end != 1 || pan_start != 0 || pan_end != 0 {
		gain_start := [2]f32 {
			volume_start * min(1, 1 - pan_start),
			volume_start * min(1, 1 + pan_start),
		}

		gain_end := [2]f32 {
			volume_end * min(1, 1 - pan_end),
			volume_end * min(1, 1 + pan_end),
		}

		for samp_idx in 0..<mix_chunk_size {
			t := f32(samp_idx) / f32(mix_chunk_size)
			buffer[samp_idx] *= linalg.lerp(gain_start, gain_end, t)
		}
	}
}

_AUDIO_THREAD_CONTEXT_MARKER :: 421337

// Any audio thread must use this context. Audio threads are not allowed to allocate memory. They
// can use temp allocator, but only for non-crucial error message formatting. The temp allocator
// uses a 4096 byte arena.
//
// The audio thread context should be assigned at the start of the audio thread proc. That proc
// should `free_all(context.temp_allocator)` at the end of each "audio frame".
//
// Do not use `thread.init_context` to set this. That field has strange side-effects. Instead, just
// do `context = _audio_thread_context()` as first line in the thread proc.
@(private="package")
_audio_thread_context :: proc() -> runtime.Context {
	return {
		allocator = mem.panic_allocator(),
		temp_allocator = mem.arena_allocator(&s.audio_thread_temp_allocator_arena),
		logger = s.audio_thread_logger,
		user_index = _AUDIO_THREAD_CONTEXT_MARKER,
	}
}

@(private="package")
_suspend_audio :: proc() {
	if s.ab.suspend == nil {
		return
	}

	s.ab.suspend(s.ab_state)
}

@(private="package")
_resume_audio :: proc() {
	if s.ab.resume == nil {
		return
	}

	s.ab.resume(s.ab_state)
}

//-----------------//
// RENDER TEXTURES //
//-----------------//

// Create a texture that you can render into. Meaning that you can draw into it instead of drawing
// onto the screen. Use `set_render_texture` to enable this Render Texture for drawing.
//
// `mip_levels` must be in the range between `1` and `get_max_mip_levels(width, height)`. Each mip
// level is a smaller and smaller version of the texture. It helps with avoiding artifacts when
// drawing the texture scaled down. `mip_levels := 1` means that no extra levels except the "full
// size texture" are created. Note that the mip levels are not filled automatically, you need to
// call `generate_mipmap` to do that.
//
// The second return value is `true` if the render texture was created correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Render_Texture`
// will still be possible to use, but setting it does nothing, so drawing stays where it was.
create_render_texture :: proc(
	width: int,
	height: int,
	mip_levels := 1,
) -> (Render_Texture, bool) #optional_ok {
	max_mip_levels := get_max_mip_levels(width, height)

	if mip_levels < 1 || mip_levels > max_mip_levels {
		log.errorf(
			"Invalid mip level count %v for a %v x %v render texture, it must be between 1 and %v",
			mip_levels,
			width,
			height,
			max_mip_levels,
		)

		return {}, false
	}

	if mip_levels > MAX_MIP_LEVELS {
		log.errorf("Too many mip levels: %v, the maximum is %v", mip_levels, MAX_MIP_LEVELS)
		return {}, false
	}

	rb_texture, render_target, render_texture_ok := s.rb.create_render_texture(
		s.rb_state,
		width,
		height,
		mip_levels,
	)

	if !render_texture_ok {
		log.errorf("Failed creating render texture with dimensions %v x %v", width, height)
		return {}, false
	}

	texture, add_err := hm.add(&s.textures, {
		rb_texture = rb_texture,
		width = width,
		height = height,
		format = .RGBA_32_Float,
		mip_levels = mip_levels,
		flip_y = s.rb.flip_render_textures,
	})

	if add_err != nil {
		log.errorf("Failed creating render texture. Error: %v", add_err)
		s.rb.destroy_texture(s.rb_state, rb_texture)
		s.rb.destroy_render_target(s.rb_state, render_target)
		return {}, false
	}

	return {
		texture = texture,
		render_target = render_target,
	}, true
}

// Destroy a Render_Texture previously created using `create_render_texture`.
destroy_render_texture :: proc(render_texture: Render_Texture) {
	if s.current_draw_call.render_target == render_texture.render_target {
		draw_current_batch()
	} else {
		for dc in s.batch_draw_calls {
			if dc.render_target == render_texture.render_target {
				draw_current_batch()
			}
		}
	}

	destroy_texture(render_texture.texture)
	s.rb.destroy_render_target(s.rb_state, render_texture.render_target)
}

// Make all rendering go into a texture instead of onto the screen. Create the render texture using
// `create_render_texture`. Pass `nil` to resume drawing onto the screen.
set_render_texture :: proc(render_texture: Maybe(Render_Texture)) {
	if rt, rt_ok := render_texture.?; rt_ok {
		if rt.texture == TEXTURE_NONE {
			log.errorf("Invalid texture: %v", rt.texture)
			return
		}

		if rt.render_target == RENDER_TARGET_NONE {
			log.errorf("Invalid render target: %v", rt)
			return
		}

		if s.current_render_target == rt.render_target {
			return
		}

		tex := _get_texture_or_error(
			rt.texture,
			"Trying to set render texture that has an invalid texture with handle %v",
			rt.texture,
		)

		if tex == nil {
			return
		}

		s.current_render_target = rt.render_target
		s.current_render_target_width = tex.width
		s.current_render_target_height = tex.height
	} else {
		if s.current_render_target == RENDER_TARGET_NONE {
			return
		}

		s.current_render_target = RENDER_TARGET_NONE
		s.current_render_target_width = 0
		s.current_render_target_height = 0
	}

	s.draw_call_changes += { .Render_Target, .Scissor }
	_update_projection_matrix()
}

//-------------//
// MATHEMATICS //
//-------------//

// Returns true if rectangles `a` and `b` are overlapping.
rect_overlapping :: proc(a: Rect, b: Rect) -> bool {
	return \
		a.x < b.x + b.w &&
		a.x + a.w > b.x &&
		a.y < b.y + b.h &&
		a.y + a.h > b.y
}

// Returns the overlap of rectangle `a` and `b`. The second return value is `false` if no overlap
// was found, `true` otherwise.
rect_overlap :: proc(a: Rect, b: Rect) -> (Rect, bool) {
	overlap_x := max(0, min(a.x + a.w, b.x + b.w) - max(a.x, b.x))
	overlap_y := max(0, min(a.y + a.h, b.y + b.h) - max(a.y, b.y))

	if overlap_x == 0 || overlap_y == 0 {
		return {}, false
	}

	return {
		x = max(a.x, b.x),
		y = max(a.y, b.y),
		w = overlap_x,
		h = overlap_y,
	}, true
}

// Return true if `point` is inside `rect`.
point_in_rect :: proc(point: Vec2, rect: Rect) -> bool {
	return \
		point.x >= rect.x &&
		point.x < rect.x + rect.w &&
		point.y >= rect.y &&
		point.y < rect.y + rect.h
}

// Returns the mid-point of a rectangle.
//
// Useful when for passing as `origin` to drawing procedures, especially when you want the
// drawn thing to rotate around its center.
rect_middle :: proc(r: Rect) -> Vec2 {
	return { r.x + r.w/2, r.y + r.h/2 }
}

rect_center :: rect_middle
rect_centre :: rect_middle

// Combine a position and a size into a rectangle.
rect_from_pos_size :: proc(pos: Vec2, size: Vec2) -> Rect {
	return {
		x = pos.x,
		y = pos.y,
		w = size.x,
		h = size.y,
	}
}

// Get the top left corner of a rectangle.
rect_top_left :: proc(r: Rect) -> Vec2 {
	return {r.x, r.y}
}

// Get the top middle point of a rectangle. That is, the mid-point between the top left and top
// right corners.
rect_top_middle :: proc(r: Rect) -> Vec2 {
	return {r.x + r.w / 2, r.y}
}

// Get the top right corner of a rectangle.
rect_top_right :: proc(r: Rect) -> Vec2 {
	return {r.x + r.w, r.y}
}

// Get the bottom left corner of a rectangle.
rect_bottom_left :: proc(r: Rect) -> Vec2 {
	return {r.x, r.y + r.h}
}

// Get the bottom middle point of a rectangle. That is, the mid-point between the bottom left and
// bottom right corners.
rect_bottom_middle :: proc(r: Rect) -> Vec2 {
	return {r.x + r.w / 2, r.y + r.h}
}

// Get the bottom right corner of a rectangle.
rect_bottom_right :: proc(r: Rect) -> Vec2 {
	return {r.x + r.w, r.y + r.h}
}

// Get the left middle point of a rectangle. That is, the mid-point between the top left and bottom
// left corners.
rect_left_middle :: proc(r: Rect) -> Vec2 {
	return {r.x, r.y + r.h / 2}
}

// Get the right middle point of a rectangle. That is, the mid-point between the top right and
// bottom right corners.
rect_right_middle :: proc(r: Rect) -> Vec2 {
	return {r.x + r.w, r.y + r.h / 2}
}

// Make a rectangle smaller by `x` pixels in the horizontal direction and `y` pixels in the vertical
rect_shrink :: proc(r: Rect, x: f32, y: f32) -> Rect {
	return {
		r.x + x,
		r.y + y,
		r.w - x * 2,
		r.h - y * 2,
	}
}

// Make a rectangle bigger by `x` pixels in the horizontal direction and `y` pixels in the vertical.
rect_expand :: proc(r: Rect, x: f32, y: f32) -> Rect {
	return {
		r.x - x,
		r.y - y,
		r.w + x * 2,
		r.h + y * 2,
	}
}

// Cut off `h` pixels from the top of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added above the cut part.
rect_cut_top :: proc(r: ^Rect, h: f32, m: f32) -> Rect {
	res := r^
	res.y += m
	res.h = h
	r.y += h + m
	r.h -= h + m
	return res
}

// Cut off `h` pixels from the bottom of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added below the cut part.
rect_cut_bottom :: proc(r: ^Rect, h: f32, m: f32) -> Rect {
	res := r^
	res.h = h
	res.y = r.y + r.h - h - m
	r.h -= h + m
	return res
}

// Cut off `w` pixels from the left of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added to the left of the cut part.
rect_cut_left :: proc(r: ^Rect, w: f32, m: f32) -> Rect {
	res := r^
	res.x += m
	res.w = w
	r.x += w + m
	r.w -= w + m
	return res
}

// Cut off `w` pixels from the right of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added to the right of the cut part.
rect_cut_right :: proc(r: ^Rect, w: f32, m: f32) -> Rect {
	res := r^
	res.w = w
	res.x = r.x + r.w - w - m
	r.w -= w + m
	return res
}

// Split `r` in half horizontally. Split at position `x`, offset by margin `m`. Returns the left and
// right result of the split.
rect_split_left :: proc(
	r: Rect,
	x: f32,
	m: f32,
) -> (
	left: Rect,
	right: Rect,
) {
	left = r
	right = r
	left.w = x
	right.x += x + m
	right.w -= x + m
	return left, right
}

// Split `r` in half vertically. Split at position `y`, offset by margin `m`. Returns the top and
// bottom result of the split.
rect_split_top :: proc(
	r: Rect,
	y: f32,
	m: f32,
) -> (
	top: Rect,
	bottom: Rect,
) {
	top = r
	bottom = r
	top.h = y
	bottom.y += y + m
	bottom.h -= y + m
	return top, bottom
}

// Split `r` in half horizontally. Split at position `x`, offset by margin `m`. Returns the left and
// right result of the split.
rect_split_right :: proc(
	r: Rect,
	x: f32,
	m: f32,
) -> (
	left: Rect,
	right: Rect,
) {
	left = r
	right = r
	right.w = x
	right.x = (r.x + r.w) - x
	left.w -= x + m
	return left, right
}

// Split `r` in half vertically. Split at position `y`, offset by margin `m`. Returns the top and
// bottom result of the split.
rect_split_bottom :: proc(
	r: Rect,
	y: f32,
	m: f32,
) -> (
	top: Rect,
	bottom: Rect,
) {
	top = r
	bottom = r
	bottom.h = y
	bottom.y = (r.y + r.h) - y
	top.h -= y + m
	return top, bottom
}


// Rotate 2D vector `v` by `angle_radians` radians around the origin (0, 0).
//
// If you need to rotate around a point that is not the origin, then you can first subtract the
// point from `v`, then rotate and then add the point back to the result.
rotate :: proc(v: Vec2, angle_radians: f32) -> Vec2 {
	cos := math.cos(angle_radians)
	sin := math.sin(angle_radians)

	return {
		v.x * cos - v.y * sin,
		v.x * sin + v.y * cos,
	}
}

//-------//
// FONTS //
//-------//

// Like `load_static_font_from_bytes` but reads a file from disk using a specified name.
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_static_font_from_file :: proc(
	filename: string,
	font_size: f32,
	codepoints: []rune = {},
	options: Font_Options = {},
) -> (Font, bool) #optional_ok {
	data, data_ok := read_entire_file(filename, s.frame_allocator)

	if !data_ok {
		log.errorf("Failed loading font %s", filename)
		return FONT_DEFAULT, false
	}

	return load_static_font_from_bytes(data, font_size, codepoints, options)
}

// Load the TTF font contained in `data` and bake it into a texture. The characters in the texture
// will be of of the specified `font_size`. If you do not specify a list of `codepoints`, then this
// procedure defaults to using all codepoints between 32 to 127 (ASCII).
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_static_font_from_bytes :: proc(
	data: []byte,
	font_size: f32,
	codepoints: []rune = {},
	options: Font_Options = {},
) -> (_font: Font, _ok: bool) #optional_ok {
	codepoints := codepoints
	ot_font, ot_font_err := ot.load_font(data, options.font_index)

	switch ot_font_err {
	case .None:
	case .Font_Index_Out_Of_Range:
		log.errorf(
			"Cannot load font index %v, the font data contains %v fonts",
			options.font_index,
			ot.get_number_of_fonts(data),
		)
		return
	case .Invalid_Font_Data:
		log.error("Failed loading TTF/TTC font")
		return
	}

	scale_factor := ot.pixel_scale_from_font_size(ot_font, font_size)

	default_codepoints: [95]rune

	if len(codepoints) == 0 {
		for &d, idx in default_codepoints {
			d = rune(idx + 32)
		}

		codepoints = default_codepoints[:]
	}

	glyph_ranges := make([dynamic]Font_Baked_Glyph_Range, s.frame_allocator)
	glyphs := make([dynamic]Font_Baked_Glyph, s.frame_allocator)

	for c in codepoints {
		idx := ot.find_glyph_index(ot_font, c)

		if idx != ot.GLYPH_NONE {
			append(&glyphs, Font_Baked_Glyph {
				value = c,
				index = idx,
				advance = f32(ot.get_glyph_advance(ot_font, idx)) * scale_factor,
			})
		}
	}

	slice.sort_by(
		glyphs[:],
		proc(i, j: Font_Baked_Glyph) -> bool {
			return i.value < j.value
		},
	)

	num_unique_glyphs := 0

	for g, g_idx in glyphs {
		if g_idx == 0 || g.value != glyphs[num_unique_glyphs - 1].value {
			glyphs[num_unique_glyphs] = g
			num_unique_glyphs += 1
		}
	}

	resize(&glyphs, num_unique_glyphs)
	cur_glyph_range: Font_Baked_Glyph_Range

	for g, g_idx in glyphs {
		if g_idx == 0 {
			cur_glyph_range = {
				start = g.value,
				start_idx = g_idx,
			}
		} else if g.value != cur_glyph_range.end {
			append(&glyph_ranges, cur_glyph_range)
			cur_glyph_range = {
				start = g.value,
				start_idx = g_idx,
			}
		}

		cur_glyph_range.end = g.value + 1
	}

	append(&glyph_ranges, cur_glyph_range)

	Glyph_Bitmap :: struct {
		glyph_idx: int,
		rect: ot.Bitmap_Rect,
	}

	// w & h are packed with 1 pixel padding around the glyph. I.e. 2 pixels extra in each direction
	GLYPH_PADDING :: 1

	glyph_bitmaps := make([dynamic]Glyph_Bitmap, 0, len(glyphs), s.frame_allocator)
	pack_total_area := 0
	pack_max_side := 0
	baseline := math.round(f32(ot_font.ascent) * scale_factor)

	for &g, g_idx in glyphs {
		rect := ot.get_glyph_bitmap_rect(ot_font, g.index, scale_factor)

		g.offset = {
			f32(rect.x - GLYPH_PADDING),
			f32(rect.y - GLYPH_PADDING) + baseline,
		}

		if rect.width <= 0 || rect.height <= 0 {
			continue
		}

		append(&glyph_bitmaps, Glyph_Bitmap {
			glyph_idx = g_idx,
			rect = rect,
		})

		padded_w := rect.width + GLYPH_PADDING * 2
		padded_h := rect.height + GLYPH_PADDING * 2
		pack_total_area += padded_w * padded_h
		pack_max_side = max(pack_max_side, padded_w, padded_h)
	}

	// The packing below is based on the skyline bottom-left packer of stb_rect_pack v1.01 by Sean
	// Barrett: https://github.com/nothings/stb/blob/master/stb_rect_pack.h
	// stb_rect_pack is public domain (Unlicense) or MIT licensed, at your choice.

	Skyline_Segment :: struct {
		x: int,
		y: int,
	}

	slice.sort_by(
		glyph_bitmaps[:],
		proc(i, j: Glyph_Bitmap) -> bool {
			if i.rect.height != j.rect.height {
				return i.rect.height > j.rect.height
			}

			return i.rect.width > j.rect.width
		},
	)

	MAX_ATLAS_SIZE :: 4096
	atlas_size := 128

	for atlas_size * atlas_size < pack_total_area || atlas_size < pack_max_side {
		atlas_size *= 2
	}

	segments := make([]Skyline_Segment, len(glyph_bitmaps) + 1, s.frame_allocator)
	atlas_packed := false
	atlas_height := 0

	for atlas_size <= MAX_ATLAS_SIZE {
		segments[0] = {}
		num_segments := 1
		atlas_packed = true
		atlas_height = 1

		for gb in glyph_bitmaps {
			w := gb.rect.width + GLYPH_PADDING * 2
			h := gb.rect.height + GLYPH_PADDING * 2
			best_segment := -1
			best_y := max(int)

			for i in 0..<num_segments {
				x1 := segments[i].x + w

				if x1 > atlas_size {
					break
				}

				y := segments[i].y

				for j in i + 1..<num_segments {
					if segments[j].x >= x1 || y >= best_y {
						break
					}

					y = max(y, segments[j].y)
				}

				if y < best_y {
					best_y = y
					best_segment = i
				}
			}

			if best_segment == -1 || best_y + h > atlas_size {
				atlas_packed = false
				break
			}

			x0 := segments[best_segment].x
			x1 := x0 + w
			end := best_segment + 1

			for end < num_segments && segments[end].x < x1 {
				end += 1
			}

			last_covered_y := segments[end - 1].y
			last_covered_right := atlas_size

			if end < num_segments {
				last_covered_right = segments[end].x
			}

			num_new := 1

			if last_covered_right > x1 {
				num_new = 2
			}

			copy(segments[best_segment + num_new:], segments[end:num_segments])
			num_segments += num_new - (end - best_segment)

			segments[best_segment] = {
				x = x0,
				y = best_y + h,
			}

			if num_new == 2 {
				segments[best_segment + 1] = {
					x = x1,
					y = last_covered_y,
				}
			}

			glyphs[gb.glyph_idx].rect = {
				f32(x0),
				f32(best_y),
				f32(w),
				f32(h),
			}

			atlas_height = max(atlas_height, best_y + h)
		}

		if atlas_packed {
			break
		}

		atlas_size *= 2
	}

	if !atlas_packed {
		log.error("Failed packing font atlas")
		return
	}

	atlas := make([]Color, atlas_size*atlas_height, s.frame_allocator)
	atlas_bytes := slice.reinterpret([]u8, atlas)
	bitmap_format: ot.Rasterizer_Pixel_Format = .RGBA_White

	if options.premultiply_alpha {
		bitmap_format = .RGBA_Premultiplied
	} else {
		slice.fill(atlas, Color { 255, 255, 255, 0 })
	}

	rasterizer := ot.make_rasterizer(s.frame_allocator)

	for gb in glyph_bitmaps {
		atlas_x := int(glyphs[gb.glyph_idx].rect.x) + GLYPH_PADDING
		atlas_y := int(glyphs[gb.glyph_idx].rect.y) + GLYPH_PADDING

		ot.rasterize_glyph(
			&rasterizer,
			ot_font,
			glyphs[gb.glyph_idx].index,
			scale_factor,
			gb.rect,
			atlas_bytes[(atlas_y * atlas_size + atlas_x) * size_of(Color):],
			atlas_size * size_of(Color),
			bitmap_format,
		)
	}

	img := Image {
		pixels = atlas,
		width = atlas_size,
		height = atlas_height,
	}

	tex := load_texture_from_image(img)
	set_texture_filter(tex, options.filter)

	font := Font_Data {
		type = .Static,
		options = options,
		static_atlas = tex,
		static_glyphs = slice.clone(glyphs[:], s.allocator),
		static_glyph_ranges = slice.clone(glyph_ranges[:], s.allocator),
		static_font_size = font_size,
		static_line_spacing = f32(
			ot_font.ascent - ot_font.descent + ot_font.line_gap,
		) * scale_factor,
	}

	font_handle := Font(len(s.fonts))
	append(&s.fonts, font)
	return font_handle, true
}

// Like `load_dynamic_font_from_bytes`, but reads a file from disk using a filename.
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_dynamic_font_from_file :: proc(
	filename: string,
	options: Font_Options = {},
) -> (Font, bool) #optional_ok {
	data, data_ok := read_entire_file(filename, s.frame_allocator)

	if !data_ok {
		log.errorf("Failed loading font %s", filename)
		return FONT_DEFAULT, false
	}

	return load_dynamic_font_from_bytes(data, options)
}

// Load a TTF font stored in `data` as a dynamic font. This means that an atlas will be dynamically
// built as you draw characters using this font.
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_dynamic_font_from_bytes :: proc(
	data: []u8,
	options: Font_Options = {},
) -> (Font, bool) #optional_ok {
	h := Font(len(s.fonts))
	dynamic_font: fc.Font
	init_err := fc.init_font(
		&dynamic_font,
		data,
		options.font_index,
		u32(h),
		options.premultiply_alpha,
		s.allocator,
	)

	switch init_err {
	case .None:
	case .Font_Index_Out_Of_Range:
		log.errorf(
			"Cannot load font index %v, the font data contains %v fonts",
			options.font_index,
			ot.get_number_of_fonts(data),
		)
		return FONT_DEFAULT, false
	case .Invalid_Font_Data:
		log.error("Failed loading TTF/TTC font")
		return FONT_DEFAULT, false
	}

	append(&s.fonts, Font_Data {
		type = .Dynamic,
		options = options,
		dynamic_font = dynamic_font,
	})

	return h, true
}

@(deprecated="Use load_dynamic_font_from_file or load_static_font_from_file.")
load_font_from_file :: proc(
	filename: string,
	options: Font_Options = {},
) -> (Font, bool) #optional_ok {
	return load_dynamic_font_from_file(filename, options)
}

@(deprecated="Use load_dynamic_font_from_bytes or load_static_font_from_bytes")
load_font_from_bytes :: proc(data: []u8, options: Font_Options = {}) -> (Font, bool) #optional_ok {
	return load_dynamic_font_from_bytes(data, options)
}

// Destroy a font previously loaded using `load_font_from_file` or `load_font_from_bytes`.
destroy_font :: proc(font: Font) {
	// FONT_DEFAULT == 0... We don't want people to destroy that one. So we do the check including
	// `0`. The default font is destroyed using `_destroy_font` directly, which is unguarded.
	if font <= 0 || int(font) >= len(s.fonts) {
		return
	}

	_destroy_font(font)
}

_destroy_font :: proc(font: Font) {
	f := &s.fonts[font]

	switch f.type {
	case .Static:
		destroy_texture(f.static_atlas)
		f.static_atlas = {}
		delete(f.static_glyphs, s.allocator)
		delete(f.static_glyph_ranges, s.allocator)
	case .Dynamic:
		fc.remove_font_glyphs(&s.font_cache, f.dynamic_font.id)
		fc.destroy_font(&f.dynamic_font)
	}
}

@(deprecated="Use FONT_DEFAULT constant instead")
get_default_font :: proc() -> Font {
	return FONT_DEFAULT
}

//---------//
// CURSORS //
//---------//

// Sets the cursor, either to one the operating system provides or to one made with
// `create_custom_cursor`. `set_cursor(.Default)` goes back to the normal OS cursor.
set_cursor :: proc(cursor: Cursor) {
	pf.set_cursor(s.pf_state, cursor)
}

// Create a cursor from an image. `hotspot` is the position within the image that points at things,
// in physical pixels.
//
// The cursor does not need `image` after it is created. You may destroy it.
//
// The second return value is `true` if the cursor was created correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Custom_Cursor` will still
// be possible to use, but setting it leaves the cursor as it is.
create_custom_cursor :: proc(image: Image, hotspot: [2]int) -> (Custom_Cursor, bool) #optional_ok {
	if image.width == 0 || image.height == 0 {
		log.error("Invalid cursor image: height or width is zero")
		return CUSTOM_CURSOR_NONE, false
	}

	if len(image.pixels) != image.width*image.height {
		log.error("Invalid cursor image: the pixels array is not of size image.width*image.height")
		return CUSTOM_CURSOR_NONE, false
	}

	cursor, cursor_ok := pf.create_custom_cursor(s.pf_state, image, hotspot)

	if !cursor_ok {
		return CUSTOM_CURSOR_NONE, false
	}

	return cursor, true
}

// Destroy a cursor previously created using `create_custom_cursor`. If it is the cursor currently
// on screen then Karl2D will restore the default OS cursor.
destroy_custom_cursor :: proc(custom_cursor: Custom_Cursor) {
	pf.destroy_custom_cursor(s.pf_state, custom_cursor)
}

// Hide or show the mouse cursor. The cursor may get shown again if the window loses focus.
// Therefore, it's often best to use `is_cursor_hidden` to check the current status and use this
// procedure to hide the cursor as needed.
//
// This call does not lock the mouse within the window, do that using a separate call to
// `set_mouse_locked`.
set_cursor_hidden :: proc(hidden: bool) {
	pf.set_cursor_hidden(s.pf_state, hidden)
}

// Returns true if the cursor is hidden. The cursor may get re-shown by the OS, for example when the
// window loses focus. Therefore, this procedure may return false even though you've hidden the
// cursor previously. It should always reflect the true hide-state of the cursor.
is_cursor_hidden :: proc() -> bool {
	return pf.is_cursor_hidden(s.pf_state)
}

//---------//
// SHADERS //
//---------//

// Compile a shader so that you can later load it using `load_shader`. See `karl2d/default_shaders`
// for examples of how the vertex and fragment files can look. If you pass empty string then the
// default file is used. I.e. if `vertex_filename` is `""` then
// `default_shaders/default_shader_vertex.glsl` is used.
//
// The returned `Compiled_Shader` will contain data allocated using `allocator`.
//
// If the compilation fails, then the third return value is `false`. The returned slice
// `[]Shader_Compile_Error` may contain additional information about the failure. The error slice
// and the strings it contains is only valid during the current frame.
compile_shader_from_files :: proc(
	vertex_filename: string,
	fragment_filename: string,
	allocator := context.allocator,
	debug_info := ODIN_DEBUG,
) -> (Compiled_Shader, []Shader_Compile_Error, bool) {
	load_include :: proc(
		filename: string,
		included_from: string,
		root_filename: string,
		stage: Shader_Stage,
		allocator: runtime.Allocator,
	) -> ([]u8, bool) {
		return read_entire_file(filename, allocator)
	}

	vertex_source: []u8
	vertex_name: string

	if vertex_filename != "" {
		vertex_ok: bool
		vertex_source, vertex_ok = read_entire_file(vertex_filename, frame_allocator)

		if !vertex_ok {
			log.error("Failed compiling shader")
			errors := make([]Shader_Compile_Error, 1, frame_allocator)
			errors[0].message = fmt.aprintf(
				"Failed reading vertex shader file %v",
				vertex_filename,
				allocator = frame_allocator,
			)

			return nil, errors, false
		}

		vertex_name = vertex_filename
	} else {
		vertex_source = DEFAULT_VERTEX_SHADER
		vertex_name = DEFAULT_VERTEX_SHADER_FILENAME
	}

	fragment_source: []u8
	fragment_name: string

	if fragment_filename != "" {
		fragment_ok: bool
		fragment_source, fragment_ok = read_entire_file(fragment_filename, frame_allocator)

		if !fragment_ok {
			log.error("Failed compiling shader")
			errors := make([]Shader_Compile_Error, 1, frame_allocator)
			errors[0].message = fmt.aprintf(
				"Failed reading fragment shader file %v",
				fragment_filename,
				allocator = frame_allocator,
			)

			return nil, errors, false
		}

		fragment_name = fragment_filename
	} else {
		fragment_source = DEFAULT_FRAGMENT_SHADER
		fragment_name = DEFAULT_FRAGMENT_SHADER_FILENAME
	}

	compiled, errors, ok := sc.compile(
		vertex_source,
		vertex_name,
		fragment_source,
		fragment_name,
		load_include,
		{ s.rb.shader_format },
		{ debug_info = debug_info },
		allocator,
		frame_allocator,
		frame_allocator,
	)

	if !ok {
		log.error("Failed compiling shader")
	}

	return compiled, errors, ok
}

// When an #include is hit, this is run. It should return the contents of the included file. Return
// false in the second return value if the included file's data could not be located.
//
// `filename` is the file it wants to load. It's the resolved filename, which means: If you are
// compiling `a/b.glsl` and that shader includes `c/d.glsl` which in turn includes `e.glsl` then
// `filename == "a/c/e.glsl"`, `included_from == "a/c/d.glsl"` and `root_filename == "a/b.glsl"`
//
// `stage` can also be used to identify the shader, if you just need to know if the vertex or
// fragment stage.
//
// Use `allocator` to allocate the returned data.
Compile_Shader_From_Bytes_Load_Include :: #type proc(
	filename: string,
	included_from: string,
	root_filename: string,
	stage: Shader_Stage,
	allocator: runtime.Allocator,
) -> (data: []u8, ok: bool)

// Like `compile_shader_from_files` but takes byte arrays of already loaded shader source. To use
// one of Karl2Ds default shader source files, pass `k2.DEFAULT_VERTEX_SHADER` or
// `k2.DEFAULT_FRAGMENT_SHADER`.
// 
// `vertex_filename`/`fragment_filename` will be used for compilation errors.
// 
// About `load_include`: The GLSL files can use `#include "filename.glsl"` to load more files. When
// using `compile_shader_from_files` such includes are resolved automatically. When using this
// procedure you have to locate the data for each included file yourself. If you are compiling
// shaders that contain `#include` directives, then pass a procedure to `load_include`. It will be
// called when the compiler hits the include. It will be your job to return the data for the
// included file. The filenames passed into `vertex_filename`/`fragment_filename` will be sent into
// `load_include` as `root_filename`.
//
// If the compilation fails, then the third return value is `false`. The returned slice
// `[]Shader_Compile_Error` may contain additional information about the failure. The error slice
// and the strings it contains is only valid during the current frame.
compile_shader_from_bytes :: proc(
	vertex_source: []u8,
	fragment_source: []u8,
	allocator := context.allocator,
	debug_info := ODIN_DEBUG,
	vertex_filename := "vertex",
	fragment_filename := "fragment",
	load_include: Compile_Shader_From_Bytes_Load_Include = nil,
) -> (Compiled_Shader, []Shader_Compile_Error, bool) {
	compiled, errors, ok := sc.compile(
		vertex_source,
		vertex_filename,
		fragment_source,
		fragment_filename,
		load_include,
		{ s.rb.shader_format },
		{ debug_info = debug_info },
		allocator,
		frame_allocator,
		frame_allocator,
	)

	if !ok {
		log.error("Failed compiling shader")
	}

	return compiled, errors, ok
}

// For getting a string containing all shader compile errors.
format_shader_compile_errors :: proc(
	errors: []Shader_Compile_Error,
	heading: string,
	allocator := context.temp_allocator,
) -> string {
	b := strings.builder_make(allocator)

	if heading != "" {
		strings.write_string(&b, heading)
		strings.write_byte(&b, '\n')
	}

	for e, i in errors {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}

		if e.file != "" {
			strings.write_string(&b, e.file)
			strings.write_byte(&b, '(')
			strings.write_int(&b, e.line)
			strings.write_string(&b, "): ")
		}

		strings.write_string(&b, e.message)
	}

	return strings.to_string(b)
}

// Load a shader from a shader compiled using `compile_shader_from_files` or
// `compile_shader_from_bytes`. You can also directly use the `karl2d/shader_compiler` package to
// compile shaders. That package can be run as a separate program in order to compile shaders ahead
// of running the game, i.e:
// `odin run karl2d/shader_compiler -- vertex.glsl fragment.glsl -out:my_shader.k2shader`. You can
// later load it and pass it to this procedure. If you load it from disk you'll get a `[]u8` type,
// just cast it to `k2.Compiler_Shader` type before passing it to this procedure.
//
// All shaders are written in GLSL. See `default_shaders` folder for an example of the format. The
// format is close to GLSL version 330, with some features removed (the ones not used by Karl2D).
//
// `input_formats` can in many cases be left default initialized. It is used to specify the format
// of the vertex shader inputs. By formats this means the format that you pass on the CPU side.
//
// The third return value is `true` if the shader was loaded correctly. In that case you'll find an
// error message in the `Load_Shader_Error` return value. The `Load_Shader_Error` is a string that
// is only valid during the current frame.
load_shader :: proc(
	compiled_shader: Compiled_Shader,
	input_formats: []Shader_Input_Format = {},
) -> (Shader, Load_Shader_Error, bool) {
	if len(compiled_shader) == 0 {
		log.error("Failed loading shader")
		return {}, "The compiled shader is empty.", false
	}

	si, si_ok := sc.shader_info_of(compiled_shader)

	if !si_ok {
		log.error("Failed loading shader")
		err := "Not a compiled shader, or it comes from another version of the shader compiler."
		return {}, err, false
	}

	if s.rb.shader_format not_in si.targets {
		log.error("Failed loading shader")

		err := fmt.aprintf(
			"The shader was not compiled for %v, which the current render backend needs.",
			s.rb.shader_format,
			allocator = frame_allocator,
		)

		return {}, err, false
	}

	for f in input_formats {
		found := false

		for input_idx in 0..<si.num_inputs {
			if sc.input_info_of(si, input_idx).name == f.name {
				found = true
				break
			}
		}

		if !found {
			log.error("Failed loading shader")

			err := fmt.aprintf(
				"Got a shader input format for '%s', but the shader has no vertex input with that name.",
				f.name,
				allocator = frame_allocator,
			)

			return {}, err, false
		}
	}

	inputs := make([]Shader_Input, si.num_inputs, s.allocator)

	for &input, input_idx in inputs {
		compiled_input := sc.input_info_of(si, input_idx)
		type := Shader_Input_Type(compiled_input.type)
		format := get_shader_input_format(compiled_input.name, type)

		for f in input_formats {
			if f.name == compiled_input.name {
				format = f.format
			}
		}

		input = {
			name = strings.clone(compiled_input.name, s.allocator),
			register = compiled_input.location,
			type = type,
			format = format,
		}
	}

	handle, rb_err, shader_ok := s.rb.load_shader(s.rb_state, si, inputs)

	if !shader_ok {
		for i in inputs {
			delete(i.name, s.allocator)
		}

		delete(inputs, s.allocator)
		log.error("Failed loading shader")
		return {}, rb_err, false
	}

	shd := Shader {
		handle = handle,
		constants_data = make([]u8, si.constants_size, s.allocator),
		constants = make([]Shader_Constant_Location, si.num_constants, s.allocator),
		constant_lookup = make(map[string]Shader_Constant_Location, s.allocator),
		inputs = inputs,
		input_overrides = make([]Shader_Input_Value_Override, len(inputs), s.allocator),
		texture_bindpoints = make([]Texture, si.num_textures, s.allocator),
		texture_lookup = make(map[string]int, s.allocator),
	}

	for cidx in 0..<si.num_constants {
		constant := sc.constant_info_of(si, cidx)

		loc := Shader_Constant_Location {
			offset = constant.offset,
			size = constant.size,
			rows = constant.rows,
			columns = constant.columns,
			array_len = constant.array_len,
			array_stride = constant.array_stride,
		}

		shd.constants[cidx] = loc
		copy(shd.constants_data[loc.offset:], constant.default_value)
		shd.constant_lookup[strings.clone(constant.name, s.allocator)] = loc

		switch constant.name {
		case "view_projection":
			shd.constant_builtin_locations[.View_Projection_Matrix] = loc
		}
	}

	for tbp_idx in 0..<si.num_textures {
		name := sc.texture_info_of(si, tbp_idx).name
		shd.texture_lookup[strings.clone(name, s.allocator)] = tbp_idx

		if name == "tex" {
			shd.default_texture_index = tbp_idx
		}
	}

	for &d in shd.default_input_offsets {
		d = -1
	}

	input_offset: int

	for &input in shd.inputs {
		default_format := get_shader_input_default_type(input.name, input.type)

		if default_format != .Unknown {
			shd.default_input_offsets[default_format] = input_offset
		}

		input_offset += pixel_format_size(input.format)
	}

	shd.vertex_size = input_offset
	shd.vertex_template = make([]u8, input_offset, s.allocator)
	return shd, "", true
}

Load_Shader_Error :: string

Shader_Input_Format :: struct {
	name: string,
	format: Pixel_Format,
}

// Destroy a shader previously loaded using `load_shader`
destroy_shader :: proc(shader: Shader) {
	if s.current_draw_call.shader == shader.handle {
		draw_current_batch()
	} else {
		for dc in s.batch_draw_calls {
			if dc.shader == shader.handle {
				draw_current_batch()
			}
		}
	}

	if shader.handle == s.current_shader.handle {
		set_shader(nil)
	}

	s.rb.destroy_shader(s.rb_state, shader.handle)

	a := s.allocator

	delete(shader.constants_data, a)
	delete(shader.constants, a)

	for k, _ in shader.texture_lookup {
		delete(k, a)
	}
	delete(shader.texture_lookup)

	delete(shader.texture_bindpoints, a)

	for k, _ in shader.constant_lookup {
		delete(k, a)
	}

	delete(shader.constant_lookup)
	for i in shader.inputs {
		delete(i.name, a)
	}
	delete(shader.inputs, a)
	delete(shader.input_overrides, a)
	delete(shader.vertex_template, a)
}

// Fetches the shader that Karl2D uses by default.
get_default_shader :: proc() -> Shader {
	return s.default_shader
}

// The supplied shader will be used for subsequent drawing. Return to the default shader by calling
// `set_shader(nil)`.
set_shader :: proc(shader: Maybe(Shader)) {
	if shd, shd_ok := shader.?; shd_ok {
		if shd.handle == SHADER_NONE {
			log.error("Cannot set shader, shader does not exist.")
			return
		}

		if shd.handle == s.current_shader.handle {
			return
		}
	} else {
		if s.current_shader.handle == s.default_shader.handle {
			return
		}
	}

	s.current_shader = shader.? or_else s.default_shader
	_update_batch_vertex_offsets()
	s.draw_call_changes += { .Shader, .Constants, .Textures }
}

// Set the value of a constant (also known as uniform in OpenGL). Look up shader constant locations
// (the kind of value needed for `loc`) by running `loc := shader.constant_lookup["constant_name"]`.
set_shader_constant :: proc(shd: Shader, loc: Shader_Constant_Location, val: any) {
	if shd.handle == SHADER_NONE {
		log.error("Invalid shader")
		return
	}

	if loc.size == 0 {
		log.error("Could not find shader constant")
		return
	}

	if loc.offset + loc.size > len(shd.constants_data) {
		log.errorf("Constant with offset %v and size %v is out of bounds. Buffer ends at %v", loc.offset, loc.size, len(shd.constants_data))
		return
	}

	sz := reflect.size_of_typeid(val.id)
	column_size := loc.rows * 4
	element_count := max(loc.array_len, 1)
	packed_size := element_count * loc.columns * column_size

	if sz == loc.size {
		mem.copy(&shd.constants_data[loc.offset], val.data, sz)
	} else if column_size > 0 && sz == packed_size {
		element_stride := loc.array_len > 0 ? loc.array_stride : loc.size

		for element in 0..<element_count {
			for column in 0..<loc.columns {
				src := rawptr(uintptr(val.data) + uintptr((element * loc.columns + column) * column_size))
				dst := &shd.constants_data[loc.offset + element * element_stride + column * 16]
				mem.copy(dst, src, column_size)
			}
		}
	} else {
		log.errorf("Trying to set constant of type %v, but it is not of correct size %v", val.id, loc.size)
		return
	}

	// Draw calls recorded before this point keep the old value. The next one takes a fresh copy.
	s.draw_call_changes += { .Constants }
}

// Set a shader to use a specific texture. Look up the bindpoint using the `texture_lookup` field
// inside the `Shader` object.
//
// You don't need to call this when drawing normal textures. It's for advanced usage where you have
// multiple textures as inputs to a shader. For normal texture drawing, use `draw_texture_*`.
set_shader_texture :: proc(shd: Shader, bindpoint: int, texture: Texture) {
	if shd.handle == SHADER_NONE {
		log.error("Invalid shader")
		return
	}

	if bindpoint < 0 || bindpoint >= len(shd.texture_bindpoints) {
		log.errorf(
			"Texture bindpoint %v is out of range. Shader has %v texture bindpoints",
			bindpoint,
			len(shd.texture_bindpoints),
		)
		return
	}

	shd.texture_bindpoints[bindpoint] = texture
	s.draw_call_changes += { .Textures }
}

// Sets the value of a shader input (also known as a shader attribute). There are three default
// shader inputs known as position, texcoord and color. If you have shader with additional inputs,
// then you can use this procedure to set their values. This is a way to feed per-object data into
// your shader.
//
// `input` should be the index of the input and `val` should be a value of the correct size.
//
// You can modify which type that is expected for `val` by passing a custom `input_formats` when
// you load the shader.
override_shader_input :: proc(shader: Shader, input: int, val: any) {
	sz := reflect.size_of_typeid(val.id)
	assert(sz < SHADER_INPUT_VALUE_MAX_SIZE)
	if input >= len(shader.input_overrides) {
		log.errorf("Input override out of range. Wanted to override input %v, but shader only has %v inputs", input, len(shader.input_overrides))
		return
	}

	o := &shader.input_overrides[input]

	o.val = {}

	if sz > 0 {
		mem.copy(raw_data(&o.val), val.data, sz)
	}

	o.used = sz

	mem.set(raw_data(shader.vertex_template), 0, len(shader.vertex_template))
	input_offset: int

	for &shader_input in shader.inputs {
		io := &shader.input_overrides[shader_input.register]

		if io.used != 0 {
			mem.copy(&shader.vertex_template[input_offset], raw_data(&io.val), io.used)
		}

		input_offset += pixel_format_size(shader_input.format)
	}

	if shader.handle == s.current_shader.handle {
		_update_batch_vertex_offsets()
	}
}

// Returns the number of bytes that a pixel in a texture uses.
pixel_format_size :: proc(f: Pixel_Format) -> int {
	switch f {
	case .Unknown: return 0

	case .RGBA_32_Float: return 16
	case .RGB_32_Float: return 12
	case .RG_32_Float: return 8
	case .R_32_Float: return 4

	case .RGBA_8_Norm: return 4
	case .RG_8_Norm: return 2
	case .R_8_Norm: return 1

	case .R_8_UInt: return 1
	}

	return 0
}

//-------------------------------//
// CAMERA AND COORDINATE SYSTEMS //
//-------------------------------//

// Make Karl2D use a camera. Return to the "default camera" by passing `nil`. All drawing operations
// will use this camera until you again change it.
set_camera :: proc(camera: Maybe(Camera)) {
	if camera == s.current_camera {
		return
	}

	s.current_camera = camera

	if c, c_ok := camera.?; c_ok {
		s.view_matrix = camera_view_matrix(c)
		nudge := _LINE_NUDGE

		if c.flip_y {
			nudge.y = -nudge.y
		}

		world_nudge := camera_inverse_view_matrix(c) * Vec4{nudge.x, nudge.y, 0, 0}
		s.line_nudge = world_nudge.xy
	} else {
		s.view_matrix = 1
		s.line_nudge = _LINE_NUDGE
	}

	_update_projection_matrix()
}

// Transform a point `pos` that lives on the screen into the camera's coordinates.
//
// Example: Bringing the mouse position into the coordinate space of a camera:
//
//// world_mouse_pos := k2.screen_to_camera(k2.get_mouse_position(), world_camera)
screen_to_camera :: proc(pos: Vec2, camera: Camera) -> Vec2 {
	pos := pos

	// Screen Y counts down from the top. A flipped camera counts it from the bottom of the surface.
	if camera.flip_y {
		surface_height := s.current_render_target_height

		if s.current_render_target == RENDER_TARGET_NONE {
			surface_height = pf.get_screen_height(s.pf_state)
		}

		pos.y = f32(surface_height) - pos.y
	}

	return (camera_inverse_view_matrix(camera) * Vec4 { pos.x, pos.y, 0, 1 }).xy
}

// Transform a point `pos` that lives in the camera's coordinates to a point on the screen. This can
// be useful when you need to compare such a position to a screen-space point.
camera_to_screen :: proc(pos: Vec2, camera: Camera) -> Vec2 {
	res := (camera_view_matrix(camera) * Vec4 { pos.x, pos.y, 0, 1 }).xy

	if camera.flip_y {
		surface_height := s.current_render_target_height

		if s.current_render_target == RENDER_TARGET_NONE {
			surface_height = pf.get_screen_height(s.pf_state)
		}

		res.y = f32(surface_height) - res.y
	}

	return res
}

@(deprecated="Use screen_to_camera instead")
screen_to_world :: proc(pos: Vec2, camera: Camera) -> Vec2 {
	return screen_to_camera(pos, camera)
}

@(deprecated="Use camera_to_screen instead")
world_to_screen :: proc(pos: Vec2, camera: Camera) -> Vec2 {
	return camera_to_screen(pos, camera)
}

// Calculate the matrix that `screen_to_camera` and `camera_to_screen` uses to do transformations.
//
// A view matrix is essentially the world transform matrix of the camera, but inverted. In other
// words, instead of bringing the camera in front of things in the world, we bring everything in the
// world "in front of the camera".
//
// Instead of constructing the camera matrix and doing a matrix inverse, here we just do the
// maths in "backwards order". I.e. a camera transform matrix would be:
//
//    target_translate * rot * scale * offset_translate
//
// but we do
//
//    inv_offset_translate * inv_scale * inv_rot * inv_target_translate
//
// This is faster, since matrix inverses are expensive.
//
// The view matrix is a Mat4 because its easier to upload a Mat4 to the GPU. But only the upper-left
// 3x3 matrix is actually used.
camera_view_matrix :: proc(c: Camera) -> Mat4 {
	// A zoom of 0 is what a zero-initialized camera has. Treat it as 1 so such a camera draws at
	// normal scale instead of collapsing everything to nothing.
	zoom := c.zoom == 0 ? 1 : c.zoom

	inv_target_translate := linalg.matrix4_translate(vec3_from_vec2(-c.target))
	inv_rot := linalg.matrix4_rotate_f32(c.rotation, {0, 0, 1})
	inv_scale := linalg.matrix4_scale(Vec3{zoom, zoom, 1})
	inv_offset_translate := linalg.matrix4_translate(vec3_from_vec2(c.offset))

	return inv_offset_translate * inv_scale * inv_rot * inv_target_translate
}

// The inverse of `camera_view_matrix`. It undoes the camera instead of applying it.
camera_inverse_view_matrix :: proc(c: Camera) -> Mat4 {
	// As in `camera_view_matrix`: a zoom of 0 is treated as 1. It also makes the division safe.
	zoom := c.zoom == 0 ? 1 : c.zoom

	offset_translate := linalg.matrix4_translate(vec3_from_vec2(-c.offset))
	rot := linalg.matrix4_rotate_f32(-c.rotation, {0, 0, 1})
	scale := linalg.matrix4_scale(Vec3{1/zoom, 1/zoom, 1})
	target_translate := linalg.matrix4_translate(vec3_from_vec2(c.target))

	return target_translate * rot * scale * offset_translate
}

@(deprecated="Use camera_inverse_view_matrix instead")
camera_world_matrix :: proc(c: Camera) -> Mat4 {
	return camera_inverse_view_matrix(c)
}

//------//
// MISC //
//------//

// Makes a Karl2D icon with K and the 2 from the logo. It will be `size*size` pixels. It's created
// from pixel art that is 16x16, scaled up with nearest neighbor. So a size divisible by 16 is
// recommended.
//
// `init` uses this procedure for the default window icon.
//
// Use `destroy_image` when you no longer need the image.
make_karl2d_icon :: proc(size: int, allocator := context.allocator) -> Image {
	art := [16][16]u8 {
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 2, 0, 0, 2, 0, 0, 0, 2, 2, 0, 0, 0, 0},
		{0, 0, 0, 1, 0, 0, 1, 0, 0, 2, 1, 1, 2, 0, 0, 0},
		{0, 0, 0, 1, 0, 2, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0},
		{0, 0, 0, 1, 2, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0},
		{0, 0, 0, 1, 1, 2, 0, 0, 0, 0, 2, 2, 1, 0, 0, 0},
		{0, 0, 0, 1, 0, 1, 2, 0, 0, 2, 1, 1, 0, 0, 0, 0},
		{0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 2, 2, 2, 0, 0, 0},
		{0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	}

	colors := [3]Color {
		{33, 11, 11, 255},  // background
		{255, 209, 0, 255}, // yellow
		{127, 6, 34, 255},  // dark red
	}

	pixels := make([]Color, size*size, allocator)

	for y in 0..<size {
		for x in 0..<size {
			pixels[y*size + x] = colors[art[y*16/size][x*16/size]]
		}
	}

	return {
		pixels = pixels,
		width = size,
		height = size,
	}
}

// Makes a Karl2D logo that says KARL2D. It will be `width*width/3` pixels. It is created from pixel
// art that is 30x10 pixels large. So a width that is divisible by 30 is recommended.
//
// Use `destroy_image` when you no longer need the image.
make_karl2d_logo :: proc(width: int, allocator := context.allocator) -> Image {
	art := [10][30]u8 {
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		{0, 2, 0, 0, 2, 0, 0, 2, 2, 0, 0, 2, 2, 2, 0, 0, 2, 0, 0, 0, 0, 2, 2, 0, 0, 2, 2, 2, 0, 0},
		{0, 1, 0, 0, 1, 0, 2, 1, 1, 2, 0, 1, 1, 1, 2, 0, 1, 0, 0, 0, 2, 1, 1, 2, 0, 1, 1, 1, 2, 0},
		{0, 1, 0, 2, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0},
		{0, 1, 2, 1, 0, 0, 1, 2, 2, 1, 0, 1, 2, 2, 1, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 1, 0},
		{0, 1, 1, 2, 0, 0, 1, 1, 1, 1, 0, 1, 1, 1, 2, 0, 1, 0, 0, 0, 0, 2, 2, 1, 0, 1, 0, 0, 1, 0},
		{0, 1, 0, 1, 2, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 0, 2, 1, 1, 0, 0, 1, 0, 0, 1, 0},
		{0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 2, 2, 0, 1, 2, 2, 2, 0, 1, 2, 2, 1, 0},
		{0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 1, 1, 0, 1, 1, 1, 1, 0, 1, 1, 1, 0, 0},
		{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
	}

	height := width/3

	colors := [3]Color {
		{33, 11, 11, 255},  // background
		{255, 209, 0, 255}, // yellow
		{127, 6, 34, 255},  // dark red
	}

	pixels := make([]Color, width*height, allocator)

	for y in 0..<height {
		for x in 0..<width {
			pixels[y*width + x] = colors[art[y*10/height][x*30/width]]
		}
	}

	return {
		pixels = pixels,
		width = width,
		height = height,
	}
}

// Choose how drawn colors are mixed with what is already drawn. The default is .Alpha.
set_blend_mode :: proc(mode: Blend_Mode) {
	if s.current_blend_mode == mode {
		return
	}

	s.current_blend_mode = mode
	s.draw_call_changes += { .Blend_Mode }
}

// Make everything outside of the screen-space rectangle `scissor_rect` not render. Disable the
// scissor rectangle by running `set_scissor_rect(nil)`.
set_scissor_rect :: proc(scissor_rect: Maybe(Rect)) {
	s.current_scissor = scissor_rect
	s.draw_call_changes += { .Scissor }
}

// Set the z used by draws that happen after this call. Only has an effect when `depth_test` was
// enabled in `Init_Options`. Higher z ends up in front. Unlike `set_blend_mode` and
// `set_scissor_rect`, this never starts a new draw call: the z is stored in each vertex rather
// than being part of a draw call's settings, so it's fine to call this before every draw.
set_z :: proc(z: f32) {
	s.z = z
}

// Get the z previously set with `set_z`. Defaults to 0.
get_z :: proc() -> f32 {
	return s.z
}

// Restore the internal state using the pointer returned by `init`. Useful after reloading the
// library (for example, when doing code hot reload).
set_internal_state :: proc(state: ^State) {
	s = state
	frame_allocator = s.frame_allocator
}

Open_URL_Error :: enum {
	None,

	// The URL does not start with https://, http:// or file:///, or contains a space
	Invalid_URL,

	// Platform-specific failure: Perhaps the OS-specific utility that opens URLs failed.
	Failed_To_Open,
}

// Open a URL in the default web browser, if possible.
//
// Requirements:
// - The URL must start with https://, http:// or file:///
// - The URL may not contain spaces
//
// Returns Open_URL_Error.None if the call was succesful.
open_url :: proc(url: string) -> Open_URL_Error {
	if (
		!strings.has_prefix(url, "https://") &&
		!strings.has_prefix(url, "http://") &&
		!strings.has_prefix(url, "file:///")
	) {
		return .Invalid_URL
	}

	// Shouldn't contain spaces in the middle.
	if strings.contains_space(strings.trim_space(url)) {
		return .Invalid_URL
	}

	platform_call_ok := pf.open_url(s.pf_state, url)

	if !platform_call_ok {
		return .Failed_To_Open
	}

	return .None
}

//--------------//
// EXPERIMENTAL //
//--------------//
//
// These procedures are experimental and may not stay.

// The witdth a button drawn using `ui_button` will have
ui_button_width :: proc(text: string, button_height: f32) -> f32 {
	return measure_text(text, button_height).x
}

// Experimental UI button. Returns true if the button was pressed. `r` is in the space of whatever
// camera is currently set (see `set_camera`), same as any other drawing call.
//
// A left click presses it, and so does a tap, so it works on a touch screen with no mouse at all.
//
// Mainly used by the samples in order to create the "Source" button. As this is experimental, you
// are probably better off copying this procedure to your own code and modifying it, rather than
// using it as-is.
ui_button :: proc(r: Rect, text: string) -> bool {
	// Hit-testing runs in the space of the current camera, same as the drawing below.
	cam, cam_ok := s.current_camera.?
	use_cam := cam_ok && cam.zoom > 0.001

	mouse_pos := get_mouse_position()

	if use_cam {
		mouse_pos = screen_to_camera(mouse_pos, cam)
	}

	in_rect := point_in_rect(mouse_pos, r)
	res := in_rect && mouse_button_went_down(.Left)

	for t in s.touches {
		touch_pos := t.position

		if use_cam {
			touch_pos = screen_to_camera(touch_pos, cam)
		}

		if !point_in_rect(touch_pos, r) {
			continue
		}

		in_rect = true

		if t.went_down {
			res = true
		}
	}

	bg_color := DARK_GRAY
	border_color := WHITE
	text_color := WHITE

	if in_rect {
		bg_color = GRAY
		text_color = WHITE

		if res {
			bg_color = BLACK
		}
	}
	
	draw_rect(r, bg_color)
	draw_rect_outline(r, 1, border_color)

	text_width := measure_text(text, r.h).x
	draw_text(text, {r.x + r.w/2 - text_width/2, r.y}, r.h, WHITE)
	return res
}


//---------------------//
// TYPES AND CONSTANTS //
//---------------------//

Vec2 :: [2]f32

Vec3 :: [3]f32

Vec4 :: [4]f32

Mat4 :: matrix[4,4]f32

// A rectangle that sits at position (x, y) and has size (w, h).
Rect :: struct {
	x, y: f32,
	w, h: f32,
}

Outline_Placement :: enum {
	Inside,
	Center,
	Outside,
}

// An RGBA (Red, Green, Blue, Alpha) color. Each channel can have a value between 0 and 255.
Color :: [4]u8

// See the folder examples/palette for a demo that shows all colors
BLACK        :: Color { 0, 0, 0, 255 }
WHITE        :: Color { 255, 255, 255, 255 }
BLANK        :: Color { 0, 0, 0, 0 }
LIGHT_GRAY   :: Color { 183, 183, 183, 255 } 
GRAY         :: Color { 100, 100, 100, 255} 
DARK_GRAY    :: Color { 66, 66, 66, 255} 
BLUE         :: Color { 25, 198, 236, 255 }
DARK_BLUE    :: Color { 7, 47, 88, 255 }
LIGHT_BLUE   :: Color { 200, 230, 255, 255 }
GREEN        :: Color { 16, 130, 11, 255 }
DARK_GREEN   :: Color { 6, 53, 34, 255}
LIGHT_GREEN  :: Color { 175, 246, 184, 255 }
ORANGE       :: Color { 255, 114, 0, 255 }
RED          :: Color { 239, 53, 53, 255 }
DARK_RED     :: Color { 127, 10, 10, 255 }
LIGHT_RED    :: Color { 248, 183, 183, 255 }
BROWN        :: Color { 115, 78, 74, 255 }
DARK_BROWN   :: Color { 50, 36, 32, 255 }
LIGHT_BROWN  :: Color { 146, 119, 119, 255 }
PURPLE       :: Color { 155, 31, 232, 255 }
LIGHT_PURPLE :: Color { 217, 172, 248, 255 }
MAGENTA      :: Color { 209, 17, 209, 255 }
YELLOW       :: Color { 250, 250, 129, 255 }
LIGHT_YELLOW :: Color { 253, 250, 222, 255 }

// These are from Raylib. They are here so you can easily port a Raylib program to Karl2D.
RL_LIGHTGRAY  :: Color { 200, 200, 200, 255 }
RL_GRAY       :: Color { 130, 130, 130, 255 }
RL_DARKGRAY   :: Color { 80, 80, 80, 255 }
RL_YELLOW     :: Color { 253, 249, 0, 255 }
RL_GOLD       :: Color { 255, 203, 0, 255 }
RL_ORANGE     :: Color { 255, 161, 0, 255 }
RL_PINK       :: Color { 255, 109, 194, 255 }
RL_RED        :: Color { 230, 41, 55, 255 }
RL_MAROON     :: Color { 190, 33, 55, 255 }
RL_GREEN      :: Color { 0, 228, 48, 255 }
RL_LIME       :: Color { 0, 158, 47, 255 }
RL_DARKGREEN  :: Color { 0, 117, 44, 255 }
RL_SKYBLUE    :: Color { 102, 191, 255, 255 }
RL_BLUE       :: Color { 0, 121, 241, 255 }
RL_DARKBLUE   :: Color { 0, 82, 172, 255 }
RL_PURPLE     :: Color { 200, 122, 255, 255 }
RL_VIOLET     :: Color { 135, 60, 190, 255 }
RL_DARKPURPLE :: Color { 112, 31, 126, 255 }
RL_BEIGE      :: Color { 211, 176, 131, 255 }
RL_BROWN      :: Color { 127, 106, 79, 255 }
RL_DARKBROWN  :: Color { 76, 63, 47, 255 }
RL_WHITE      :: WHITE
RL_BLACK      :: BLACK
RL_BLANK      :: BLANK
RL_MAGENTA    :: Color { 255, 0, 255, 255 }
RL_RAYWHITE   :: Color { 245, 245, 245, 255 }

color_alpha :: proc(c: Color, a: u8) -> Color {
	return {c.r, c.g, c.b, a}
}

Texture :: distinct Handle

Load_Texture_Options :: struct {
	// Will multiply the alpha value of the each pixel into the its RGB values. Useful if you want
	// to use `set_blend_mode(.Premultiplied_Alpha)`
	premultiply_alpha: bool,

	// If true, then a mipmap will be generated (a chain of smaller versions for scaling down the
	// texture in a nicer way). A full mipmap chain will be generated if this is `true` and
	// `mip_levels` is `0`.
	generate_mipmap: bool,

	// Only to be used when `generate_mipmap` is true. If zero, then a full mipmap chain will be
	// generated. If greater than zero, then only that many mip levels will be generated. Maximum
	// value is given by `get_max_mip_levels(width, height)`.
	mip_levels: int,
}

Blend_Mode :: enum {
	Alpha,

	// Requires the alpha-channel to be multiplied into texture RGB channels. You can automatically
	// do this using the `premultiply_alpha` option when loading a texture.
	Premultiplied_Alpha,

	// Adds the source color, multiplied by its alpha, to the color already drawn.
	Additive,
}

// A render texture is a texture that you can draw into, instead of drawing to the screen. Create
// one using `create_render_texture`.
Render_Texture :: struct {
	// The texture that the things will be drawn into. You can use this as a normal texture, for
	// example, you can pass it to `draw_texture`.
	texture: Texture,

	// The render backend's internal identifier. It describes how to use the texture as something
	// the render backend can draw into.
	render_target: Render_Target_Handle,
}

Texture_Filter :: enum {
	Point, // Similar to "nearest neighbor". Pixly texture scaling.
	Linear, // Smoothed texture scaling.
}

// Controls what happens when the `source` rect of `draw_texture_rect` and `draw_texture_fit`
// contains pixel coordinates that extend outside the texture.
Texture_Wrap :: enum {
	// The color at the border is repeated.
	Clamp,

	// The texture is repeated, or "wraps around".
	Repeat,

	// The texture is repeated, but the repeated image is flipped.
	Mirrored_Repeat,

	// A color is drawn for all pixels that fall outside the texture. The color is decided by
	// `wrap_border_color: Texture_Wrap_Border_Color` of `Texture_Sampler`.
	//
	// WEB: Not supported. If you use this on web then Clamp is used instead.
	Border,
}

// The color to use when `wrap_x/y` of `Texture_Sampler` has the `Border` value.
Texture_Wrap_Border_Color :: enum {
	Transparent_Black, // Color {0, 0, 0, 0}
	Black, // Color {0, 0, 0, 255}
	White, // Color {255, 255, 255, 255}
}

// Settings for how textures are sampled, which affects how they are rendered.
Texture_Sampler :: struct {
	// How the texture is filtered when it is scaled down.
	scale_down_filter: Texture_Filter,

	// How the texture is filtered when it is scaled up.
	scale_up_filter: Texture_Filter,

	// Decides how to pick between mip levels. `Point` uses the nearest mip level. `Linear` blends
	// between the two nearest mip levels.
	mip_filter: Texture_Filter,

	// The wrapping mode along the horizontal axis of the texture.
	wrap_x: Texture_Wrap,

	// The wrapping mode along the vertical axis of the texture.
	wrap_y: Texture_Wrap,

	// The color to use when `wrap_x` or `wrap_y` is `Border`.
	wrap_border_color: Texture_Wrap_Border_Color,
}

Texture_Object :: struct {
	handle: Texture,
	rb_texture: Render_Backend_Texture,
	width: int,
	height: int,
	format: Pixel_Format,
	mip_levels: int,
	flip_y: bool,
	sampler: Texture_Sampler,
	sampler_overrides: bit_set[Texture_Sampler_Field],
}

Texture_Sampler_Field :: enum {
	Scale_Down_Filter,
	Scale_Up_Filter,
	Mip_Filter,
	Wrap_X,
	Wrap_Y,
	Wrap_Border_Color,
}

// An image kept in RAM, you can fill this out and pass it to `load_texture_from_image` in order
// to transport it to the GPU.
Image :: struct {
	pixels: []Color,
	width: int,
	height: int,
}

Image_File_Format :: enum {
	PNG,
	QOI,
	TGA,
	BMP,
	JPEG,
}

Camera :: struct {
	// Where the camera looks.
	target: Vec2,

	// By default `target` will be the position of the upper-left corner of the camera. Use this
	// offset to change that. If you set the offset to half the size of the camera view, then the
	// target position will end up in the middle of the scren.
	offset: Vec2,

	// Rotate the camera (unit: radians)
	rotation: f32,

	// Zoom the camera. A bigger value means "more zoom". A zoom of 0 is treated as 1, so a camera
	// without a zoom set draws at normal scale.
	//
	// To make a certain amount of pixels always occupy the height of the camera, set the zoom to:
	//
	//     k2.get_screen_height()/wanted_pixel_height
	zoom: f32,

	// Flips the Y axis. The origin becomes the bottom-left of the screen, Y grows upwards and the
	// direction of rotation is reversed. This is useful as a "world camera" when using libraries
	// such as Box2D. That way, you don't have to make any extra conversions between you gameplay /
	// physics code and Karl2D.
	//
	// When `flip_y` is true:
	// - A `Rect` will have its `(x, y)` in the bottom-left corner, rather than top-left.
	// - Textures will be drawn with their bottom-left corner as position, rather than top-left.
	// - Blocks of text will have their origin in the bottom-left corner of the block, rather than
	//   top-left.
	//
	// Caveats:
	// - The `rect_top_*`, `rect_bottom*` and `cut_rect_*` procs still assume that (x, y) is the
	//   top-left corner. But those procs are often use for UIs and screen-space things. An idea is
	//   to only use `flip_y` for the world camera. Let the UI use either no camera or a non-flipped
	//   camera.
	flip_y: bool,
}

Window_Mode :: enum {
	Windowed,
	Windowed_Resizable,
	Borderless_Fullscreen,
}

Monitor_Id :: distinct u64

MONITOR_NONE :: Monitor_Id(0)

Monitor_Info :: struct {
	id: Monitor_Id,

	// Allocated by `get_monitors`.
	name: string,

	// The window position. Uses the same coordinate space as `get_window_position`. On most
	// platforms this means top-left corner is {0, 0} and Y grows downwards. But on mac the window
	// has its position it the bottom-left corner and Y grows upwards.
	position: [2]int,

	// Pixel resolution.
	size: [2]int,

	// Measured in millimeters.
	physical_size: [2]int,

	scale: f32,
	primary: bool,
}

Init_Options :: struct {
	window_mode: Window_Mode,

	// The game will start on this monitor. If `window_mode` is non-fullscreen, then the center of
	// the provided monitor will be used. If left zero-initialized, then the default monitor will be
	// used, with the default positioning.
	monitor: Monitor_Id,

	// Enable to request anti-alias. On most systems this means 4x Multi Sample Anti Alias
	anti_alias: bool,

	// This hint may disable scaling of the window when created. Scaling here refers to the scaling
	// that is set for the monitor in the OS settings (the same number returned by
	// `get_window_scale`).
	//
	// Note that this is a _hint_. It only works on some platforms, such as Windows. On other
	// platforms, such as Linux+Wayland, it does not work, because Wayland always auto scales all
	// windows.
	disable_auto_scale_hint: bool,

	// Disables vertical sync, see `set_vsync` for more information.
	disable_vsync: bool,

	// Limits the Frames Per Second (FPS). `0` means no limit. See `set_fps_limit` for more
	// information.
	fps_limit: int,

	// Enable depth testing. Draws are then sorted by the z value set with `set_z`: higher z ends up
	// in front. Things drawn at the same z use the drawing order, like when depth testing is off.
	depth_test: bool,

	// The range of z values you can use with `set_z`. Leave both at zero to get the default range
	// of -1 to 1. Set them to something like 0 and 1000 if you'd rather feed `set_z` world
	// coordinates. Only used when `depth_test` is on.
	depth_range_min: f32,
	depth_range_max: f32,
}

DEPTH_RANGE_DEFAULT_MIN :: -1
DEPTH_RANGE_DEFAULT_MAX :: 1

_LINE_NUDGE :: Vec2 { -1.0/256, -2.0/256 }

Shader_Handle :: distinct Handle

Compiled_Shader :: sc.Compiled_Shader
Shader_Compile_Error :: sc.Compile_Error

// .Vertex or .Fragment
Shader_Stage :: sc.Shader_Stage

SHADER_NONE :: Shader_Handle {}

Shader_Constant_Location :: struct {
	offset: int,
	size: int,
	rows: int,
	columns: int,
	array_len: int,
	array_stride: int,
}

Shader :: struct {
	// The render backend's internal identifier.
	handle: Shader_Handle,

	// We store the CPU-side value of all constants in a single buffer to have less allocations.
	// The 'constants' array says where in this buffer each constant is, and 'constant_lookup'
	// maps a name to a constant location.
	constants_data: []u8,
	constants: []Shader_Constant_Location,

	// Look up named constants. If you have a constant (uniform) in the shader called "bob", then
	// you can find its location by running `shader.constant_lookup["bob"]`. You can then use that
	// location in combination with `set_shader_constant`
	constant_lookup: map[string]Shader_Constant_Location,

	// Maps built in constant types such as "model view projection matrix" to a location.
	constant_builtin_locations: [Shader_Builtin_Constant]Maybe(Shader_Constant_Location),

	texture_bindpoints: []Texture,

	// Used to lookup bindpoints of textures. You can then set the texture by calling
	// `set_shader_texture and supplying it with the bindpoint you looked up.
	texture_lookup: map[string]int,
	default_texture_index: Maybe(int),

	inputs: []Shader_Input,

	// Overrides the value of a specific vertex input.
	//
	// It's recommended you use `override_shader_input` to modify these overrides.
	input_overrides: []Shader_Input_Value_Override,
	vertex_template: []u8,
	default_input_offsets: [Shader_Default_Inputs]int,

	// How many bytes a vertex uses gives the input of the shader.
	vertex_size: int,
}

SHADER_INPUT_VALUE_MAX_SIZE :: 256

Shader_Input_Value_Override :: struct {
	val: [SHADER_INPUT_VALUE_MAX_SIZE]u8,
	used: int,
}

Shader_Input_Type :: enum {
	F32,
	Vec2,
	Vec3,
	Vec4,
}

Shader_Builtin_Constant :: enum {
	View_Projection_Matrix,
}

Shader_Default_Inputs :: enum {
	Unknown,
	Position,
	UV,
	Color,
}

Shader_Input :: struct {
	name: string,
	register: int,
	type: Shader_Input_Type,
	format: Pixel_Format,
}

Pixel_Format :: enum {
	Unknown,
	
	RGBA_32_Float,
	RGB_32_Float,
	RG_32_Float,
	R_32_Float,

	RGBA_8_Norm,
	RG_8_Norm,
	R_8_Norm,

	R_8_UInt,
}

Font_Options :: struct {
	// When the font is loaded, the alpha value of each pixel will be multiplied into its RGB values.
	// This is useful if you want to use `set_blend_mode(.Premultiplied_Alpha)` when drawing text.
	premultiply_alpha: bool,

	// The texture filter to use when drawing text using this font.
	filter: Texture_Filter,

	// Font formats like .ttc can contain multiple fonts. Use this parameter to pick one. For fonts
	// that only contain a single font, leave this at zero.
	font_index: int,
}

// Supported font types:
// - Static: A pre-baked font where you specify a range of characters that are baked into a texture.
// - Dynamic: A font that is continuously updated as you need new characters. All fonts share an
//            atlas that can grow to a maximum size of 4096x4096. If it hits the maximum size, then
//            it is compacted, at which point 50% of the glyphs are thrown out. The thrown out ones
//            are the least recently used ones.
//
// Future types (TODO):
// - Slug: Upload the character bezier curves to the GPU and render the text on the GPU without the
//         need for any atlas texture. This will be based on the "slug font algorithm" that was
//         recently put into public domain.
Font_Type :: enum {
	Static,
	Dynamic,
}

Font_Data :: struct {
	options: Font_Options,

	type: Font_Type,

	// type == .Static
	static_atlas: Texture,
	static_glyphs: []Font_Baked_Glyph,
	static_glyph_ranges: []Font_Baked_Glyph_Range,
	static_font_size: f32,
	static_line_spacing: f32,

	// type == .Dynamic
	dynamic_font: fc.Font,
}

Handle :: hm.Handle64
Render_Backend_Texture :: distinct Handle
Render_Target_Handle :: distinct Handle
Font :: distinct int
DEFAULT_FONT_DATA :: #load("default_fonts/roboto.ttf")
DEFAULT_VERTEX_SHADER_FILENAME :: "default_shaders/default_shader_vertex.glsl"
DEFAULT_VERTEX_SHADER :: #load(DEFAULT_VERTEX_SHADER_FILENAME)
DEFAULT_FRAGMENT_SHADER_FILENAME :: "default_shaders/default_shader_fragment.glsl"
DEFAULT_FRAGMENT_SHADER :: #load(DEFAULT_FRAGMENT_SHADER_FILENAME)

// The cursors an operating system provides out of the box. Use with `set_cursor`.
//
// Not every platform has every one of them. Where one is missing, the closest thing is used
// instead:
// - macOS has no public busy cursor, so `Wait` and `Progress` show the default arrow, and no
//   public diagonal resize cursors, so `Resize_NESW` and `Resize_NWSE` do too.
// - On Linux these come from the user's cursor theme. A theme missing one of them falls back to
//   whatever the window would otherwise inherit, usually the default arrow.
Standard_Cursor :: enum {
	Default,
	Text,
	Hand,
	Crosshair,
	Wait,
	Progress,
	Resize_EW,
	Resize_NS,
	Resize_NESW,
	Resize_NWSE,
	Move,
	Not_Allowed,
}

// A cursor made from your own image, created with `create_custom_cursor`.
Custom_Cursor :: distinct Handle

CUSTOM_CURSOR_NONE :: Custom_Cursor{}

// The cursor to show: either one the OS provides or one you made. Never both, which is why this
// is a union. The zero value is `Standard_Cursor.Default`.
Cursor :: union #no_nil {
	Standard_Cursor,
	Custom_Cursor,
}

Font_Baked_Glyph_Range :: struct {
	start_idx: int,
	start: rune,
	end: rune,
}

Font_Baked_Glyph :: struct {
	value: rune,
	index: ot.Glyph_Index,
	rect: Rect,
	offset: Vec2,
	advance: f32,
}

// The default font. It's a font called "roboto". It is loaded from `DEFAULT_FONT_DATA` on Karl2D is
// initialized. It is the zero value, which means that any zero-initialized `Font` variable will be
// the default font.
FONT_DEFAULT :: Font(0)

TEXTURE_NONE :: Texture {}
RENDER_BACKEND_TEXTURE_NONE :: Render_Backend_Texture {}
RENDER_TARGET_NONE :: Render_Target_Handle {}

AUDIO_MIX_SAMPLE_RATE :: 44100

// Single channel audio sample. Can have a value between -1 and 1. For stereo sound every other
// sample in an array of samples will be interpreted as left and right respectively.
Audio_Sample :: f32

Audio_Voice :: distinct Handle

// Created using `create_sound` from an Audio_Clip. Keeps track of an Audio_Clips playback state and
// lets you control its playback settings.
Sound :: distinct Handle

SOUND_NONE :: Sound {}

Sound_Object :: struct {
	handle: Sound,
	clip: Audio_Clip,
	voice: Audio_Voice,
	volume: f32,
	pan: f32,
	pitch: f32,
	bus: Audio_Bus,
	loop: bool,
	seek_requested: bool,
	seek_offset: int,
}

// Plays an ogg file by decoding it a little bit at a time, instead of loading all of the audio
// data up front like an `Audio_Clip` does. Good for music, which would otherwise use a lot of
// memory. Start it using `play_audio_stream`.
Audio_Stream :: distinct Handle

AUDIO_STREAM_NONE :: Audio_Stream {}

AUDIO_STREAM_BUFFER_SIZE :: 3 * AUDIO_MIX_SAMPLE_RATE

MAX_OGG_PAGE_SIZE :: 65307

AUDIO_STREAM_READ_BUF_SIZE :: 2 * MAX_OGG_PAGE_SIZE

AUDIO_STREAM_READ_SIZE :: 4096

Audio_Channels :: enum {
	Mono,
	Stereo,
}

Audio_Stream_Mode :: enum {
	From_File,
	From_Bytes,
}

Audio_Stream_Cursor :: struct {
	// Where in `Audio_Stream_Data.buffer` we have most recently written samples. Together with
	// `Audio_Voice_Object.offset`, this forms a circular buffer. This field is the 'head' and the
	// offset is the 'tail'.
	buffer_write_pos: int,

	// Where in the streamed source we most recently fetched samples from. For stereo, left and
	// right count as one sample each.
	decode_cursor: int,

	// Used for discarding unwanted samples at the decode cursor. This exists because vorbis can't
	// position the decoding exactly. When seeking, we land the decoder at or before the wanted spot
	// and store how many samples to skip from there.
	//
	// Also used for short forward seeks, which don't move the file at all and just decode past the
	// samples in between.
	seek_discard: int,
}

Audio_Stream_Data :: struct {
	handle: Audio_Stream,
	
	vorbis: vorbis.Decoder,
	voice: Audio_Voice,
	bus: Audio_Bus,
	volume: f32,
	pan: f32,
	pitch: f32,
	buffer: Audio_Buffer,

	cursor: Audio_Stream_Cursor,

	decode_mutex: sync.Mutex,

	// How many samples the whole file has, counted the same way as `decode_cursor`. Worked out
	// when the stream is loaded. Zero if it could not be worked out.
	total_samples: int,

	// Different from `loop` in `Audio_Voice_Object`. This says if the whole stream should loop
	// when it reaches end-of-file. The `loop` in `Audio_Voice_Object` just says to loop the
	// buffer itself. That's something you always want for a stream: We are continously writing
	// data from a file into a small buffer that is a few seconds long.
	loop: bool,

	// Used by mixer and `update_audio_stream`. The mixer fades the stream down to zero very
	// quickly when a seek is requested. Then `update_audio_stream` seeks.
	seek_requested: bool,
	seek_seconds: f32,

	end_reached: bool,

	mode: Audio_Stream_Mode,

	// use if mode = .From_File
	file: ^File,
	file_read_buf: []u8,

	file_read_buf_len: int,
	file_read_buf_offset: int,

	// use if mode == .From_Bytes
	bytes: []u8,
	bytes_offset: int,
}

// The format used to describe that data passed to `load_audio_clip_from_bytes_raw`.
Raw_Audio_Format :: enum {
	Integer8, // unsigned, like in 8 bit WAV files. The other integer formats are signed.
	Integer16,
	Integer24, // three bytes per sample, little endian
	Integer32,
	Float32,
	Float64,
}

// An Audio_Buffer is the internal type used for any kind of audio data that is loaded into memory.
// Both Audio_Clips and Audio_Streams use this to store the samples to be played.
Audio_Buffer :: distinct Handle

AUDIO_BUFFER_NONE :: Audio_Buffer {}

// A piece of audio that has been completely loaded into memory. Play it using `play_audio_clip`.
// This is actually just an `Audio_Buffer`, but under a distinct name that is given special
// treatment.
Audio_Clip :: distinct Audio_Buffer

AUDIO_CLIP_NONE :: Audio_Clip{}

Audio_Buffer_Object :: struct {
	handle: Audio_Buffer,

	// The audio samples the buffer contains. In the case of stereo, the left and right samples are
	// interleaved.
	samples: []Audio_Sample,

	// The number of samples per second. Note that the mixer uses 44100 samples per second (as
	// defined by AUDIO_MIX_SAMPLE_RATE). When the sample rate of the buffer and the mixer mismatch,
	// interpolation will happen during mixing.
	sample_rate: int,

	// `1` means mono, `2` means stereo. For stereo, the left and right samples are interleaved in 
	// `samples`.
	channels: int,
}

// An `Audio_Voice_Object` is what `Audio_Voice` handles map to. It represents something currently
// playing in the mixer. It holds a `buffer` which is where the mixer reads audio samples from.
//
// The `buffer` will get filled in a few different ways. When playing audio using `play_audio_clip`
// or `play_sound` then the buffer is the whole clip. When playing audio using `play_audio_stream`
// the `update_audio_stream` will fill `buffer` with more data. In the stream case the buffer is
// just a short buffer that is continuously looped and refilled.
Audio_Voice_Object :: struct {
	handle: Audio_Voice,
	buffer: Audio_Buffer,
	volume: f32,
	target_volume: f32,
	pan: f32,
	target_pan: f32,
	pitch: f32,

	// Where in `buffer` should we play samples from next?
	offset: int,

	// Only used when playing voices that have pitch != 1 or when the voice has a sample rate that
	// does not match the mixer's sample rate. In those cases we may get "fractional samples"
	// because we may be in samples that are in-between two samples in the original sound.
	offset_fraction: f32,

	// If true, then this voice will loop when the end of the buffer is reached.
	//
	// Behaves differently depending on how the voice was created.
	// - Using `play_audio_clip`: Always `false`.
	// - Using `play_sound`: Controlled by `set_sound_loop`.
	// - Using `play_audio_stream`: Always `true`. Streams use a short buffer that data is streamed
	//   into. That buffer is always looping. `set_audio_stream_loop` does not touch this flag, the
	//   stream has its own `loop` flag that is used while decoding the stream and adding new
	//   samples into the buffer.
	loop: bool,

	play_state: Audio_Voice_Play_State,

	// The bus this is mixed into. The zero value is the master bus.
	bus: Audio_Bus,

	source: union {
		Audio_Clip,
		Sound,
		Audio_Stream,
	},
}

Audio_Voice_Play_State :: enum {
	Playing,
	Pausing,
	Paused,
	Stopping,
	Stopped,
}

// A bus is a group of sounds that are mixed together before they reach the master bus. You can set
// the volume and the pan of the whole group, and you can run an effect on it. Create one using
// `create_audio_bus` and route audio into it using `set_sound_bus` and `set_audio_stream_bus`.
Audio_Bus :: distinct Handle

// All other buses are mixed into the master bus, as well as sounds that play directly on the master
// bus. This is the default bus of all sounds.
//
// You can use this with `set_audio_bus_volume`, `set_audio_bus_pan` and `set_audio_bus_effect`.
// That's how you set the master volume of your game.
AUDIO_BUS_MASTER :: Audio_Bus {}

// The type of procedure to pass to `set_audio_bus_effect`. For the bus where the effect is applied,
// `samples` is the finished mix. You may modify these samples in order to create your effect.
// `user_data` is the user data you passed to `set_audio_bus_effect`.
Audio_Effect_Proc :: proc(samples: [][2]Audio_Sample, user_data: rawptr)

Audio_Bus_Object :: struct {
	handle: Audio_Bus,

	// Same idea as in `Audio_Voice_Object`: The current settings move towards the target
	// settings a bit at a time, so that changing the volume of a bus doesn't click.
	volume: f32,
	target_volume: f32,
	pan: f32,
	target_pan: f32,

	effect: Audio_Effect_Proc,
	effect_user_data: rawptr,

	// The voices routed to this bus are mixed in here. The bus effect runs on this. Then this is
	// mixed into the master bus. Unused for the master bus itself: That one is mixed straight into
	// `mix_buffer`.
	//
	// Will be `s.ab.mix_chunk_size` long.
	chunk: [][2]Audio_Sample,
}

// This keeps track of the internal state of the library. Usually, you do not need to poke at it.
// It is created and kept as a global variable when 'init' is called. 'init' also returns a pointer
// to it, so you can later use 'set_internal_state' to restore it (after for example hot reload).
State :: struct {
	allocator: runtime.Allocator,
	frame_arena: runtime.Arena,
	frame_allocator: runtime.Allocator,
	pf_state: ^Platform_State,

	// rb == Render Backend
	rb: Render_Backend_Interface,
	rb_state: ^Render_Backend_State,

	close_window_requested: bool,

	// All events for this frame. Cleared when `process_events` run
	events: [dynamic]Event,

	typed_runes: [dynamic]rune,

	mouse_position: Vec2,
	mouse_delta: Vec2,
	mouse_wheel_delta: f32,
	mouse_wheel_delta_horizontal: f32,

	key_went_down: #sparse [Keyboard_Key]bool,
	key_went_up: #sparse [Keyboard_Key]bool,
	key_is_held: #sparse [Keyboard_Key]bool,
	key_repeat: #sparse [Keyboard_Key]bool,

	mouse_button_went_down: #sparse [Mouse_Button]bool,
	mouse_button_went_up: #sparse [Mouse_Button]bool,
	mouse_button_is_held: #sparse [Mouse_Button]bool,

	touches: [dynamic; MAX_TOUCHES]Touch,

	// See `set_mouse_touch_emulation`.
	mouse_touch_emulation: Mouse_Touch_Emulation,

	touch_to_mouse_id: Touch_Id,

	gamepad_button_went_down: [MAX_GAMEPADS]#sparse [Gamepad_Button]bool,
	gamepad_button_went_up: [MAX_GAMEPADS]#sparse [Gamepad_Button]bool,
	gamepad_button_is_held: [MAX_GAMEPADS]#sparse [Gamepad_Button]bool,

	// Also see FONT_DEFAULT
	fonts: [dynamic]Font_Data,
	font_cache: fc.Cache,
	font_atlas_texture: Texture,
	shape_drawing_texture: Texture,

	// Calculated when `set_camera` runs, from the _LINE_NUDGE constant. This is a tiny offset
	// added when lines are drawn. It makes lines end up at the intended position in a pixel
	// perfect game. Otherwise lines may be one pixel off. This is because lines are centered around
	// the mid-point of pixels and it may not be clear which pixel that should actually cover.
	line_nudge: Vec2,

	// These `current_` are set when procs like `set_shader` etc run. When you draw more stuff, then
	// they are compared against what `current_draw_call` says. If there is a difference, then a new
	// draw call is set up.
	current_camera: Maybe(Camera),
	current_shader: Shader,
	batch_vertex_offsets: [Shader_Default_Inputs]int,
	batch_vertex_z_offset: int,
	current_scissor: Maybe(Rect),
	current_texture: Texture,
	textures: hm.Dynamic_Handle_Map(Texture_Object, Texture),
	default_texture_sampler: Texture_Sampler,
	current_render_target: Render_Target_Handle,

	// Size of `current_render_target`, or 0 when drawing to the window. Needed to build the
	// projection, and to measure Y up from the bottom of it, without asking the backend.
	current_render_target_width: int,
	current_render_target_height: int,
	current_blend_mode: Blend_Mode,

	// Recorded but not drawn yet. They all point into `vertex_buffer_cpu`.
	batch_draw_calls: [dynamic]Draw_Call,

	// The one vertices go into right now. A zeroed one means there is none.
	current_draw_call: Draw_Call,

	// Holds the constant values and textures that the draw calls point at.
	batch_arena: runtime.Arena,
	batch_allocator: runtime.Allocator,

	// Tells you which things that have changed since the current draw call was created. For example
	// if you use `set_shader` then the `.Shader` bit will be set. This information will be provided
	// to the rendering backend, so it knows what state to update.
	draw_call_changes: bit_set[Draw_Call_Change],

	view_matrix: Mat4,
	proj_matrix: Mat4,

	// `proj_matrix * view_matrix`. Set when `_update_projection_matrix` runs.
	view_projection: Mat4,

	z: f32,
	depth_test: bool,
	depth_range_min: f32,
	depth_range_max: f32,

	vertex_buffer_cpu: []u8,
	vertex_buffer_cpu_used: int,
	default_shader: Shader,

	// Time when the first call to `new_frame` happened
	start_time: time.Tick,
	prev_frame_tick: time.Tick,
	last_present_tick: time.Tick,
	fps_limit_frame_duration: time.Duration,

	// "dt"
	frame_time: f32,

	time: f64,

	// -----
	// Audio

	// ab == Audio Backend
	ab: Audio_Backend_Interface,
	ab_state: ^Audio_Backend_State,

	audio_buffers: hm.Dynamic_Handle_Map(Audio_Buffer_Object, Audio_Buffer),
	audio_voices: hm.Dynamic_Handle_Map(Audio_Voice_Object, Audio_Voice),
	sounds: hm.Dynamic_Handle_Map(Sound_Object, Sound),

	audio_streams: hm.Dynamic_Handle_Map(Audio_Stream_Data, Audio_Stream),

	audio_buses: hm.Dynamic_Handle_Map(Audio_Bus_Object, Audio_Bus),

	// Identified by AUDIO_BUS_MASTER. Does not live in `audio_buses` because it is associated with
	// the zero handle, which cannot be fetched from the handle map.
	//
	// We only use the `chunk` field of this bus when `update_audio` runs the mixer, which happens
	// in case there is no audio thread. 
	master_bus: Audio_Bus_Object,

	audio_mutex: sync.Mutex,

	audio_thread_temp_allocator_buffer: [4096]byte,
	audio_thread_temp_allocator_arena: mem.Arena,
	audio_thread_logger: runtime.Logger,
}


// Karl2D currently reports left, right, and middle mouse buttons.
// `Max` defines the upper bound of the `Mouse_Button` enum.
Mouse_Button :: enum {
	Left,
	Right,
	Middle,
	Max = 255,
}

// The maximum number of touches Karl2D tracks at once. Ten fingers, plus the one
// `set_mouse_touch_emulation` makes from the mouse.
MAX_TOUCHES :: 11

// Identifies one finger for as long as it stays on the screen. Stable from the moment the touch
// goes down until it goes up. Ids may be reused after that.
Touch_Id :: distinct u64

// Touch ID when the mouse is being used to emulate touch.
EMULATED_TOUCH_ID :: max(Touch_Id)

// When emulating mouse events using Mouse_Touch_Emulation.Touch_To_Mouse, then this signifies that
// a touch event is not associated with the mouse.
TOUCH_TO_MOUSE_ID_NONE :: max(Touch_Id) - 1

Touch :: struct {
	id: Touch_Id,

	// Measured from the top-left corner of the window, like `get_mouse_position`.
	position: Vec2,

	// How many pixels the touch moved between the previous and the current frame.
	delta: Vec2,

	// The touch started this frame.
	went_down: bool,

	// The touch ended this frame. It stays in the list for this one frame, so you can react to it.
	went_up: bool,

	// The OS threw the touch away, for example due to palm rejection or the window losing focus.
	// `went_up` is set as well, so code that doesn't care about the difference still works.
	cancelled: bool,
}

Mouse_Touch_Emulation :: enum {
	// No automatic conversion between touch and mouse events.
	None,

	// Touch events become left mouse button events. Useful for making a mouse-only game work on
	// web. This is set by default.
	Touch_To_Mouse,

	// Mouse events become touch events. Useful for testing basic touch controls on desktop.
	Mouse_To_Touch,
}

// Based on Raylib / GLFW
Keyboard_Key :: enum {
	None            = 0,

	// Numeric keys (top row)
	N0              = 48,
	N1              = 49,
	N2              = 50,
	N3              = 51,
	N4              = 52,
	N5              = 53,
	N6              = 54,
	N7              = 55,
	N8              = 56,
	N9              = 57,

	// Letter keys
	A               = 65,
	B               = 66,
	C               = 67,
	D               = 68,
	E               = 69,
	F               = 70,
	G               = 71,
	H               = 72,
	I               = 73,
	J               = 74,
	K               = 75,
	L               = 76,
	M               = 77,
	N               = 78,
	O               = 79,
	P               = 80,
	Q               = 81,
	R               = 82,
	S               = 83,
	T               = 84,
	U               = 85,
	V               = 86,
	W               = 87,
	X               = 88,
	Y               = 89,
	Z               = 90,

	// Special characters
	Apostrophe      = 39,
	Comma           = 44,
	Minus           = 45,
	Period          = 46,
	Slash           = 47,
	Semicolon       = 59,
	Equal           = 61,
	Left_Bracket    = 91,
	Backslash       = 92,
	Right_Bracket   = 93,
	Backtick        = 96,

	// Function keys, modifiers, caret control etc
	Space           = 32,
	Escape          = 256,
	Enter           = 257,
	Tab             = 258,
	Backspace       = 259,
	Insert          = 260,
	Delete          = 261,
	Right           = 262,
	Left            = 263,
	Down            = 264,
	Up              = 265,
	Page_Up         = 266,
	Page_Down       = 267,
	Home            = 268,
	End             = 269,
	Caps_Lock       = 280,
	Scroll_Lock     = 281,
	Num_Lock        = 282,
	Print_Screen    = 283,
	Pause           = 284,
	F1              = 290,
	F2              = 291,
	F3              = 292,
	F4              = 293,
	F5              = 294,
	F6              = 295,
	F7              = 296,
	F8              = 297,
	F9              = 298,
	F10             = 299,
	F11             = 300,
	F12             = 301,
	Left_Shift      = 340,
	Left_Control    = 341,
	Left_Alt        = 342,
	Left_Super      = 343,
	Right_Shift     = 344,
	Right_Control   = 345,
	Right_Alt       = 346,
	Right_Super     = 347,
	Menu            = 348,

	// Numpad keys
	NP_0            = 320,
	NP_1            = 321,
	NP_2            = 322,
	NP_3            = 323,
	NP_4            = 324,
	NP_5            = 325,
	NP_6            = 326,
	NP_7            = 327,
	NP_8            = 328,
	NP_9            = 329,
	NP_Decimal      = 330,
	NP_Divide       = 331,
	NP_Multiply     = 332,
	NP_Subtract     = 333,
	NP_Add          = 334,
	NP_Enter        = 335,
	NP_Equal        = 336,
}

// Returned as a bit_set by `get_held_modifiers`
Modifier :: enum {
	Control,
	Alt,
	Shift,
	Super,
}

MODIFIERS_NONE :: bit_set[Modifier] {}

MAX_GAMEPADS :: 4

// A value between 0 and MAX_GAMEPADS - 1
Gamepad_Index :: int

Gamepad_Axis :: enum {
	None,
	
	Left_Stick_X,
	Left_Stick_Y,
	Right_Stick_X,
	Right_Stick_Y,
	Left_Trigger,
	Right_Trigger,
}

Gamepad_Button :: enum {
	None,
	
	// DPAD buttons
	Left_Face_Up,
	Left_Face_Down,
	Left_Face_Left,
	Left_Face_Right,

	Right_Face_Up, // XBOX: Y, PS: Triangle
	Right_Face_Down, // XBOX: A, PS: X
	Right_Face_Left, // XBOX: X, PS: Square
	Right_Face_Right, // XBOX: B, PS: Circle

	Left_Shoulder,
	Left_Trigger,

	Right_Shoulder,
	Right_Trigger,

	Left_Stick_Press, // Clicking the left analogue stick
	Right_Stick_Press, // Clicking the right analogue stick

	Middle_Face_Left, // Select / back / options button
	Middle_Face_Middle, // PS button (not available on XBox)
	Middle_Face_Right, // Start
}

Event :: union {
	Event_Close_Window_Requested,
	Event_Key_Went_Down,
	Event_Key_Went_Up,
	Event_Key_Repeat,
	Event_Typed_Rune,
	Event_Mouse_Move,
	Event_Mouse_Wheel,
	Event_Mouse_Wheel_Horizontal,
	Event_Mouse_Button_Went_Down,
	Event_Mouse_Button_Went_Up,
	Event_Mouse_Teleported,
	Event_Gamepad_Button_Went_Down,
	Event_Gamepad_Button_Went_Up,
	Event_Screen_Resize,
	Event_Window_Focused,
	Event_Window_Unfocused,
	Event_Window_Scale_Changed,
	Event_Touch_Went_Down,
	Event_Touch_Moved,
	Event_Touch_Went_Up,
	Event_Touch_Cancelled,
}

Event_Key_Went_Down :: struct {
	key: Keyboard_Key,
}

Event_Key_Went_Up :: struct {
	key: Keyboard_Key,
}

// A key is being held down and the OS is auto-repeating it. Sent in addition to (not instead of)
// the initial `Event_Key_Went_Down`.
Event_Key_Repeat :: struct {
	key: Keyboard_Key,
}

// A Unicode code point was typed, taking the current keyboard layout into account. Use this for
// text input. See `get_typed_runes`.
Event_Typed_Rune :: struct {
	typed: rune,
}

Event_Mouse_Button_Went_Down :: struct {
	button: Mouse_Button,
}

Event_Mouse_Button_Went_Up :: struct {
	button: Mouse_Button,
}

Event_Gamepad_Button_Went_Down :: struct {
	gamepad: Gamepad_Index,
	button: Gamepad_Button,
}

Event_Gamepad_Button_Went_Up :: struct {
	gamepad: Gamepad_Index,
	button: Gamepad_Button,
}

Event_Close_Window_Requested :: struct {}

// Used by mouse capturing to inform us that the cursor was teleported. This is like a mouse move,
// but will not be used for calculating mouse delta movement.
Event_Mouse_Teleported :: struct {
	position: Vec2,
}

Event_Mouse_Move :: struct {
	position: Vec2,
}

// The vertical mouse wheel scrolled. `delta` is positive when scrolling up.
Event_Mouse_Wheel :: struct {
	delta: f32,
}

// The horizontal mouse wheel scrolled. `delta` is positive when scrolling right. A tilt wheel or a
// two-finger sideways swipe on a trackpad drives this one.
Event_Mouse_Wheel_Horizontal :: struct {
	delta: f32,
}

// Reports the new size of the drawable game area
Event_Screen_Resize :: struct {
	width, height: int,
}

// You can also use `k2.get_window_scale()`
Event_Window_Scale_Changed :: struct {
	scale: f32,
	screen_width: int,
	screen_height: int,
}

Event_Window_Focused :: struct {}

Event_Window_Unfocused :: struct {}

Event_Touch_Went_Down :: struct { id: Touch_Id, position: Vec2 }
Event_Touch_Moved     :: struct { id: Touch_Id, position: Vec2 }
Event_Touch_Went_Up   :: struct { id: Touch_Id, position: Vec2 }

// No position: not every platform knows where a cancelled touch was. The touch keeps the last
// position it was seen at.
Event_Touch_Cancelled :: struct { id: Touch_Id }


// Used by API builder. Everything after this constant will not be in karl2d.doc.odin
API_END :: true

// Returns true if `r` should be treated as a typed character for text input purposes. Filters out
// control characters such as Backspace, Enter, Tab, Escape and Delete. Used by the platform
// backends when producing `Event_Typed_Rune` events.
@(private="package")
is_typable_rune :: proc(r: rune) -> bool {
	return r >= 32 && r != 0x7f
}

// The number of lines `text` occupies. Used to size the text block without having to measure the
// whole thing: only the height matters for placing the block.
@(private="file", require_results)
count_text_lines :: proc "contextless" (text: string) -> int {
	lines := 1

	for c in text {
		if c == '\n' {
			lines += 1
		}
	}

	return lines
}

assert_initialized :: proc(loc := #caller_location) {
	assert(s != nil, "Call k2.init before using this Karl2D procedure", loc)
}

// Finds a currently tracked touch by id. Returns nil if the touch isn't tracked, which happens for
// example if an up/move event arrives for a touch that started before the window got focus.
@(private="package")
_find_touch :: proc(id: Touch_Id) -> ^Touch {
	for &t in s.touches {
		if t.id == id {
			return &t
		}
	}
	return nil
}

// Moves the decoder of a stream that reads from a file to `target_frame`, or to a little before
// it. Returns the frame it landed on, or -1 if it could not get there. Uses two points to zero-in
// on the correct spot in the stream, narrowing the location down.
_seek_file_stream :: proc(
	sd: ^Audio_Stream_Data,
	ab: Audio_Buffer_Object,
	target_frame: int,
) -> int {
	if sd.total_samples <= 0 {
		return -1
	}

	total_frames := sd.total_samples / ab.channels

	if total_frames <= 0 {
		return -1
	}

	file_size, file_size_err := file_seek(sd.file, 0, .End)

	if file_size_err != nil || file_size <= 0 {
		return -1
	}

	// Seeks the file to `offset` and lets the decoder find a page from there. Returns the frame the
	// decoder ends up at, or -1 if no page turned up.
	resync_at :: proc(sd: ^Audio_Stream_Data, offset: i64) -> int {
		// Ogg pages are usually 4 to 8 kilobytes, so reading this much normally turns up a page
		// right away.
		READ_SIZE :: 8192

		// A page should turn up long before this many reads. This is here so that a file that is
		// not what we think it is cannot spin forever.
		MAX_READS :: 64

		if _, seek_err := file_seek(sd.file, offset, .Start); seek_err != nil {
			return -1
		}

		sd.file_read_buf_len = 0
		sd.file_read_buf_offset = 0
		vorbis.force_resync(&sd.vorbis)

		for _ in 0..<MAX_READS {
			bytes_used, chunk, decode_err := vorbis.decode_chunk(
				&sd.vorbis,
				sd.file_read_buf[sd.file_read_buf_offset:sd.file_read_buf_len],
			)

			sd.file_read_buf_offset += bytes_used

			if len(chunk) > 0 {
				if !sd.vorbis.current_frame_valid {
					return -1
				}

				// The decoder has found a page and decoded a frame from it, so it can now say
				// where in the audio the next frame starts.
				return sd.vorbis.current_frame
			}

			if decode_err == .Need_More_Data {
				copy(
					sd.file_read_buf[:],
					sd.file_read_buf[sd.file_read_buf_offset:sd.file_read_buf_len],
				)
				sd.file_read_buf_len -= sd.file_read_buf_offset
				sd.file_read_buf_offset = 0
				space := len(sd.file_read_buf) - sd.file_read_buf_len

				if space == 0 {
					return -1
				}

				to_read := min(space, AUDIO_STREAM_READ_SIZE)
				read, read_err := file_read(
					sd.file,
					sd.file_read_buf[sd.file_read_buf_len:sd.file_read_buf_len + to_read],
				)

				if read <= 0 || read_err != nil {
					return -1
				}

				sd.file_read_buf_len += read
			} else if decode_err != .None {
				return -1
			}
		}

		return -1
	}

	// Landing this far before the wanted spot is close enough to stop looking.
	close_enough := 2 * ab.sample_rate

	// Once the two known points are this close together there is nothing to gain by narrowing
	// further: What is left decodes in well under a millisecond.
	SMALL_RANGE :: 64 * 1024

	// Cutting the range in half each time gets anywhere in a file of any size we might see well
	// inside this many tries.
	MAX_TRIES :: 40

	// The two points we know: The audio at `lo_byte` starts at `lo_frame`, and the same for `hi`.
	lo_byte, hi_byte := i64(0), file_size
	lo_frame, hi_frame := 0, total_frames

	// The best spot found so far, and where in the file it was.
	best_frame := -1
	best_byte := i64(0)

	// Where in the file the decoder was left by the most recent try.
	decoder_byte := i64(-1)

	for try in 0..<MAX_TRIES {
		if hi_byte - lo_byte <= SMALL_RANGE {
			break
		}

		guess: i64

		if try < 2 && hi_frame > lo_frame {
			// Assume the bytes are spread evenly over the audio between the two known points.
			aim := clamp(target_frame - close_enough/2, lo_frame, hi_frame)
			span := f64(hi_byte - lo_byte)
			part := f64(aim - lo_frame) / f64(hi_frame - lo_frame)
			guess = lo_byte + i64(span * part)
		} else {
			guess = lo_byte + (hi_byte - lo_byte)/2
		}

		guess = clamp(guess, lo_byte, hi_byte)
		landed := resync_at(sd, guess)
		decoder_byte = guess

		if landed < 0 {
			// No page turned up here, so there is nothing usable this far in. Look earlier.
			hi_byte = guess
			continue
		}

		if landed > target_frame {
			hi_byte = guess
			hi_frame = landed
			continue
		}

		lo_byte = guess
		lo_frame = landed

		if landed > best_frame {
			best_frame = landed
			best_byte = guess
		}

		if target_frame - landed <= close_enough {
			break
		}
	}

	if best_frame < 0 {
		return -1
	}

	// The last try usually is the best spot, since that is when we stop looking. If it isn't then
	// the decoder is somewhere else and has to be put back.
	if decoder_byte != best_byte && best_frame != resync_at(sd, best_byte) {
		return -1
	}

	return best_frame
}

// Works out how many audio frames an ogg file holds by looking at the last page in it.
_ogg_file_total_frames :: proc(f: ^File) -> int {
	// The biggest an ogg page can be. Reading this many bytes from the end of the file means we
	// are certain to see the start of the last page.
	MAX_OGG_PAGE_SIZE :: 65307

	// The smallest an ogg page header can be. Reading fewer bytes than this means there is no
	// page to find.
	MIN_OGG_PAGE_SIZE :: 27

	restore_pos, restore_pos_err := file_seek(f, 0, .Current)

	if restore_pos_err != nil {
		return 0
	}

	file_size, file_size_err := file_seek(f, 0, .End)

	if file_size_err != nil {
		return 0
	}

	read_size := min(int(file_size), MAX_OGG_PAGE_SIZE)

	if read_size < MIN_OGG_PAGE_SIZE {
		file_seek(f, restore_pos, .Start)
		return 0
	}

	if _, seek_err := file_seek(f, file_size - i64(read_size), .Start); seek_err != nil {
		file_seek(f, restore_pos, .Start)
		return 0
	}

	buf := make([]u8, read_size, frame_allocator)
	filled: int

	// A single read may hand back less than we asked for, so keep going until the buffer is full.
	for filled < read_size {
		read, read_err := file_read(f, buf[filled:])

		if read <= 0 || read_err != nil {
			break
		}

		filled += read
	}

	file_seek(f, restore_pos, .Start)

	if filled < MIN_OGG_PAGE_SIZE {
		return 0
	}

	buf = buf[:filled]

	// Walk backwards until we find a page that tells us where it ends.
	for idx := len(buf) - MIN_OGG_PAGE_SIZE; idx >= 0; idx -= 1 {
		if string(buf[idx:idx + 4]) != "OggS" {
			continue
		}

		granule, granule_ok := endian.get_u64(buf[idx + 6:idx + 14], .Little)

		if !granule_ok {
			continue
		}

		// All ones means that no packet finishes on this page, so it says nothing about the
		// length. Keep looking at earlier pages.
		if granule == max(u64) {
			continue
		}

		return int(granule)
	}

	return 0
}

// Run at the start of any drawing procedure that uses a texture. You say what texture you are going
// to draw using, and how many vertices are needed on the vertex buffer. If `vertices_needed` won't
// fit in the vertex buffer, then the batch is drawn.
//
// If the texture is different from the one previously used, then a new draw call is started. This
// is not a separate batch, but a draw call within the batch.
//
// Most drawing procs use this, even "shapes", because they are drawn using a "shape drawing
// texture".
_begin_textured_draw :: proc(tex: ^Texture_Object, vertices_needed: int) -> bool {
	if tex == nil || tex.width == 0 || tex.height == 0 {
		return false
	}

	if vertices_needed == 0 {
		return false
	}

	shader := &s.current_shader

	// Starting a draw call can pad the write position by up to one vertex, so ask for one extra.
	bytes_needed := shader.vertex_size*(vertices_needed + 1)

	if s.vertex_buffer_cpu_used + bytes_needed > len(s.vertex_buffer_cpu) {
		draw_current_batch()
	}

	changed := s.draw_call_changes

	if tex.handle != s.current_texture {
		changed += { .Textures }
	}

	if changed == {} {
		s.current_draw_call.vertex_count += vertices_needed
		return true
	}

	cur := s.current_draw_call

	if cur.vertex_count > 0 {
		append(&s.batch_draw_calls, cur)
	}

	// Vertices for different shaders can share the buffer. Each draw call therefore starts at a
	// multiple of its own vertex size. That lets the backends address it as a plain vertex index.
	if remainder := s.vertex_buffer_cpu_used % shader.vertex_size; remainder != 0 {
		s.vertex_buffer_cpu_used += shader.vertex_size - remainder
	}

	constants_data := cur.constants_data

	if .Constants in changed {
		constants_data = slice.clone(shader.constants_data, s.batch_allocator)

		for mloc, builtin in shader.constant_builtin_locations {
			constant, constant_ok := mloc.?

			if !constant_ok {
				continue
			}

			switch builtin {
			case .View_Projection_Matrix:
				if constant.size == size_of(Mat4) {
					(^Mat4)(&constants_data[constant.offset])^ = s.view_projection
				}
			}
		}
	}

	textures := cur.textures

	if .Textures in changed {
		textures = make([]Draw_Call_Texture, len(shader.texture_bindpoints), s.batch_allocator)

		def_tex_idx, has_def_tex_idx := shader.default_texture_index.?

		for bindpoint_handle, bindpoint_idx in shader.texture_bindpoints {
			bindpoint_tex: ^Texture_Object

			// The texture being drawn is ours rather than the shader's. It goes into the copy.
			if has_def_tex_idx && bindpoint_idx == def_tex_idx {
				bindpoint_tex = tex
			} else {
				bindpoint_tex = hm.get(&s.textures, bindpoint_handle)
			}

			if bindpoint_tex == nil {
				continue
			}

			textures[bindpoint_idx] = {
				handle = bindpoint_tex.rb_texture,
				sampler = _get_texture_sampler(bindpoint_tex),
			}
		}
	}

	s.current_draw_call = {
		vertex_offset = s.vertex_buffer_cpu_used,
		vertex_count = vertices_needed,
		shader = shader.handle,
		vertex_size = shader.vertex_size,
		constants = shader.constants,
		constants_data = constants_data,
		textures = textures,
		render_target = s.current_render_target,
		scissor = s.current_scissor,
		blend_mode = s.current_blend_mode,
		changed = changed,
	}

	s.current_texture = tex.handle
	s.draw_call_changes = {}
	return true
}

// Callers must run `_begin_textured_draw` first. That leaves room in the buffer and a draw call to put
// the vertex in.
batch_vertex :: proc(v: Vec2, uv: Vec2, color: Color) {
	positions := [1]Vec2 { v }
	uvs := [1]Vec2 { uv }
	batch_vertices(positions[:], uvs[:], color)
}

_update_batch_vertex_offsets :: proc() {
	shader := &s.current_shader
	s.batch_vertex_offsets = shader.default_input_offsets
	pos_offset := shader.default_input_offsets[.Position]
	s.batch_vertex_z_offset = -1

	if s.depth_test && pos_offset != -1 {
		s.batch_vertex_z_offset = pos_offset + size_of(Vec2)
	}

	input_offset: int

	for &input in shader.inputs {
		override_size := shader.input_overrides[input.register].used

		if override_size != 0 {
			for &d in s.batch_vertex_offsets {
				if d == input_offset {
					d = -1
				}
			}

			if input_offset == pos_offset && override_size > size_of(Vec2) {
				s.batch_vertex_z_offset = -1
			}
		}

		input_offset += pixel_format_size(input.format)
	}
}

batch_vertices :: proc(positions: []Vec2, uvs: []Vec2, color: Color) {
	assert(len(positions) == len(uvs))
	stride := s.current_shader.vertex_size
	template := raw_data(s.current_shader.vertex_template)
	bytes := len(positions) * stride
	assert(s.vertex_buffer_cpu_used + bytes <= len(s.vertex_buffer_cpu))
	base := ([^]u8)(raw_data(s.vertex_buffer_cpu))[s.vertex_buffer_cpu_used:]
	pos_offset := s.batch_vertex_offsets[.Position]
	uv_offset := s.batch_vertex_offsets[.UV]
	color_offset := s.batch_vertex_offsets[.Color]
	z_offset := s.batch_vertex_z_offset
	z := s.z

	#no_bounds_check for i in 0..<len(positions) {
		vertex := base[i * stride:]
		mem.copy(vertex, template, stride)

		if pos_offset != -1 {
			(^Vec2)(&vertex[pos_offset])^ = positions[i]
		}

		if z_offset != -1 {
			(^f32)(&vertex[z_offset])^ = z
		}

		if uv_offset != -1 {
			(^Vec2)(&vertex[uv_offset])^ = uvs[i]
		}

		if color_offset != -1 {
			(^Color)(&vertex[color_offset])^ = color
		}
	}

	s.vertex_buffer_cpu_used += bytes
}

_is_texture_used_in_batch :: proc(texture: ^Texture_Object) -> bool {
	if texture == nil {
		return false
	}

	for &t in s.current_draw_call.textures {
		if t.handle == texture.rb_texture {
			return true
		}
	}

	for &dc in s.batch_draw_calls {
		for &t in dc.textures {
			if t.handle == texture.rb_texture {
				return true
			}
		}
	}

	return false
}

VERTEX_BUFFER_MAX :: 1000000

MAX_MIP_LEVELS :: 16

// How much room the batch arena starts with. A draw call needs a handful of bytes for its
// textures. It only copies the constants when they actually changed. This therefore covers a frame
// with thousands of draw calls in it. The arena grows if a frame needs more.
BATCH_ARENA_BLOCK_SIZE :: 64*1024

@(private="file")
s: ^State

when ODIN_OS == .Windows {
	PLATFORM :: PLATFORM_WINDOWS
	Platform_State_Type :: Windows_State
} else when ODIN_OS == .JS {
	PLATFORM :: PLATFORM_WEB
	Platform_State_Type :: Web_State
} else when ODIN_OS == .Linux && ODIN_PLATFORM_SUBTARGET == .Android {
	PLATFORM :: PLATFORM_ANDROID
	Platform_State_Type :: Android_State
} else when ODIN_OS == .Linux {
	PLATFORM :: PLATFORM_LINUX
	Platform_State_Type :: Linux_State
} else when ODIN_OS == .Darwin {
	PLATFORM :: PLATFORM_MAC
	Platform_State_Type :: Mac_State
} else {
	#panic("Unsupported platform")
}

@(private="file")
pf :: PLATFORM

// This is here so it can be used from other files in this directory (`s.frame_allocator` can't be
// reached outside this file).
frame_allocator: runtime.Allocator

get_shader_input_default_type :: proc(name: string, type: Shader_Input_Type) -> Shader_Default_Inputs {
	if name == "position" && (type == .Vec2 || type == .Vec3) {
		return .Position
	} else if name == "texcoord" && type == .Vec2 {
		return .UV
	} else if name == "color" && type == .Vec4 {
		return .Color
	}

	return .Unknown
}

get_shader_input_format :: proc(name: string, type: Shader_Input_Type) -> Pixel_Format {
	default_type := get_shader_input_default_type(name, type)

	if default_type != .Unknown {
		switch default_type {
		// The shaders take a vec3 position, but with depth testing off we only feed it xy and let
		// the shader default z to 0. That keeps the 2D vertex at 20 bytes.
		case .Position: return s.depth_test ? .RGB_32_Float : .RG_32_Float
		case .UV: return .RG_32_Float
		case .Color: return .RGBA_8_Norm
		case .Unknown: unreachable()
		}
	}

	switch type {
	case .F32: return .R_32_Float
	case .Vec2: return .RG_32_Float
	case .Vec3: return .RGB_32_Float
	case .Vec4: return .RGBA_32_Float
	}

	return .Unknown
}

vec3_from_vec2 :: proc(v: Vec2) -> Vec3 {
	return {
		v.x, v.y, 0,
	}
}

frame_cstring :: proc(str: string, loc := #caller_location) -> cstring {
	return strings.clone_to_cstring(str, s.frame_allocator, loc)
}

@(require_results)
matrix_ortho3d_f32 :: proc "contextless" (
	left, right, bottom, top: f32,
	z_min, z_max: f32,
	clip_z_min, clip_z_max: f32,
) -> Mat4 #no_bounds_check {
	m: Mat4

	// Maps the user-facing z range onto the render backend's clip space z range. GL and D3D11
	// disagree on that range (-w..w vs 0..w), which is why this can't just be a fixed +1 like a
	// pure 2D ortho matrix would use.
	z_scale := (clip_z_max - clip_z_min) / (z_max - z_min)

	m[0, 0] = +2 / (right - left)
	m[1, 1] = +2 / (top - bottom)
	m[2, 2] = z_scale
	m[0, 3] = -(right + left)   / (right - left)
	m[1, 3] = -(top   + bottom) / (top - bottom)
	m[2, 3] = clip_z_min - z_min * z_scale
	m[3, 3] = 1

	return m
}

_update_projection_matrix :: proc() {
	w, h: int

	if s.current_render_target == RENDER_TARGET_NONE {
		w = pf.get_screen_width(s.pf_state)
		h = pf.get_screen_height(s.pf_state)
	} else {
		w = s.current_render_target_width
		h = s.current_render_target_height
	}

	clip_z_min, clip_z_max := s.rb.get_depth_clip_range()
	
	if _camera_flip_y() {
		s.proj_matrix = matrix_ortho3d_f32(
			0, f32(w), 0, f32(h),
			s.depth_range_min, s.depth_range_max,
			clip_z_min, clip_z_max,
		)
	} else {
		s.proj_matrix = matrix_ortho3d_f32(
			0, f32(w), f32(h), 0,
			s.depth_range_min, s.depth_range_max,
			clip_z_min, clip_z_max,
		)
	}

	s.view_projection = s.proj_matrix * s.view_matrix
	s.draw_call_changes += { .Constants }
}

// Returns true if the currently used camera wants the Y axis to be flipped.
_camera_flip_y :: proc() -> bool {
	if cam, cam_ok := s.current_camera.?; cam_ok {
		return cam.flip_y
	}

	return false
}

_font_render_size :: proc(font_size: f32) -> int {
	camera_zoom: f32 = 1

	if cam, cam_ok := s.current_camera.?; cam_ok && cam.zoom > 0.001 {
		camera_zoom = cam.zoom
	}

	return max(1, int(math.round(font_size * camera_zoom)))
}

_sync_font_atlas_texture :: proc() {
	cache := &s.font_cache
	tex := hm.get(&s.textures, s.font_atlas_texture)

	if tex == nil {
		s.font_atlas_texture = create_texture(cache.width, cache.height, .RGBA_8_Norm)
		return
	}

	if tex.width == cache.width && tex.height == cache.height {
		return
	}

	if _is_texture_used_in_batch(tex) {
		draw_current_batch()
	}

	rb_texture, rb_texture_ok := s.rb.create_texture(
		s.rb_state,
		cache.width,
		cache.height,
		.RGBA_8_Norm,
		1,
	)

	if !rb_texture_ok {
		log.errorf(
			"Failed creating font atlas texture with dimensions %v x %v",
			cache.width,
			cache.height,
		)
		return
	}

	s.rb.destroy_texture(s.rb_state, tex.rb_texture)
	tex.rb_texture = rb_texture
	tex.width = cache.width
	tex.height = cache.height
}

// Updates GPU-side font atlas with CPU-side changes. The font cache reports the rect that has been
// modified inside its atlas, so that the GPU-side atlas can update it.
//
// This proc is run before any draw call that depends on these glyphs is submitted.
_update_font_atlas :: proc() {
	cache := &s.font_cache

	if cache.dirty_max.x <= cache.dirty_min.x || cache.dirty_max.y <= cache.dirty_min.y {
		return
	}

	tex := hm.get(&s.textures, s.font_atlas_texture)

	if tex == nil || tex.width != cache.width || tex.height != cache.height {
		return
	}

	x := cache.dirty_min.x
	y := cache.dirty_min.y
	w := cache.dirty_max.x - x
	h := cache.dirty_max.y - y

	// We'll take the block of pixels straight from the atlas, and include the rest of each row. We
	// skip that extra data using the `pitch` parameter of `update_texture`.
	start := x + y * cache.width
	pixels := cache.pixels[start:start + (h - 1) * cache.width + w]

	r := Rect {
		f32(x),
		f32(y),
		f32(w),
		f32(h),
	}

	pitch := cache.width * size_of([4]u8)
	s.rb.update_texture(
		s.rb_state,
		tex.rb_texture,
		slice.reinterpret([]u8, pixels),
		r,
		pitch,
		0,
	)
	cache.dirty_min = { cache.width, cache.height }
	cache.dirty_max = {}
}

_ :: jpeg
_ :: bmp
_ :: png
_ :: tga

Color_F32 :: [4]f32

f32_color_from_color :: proc(color: Color) -> Color_F32 {
	return (Color_F32)(color)/255
}

color_from_f32_color :: proc(color: Color_F32) -> Color {
	return (Color)(color*255)
}

Allocator :: runtime.Allocator

FPS_LIMIT_SUPPORTED :: ODIN_OS != .JS