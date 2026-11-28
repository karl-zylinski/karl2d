uniform mat4 view_projection;
uniform sampler2D tex;
uniform float time;

vec4 fetch_clamped(sampler2D s, ivec2 p) {
	ivec2 size = textureSize(s, 0);
	return texelFetch(s, clamp(p, ivec2(0), size - 1), 0);
}

vec4 bilinear(sampler2D s, vec2 p) {
	vec2 g = p * vec2(textureSize(s, 0)) - 0.5;
	ivec2 i = ivec2(floor(g));
	vec2 f = fract(g);
	vec4 a = fetch_clamped(s, i);
	vec4 b = fetch_clamped(s, i + ivec2(1, 0));
	vec4 c = fetch_clamped(s, i + ivec2(0, 1));
	vec4 d = fetch_clamped(s, i + ivec2(1, 1));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
