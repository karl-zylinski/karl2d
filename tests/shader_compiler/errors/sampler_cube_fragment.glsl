uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

uniform samplerCube sky;

in vec2 uv;

out vec4 final_color;

void main() {
	final_color = texture(sky, vec3(uv, 1.0));
}
