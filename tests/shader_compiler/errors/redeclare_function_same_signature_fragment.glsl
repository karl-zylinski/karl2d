in vec2 uv;
out vec4 final_color;
float f(float x) { return x; }
float f(float y) { return y * 2.0; }
void main() {
	final_color = vec4(uv, f(1.0), 1.0);
}
