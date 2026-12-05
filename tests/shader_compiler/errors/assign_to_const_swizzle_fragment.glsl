in vec2 uv;
out vec4 final_color;
const vec4 k = vec4(1.0);
void main() {
	k.x = 2.0;
	final_color = k;
}
