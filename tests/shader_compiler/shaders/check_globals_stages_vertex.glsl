uniform mat4 view_projection;
uniform float zero;

const float scale = 2.0;
const vec3 tint = vec3(0.5, 0.25, 1.0);
const int count = 3;
const int derived = count * 2 + 1;
const float table[3] = float[](1.0, 10.0, 100.0);
const mat2 swap = mat2(0.0, 1.0, 1.0, 0.0);
const bool enabled = true;
const uint mask = 0xF0u | 0x0Fu;

float g_accum = 0.0;
int g_calls = 0;
float g_scaled = scale * 3.0;
vec3 g_color = tint * 0.5;
float g_history[4];

float shared_scale(float x) {
	return x * scale;
}

void bump() {
	g_calls += 1;
	g_accum += shared_scale(1.0);
}

void discard_if(bool b) {
	if (b) {
		discard;
	}
}

float shared_slope(float v) {
	return abs(dFdx(v));
}

vec2 vertex_side_helper(vec2 p) {
	return p * scale + vec2(derived);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec2 helped;
flat out float vertex_scaled;
flat out int vertex_calls;

int v_counter = 10;

float stage_helper(float x) {
	return x + 1.0;
}

void main() {
	uv = texcoord;
	helped = vertex_side_helper(texcoord);
	bump();
	bump();
	v_counter += g_calls;
	vertex_scaled = stage_helper(shared_scale(g_accum));
	vertex_calls = v_counter;
	gl_Position = view_projection * vec4(position, 1.0);
}
