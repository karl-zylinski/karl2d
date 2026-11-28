uniform mat4 view_projection;
uniform float zero;

const float EPSILON = 0.0001;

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

bool near(mat2 a, mat2 b) {
	return near(a[0], b[0]) && near(a[1], b[1]);
}

bool near(mat3 a, mat3 b) {
	return near(a[0], b[0]) && near(a[1], b[1]) && near(a[2], b[2]);
}

bool near(mat4 a, mat4 b) {
	return near(a[0], b[0]) && near(a[1], b[1]) && near(a[2], b[2]) && near(a[3], b[3]);
}

bool loose(mat3 a, mat3 b) {
	bool ok = true;

	for (int i = 0; i < 3; i++) {
		ok = ok && all(lessThan(abs(a[i] - b[i]), vec3(0.001)));
	}

	return ok;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
