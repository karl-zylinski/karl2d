in vec2 uv;
out vec4 final_color;
void main() {
	float arr[3];
	arr[max(3, 1)] = 1.0;
	final_color = vec4(uv, 0.0, 1.0);
}
