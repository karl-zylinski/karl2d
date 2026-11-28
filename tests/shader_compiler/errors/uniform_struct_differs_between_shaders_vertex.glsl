struct Material {
	vec4 tint;
};

uniform mat4 view_projection;
uniform Material material;

in vec3 position;
in vec2 texcoord;
in vec4 color;

void main() {
	gl_Position = view_projection * vec4(position + material.tint.xyz, 1.0);
}
