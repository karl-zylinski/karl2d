struct Material {
	vec3 tint;
};

uniform Material material;

out vec4 final_color;

void main() {
	final_color = vec4(material.tint, 1.0);
}
