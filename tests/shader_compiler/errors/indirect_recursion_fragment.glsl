uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;

float ping(float x);

float pong(float x) {
	return x < 0.0 ? x : ping(x - 1.0);
}

float ping(float x) {
	return pong(x * 0.5);
}

void main() {
	final_color = vec4(ping(uv.x));
}
