struct Push { // the world's (its counts and ground a program's own where it says so)
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;
static const float NEAR = 0.05;
