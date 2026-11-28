#include "include_math.inc.glsl"

#define VALUE 1.0
#define ONLY_IN_VERTEX 4.0

struct Material {
	vec4 tint;
	float strength;
};

struct Info {
	float amount;
};

uniform mat4 view_projection;
uniform Material material;
uniform float fzero;

in vec3 position;
in vec2 texcoord;
in vec4 color;

out float vertex_value;
out float vertex_info;

float helper(float x) {
	return x + ONLY_IN_VERTEX;
}

void main() {
	Info info = Info(helper(fzero + 3.0));
	vertex_value = VALUE + material.strength;
	vertex_info = info.amount;
	gl_Position = view_projection * vec4(position, 1.0);
}
