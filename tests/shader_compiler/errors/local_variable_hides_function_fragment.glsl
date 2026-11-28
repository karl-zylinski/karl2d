uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

float brightness(vec3 c) {
	return max(c.r, max(c.g, c.b));
}

in vec2 uv;

out vec4 final_color;

void main() {
	float brightness = 2.0;
	vec4 c = texture(tex, uv);
	final_color = c * brightness(c.rgb) * brightness;
}
