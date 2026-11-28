#include "include_common.inc.glsl"
#include "include_math.inc.glsl"
#include "include_common.inc.glsl"

uniform mat4 view_projection;
uniform float zero;

bool near(float a, float b) {
	return abs(a - b) < 0.0001;
}

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
flat out float vertex_square;

void main() {
	uv = texcoord;
	vertex_square = include_twice_square(3.0);
	gl_Position = view_projection * vec4(position, 1.0);
}
