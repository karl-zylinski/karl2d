uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	if (uv < vec2(0.5)) {
		final_color = vec4(1.0);
	} else {
		final_color = vec4(0.0);
	}
}
