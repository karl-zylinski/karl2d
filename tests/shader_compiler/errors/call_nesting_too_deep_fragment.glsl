float f69(float x) {
	return x + 1.0;
}

float f68(float x) {
	return f69(x) + 1.0;
}

float f67(float x) {
	return f68(x) + 1.0;
}

float f66(float x) {
	return f67(x) + 1.0;
}

float f65(float x) {
	return f66(x) + 1.0;
}

float f64(float x) {
	return f65(x) + 1.0;
}

float f63(float x) {
	return f64(x) + 1.0;
}

float f62(float x) {
	return f63(x) + 1.0;
}

float f61(float x) {
	return f62(x) + 1.0;
}

float f60(float x) {
	return f61(x) + 1.0;
}

float f59(float x) {
	return f60(x) + 1.0;
}

float f58(float x) {
	return f59(x) + 1.0;
}

float f57(float x) {
	return f58(x) + 1.0;
}

float f56(float x) {
	return f57(x) + 1.0;
}

float f55(float x) {
	return f56(x) + 1.0;
}

float f54(float x) {
	return f55(x) + 1.0;
}

float f53(float x) {
	return f54(x) + 1.0;
}

float f52(float x) {
	return f53(x) + 1.0;
}

float f51(float x) {
	return f52(x) + 1.0;
}

float f50(float x) {
	return f51(x) + 1.0;
}

float f49(float x) {
	return f50(x) + 1.0;
}

float f48(float x) {
	return f49(x) + 1.0;
}

float f47(float x) {
	return f48(x) + 1.0;
}

float f46(float x) {
	return f47(x) + 1.0;
}

float f45(float x) {
	return f46(x) + 1.0;
}

float f44(float x) {
	return f45(x) + 1.0;
}

float f43(float x) {
	return f44(x) + 1.0;
}

float f42(float x) {
	return f43(x) + 1.0;
}

float f41(float x) {
	return f42(x) + 1.0;
}

float f40(float x) {
	return f41(x) + 1.0;
}

float f39(float x) {
	return f40(x) + 1.0;
}

float f38(float x) {
	return f39(x) + 1.0;
}

float f37(float x) {
	return f38(x) + 1.0;
}

float f36(float x) {
	return f37(x) + 1.0;
}

float f35(float x) {
	return f36(x) + 1.0;
}

float f34(float x) {
	return f35(x) + 1.0;
}

float f33(float x) {
	return f34(x) + 1.0;
}

float f32(float x) {
	return f33(x) + 1.0;
}

float f31(float x) {
	return f32(x) + 1.0;
}

float f30(float x) {
	return f31(x) + 1.0;
}

float f29(float x) {
	return f30(x) + 1.0;
}

float f28(float x) {
	return f29(x) + 1.0;
}

float f27(float x) {
	return f28(x) + 1.0;
}

float f26(float x) {
	return f27(x) + 1.0;
}

float f25(float x) {
	return f26(x) + 1.0;
}

float f24(float x) {
	return f25(x) + 1.0;
}

float f23(float x) {
	return f24(x) + 1.0;
}

float f22(float x) {
	return f23(x) + 1.0;
}

float f21(float x) {
	return f22(x) + 1.0;
}

float f20(float x) {
	return f21(x) + 1.0;
}

float f19(float x) {
	return f20(x) + 1.0;
}

float f18(float x) {
	return f19(x) + 1.0;
}

float f17(float x) {
	return f18(x) + 1.0;
}

float f16(float x) {
	return f17(x) + 1.0;
}

float f15(float x) {
	return f16(x) + 1.0;
}

float f14(float x) {
	return f15(x) + 1.0;
}

float f13(float x) {
	return f14(x) + 1.0;
}

float f12(float x) {
	return f13(x) + 1.0;
}

float f11(float x) {
	return f12(x) + 1.0;
}

float f10(float x) {
	return f11(x) + 1.0;
}

float f9(float x) {
	return f10(x) + 1.0;
}

float f8(float x) {
	return f9(x) + 1.0;
}

float f7(float x) {
	return f8(x) + 1.0;
}

float f6(float x) {
	return f7(x) + 1.0;
}

float f5(float x) {
	return f6(x) + 1.0;
}

float f4(float x) {
	return f5(x) + 1.0;
}

float f3(float x) {
	return f4(x) + 1.0;
}

float f2(float x) {
	return f3(x) + 1.0;
}

float f1(float x) {
	return f2(x) + 1.0;
}

float f0(float x) {
	return f1(x) + 1.0;
}

in vec2 uv;
out vec4 final_color;

void main() {
	final_color = vec4(uv, f0(uv.x), 1.0);
}
