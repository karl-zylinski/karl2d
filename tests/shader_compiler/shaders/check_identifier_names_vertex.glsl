uniform mat4 view_projection;
uniform float zero;
uniform vec2 cbuffer = vec2(1.0, 2.0);

struct Texture2D {
	float SamplerState;
	vec2 POSITION;
};

struct VS_INPUT {
	vec4 SV_Target;
	int TEXCOORD0;
};

const float packoffset = 3.0;

float lerp(float a, float b, float t) {
	return a + (b - a) * t * 2.0;
}

float frac(float x) {
	return x - floor(x) + 1.0;
}

float saturate(float x) {
	return clamp(x, 0.0, 2.0);
}

vec2 mul(mat2 m, vec2 v) {
	return v * m + 1.0;
}

float rsqrt(float x) {
	return 2.0 / sqrt(x);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec2 float2;

void main() {
	vec4 vertex = vec4(position, 1.0);
	uv = texcoord;
	float2 = texcoord * 2.0;
	gl_Position = view_projection * vertex;
}
