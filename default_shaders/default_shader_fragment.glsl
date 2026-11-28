uniform sampler2D tex;

in vec2 frag_texcoord;
in vec4 frag_color;

out vec4 final_color;

void main() {
	vec4 c = texture(tex, frag_texcoord);
	final_color = c * frag_color;
}
