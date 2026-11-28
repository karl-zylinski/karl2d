uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	vec3 rgb = texture(tex, uv);
	final_color = vec4(rgb, 1.0);
}
