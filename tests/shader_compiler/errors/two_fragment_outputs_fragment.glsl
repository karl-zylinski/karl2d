uniform mat4 view_projection;
uniform sampler2D tex;
uniform vec4 tint = vec4(1.0);

in vec2 uv;

out vec4 final_color;
out vec4 bloom_color;

void main() {
	final_color = texture(tex, uv);
	bloom_color = final_color * 0.5;
}
