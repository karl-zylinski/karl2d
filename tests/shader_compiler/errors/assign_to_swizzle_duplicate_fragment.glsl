in vec2 uv;
out vec4 final_color;
void main() {
	vec4 v = vec4(0.0);
	v.xx = vec2(1.0);
	final_color = v;
}
