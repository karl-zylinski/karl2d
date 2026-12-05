uniform mat4 view_projection;
uniform float zero;

in vec3 position;
in vec2 texcoord;
in vec4 color;

out vec2 uv;
out vec4 swizzled;

void main() {
	uv = texcoord;
	swizzled = vec4(0.0);
	swizzled.wx = vec2(4.0, 1.0);
	swizzled.zy += vec2(3.0, 2.0);
	gl_Position = view_projection * vec4(position, 1.0);
}
