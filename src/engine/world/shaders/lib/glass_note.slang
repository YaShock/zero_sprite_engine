// E6: how scene_faces, scene_glass and scene_shade pass a glass pixel on in `faces` (scene_faces.slang's
// record: x, y albedo and roughness, z the normal, w's low half the sun's share):
//   from scene_faces: w's high half what the glass lets through (never 0: 0 is a pixel without glass)
//   from scene_glass: x the light that comes through and off it, y albedo and roughness (below 0: a fire lights
//   the room behind it, its light shown as the fire's), w's high half as it was
uint pack_565(float3 c) { // of 0..1, finer in the dark
    uint3 q = uint3(sqrt(saturate(c)) * float3(31.0, 63.0, 31.0) + 0.5);
    return max(q.r | (q.g << 5) | (q.b << 11), 1u);
}
float3 unpack_565(uint v) {
    float3 c = float3(v & 31u, (v >> 5) & 63u, (v >> 11) & 31u) / float3(31.0, 63.0, 31.0);
    return c * c;
}
uint pack_light(float3 c) { // any light, by night too: its sum's log2 in 16 bits (-60..20), its colour in 8 and 8
    float s = max(c.r + c.g + c.b, 1e-17);
    uint l = uint(saturate((log2(s) + 60.0) / 80.0) * 65535.0 + 0.5);
    return l | (uint(saturate(c.r / s) * 255.0 + 0.5) << 16) | (uint(saturate(c.g / s) * 255.0 + 0.5) << 24);
}
float3 unpack_light(uint v) {
    float s = exp2(float(v & 0xffffu) / 65535.0 * 80.0 - 60.0);
    float r = float((v >> 16) & 255u) / 255.0, g = float(v >> 24) / 255.0;
    return s * float3(r, g, max(1.0 - r - g, 0.0));
}
