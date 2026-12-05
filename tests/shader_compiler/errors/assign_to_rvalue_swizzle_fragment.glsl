in vec2 uv;
out vec4 final_color;
void main() {
	vec2 a = uv;
	(a + a).x = 1.0;
	final_color = vec4(a, 0.0, 1.0);
}
