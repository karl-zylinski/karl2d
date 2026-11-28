#define PI 3.14159265
#define TWO_PI (2.0 * PI)
#define SQUARE(x) ((x) * (x))
#define LERP(a, b, t) mix(a, b, t)
#define ADD3(a, b, c) (SQUARE(a) + (b) + (c))
#define GREEN vec4(0.0, 1.0, 0.0, 1.0)
#define ENABLED

#ifdef ENABLED
#define CHOSEN 7
#else
#define CHOSEN 8
#endif

#ifndef MISSING
#define FALLBACK 3
#endif

#ifdef MISSING
this text is never compiled
#endif

#define TEMPORARY 5
#undef TEMPORARY
#define TEMPORARY 6

#define LONG_SUM(a, b) \
	((a) + \
	(b))

uniform mat4 view_projection;
uniform float zero;

bool near(float a, float b) {
	return abs(a - b) < 0.001;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;

void main() {
	uv = texcoord;
	gl_Position = view_projection * vec4(position, 1.0);
}
