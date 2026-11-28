uniform mat4 view_projection;
uniform float zero;

struct Light {
	vec3 color;
	float intensity;
};

struct Inner {
	int a;
	vec2 b;
};

struct Outer {
	Inner inner;
	float f[3];
	bool flag;
};

struct Scene {
	Light lights[2];
	int count;
	mat2 m;
};

struct Grid {
	ivec2 size;
	bvec2 wrap;
	uint cells[4];
};

const float weights[4] = float[4](0.1, 0.2, 0.3, 0.4);
const vec2 corners[] = vec2[](vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(1.0, 1.0), vec2(0.0, 1.0));
const Light default_light = Light(vec3(1.0, 0.5, 0.25), 2.0);

Light global_light = Light(vec3(0.0), 1.0);

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool near(vec2 a, vec2 b) {
	return all(lessThan(abs(a - b), vec2(0.0001)));
}

bool near(vec3 a, vec3 b) {
	return all(lessThan(abs(a - b), vec3(0.0001)));
}

float sum4(float v[4]) {
	float s = 0.0;

	for (int i = 0; i < v.length(); i++) {
		s += v[i];
	}

	return s;
}

Light make_light(float i) {
	Light l;
	l.color = vec3(i, i * 0.5, 0.0);
	l.intensity = i * 2.0;
	return l;
}

void brighten(inout Light l, float amount) {
	l.intensity += amount;
	l.color.z = amount;
}

void double_all(inout float v[4]) {
	for (int i = 0; i < 4; i++) {
		v[i] *= 2.0;
	}
}

float total_intensity(Light ls[3]) {
	return ls[0].intensity + ls[1].intensity + ls[2].intensity;
}

void set_global_light(float intensity) {
	global_light.intensity = intensity;
	global_light.color = vec3(intensity);
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
