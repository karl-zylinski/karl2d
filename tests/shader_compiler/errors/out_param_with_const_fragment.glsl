in vec2 uv;
out vec4 final_color;
const float k = 1.0;
void set(inout float x) { x = 1.0; }
void main() {
	set(k);
	final_color = vec4(uv, k, 1.0);
}
