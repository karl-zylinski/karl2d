uniform mat4 view_projection;
uniform float fzero;

struct Pair {
	float a;
	float b;
};

float sum_local(float x) {
	struct Pair {
		vec2 v;
		float w;
	};

	Pair p = Pair(vec2(x, 2.0), 3.0);
	return p.v.x + p.v.y + p.w;
}

float sum_global(float x) {
	Pair p = Pair(x, 2.0);
	return p.a + p.b;
}

float nested(float x) {
	struct Inner {
		float value;
	};

	Inner outer_value = Inner(x);
	float total = outer_value.value;

	if (x > 0.5) {
		struct Inner {
			int count;
			float value;
		};

		Inner i = Inner(int(x) + 1, 10.0 * x);
		total += float(i.count) * i.value;
	}

	for (int k = 0; k < 2; k++) {
		struct Step {
			float amount;
		};

		Step s = Step(x);
		total += s.amount;
	}

	Inner again = Inner(100.0 * x);
	return total + again.value;
}

in float from_vertex;

out vec4 final_color;

void main() {
	struct Result {
		bool ok;
		vec3 color;
		float parts[2];
	};

	Result r;
	r.ok = sum_local(fzero + 1.0) == 6.0 && sum_global(fzero + 1.0) == 3.0 && nested(fzero + 1.0) == 123.0 && from_vertex == 6.0;
	r.color = vec3(0.0, 1.0, 0.0);
	r.parts[0] = 1.0;
	r.parts[1] = 0.0;
	Result copy = r;
	final_color = copy.ok && copy.parts[0] == 1.0 ? vec4(copy.color, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
