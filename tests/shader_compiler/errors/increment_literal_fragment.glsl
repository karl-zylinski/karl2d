in vec2 uv;
out vec4 final_color;
void main() {
	int i = 3++;
	final_color = vec4(uv, 0.0, 1.0);
}
