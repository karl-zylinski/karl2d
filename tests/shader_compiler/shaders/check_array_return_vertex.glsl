uniform mat4 view_projection;
uniform float zero;

float[3] make_values(float x) {
	return float[3](x, x * 2.0, x * 3.0);
}

float[3] reversed(float v[3]) {
	return float[3](v[2], v[1], v[0]);
}

ivec2[2] make_pairs(int a) {
	ivec2 result[2];
	result[0] = ivec2(a, a + 1);
	result[1] = ivec2(a * 2, a * 3);
	return result;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
