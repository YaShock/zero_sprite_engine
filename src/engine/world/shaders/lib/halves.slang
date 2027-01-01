// A number as a half float (its lower 16 bits) and back, by the instructions every card has. Slang's own f16tof32 and f32tof16
// ask for 16-bit arithmetic, which not every card has (2026-12-28: a GTX 1070 has not; its driver let it pass).
#ifndef HALVES
#define HALVES
float half_read(uint v) {
    float2 two = spirv_asm { result:$$float2 = OpExtInst glsl450 UnpackHalf2x16 $v };
    return two.x;
}
uint half_write(float x) {
    float2 two = float2(x, 0.0);
    return spirv_asm { result:$$uint = OpExtInst glsl450 PackHalf2x16 $two };
}
#endif
