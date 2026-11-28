uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	uint a = 3u;
	int b = -1;
	int c = a + b;
	final_color = vec4(float(c));
}
