uniform mat4 view_projection;

bool near(float a, float b) {
	return abs(a - b) < 0.01;
}

vec2 pixel() {
	return gl_FragCoord.xy;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
