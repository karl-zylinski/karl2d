uniform mat4 view_projection;
uniform float fzero;

const vec3 base = vec3(1.0, 2.0, 3.0);
const float weights[3] = float[3](0.25, 0.5, 2.0);

bool near(float a, float b) {
	return abs(a - b) < 0.001;
}

bool near3(vec3 a, vec3 b) {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z);
}

float scaled(float x, float scale) {
	if (scale == 0.0) {
		return 0.0;
	}

	return x * scale + weights[1];
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
