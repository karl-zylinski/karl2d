uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void main() {
	vec4 sum = vec4(0.0);

	for (int i = 0; i < 4; i++) {
		int i = 2;
		sum += texture(tex, uv + vec2(float(i)) * 0.01);
	}

	final_color = sum * 0.25;
}
