uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	flaot brightness = 2.0;
	final_color = texture(tex, uv) * brightness;
}
