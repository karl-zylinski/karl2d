uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

void split(float v, out float whole, out float part) {
	whole = floor(v);
	part = v - whole;
}

void main() {
	float whole;
	split(uv.x * 4.0, whole, 0.0);
	final_color = vec4(whole);
}
