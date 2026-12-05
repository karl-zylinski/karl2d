in vec2 uv;
out vec4 final_color;
void set(out float x) { x = 1.0; }
void main() {
	float a = 0.0;
	set(a + 1.0);
	final_color = vec4(uv, a, 1.0);
}
