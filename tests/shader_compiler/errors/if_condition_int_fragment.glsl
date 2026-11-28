uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	int count = int(uv.x * 4.0);

	if (count) {
		final_color = vec4(1.0);
	} else {
		final_color = vec4(0.0);
	}
}
