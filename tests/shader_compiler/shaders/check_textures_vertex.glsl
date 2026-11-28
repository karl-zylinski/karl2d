uniform mat4 view_projection;
uniform sampler2D tex;
uniform float zero;

vec4 texel(int x, int y) {
	float b = (x + y) % 2 == 0 ? 255.0 : 32.0;
	return vec4(float(x * 36), float(y * 36), b, 255.0) / 255.0;
}

bool near(vec4 a, vec4 b) {
	return all(lessThan(abs(a - b), vec4(0.002)));
}

vec2 texel_center(ivec2 t) {
	return (vec2(t) + 0.5) / 8.0;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
flat out vec4 vertex_fetch;
flat out vec4 vertex_sample;
flat out vec4 vertex_lod;
flat out ivec2 vertex_size;

void main() {
	uv = texcoord;
	vertex_fetch = texelFetch(tex, ivec2(1, 1), 0);
	vertex_sample = texture(tex, texel_center(ivec2(6, 3)));
	vertex_lod = textureLod(tex, texel_center(ivec2(2, 7)), 0.0);
	vertex_size = textureSize(tex, 0);
	gl_Position = view_projection * vec4(position, 1.0);
}
