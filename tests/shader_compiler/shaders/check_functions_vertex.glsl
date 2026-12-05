uniform mat4 view_projection;
uniform sampler2D tex;
uniform float zero;

struct Counter {
	int count;
	float total;
};

struct Range {
	float low;
	float high;
};

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

bool near(vec2 a, vec2 b) {
	return all(lessThan(abs(a - b), vec2(0.0001)));
}

bool near(vec4 a, vec4 b) {
	return all(lessThan(abs(a - b), vec4(0.002)));
}

float later_defined(float x);
int later_int(int, int);

float uses_prototype(float x) {
	return later_defined(x) + float(later_int(2, 3));
}

float twice(float x) {
	return x * 2.0;
}

vec2 twice(vec2 x) {
	return x * 2.0 + 0.5;
}

int twice(int x) {
	return x * 2 + 1;
}

float twice(float x, float y) {
	return (x + y) * 2.0;
}

void split(float v, out float whole, out float part) {
	whole = floor(v);
	part = v - whole;
}

void increment(inout int n) {
	n++;
}

void increment(inout float n) {
	n += 1.0;
}

void scale(inout vec3 v, float s) {
	v *= s;
}

void add_to(inout float a, float b) {
	a += b;
}

void try_modify(float x) {
	x = 100.0;
}

float modify_local(float x) {
	x *= 3.0;
	return x;
}

float with_const(const float x) {
	return x + 1.0;
}

void fill(out float values[3]) {
	values[0] = 1.0;
	values[1] = 2.0;
	values[2] = 3.0;
}

float sum3(float values[3]) {
	return values[0] + values[1] + values[2];
}

Range make_range(float a, float b) {
	return Range(min(a, b), max(a, b));
}

void grow(inout Range r, float amount) {
	r.low -= amount;
	r.high += amount;
}

void count_into(inout Counter c, float v) {
	c.count++;
	c.total += v;
}

vec4 sample_at(sampler2D s, vec2 p) {
	return texture(s, p);
}

vec4 sample_twice(sampler2D s, vec2 a, vec2 b) {
	return sample_at(s, a) + sample_at(s, b);
}

float many(float a, float b, float c, float d, float e, float f, int g, int h) {
	return a + b * 2.0 + c * 3.0 + d * 4.0 + e * 5.0 + f * 6.0 + float(g * 7) + float(h * 8);
}

bool is_positive(float x) {
	return x > 0.0;
}

vec2 set_out_parts(out vec2 o) {
	o.x = 1.0;
	o.y = 2.0;
	return o * 3.0;
}

float later_defined(float x) {
	return x * 10.0;
}

int later_int(int a, int b) {
	return a * b;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
