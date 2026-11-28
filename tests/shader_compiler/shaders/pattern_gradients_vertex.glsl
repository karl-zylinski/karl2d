uniform mat4 view_projection;
uniform float time;
uniform vec3 top_color = vec3(0.1, 0.4, 0.9);
uniform vec3 bottom_color = vec3(0.95, 0.5, 0.1);
uniform float band_count = 6.0;

vec3 hue(float h) {
	vec3 k = vec3(0.0, 2.0, 4.0) / 3.0;
	return clamp(abs(mod(h * 6.0 + k * 3.0, 6.0) - 3.0) - 1.0, 0.0, 1.0);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec3 vertex_color;
out float vertex_wave;

void main() {
	uv = texcoord;
	vertex_color = mix(top_color, bottom_color, texcoord.y) * color.rgb;
	vertex_wave = texcoord.x * 4.0 + texcoord.y;
	gl_Position = view_projection * vec4(position, 1.0);
}
