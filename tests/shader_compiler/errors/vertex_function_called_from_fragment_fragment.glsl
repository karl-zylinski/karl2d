in vec2 uv;
out vec4 final_color;
void main() {
	final_color = vec4(uv, only_in_vertex(1.0), 1.0);
}
