in vec2 uv;
out vec4 final_color;
float c(float x);
float a(float x) { return c(x); }
float b(float x) { return a(x); }
float c(float x) { return b(x); }
void main() {
	final_color = vec4(uv, a(1.0), 1.0);
}
