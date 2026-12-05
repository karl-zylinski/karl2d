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

in vec3 position;
in vec2 texcoord;
in vec4 color;

out float from_vertex;

void main() {
	struct Offset {
		vec3 amount;
	};

	Offset offset = Offset(vec3(0.0));
	from_vertex = sum_local(fzero + 1.0);
	gl_Position = view_projection * vec4(position + offset.amount, 1.0);
}
