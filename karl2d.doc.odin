// This file gives an overview of the Karl2D API. It shows all procedures without their bodies.
// This file is generated from the contents of 'karl2d.odin'. It should not be compiled.
#+build ignore
package karl2d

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
) -> ^State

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
update :: proc() -> bool

// Returns `true` if the user has pressed the close button on the window, or used a key stroke such
// as ALT+F4 on Windows. The application can decide if it wants to shut down or if it wants to show
// some kind of confirmation dialogue.
//
// Called by `update`, but can be called manually if you need more control.
close_window_requested :: proc() -> bool

// Closes the window and cleans up Karl2D's internal state.
shutdown :: proc()

// Clear the "screen" with the supplied color. By default this will clear your window. But if you
// have set a Render Texture using the `set_render_texture` procedure, then that Render Texture will
// be cleared instead.
clear :: proc(color: Color)

// The library may do some internal allocations that have the lifetime of a single frame. Those
// allocations go into a Frame Allocator. This procedure empties that Frame Allocator.
//
// Called as part of `update`, but can be called manually if you need more control.
reset_frame_allocator :: proc()

// Calculates how long the previous frame took and how long it has been since the application
// started. You can fetch the calculated values using `get_frame_time` and `get_time`.
//
// Called as part of `update`, but can be called manually if you need more control.
calculate_frame_time :: proc()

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
present :: proc()

// Process all events that have arrived from the platform APIs. This includes keyboard, mouse,
// gamepad and window events. This procedure processes and stores the information that procs like
// `key_went_down` need.
//
// Called by `update`, but can be called manually if you need more control.
process_events :: proc()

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
get_events :: proc() -> []Event

// Returns how many seconds the previous frame took. Often a tiny number such as 0.016 s.
//
// This value is updated when `calculate_frame_time()` runs (which is also called by `update()`).
get_frame_time :: proc() -> f32

// Returns how many seconds has elapsed since the game started. This is a `f64` number, giving good
// precision when the application runs for a long time.
//
// This value is updated when `calculate_frame_time()` runs (which is also called by `update()`).
get_time :: proc() -> f64

// Enable or disable vertical sync. When `present` runs, vertical sync makes the game wait until the
// screen has refreshed. This avoids any "tearing" where you see two frames at once. Vertical sync
// effectively limits the framerate of your game to the refresh rate of your monitor.
//
// Vertical sync is enabled by default. It can be disabled when `init` is called using
// `options.disable_vsync = true`.
//
// WEB: Vertical sync is not possible to disable.
set_vsync :: proc(enabled: bool)

// Limit the game to not running any faster than a certain number of frames per second. Set `0` to
// disable FPS limit. The FPS limit is disabled by default. It can be set during `init` using
// `options.fps_limit`.
//
// The FPS limit is implemented by sleeping inside `k2.present()`. Since sleeps are not exact, it
// will sleep within 2 milliseconds of the target time and then "busy loop" the last 2 milliseconds.
//
// WEB: FPS limit is not available.
set_fps_limit :: proc(fps: int)

// Resize the drawing area of the window (the screen) to a new size. While the user cannot resize
// windows with `window_mode == .Windowed_Resizable`, this procedure is able to resize such windows.
set_screen_size :: proc(width: int, height: int)

// Gets the width of the drawing area within the window.
get_screen_width :: proc() -> int

// Gets the height of the drawing area within the window.
get_screen_height :: proc() -> int

// Gets the screen width and height as a 2D vector.
get_screen_size :: proc() -> Vec2

// Change the window title.
set_window_title :: proc(title: string)

// Moves the window.
//
// This does nothing for web builds.
set_window_position :: proc(x: int, y: int)

// Gets the window position in the same coordinate system used by `set_window_position`.
//
// This returns {} for web and Wayland builds.
get_window_position :: proc() -> Vec2

// Fetch the scale of the window. This usually comes from some DPI scaling setting in the OS.
// 1 means 100% scale, 1.5 means 150% etc.
//
// Karl2D does not do any automatic scaling. If you want a scaled resolution, then multiply the
// wanted resolution by the scale and send it into `set_screen_size`. You can use a camera and set
// the zoom to the window scale in order to make things the same percieved size.
get_window_scale :: proc() -> f32

// Use to change between windowed mode, resizable windowed mode and fullscreen
set_window_mode :: proc(window_mode: Window_Mode)

// Fetch the most recent window mode, set by either `init` or `set_window_mode`.
get_window_mode :: proc() -> Window_Mode

// SPECIAL PROC: Can be used before `k2.init` has been executed.
//
// Get a list of all currently connected monitors. The `id` on each `Monitor_Info` can be used with
// `set_window_monitor`.
//
// Note the allocator parameter: The returned slice is allocated and also contains `name` fields
// that are allocated.
get_monitors :: proc(allocator := context.allocator) -> []Monitor_Info

// Get the ID of the monitor that the game is currently displayed on. If the window spans several
// monitors, then the one it overlaps the most is used.
get_window_monitor :: proc() -> Monitor_Id

// Move the window to some monitor. If the game is running in fullscreen, then the fullscreen window
// will be moved and properly resized.
//
// Get a list of all monitors using `get_monitors`.
set_window_monitor :: proc(monitor: Monitor_Id)

// Sets the icon shown in the titlebar and the OS's program switcher bar. Load the image using for
// example `k2.load_image_from_file`.
//
// The data of `image` is copied, so you can destroy it after running this.
//
// On web this modifies the icon shown on the tab.
//
// Returns `true` if the icon was set.
set_window_icon :: proc(image: Image) -> bool

// Flushes the current batch. A batch consists of a number of draw calls and a vertex buffer. This
// procedure sends all that off to the rendering backend for drawing. Normally, you do not need to
// call this procedure manually. It is done automatically when `present` or `clear` run. It can also
// happen when you destroy a resource such as a texture or shader that is used in the current
// batch.
//
// All the draw calls of a batch share a vertex buffer of VERTEX_BUFFER_MAX bytes. The shader
// dictates how big a vertex is. The maximum number of vertices in a batch is therefore
// `VERTEX_BUFFER_MAX / shader.vertex_size`. Running out of room flushes the batch automatically.
draw_current_batch :: proc()

// Batch_State describes the draw calls and vertices that wait for the next flush.
Batch_State :: struct {
	// draw_count is the number of queued draw calls. A queued current draw call
	// counts as one.
	draw_count:   int,
	// vertex_count is the number of vertices in those draw calls.
	vertex_count: int,
}

// Get the draw calls and vertices waiting in the current batch. The values drop
// to zero after `draw_current_batch`, `present`, or `clear` flushes the batch.
get_batch_state :: proc() -> Batch_State

// Get the draw calls and vertices drawn since the last screen `clear`, including
// the batch that has not flushed yet. A render-target `clear` does not reset them.
get_frame_batch_state :: proc() -> Batch_State

// Reset the per-frame draw call and vertex totals. The queued batch is left
// alone, so a later `get_frame_batch_state` counts it again.
reset_frame_batch_state :: proc()

//-------//
// INPUT //
//-------//

// Returns true if a keyboard key went down between the current and the previous frame. Set when
// 'process_events' runs.
//
// If `allow_repeat` is true, then this also returns true for OS-generated key-repeat events (the
// same behavior a text editor wants when you hold down Backspace). The repeat rate and initial
// delay come from the operating system's keyboard settings.
key_went_down :: proc(key: Keyboard_Key, allow_repeat := false) -> bool

// Returns true if a keyboard key went up (was released) between the current and the previous frame.
// Set when 'process_events' runs.
key_went_up :: proc(key: Keyboard_Key) -> bool

// Returns true if a keyboard is currently being held down. Set when 'process_events' runs.
key_is_held :: proc(key: Keyboard_Key) -> bool

// Returns all the Unicode code points that were typed since the last frame, taking the current
// keyboard layout into account. Commonly used for text input fields.
//
// Warning: The returned slice is only valid during the current frame! You can make a clone of it
// using the `slice.clone` procedure (import `core:slice`).
get_typed_runes :: proc() -> []rune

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
get_touches :: proc() -> []Touch

// Controls if touches should cause mouse events, or if mouse events should cause touche events. Or
// if none of these things should happen. `k2.init` sets this to `.Touch_To_Mouse` by default so
// that desktop games have rudimentary functionality on touch screens.
//
// If your handles both touch and mouse input, then you want this set to `.None`.
set_mouse_touch_emulation :: proc(emulation: Mouse_Touch_Emulation)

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
get_held_modifiers :: proc() -> bit_set[Modifier]

// Returns true if a mouse button went down between the current and the previous frame. Specify
// which mouse button using the `button` parameter.
//
// Set when 'process_events' runs.
mouse_button_went_down :: proc(button: Mouse_Button) -> bool

// Returns true if a mouse button went up (was released) between the current and the previous frame.
// Specify which mouse button using the `button` parameter.
//
// Set when 'process_events' runs.
mouse_button_went_up :: proc(button: Mouse_Button) -> bool

// Returns true if a mouse button is currently being held down. Specify which mouse button using the
// `button` parameter. Set when 'process_events' runs.
mouse_button_is_held :: proc(button: Mouse_Button) -> bool

// Returns how many clicks the mouse wheel has scrolled between the previous and current frame.
// Positive means scrolling up.
get_mouse_wheel_delta :: proc() -> f32

// Returns how many clicks the horizontal mouse wheel has scrolled between the previous and current
// frame. Positive means scrolling right.
//
// A tilt wheel or a two-finger sideways swipe on a trackpad drives this one.
get_mouse_wheel_delta_horizontal :: proc() -> f32

// Returns the mouse position, measured from the top-left corner of the window.
get_mouse_position :: proc() -> Vec2

// Returns how many pixels the mouse moved between the previous and the current frame.
get_mouse_delta :: proc() -> Vec2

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
set_mouse_locked :: proc(locked: bool)

// Returns true if the mouse is currently locked. Note that the mouse can get unlocked by the OS,
// even though you previously called `set_mouse_locked(true)`. Therefore, it's best to check the
// current status using this procedure and then lock the mouse if needed.
is_mouse_locked :: proc() -> bool

// Returns true if a gamepad with the supplied index is connected. The parameter should be a value
// between 0 and MAX_GAMEPADS.
is_gamepad_active :: proc(gamepad: Gamepad_Index) -> bool

// Returns true if a gamepad button went down between the previous and the current frame.
gamepad_button_went_down :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool

// Returns true if a gamepad button went up (was released) between the previous and the current
// frame.
gamepad_button_went_up :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool

// Returns true if a gamepad button is currently held down.
//
// The "trigger buttons" on some gamepads also have an analogue "axis value" associated with them.
// Fetch that value using `get_gamepad_axis()`.
gamepad_button_is_held :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool

// Returns the value of analogue gamepad axes such as the thumbsticks and trigger buttons. The value
// is in the range -1 to 1 for sticks and 0 to 1 for trigger buttons.
get_gamepad_axis :: proc(gamepad: Gamepad_Index, axis: Gamepad_Axis) -> f32

// Set the left and right vibration motor speed. The range of left and right is 0 to 1. Note that on
// most gamepads, the left motor is "low frequency" and the right motor is "high frequency". They do
// not vibrate with the same speed.
set_gamepad_vibration :: proc(gamepad: Gamepad_Index, left: f32, right: f32)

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
draw_rect :: proc(rect: Rect, color: Color, origin: Vec2 = {}, rotation: f32 = 0)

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
)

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
)

// Like `draw_rect_outline` but the position and size of the rectangle come as two parameters.
draw_rect_outline_vec :: proc(
	position: Vec2,
	size: Vec2,
	thickness: f32,
	color: Color,
	placement := Outline_Placement.Inside,
	origin: Vec2 = {},
	rotation: f32 = 0,
)

// Draw a circle with a certain center and radius. Note the `segments` parameter: This circle is not
// perfect! It is drawn using a number of "cake segments".
draw_circle :: proc(center: Vec2, radius: f32, color: Color, segments := 16)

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
)

// Draws a line from `start` to `end` of a certain thickness.
draw_line :: proc(start: Vec2, end: Vec2, thickness: f32, color: Color)

// Draws a series of lines that connects the supplied points. Pass `closed = true` in order to
// make the last point return to the first one.
draw_line_strip :: proc(points: []Vec2, thickness: f32, color: Color, closed := false)

// Draws a triangle using three vertices. The order of the vertices does not matter: Clockwise and
// counter-clockwise triangles will give the same result.
draw_triangle :: proc(vertices: [3]Vec2, c: Color)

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
)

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
)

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
)

// Measures how much space some text of a certain size will use on the screen. Will use the default
// font unless you specify a custom font.
measure_text :: proc(text: string, font_size: f32, font: Font = FONT_DEFAULT) -> Vec2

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
)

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
) -> (Texture, bool) #optional_ok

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
) -> (Texture, bool) #optional_ok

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
) -> (Texture, bool) #optional_ok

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
) -> (Texture, bool) #optional_ok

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
) -> (Texture, bool) #optional_ok

// Create a texture with a mipmap from a series of images. The first image in the slice is the full
// size of the texture. That texture is referred to as "mip level 0". Each image provided after that
// is smaller than the previous, and must have a specific size. The size is given by
// `get_mip_level_width`/`get_mip_level_height`.
load_texture_from_mipmap_images :: proc(images: []Image) -> (Texture, bool) #optional_ok

// Returns true if the texture is alive and possible to use. `TEXTURE_NONE` or a destroyed texture
// will return `false`.
is_texture_valid :: proc(texture: Texture) -> bool

// Get a rectangle that spans the whole texture. Coordinates will be (x, y) = (0, 0) and size
// (w, h) = (texture_width, texture_height).
//
// Returns a zeroed rect for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_rect :: proc(texture: Texture) -> Rect

// Get the pixel width of a texture.
//
// Returns a zero width for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_width :: proc(texture: Texture) -> int

// Get the pixel height of a texture.
//
// Returns a zero height for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_height :: proc(texture: Texture) -> int

// Get the (width, height) of a texture, as a Vec2.
//
// Note that while `get_texture_width/height` returns `int`, while this procedure returns `Vec2`,
// which is `[2]f32`. In other words, this procedure gives floats instead of ints.
//
// Returns a zero Vec2 for invalid textures. For invalid textures that are not TEXTURE_NONE, an
// error is logged.
get_texture_size :: proc(texture: Texture) -> Vec2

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
) -> bool

// Generate mipmap for a texture. This requires that the texture was created with at least 2 mip
// levels. See the `mip_levels` parameter of `create_texture` and the `mip_levels` option in
// `Load_Texture_Options`.
generate_mipmap :: proc(texture: Texture) -> bool

// Given the width of the first mip level, get the width of a smaller one. The first mip level is
// equivalent to the full width of the texture.
get_mip_level_width :: proc(level_0_width: int, mip_level: int) -> int

// Given the height of the first mip level, get the height of a smaller one. The first mip level is
// equivalent to the full height of the texture.
get_mip_level_height :: proc(level_0_height: int, mip_level: int) -> int

// Tells you how many images a full mipmap chain can maximally contain.
get_max_mip_levels :: proc(width: int, height: int) -> int

// How many mipmap levels a texture was created with.
get_texture_mip_levels :: proc(texture: Texture) -> int

// Destroy a texture, freeing up any memory it has used on the GPU.
destroy_texture :: proc(texture: Texture)

// Controls how a texture should be filtered. You can choose "point" or "linear" filtering. Which
// means "pixly" or "smooth". This filter will be used for up and down-scaling as well as for mipmap
// scaling. If you want to control up-, down- and mipmap-scaling separately, then use
// `set_texture_sampler`.
set_texture_filter :: proc(t: Texture, filter: Texture_Filter)

// The the texture wrap mode of the texture. This controls what happens if you try to draw pixels
// from an area that falls outside the texture. For example, if you supply a `source` rect to the
// `draw_texture_rect` procedure that is bigger than the texture, then the wrapping mode decides how
// that is handled.
//
// This sets the same texture wrap mode in both the X and Y direction of the texture. If you use the
// more advanced `set_texture_sampler` procedure, then you can control the directions separately.
set_texture_wrap :: proc(texture: Texture, wrap: Texture_Wrap)

// Set the sampler to use for this texture. The sampler contains information about how to filter and
// wrap the texture. Any `draw_texture_*` calls after this will use these settings. You can change
// the settings after a `draw_texture_*` call, the sampler is copied into the queued draw call.
//
// This is an "advanced" version of `set_texture_filter` and `set_texture_wrap`. Using it you can
// set wrap settings in x and y direction separately. You can also set filtering options for both
// scaling up and scaling down.
//
// Pass `nil` to make the texture use the default sampler, see `set_default_texture_sampler`.
set_texture_sampler :: proc(texture: Texture, sampler: Maybe(Texture_Sampler))

// Returns the sampler a texture would use if it was drawn right now.
get_texture_sampler :: proc(texture: Texture) -> Texture_Sampler

// Set the default texture sampler that is used when the sampler of a texture hasn't been overridden
// using `set_texture_filter`, `set_texture_wrap` or `set_texture_sampler`.
//
// If you run `set_texture_sampler(tex, nil)`, then the texture will use this sampler.
set_default_texture_sampler :: proc(sampler: Texture_Sampler)

// Return the default texture sampler. It gets a default value during `init`, but may after that
// have been changed using `set_default_texture_sampler`.
get_default_texture_sampler :: proc() -> Texture_Sampler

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
) -> (Image, bool) #optional_ok

// Like `load_image_from_file` but take an slice of bytes instead of a filename.
load_image_from_bytes :: proc(
	bytes: []u8,
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> (Image, bool) #optional_ok

// Load the current contents of the screen into an image. This will ask the GPU to read back the
// contents. It may not be particulary fast. It can be used to create "screenshots".
//
// This will cause the current batch to be drawn before the screen is read.
//
// The image is allocated using `allocator`, destroy it using `destroy_image`.
load_image_from_screen :: proc(allocator := context.allocator) -> (Image, bool) #optional_ok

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
) -> (Image, bool) #optional_ok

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
) -> Image

// Destroy an image previously loaded using `create_image`, `load_image_from_file` or
// `load_image_from_bytes`. You can also just delete `img.pixels` yourself.
destroy_image :: proc(img: Image, allocator := context.allocator)

// Get a single pixel color from the image, at position (x, y).
image_get_pixel :: proc(img: Image, x: int, y: int) -> Color

// Set a single pixel color at position (x, y).
image_set_pixel :: proc(img: Image, x: int, y: int, color: Color)

// Fill the entire image with a color
image_fill :: proc(img: Image, color: Color)

// Fill a rectangle within the image with a color. The origin of the image is the upper-left corner.
image_fill_rect :: proc(img: Image, rect: Rect, color: Color)

// Copy the image `src` into `dst` at position `dst_pos`.
image_blit :: proc(dst: Image, dst_pos: Vec2, src: Image)

// Copy a part of image `src` into `dst`. The part of `src` is defined by `src_rect`. The position
// in `dst` is `dst_pos`.
image_blit_rect :: proc(dst: Image, dst_pos: Vec2, src: Image, src_rect: Rect)

// Copy a part of image `src` into `dst`. The part of `src` is defined by `src_rect` and it will be
// copied into `dst` as defined by `dst_rect`. This will rescale the image (point filtering) if
// `dst_rect` and `src_rect` differ in size.
image_blit_fit :: proc(dst: Image, dst_rect: Rect, src: Image, src_rect: Rect)

// Get the full rectangle that spans the image.
get_image_rect :: proc(img: Image) -> Rect

// Save an image to a file on disk. Choose the file format (PNG, JPG etc) using `format`.
//
// The extension of `filename` is irrelevant. `format` is always used.
save_image_to_file :: proc(
	img: Image,
	filename: string,
	format: Image_File_Format,
	temp_allocator := context.temp_allocator,
) -> bool

// Save an image to a byte slice. Choose format using `format`. The byte slice is a complete image
// that could be written straight to a file on disk.
save_image_to_bytes :: proc(
	img: Image,
	format: Image_File_Format,
	allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> ([]u8, bool) #optional_ok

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
)

// Returns how many seconds long this audio clip is. Returns `0` if the audio clip has been
// destroyed.
get_audio_clip_duration :: proc(clip: Audio_Clip) -> f32

// How many playing instances there are of this clip. Useful for limiting how many overlapping
// sounds you start from the same clip. This counts playback started both using `play_audio_clip`
// and `play_sound`. Paused sounds are also included, this procedures counts how many times an audio
// clip is referenced in the mixer.
count_audio_clip_instances :: proc(clip: Audio_Clip) -> int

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
) -> Sound

// Destroy a Sound previously created using `create_sound`. This does not destroy the Audio_Clip
// that was used to create the Sound.
//
// Note: Running `destroy_audio_clip` will destroy all sounds that reference that audio clip.
destroy_sound :: proc(sound: Sound)

// Play a Sound. It will be played with the settings of the sound. The settings come from both 
// `create_sound` as well as any changes that come from `set_sound_xxx`.
//
// A Sound that is already playing will restart.
play_sound :: proc(sound: Sound)

// Stop a playing Sound. This will remove its playback state from the mixer. It'll remember the last
// settings it was played with for when `play_sound` runs again.
stop_sound :: proc(sound: Sound)

// Pauses a playing sound. Use `play_sound` to resume. You can check the paused state using
// `sound_is_paused`, or check if a sound is playing and non-paused using `sound_is_playing`.
pause_sound :: proc(sound: Sound)

// Returns true if the sound is playing. Returns false if the sound is paused.
sound_is_playing :: proc(sound: Sound) -> bool

// Returns true if the sound is currently playing, but it is in a paused state.
sound_is_paused :: proc(sound: Sound) -> bool

// Set the volume of a sound. Range: 0 to 1.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_volume :: proc(sound: Sound, volume: f32)

// Set the pan of a sound. Range: -1 to 1, where -1 is full left, 0 is center and 1 is full right.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_pan :: proc(sound: Sound, pan: f32)

// Set the pitch of a sound. Range: 0.01 and up, where 1 is the default. Pitch 2 makes the sound
// play twice as fast, which also makes it sound higher pitched.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_pitch :: proc(sound: Sound, pitch: f32)

// Move the sound to another spot in its audio. `seconds` is measured from the start of the audio.
// Use `get_sound_duration` to find out how long the sound is.
//
// The seek will happen during the next mixing pass. It happens by quickly fading out the sound,
// moving to the new position and then fading it back in. This avoids any pops in the sound due to
// audio wave discontinuities.
//
// If you set the time for a non-playing or paused sound, then they will start from there when
// played.
set_sound_time :: proc(sound: Sound, seconds: f32)

// Get how far into its audio the sound currently is, in seconds. A looping sound goes back to 0
// each time it starts over. Returns 0 if the sound doesn't exist.
get_sound_time :: proc(sound: Sound) -> f32

// Get the duration of the sound's audio, in seconds. Use it together with `get_sound_time` to show
// how far into a sound you are. Returns 0 if the sound doesn't exist.
get_sound_duration :: proc(sound: Sound) -> f32

// Make a sound loop when it reaches the end.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_loop :: proc(sound: Sound, loop: bool)

// Route a sound into an audio bus. Pass `AUDIO_BUS_MASTER` for the master bus.
//
// Affects a playing Sound, but is also remembered for the next time the sound is played.
set_sound_bus :: proc(sound: Sound, bus: Audio_Bus)

// Returns how many `Sound` objects there are that refer to the same audio clip.
count_sounds_from_clip :: proc(clip: Audio_Clip) -> int

// Load an audio file from disk. Returns an `Audio_Clip` which can be played using `play_audio_clip`
//
// Supports WAV and OGG files.
//
// The second return value is `true` if the audio clip was loaded correctly. It's optional to
// handle this error, it will also be logged. In case of failure, the returned `Audio_Clip` will
// still be possible to use, but it won't play anything.
load_audio_clip_from_file :: proc(filename: string) -> (Audio_Clip, bool) #optional_ok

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
load_audio_clip_from_bytes :: proc(bytes: []u8) -> (Audio_Clip, bool) #optional_ok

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
) -> (Audio_Clip, bool) #optional_ok

// Destroy an audio clip previously loaded using `load_audio_clip_from_xxx`. Stops any currently
// playing instances of this clip. Destroys `Sound`s created using `create_sound` that use this clip
destroy_audio_clip :: proc(clip: Audio_Clip)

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
) -> (Audio_Stream, bool) #optional_ok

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
) -> (Audio_Stream, bool) #optional_ok

// Destroy an audio stream previously loaded using `load_audio_stream_from_file` or
// `load_audio_stream_from_bytes`. This cleans up some internal state and closes file handles.
//
// If you created the stream using `load_audio_stream_from_bytes`, then this procedure will NOT
// deallocate the bytes that you sent into that procedure.
destroy_audio_stream :: proc(stream: Audio_Stream)

// Streams in new audio data from the audio stream. You need to call this regularly for the stream
// to not run out of data.
//
// THREAD SAFE: One thread per stream may call this. That way you can create a "music thread" that
// is immune to both in-game stalls and external stalls, such as the window being moved.
update_audio_stream :: proc(stream: Audio_Stream)

// Start playing an audio stream. If the stream is already playing, then it is restarted. If it is
// paused, then it continues playing.
//
// An audio stream can only be played once at a time, since the stream contains the decoder state.
//
// Don't forget to call `update_audio_stream` every frame in order to stream in new data.
play_audio_stream :: proc(stream: Audio_Stream)

// Pause an audio stream previously started using `play_audio_stream`. Resume it using
// `play_audio_stream`.
pause_audio_stream :: proc(stream: Audio_Stream)

// Stop an audio stream previously started using `play_audio_stream`. This will rewind the audio
// stream to the start. Stopping a paused stream silently rewinds it to the start.
stop_audio_stream :: proc(stream: Audio_Stream)

// Returns true if the audio stream is currently playing. Returns false if it is paused.
audio_stream_is_playing :: proc(stream: Audio_Stream) -> bool

// Returns true if the audio stream is paused. A stopped audio stream is not paused.
audio_stream_is_paused :: proc(stream: Audio_Stream) -> bool

// Set the volume of an audio stream. Range: [0, 1].
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_volume :: proc(stream: Audio_Stream, volume: f32)

// Set the pan of an audio stream. Range [-1, 1].
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_pan :: proc(stream: Audio_Stream, pan: f32)

// Set the pitch of an audio stream. Range is `[0.01, inf)`.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_pitch :: proc(stream: Audio_Stream, pitch: f32)

// Sets a stream to loop back to the start when it finishes playing.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_loop :: proc(stream: Audio_Stream, loop: bool)

// Move the stream to some other bus. The bus may have playback settings of its own that are then
// applied to the stream.
//
// Affects a playing stream and is remembered for future playback.
set_audio_stream_bus :: proc(stream: Audio_Stream, bus: Audio_Bus)

// Move the stream to another spot in its audio. `seconds` is measured from the start of the
// streamed file. Use `get_audio_stream_duration` to find out how long the sound is.
//
// If you set the time while a stream is paused or stopped, then it will start from that time when
// played.
set_audio_stream_time :: proc(stream: Audio_Stream, seconds: f32)

// Get how far into the streamed file the stream currently is playing from, in seconds. A looping
// stream goes back to 0 each time it starts over.
//
// If you use `set_audio_stream_time` but the audio streaming system hasn't had time to seek to that
// time yet, then that time will still be reported as the "current" time.
get_audio_stream_time :: proc(stream: Audio_Stream) -> f32

// Returns how many seconds long the streamed file is.
get_audio_stream_duration :: proc(stream: Audio_Stream) -> f32

// Create an audio bus: A group of sounds that are mixed together before they reach the master bus.
// Route sounds into it using `set_sound_bus`, or the `bus` parameter of `play_audio_clip` or
// `set_audio_stream_bus`.
//
// A new bus has volume 1, pan 0 and no effect. That makes it a passthrough: Playing a sound on a
// fresh bus sounds exactly like playing it on the master bus, until you change something.
create_audio_bus :: proc() -> Audio_Bus

// Destroy an audio bus. Everything playing on this bus will start playing on the master bus.
destroy_audio_bus :: proc(bus: Audio_Bus)

// Set the volume of an audio bus. Range: 0 to 1. Everything mixed into the bus is scaled by this.
//
// This works on `AUDIO_BUS_MASTER` as well, which is how you set the master volume of your game.
set_audio_bus_volume :: proc(bus: Audio_Bus, volume: f32)

// Set the pan of an audio bus. Range: -1 to 1, where -1 is full left, 0 is center and 1 is full
// right.
//
// This is a balance control: It turns the opposite side down. The pan of a sound works
// differently: It moves the sound between the left and right speakers while keeping the overall
// loudness the same. A bus is already a finished stereo mix, and a bus at pan 0 has to leave it
// exactly as it is.
set_audio_bus_pan :: proc(bus: Audio_Bus, pan: f32)

// Set an effect to run on everything that is mixed into the bus. This is how you apply your own
// audio processing, such as a filter, to a whole group of sounds at once.
//
// `user_data` is handed to the effect when it runs. Put whatever state your effect needs there:
// The effect is called once per mixed chunk, so anything it wants to remember between the chunks
// has to live in `user_data`. Pass `nil` as `effect` to remove the effect.
//
// See `Audio_Effect_Proc` for what the effect is given and what it is allowed to do.
set_audio_bus_effect :: proc(bus: Audio_Bus, effect: Audio_Effect_Proc, user_data: rawptr = nil)

// This procedure runs the audio mixer and does some audio housekeeping. For platforms that have an
// audio thread, the mixer does not run here, it is run from those threads instead.
//
// This procedure is run automatically by `update`. You normally don't have to call it.
//
// Note that you should always call this once a frame, be it through `update` or manually. It is
// responsible for removing voices (the playback state of clips, sounds and streams) that have
// finished playing.
update_audio :: proc()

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
) -> (Render_Texture, bool) #optional_ok

// Destroy a Render_Texture previously created using `create_render_texture`.
destroy_render_texture :: proc(render_texture: Render_Texture)

// Make all rendering go into a texture instead of onto the screen. Create the render texture using
// `create_render_texture`. Pass `nil` to resume drawing onto the screen.
set_render_texture :: proc(render_texture: Maybe(Render_Texture))

//-------------//
// MATHEMATICS //
//-------------//

// Returns true if rectangles `a` and `b` are overlapping.
rect_overlapping :: proc(a: Rect, b: Rect) -> bool

// Returns the overlap of rectangle `a` and `b`. The second return value is `false` if no overlap
// was found, `true` otherwise.
rect_overlap :: proc(a: Rect, b: Rect) -> (Rect, bool)

// Return true if `point` is inside `rect`.
point_in_rect :: proc(point: Vec2, rect: Rect) -> bool

// Returns the mid-point of a rectangle.
//
// Useful when for passing as `origin` to drawing procedures, especially when you want the
// drawn thing to rotate around its center.
rect_middle :: proc(r: Rect) -> Vec2

rect_center :: rect_middle
rect_centre :: rect_middle

// Combine a position and a size into a rectangle.
rect_from_pos_size :: proc(pos: Vec2, size: Vec2) -> Rect

// Get the top left corner of a rectangle.
rect_top_left :: proc(r: Rect) -> Vec2

// Get the top middle point of a rectangle. That is, the mid-point between the top left and top
// right corners.
rect_top_middle :: proc(r: Rect) -> Vec2

// Get the top right corner of a rectangle.
rect_top_right :: proc(r: Rect) -> Vec2

// Get the bottom left corner of a rectangle.
rect_bottom_left :: proc(r: Rect) -> Vec2

// Get the bottom middle point of a rectangle. That is, the mid-point between the bottom left and
// bottom right corners.
rect_bottom_middle :: proc(r: Rect) -> Vec2

// Get the bottom right corner of a rectangle.
rect_bottom_right :: proc(r: Rect) -> Vec2

// Get the left middle point of a rectangle. That is, the mid-point between the top left and bottom
// left corners.
rect_left_middle :: proc(r: Rect) -> Vec2

// Get the right middle point of a rectangle. That is, the mid-point between the top right and
// bottom right corners.
rect_right_middle :: proc(r: Rect) -> Vec2

// Make a rectangle smaller by `x` pixels in the horizontal direction and `y` pixels in the vertical
rect_shrink :: proc(r: Rect, x: f32, y: f32) -> Rect

// Make a rectangle bigger by `x` pixels in the horizontal direction and `y` pixels in the vertical.
rect_expand :: proc(r: Rect, x: f32, y: f32) -> Rect

// Cut off `h` pixels from the top of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added above the cut part.
rect_cut_top :: proc(r: ^Rect, h: f32, m: f32) -> Rect

// Cut off `h` pixels from the bottom of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added below the cut part.
rect_cut_bottom :: proc(r: ^Rect, h: f32, m: f32) -> Rect

// Cut off `w` pixels from the left of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added to the left of the cut part.
rect_cut_left :: proc(r: ^Rect, w: f32, m: f32) -> Rect

// Cut off `w` pixels from the right of `r`. `r` is modified. The cut off part is returned.
// `m` is the margin added to the right of the cut part.
rect_cut_right :: proc(r: ^Rect, w: f32, m: f32) -> Rect

// Split `r` in half horizontally. Split at position `x`, offset by margin `m`. Returns the left and
// right result of the split.
rect_split_left :: proc(
	r: Rect,
	x: f32,
	m: f32,
) -> (left: Rect, right: Rect)

// Split `r` in half vertically. Split at position `y`, offset by margin `m`. Returns the top and
// bottom result of the split.
rect_split_top :: proc(
	r: Rect,
	y: f32,
	m: f32,
) -> (top: Rect, bottom: Rect)

// Split `r` in half horizontally. Split at position `x`, offset by margin `m`. Returns the left and
// right result of the split.
rect_split_right :: proc(
	r: Rect,
	x: f32,
	m: f32,
) -> (left: Rect, right: Rect)

// Split `r` in half vertically. Split at position `y`, offset by margin `m`. Returns the top and
// bottom result of the split.
rect_split_bottom :: proc(
	r: Rect,
	y: f32,
	m: f32,
) -> (top: Rect, bottom: Rect)

// Rotate 2D vector `v` by `angle_radians` radians around the origin (0, 0).
//
// If you need to rotate around a point that is not the origin, then you can first subtract the
// point from `v`, then rotate and then add the point back to the result.
rotate :: proc(v: Vec2, angle_radians: f32) -> Vec2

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
) -> (Font, bool) #optional_ok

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
) -> (Font, bool) #optional_ok

// Like `load_dynamic_font_from_bytes`, but reads a file from disk using a filename.
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_dynamic_font_from_file :: proc(
	filename: string,
	options: Font_Options = {},
) -> (Font, bool) #optional_ok

// Load a TTF font stored in `data` as a dynamic font. This means that an atlas will be dynamically
// built as you draw characters using this font.
//
// The second return value is `true` if the font was loaded correctly. It's optional to handle this
// error, it will also be logged. In case of failure, the returned `Font` will still be possible to
// use, but text drawn with it uses the default font.
load_dynamic_font_from_bytes :: proc(
	data: []u8,
	options: Font_Options = {},
) -> (Font, bool) #optional_ok

// Destroy a font previously loaded using `load_font_from_file` or `load_font_from_bytes`.
destroy_font :: proc(font: Font)

//---------//
// CURSORS //
//---------//

// Sets the cursor, either to one the operating system provides or to one made with
// `create_custom_cursor`. `set_cursor(.Default)` goes back to the normal OS cursor.
set_cursor :: proc(cursor: Cursor)

// Create a cursor from an image. `hotspot` is the position within the image that points at things,
// in physical pixels.
//
// The cursor does not need `image` after it is created. You may destroy it.
//
// The second return value is `true` if the cursor was created correctly. It's optional to handle
// this error, it will also be logged. In case of failure, the returned `Custom_Cursor` will still
// be possible to use, but setting it leaves the cursor as it is.
create_custom_cursor :: proc(image: Image, hotspot: [2]int) -> (Custom_Cursor, bool) #optional_ok

// Destroy a cursor previously created using `create_custom_cursor`. If it is the cursor currently
// on screen then Karl2D will restore the default OS cursor.
destroy_custom_cursor :: proc(custom_cursor: Custom_Cursor)

// Hide or show the mouse cursor. The cursor may get shown again if the window loses focus.
// Therefore, it's often best to use `is_cursor_hidden` to check the current status and use this
// procedure to hide the cursor as needed.
//
// This call does not lock the mouse within the window, do that using a separate call to
// `set_mouse_locked`.
set_cursor_hidden :: proc(hidden: bool)

// Returns true if the cursor is hidden. The cursor may get re-shown by the OS, for example when the
// window loses focus. Therefore, this procedure may return false even though you've hidden the
// cursor previously. It should always reflect the true hide-state of the cursor.
is_cursor_hidden :: proc() -> bool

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
) -> (Compiled_Shader, []Shader_Compile_Error, bool)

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
) -> (Compiled_Shader, []Shader_Compile_Error, bool)

// For getting a string containing all shader compile errors.
format_shader_compile_errors :: proc(
	errors: []Shader_Compile_Error,
	heading: string,
	allocator := context.temp_allocator,
) -> string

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
) -> (Shader, Load_Shader_Error, bool)

Load_Shader_Error :: string

Shader_Input_Format :: struct {
	name: string,
	format: Pixel_Format,
}

// Destroy a shader previously loaded using `load_shader`
destroy_shader :: proc(shader: Shader)

// Fetches the shader that Karl2D uses by default.
get_default_shader :: proc() -> Shader

// The supplied shader will be used for subsequent drawing. Return to the default shader by calling
// `set_shader(nil)`.
set_shader :: proc(shader: Maybe(Shader))

// Set the value of a constant (also known as uniform in OpenGL). Look up shader constant locations
// (the kind of value needed for `loc`) by running `loc := shader.constant_lookup["constant_name"]`.
set_shader_constant :: proc(shd: Shader, loc: Shader_Constant_Location, val: any)

// Set a shader to use a specific texture. Look up the bindpoint using the `texture_lookup` field
// inside the `Shader` object.
//
// You don't need to call this when drawing normal textures. It's for advanced usage where you have
// multiple textures as inputs to a shader. For normal texture drawing, use `draw_texture_*`.
set_shader_texture :: proc(shd: Shader, bindpoint: int, texture: Texture)

// Sets the value of a shader input (also known as a shader attribute). There are three default
// shader inputs known as position, texcoord and color. If you have shader with additional inputs,
// then you can use this procedure to set their values. This is a way to feed per-object data into
// your shader.
//
// `input` should be the index of the input and `val` should be a value of the correct size.
//
// You can modify which type that is expected for `val` by passing a custom `input_formats` when
// you load the shader.
override_shader_input :: proc(shader: Shader, input: int, val: any)

// Returns the number of bytes that a pixel in a texture uses.
pixel_format_size :: proc(f: Pixel_Format) -> int

//-------------------------------//
// CAMERA AND COORDINATE SYSTEMS //
//-------------------------------//

// Make Karl2D use a camera. Return to the "default camera" by passing `nil`. All drawing operations
// will use this camera until you again change it.
set_camera :: proc(camera: Maybe(Camera))

// Transform a point `pos` that lives on the screen into the camera's coordinates.
//
// Example: Bringing the mouse position into the coordinate space of a camera:
//
//// world_mouse_pos := k2.screen_to_camera(k2.get_mouse_position(), world_camera)
screen_to_camera :: proc(pos: Vec2, camera: Camera) -> Vec2

// Transform a point `pos` that lives in the camera's coordinates to a point on the screen. This can
// be useful when you need to compare such a position to a screen-space point.
camera_to_screen :: proc(pos: Vec2, camera: Camera) -> Vec2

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
camera_view_matrix :: proc(c: Camera) -> Mat4

// The inverse of `camera_view_matrix`. It undoes the camera instead of applying it.
camera_inverse_view_matrix :: proc(c: Camera) -> Mat4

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
make_karl2d_icon :: proc(size: int, allocator := context.allocator) -> Image

// Makes a Karl2D logo that says KARL2D. It will be `width*width/3` pixels. It is created from pixel
// art that is 30x10 pixels large. So a width that is divisible by 30 is recommended.
//
// Use `destroy_image` when you no longer need the image.
make_karl2d_logo :: proc(width: int, allocator := context.allocator) -> Image

// Choose how drawn colors are mixed with what is already drawn. The default is .Alpha.
set_blend_mode :: proc(mode: Blend_Mode)

// Make everything outside of the screen-space rectangle `scissor_rect` not render. Disable the
// scissor rectangle by running `set_scissor_rect(nil)`.
set_scissor_rect :: proc(scissor_rect: Maybe(Rect))

// Set the z used by draws that happen after this call. Only has an effect when `depth_test` was
// enabled in `Init_Options`. Higher z ends up in front. Unlike `set_blend_mode` and
// `set_scissor_rect`, this never starts a new draw call: the z is stored in each vertex rather
// than being part of a draw call's settings, so it's fine to call this before every draw.
set_z :: proc(z: f32)

// Get the z previously set with `set_z`. Defaults to 0.
get_z :: proc() -> f32

// Restore the internal state using the pointer returned by `init`. Useful after reloading the
// library (for example, when doing code hot reload).
set_internal_state :: proc(state: ^State)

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
open_url :: proc(url: string) -> Open_URL_Error

//--------------//
// EXPERIMENTAL //
//--------------//
//
// These procedures are experimental and may not stay.

// The witdth a button drawn using `ui_button` will have
ui_button_width :: proc(text: string, button_height: f32) -> f32

// Experimental UI button. Returns true if the button was pressed. `r` is in the space of whatever
// camera is currently set (see `set_camera`), same as any other drawing call.
//
// A left click presses it, and so does a tap, so it works on a touch screen with no mouse at all.
//
// Mainly used by the samples in order to create the "Source" button. As this is experimental, you
// are probably better off copying this procedure to your own code and modifying it, rather than
// using it as-is.
ui_button :: proc(r: Rect, text: string) -> bool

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

color_alpha :: proc(c: Color, a: u8) -> Color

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

	// Draw calls and vertices flushed since the last `clear`. They back
	// `get_frame_batch_state`.
	frame_draw_count: int,
	frame_vertex_count: int,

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
