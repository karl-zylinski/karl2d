uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void apply(inout vec4 c) {
	c *= tint;
	return c;
}

void main() {
	vec4 c = texture(tex, uv);
	apply(c);
	final_color = c;
}
