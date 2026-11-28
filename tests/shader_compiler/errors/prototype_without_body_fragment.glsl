uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

vec3 tone_map(vec3 c);

void main() {
	final_color = vec4(tone_map(texture(tex, uv).rgb), 1.0);
}
