#include "include_math.inc.glsl"
#include "include_dir/nested.inc.glsl"

uniform mat4 view_projection;
uniform float zero;

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position, 1.0);
}
