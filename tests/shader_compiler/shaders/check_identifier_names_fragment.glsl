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

in vec2 uv;
in vec2 float2;

out vec4 SV_Target0;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool run_cell(int cell) {
	float point = 0.25 + zero;
	float line = 0.5 + zero;
	float triangle = 0.75 + zero;
	vec4 float4 = vec4(point, line, triangle, 1.0);
	mat2 matrix = mat2(1.0 + zero, 2.0, 3.0, 4.0);
	vec3 vector = vec3(1.0 + zero);
	int string = 3 + int(zero);
	float fragment = 2.0 + zero;
	float kernel = 1.0 + zero;
	float device = 4.0 + zero;
	float constant = 5.0 + zero;
	float thread = 6.0 + zero;
	float linear = 7.0 + zero;
	float nointerpolation = 8.0 + zero;
	float groupshared = 9.0 + zero;
	float technique = 10.0 + zero;
	float pass = 11.0 + zero;
	float clip = 12.0 + zero;
	float ddx = 13.0 + zero;
	float self = 14.0 + zero;
	float main0 = 15.0 + zero;

	if (cell == 0) {
		return near(lerp(point, triangle, 0.5), 0.75) && near(frac(2.0 + point), 1.25) && near(saturate(1.0 + line), 1.5) && near(rsqrt(device), 1.0);
	}

	if (cell == 1) {
		vec2 r = mul(matrix, vec2(1.0, 1.0));
		return near(r.x, 4.0) && near(r.y, 8.0) && near(float4.y, 0.5) && near(vector.z, 1.0) && string == 3;
	}

	if (cell == 2) {
		Texture2D t = Texture2D(kernel, vec2(fragment));
		VS_INPUT v = VS_INPUT(vec4(kernel), string + 1);
		return near(t.SamplerState, 1.0) && near(t.POSITION.y, 2.0) && near(v.SV_Target.w, 1.0) && v.TEXCOORD0 == 4;
	}

	if (cell == 3) {
		float s = fragment + kernel + device + constant + thread + linear + nointerpolation + groupshared + technique + pass + clip + ddx + self + main0;
		return near(s, 117.0) && near(packoffset, 3.0) && near(cbuffer.y, 2.0);
	}

	return all(lessThan(abs(float2 - uv * 2.0), vec2(0.001)));
}

void main() {
	int cell = int(uv.x * 4.0) + int(uv.y * 4.0) * 4;
	SV_Target0 = run_cell(cell) ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
