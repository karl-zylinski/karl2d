uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec3 final_color;

void main() {
	final_color = texture(tex, uv).rgb;
}
