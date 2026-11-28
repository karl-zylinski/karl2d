uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

float brightness(vec3 c) {
	return max(c.r, max(c.g, c.b));
}

void main() {
	final_color = vec4(brightness(texture(tex, uv)));
}
