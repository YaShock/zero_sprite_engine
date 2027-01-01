// Where a point lies in the picture; ground.w 1: in a pine's own picture (forest_picture: eye: the tree's middle, forward: away from the eye, ground.xyz: half sizes)
bool pictured() { return p.ground.w == 1.0; }
float4 clip_of(float3 w) {
    float3 v = w - p.eye.xyz;
    if (pictured()) return float4(dot(v, p.right.xyz) / p.ground.x, -dot(v, p.up.xyz) / p.ground.y, 0.5 - 0.5 * dot(v, p.forward.xyz) / p.ground.z, 1.0);
    float2 size = p.size_time.xy;
    float z = dot(v, cross(p.up.xyz, p.right.xyz)); // (raster/outline.slang's)
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - p.right.w * z, -dot(v, p.up.xyz) * p.forward.w - p.up.w * z, NEAR, z);
}
float pixel_at(float z) { return pictured() ? 2.0 * p.ground.x / p.size_time.x : 2.0 * z / (p.forward.w * p.size_time.y); } // m
