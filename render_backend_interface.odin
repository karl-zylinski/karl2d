package karl2d

import "base:runtime"
import sc "shader_compiler"

// Used by draw calls to keep track of what things changed since the previous draw call. The render
// backend uses this to figure out what state it needs to set.
Draw_Call_Change :: enum {
	Shader,
	Constants,
	Textures,
	Render_Target,
	Scissor,
	Blend_Mode,
}

// The first draw call in a batch uses this. It means that all the state needs to be set up by the
// render backend.
DRAW_CALL_CHANGE_ALL :: ~bit_set[Draw_Call_Change]{}

Draw_Call_Texture :: struct {
	handle: Render_Backend_Texture,
	sampler: Texture_Sampler,
}

// A chunk of drawing work that shares enough state to be able to draw together. Points out the
// range in the vertex buffer that the draw call will use.
//
// The rendering backend is handed an array of these. See the `draw` proc in
// `Render_Backend_Interface`. Within that array, each draw call will have the `changed` bit_set
// filled out so that it clearly states which rendering state that the draw call needs the backend
// to update.
Draw_Call :: struct {
	// Says which part of the vertex buffer handed to `Render_Backend_Interface.draw` that this draw
	// call uess.
	vertex_offset: int,
	vertex_count: int,

	shader: Shader_Handle,
	vertex_size: int,
	constants: []Shader_Constant_Location,

	// A clone of the constants data of the shader, snapshotted at the time when the draw call was
	// created. Additionally, things like the Karl2D view-project-matrix will be filled in here.
	constants_data: []u8,
	textures: []Draw_Call_Texture,

	render_target: Render_Target_Handle,
	scissor: Maybe(Rect),
	blend_mode: Blend_Mode,

	// What fields in this draw call changed from the previous one? The backend will look at this
	// and only change GPU state that actually needs changing.
	//
	// Note: If the backend "skips" a draw call for whatever reason, then add the `changed` bit_set
	// to the one in the next draw call. That way no state setup is missed.
	changed: bit_set[Draw_Call_Change],
}

Render_Backend_State :: struct {
	last_shader_error_buffer: [4096]u8,
	last_shader_error_length: int,
}

Render_Backend_Interface :: struct #all_or_none {
	state_type: typeid,
	
	init: proc(
		s: ^Render_Backend_State,
		glue: ^Window_Render_Glue,
		swapchain_width: int,
		swapchain_height: int,
		options: Init_Options,
		allocator: runtime.Allocator,
	),

	shutdown: proc(s: ^Render_Backend_State),
	clear: proc(s: ^Render_Backend_State, render_target: Render_Target_Handle, color: Color),
	present: proc(s: ^Render_Backend_State),
	set_vsync: proc(s: ^Render_Backend_State, enabled: bool),
	
	draw: proc(s: ^Render_Backend_State, vertex_buffer: []u8, draw_calls: []Draw_Call),

	create_texture: proc(
		s: ^Render_Backend_State,
		width: int,
		height: int,
		format: Pixel_Format,
		mip_levels: int,
	) -> (
		Render_Backend_Texture,
		bool,
	),

	load_texture: proc(
		s: ^Render_Backend_State,

		// The mip levels for the texture. You can leave a slice empty to not have any data for that
		// level.
		data: [][]u8,

		width: int,
		height: int,
		format: Pixel_Format,
	) -> (Render_Backend_Texture, bool),

	update_texture: proc(
		s: ^Render_Backend_State,
		handle: Render_Backend_Texture,
		data: []u8,
		rect: Rect,
		pitch: int,
		mip_level: int,
	) -> bool,

	generate_mipmap: proc(s: ^Render_Backend_State, handle: Render_Backend_Texture) -> bool,
	destroy_texture: proc(s: ^Render_Backend_State, handle: Render_Backend_Texture),
	flip_render_textures: bool,

	create_render_texture: proc(
		s: ^Render_Backend_State,
		width: int,
		height: int,
		mip_levels: int,
	) -> (Render_Backend_Texture, Render_Target_Handle, bool),
	
	destroy_render_target: proc(s: ^Render_Backend_State, render_texture: Render_Target_Handle),
	
	shader_format: sc.Target,

	load_shader: proc(
		s: ^Render_Backend_State,
		si: sc.Shader_Info,
		inputs: []Shader_Input,
	) -> (
		handle: Shader_Handle,
		ok: bool,
	),

	destroy_shader: proc(s: ^Render_Backend_State, shader: Shader_Handle),
	read_backbuffer: proc(s: ^Render_Backend_State, pixels: []u8) -> bool,

	read_render_texture: proc(
		s: ^Render_Backend_State,
		texture: Render_Backend_Texture,
		mip_level: int,
		width: int,
		height: int,
		pixels: []f32,
	) -> bool,

	resize_swapchain: proc(s: ^Render_Backend_State, width, height: int),

	// The z range the backend's clip space uses, so the projection matrix can map the user's
	// `depth_range_min`/`depth_range_max` onto it. Called before `init`, so this must return a
	// constant and not touch any backend state.
	get_depth_clip_range: proc() -> (min: f32, max: f32),
}
