uniform mat4 view_projection;

const float EPSILON = 0.001;

bool near(float a, float b) {
	return abs(a - b) < EPSILON;
}

bool near(vec2 a, vec2 b) {
	return all(lessThan(abs(a - b), vec2(EPSILON)));
}

bool near(vec3 a, vec3 b) {
	return all(lessThan(abs(a - b), vec3(EPSILON)));
}

bool near(vec4 a, vec4 b) {
	return all(lessThan(abs(a - b), vec4(EPSILON)));
}

layout(location = 2) in vec3 position;
layout(location = 0) in vec2 texcoord;
layout(location = 1) in vec4 color;

out vec2 uv;
out vec3 v_pos3;
out vec4 v_col;
smooth out float v_scalar;
flat out int v_flat_id;
flat out ivec2 v_ivec;
out uvec2 v_uvec;
out vec2 v_swapped;
flat out vec3 v_flat_vec;
out float v_unused;
out vec4 v_clip;

void main() {
	int vid = gl_VertexID;
	uv = texcoord;
	v_pos3 = vec3(texcoord * 2.0, 1.0 - texcoord.x);
	v_col = color * vec4(texcoord, 0.5, 1.0);
	v_scalar = 1.0;
	v_scalar *= texcoord.y;
	v_scalar = v_scalar * 0.5 + 0.25;
	v_flat_id = vid >= 0 && vid < 64 ? 42 : 0;
	v_ivec = ivec2(7, -3);
	v_uvec = uvec2(5u, 0xFFFFFFFFu);
	v_swapped = texcoord.yx;
	v_flat_vec = vec3(0.25, 0.5, 0.75);
	v_unused = 3.0;
	gl_Position = view_projection * vec4(position, 1.0);
	v_clip = gl_Position;
}
