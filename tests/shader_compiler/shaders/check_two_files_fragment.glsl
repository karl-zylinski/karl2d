#include "include_math.inc.glsl"
#include "include_math.inc.glsl"

#define VALUE 2.0

struct Material {
	vec4 tint;
	float strength;
};

struct Info {
	vec2 pair;
	float amount;
};

uniform Material material;
uniform float fzero;

in float vertex_value;
in float vertex_info;

out vec4 final_color;

float helper(float x) {
	return x * 10.0;
}

void main() {
	Info info = Info(vec2(1.0, 2.0 + fzero), 3.0);
	Material copy = material;
	bool ok = vertex_value == 1.0 && VALUE == 2.0 && vertex_info == 7.0 && helper(fzero + 2.0) == 20.0 && include_square(fzero + 3.0) == 9.0;
	ok = ok && info.pair.y + info.amount == 5.0 && copy.strength == 0.0 && copy.tint == vec4(0.0);

#ifdef ONLY_IN_VERTEX
	ok = false;
#endif

	final_color = ok ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0);
}
