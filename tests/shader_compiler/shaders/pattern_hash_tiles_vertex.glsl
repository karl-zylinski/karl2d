uniform mat4 view_projection;
uniform float time;

uint hash(uint x) {
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}

mat2 rotate(float a) {
	float c = cos(a);
	float s = sin(a);
	return mat2(c, s, -s, c);
}

float tile_shape(vec2 q, uint kind) {
	if (kind == 0u) {
		vec2 d = abs(q) - vec2(0.22);
		return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
	}

	if (kind == 1u) {
		return length(q) - 0.28;
	}

	if (kind == 2u) {
		vec2 a = abs(q);
		return min(max(a.x - 0.32, a.y - 0.08), max(a.x - 0.08, a.y - 0.32));
	}

	return (abs(q.x) + abs(q.y) - 0.3) * 0.7071;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
