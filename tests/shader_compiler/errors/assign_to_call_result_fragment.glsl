in vec2 uv;
out vec4 final_color;
float f() { return 1.0; }
void main() {
	f() = 2.0;
	final_color = vec4(uv, 0.0, 1.0);
}
