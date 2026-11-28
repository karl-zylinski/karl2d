uniform mat4 view_projection;
uniform sampler2D tex;
uniform float zero;

struct Pair {
	float a;
	uint b;
};

const float from_int_const = 4;
const uint from_int_uint = 9;
const vec2 vec_from_ints = vec2(1, 2);

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool near(vec2 a, vec2 b) {
	return all(lessThan(abs(a - b), vec2(0.0001)));
}

bool near(vec3 a, vec3 b) {
	return all(lessThan(abs(a - b), vec3(0.0001)));
}

float takes_float(float x) {
	return x * 0.5;
}

vec3 takes_vec3(vec3 v) {
	return v + 0.5;
}

uint takes_uint(uint x) {
	return x + 1u;
}

float returns_int_as_float() {
	return 3;
}

vec2 returns_ivec_as_vec() {
	return ivec2(1, 2);
}

uvec2 returns_ivec_as_uvec() {
	return ivec2(3, 4);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
