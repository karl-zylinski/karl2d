in vec2 uv;
out vec4 final_color;
void main() {
	for (int i = 0; i < 3; i++) {}
	final_color = vec4(uv, float(i), 1.0);
}
