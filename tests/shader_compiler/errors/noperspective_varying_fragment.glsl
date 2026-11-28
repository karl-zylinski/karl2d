uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

const float strength = 0.5;

in vec2 uv;

out vec4 final_color;

void main() {
	strength = 1.0;
	final_color = texture(tex, uv) * strength;
}
