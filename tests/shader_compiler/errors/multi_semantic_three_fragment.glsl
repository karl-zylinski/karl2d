in vec2 uv;
out vec4 final_color;
float a() {
	int x = 1.5;
	return 1.0;
}
float b() {
	vec3 v = vec4(1.0);
	return 1.0;
}
float c() {
	return undefined_thing;
}
void main() {
	final_color = vec4(uv, a() + b() + c(), 1.0);
}
