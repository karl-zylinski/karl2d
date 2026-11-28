uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

uniform float base_strength = 0.5;
uniform float strength = base_strength * 2.0;

in vec2 uv;

out vec4 final_color;

void main() {
	final_color = texture(tex, uv) * strength;
}
