uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

float blend(float a, float b) {
	return a * 0.5 + b * 0.5;
}

void main() {
	float v = blend(uv.x);
	final_color = vec4(v);
}
