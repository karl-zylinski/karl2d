uniform mat4 view_projection;
uniform float zero;
uniform float vertex_only_value;

struct Pair {
	float a;
	float b;
};

float stage_value = 3.0;
int counter = 5;

float combine(Pair p) {
	return p.a + p.b;
}

float overload(float x) {
	return x * 2.0;
}

float overload(vec2 x) {
	return x.x + x.y;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
flat out float from_vertex;

void main() {
	uv = texcoord;
	stage_value += zero;
	counter += int(zero);
	Pair p = Pair(stage_value, float(counter));
	float counter_shadow = 0.0;

	{
		float stage_value = 100.0 + zero;
		counter_shadow += stage_value;
	}

	{
		float stage_value = 1000.0 + zero;
		counter_shadow += stage_value;
	}

	from_vertex = combine(p) + overload(1.0) + overload(vec2(1.0, 2.0)) + counter_shadow + vertex_only_value;
	gl_Position = view_projection * vec4(position, 1.0);
}
