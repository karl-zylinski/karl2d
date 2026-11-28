uniform mat4 view_projection;
uniform sampler2D tex;
uniform float fzero;

bool near(float a, float b) {
	return abs(a - b) < 0.001;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
