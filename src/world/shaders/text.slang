// On-screen text (E1, 2026-12-12; src/engine/text.odin): a grid of characters drawn in NME's own 5x7
// pixel font (ASCII 32..126; lower case with descenders, 2 rows below), each dot SCALE pixels, light on
// a darkened band behind every line that has text. Written over the frame before the blit.
struct Push {
    uint4 grid;   // columns, rows, scale, 0
    int4 origin;  // the grid's top-left pixel
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] StructuredBuffer<uint> chars; // columns x rows, one character a uint

// bit r * 5 + c of (x, then y): the dot in row r (top 0; 7 and 8 below the line), column c (left 0)
static const uint2 FONT[95] = {
    uint2(0x00000000, 0x0000), uint2(0x00421084, 0x0001), uint2(0x0000294a, 0x0000), uint2(0x95f57d4a, 0x0002),
    uint2(0x1f4717c4, 0x0001), uint2(0x32222263, 0x0006), uint2(0x93511526, 0x0005), uint2(0x00000884, 0x0000),
    uint2(0x08210888, 0x0002), uint2(0x88842082, 0x0000), uint2(0x09575480, 0x0000), uint2(0x084f9080, 0x0000),
    uint2(0x8c000000, 0x0221), uint2(0x000f8000, 0x0000), uint2(0x8c000000, 0x0001), uint2(0x42222210, 0x0000),
    uint2(0xa33ae62e, 0x0003), uint2(0x884210c4, 0x0003), uint2(0xc444422e, 0x0007), uint2(0xa304111f, 0x0003),
    uint2(0x11f4a988, 0x0002), uint2(0xa3083c3f, 0x0003), uint2(0xa317844c, 0x0003), uint2(0x8422221f, 0x0000),
    uint2(0xa317462e, 0x0003), uint2(0x910f462e, 0x0001), uint2(0x0c6018c0, 0x0000), uint2(0x0c6018c0, 0x0011),
    uint2(0x08208888, 0x0002), uint2(0x01f07c00, 0x0000), uint2(0x88882082, 0x0000), uint2(0x0044422e, 0x0001),
    uint2(0x83daf62e, 0x0003), uint2(0x631fc62e, 0x0004), uint2(0xe317c62f, 0x0003), uint2(0xa210862e, 0x0003),
    uint2(0xd318c527, 0x0001), uint2(0xc217843f, 0x0007), uint2(0x4217843f, 0x0000), uint2(0xa31e862e, 0x0007),
    uint2(0x631fc631, 0x0004), uint2(0x8842108e, 0x0003), uint2(0x9284211c, 0x0001), uint2(0x52519531, 0x0004),
    uint2(0xc2108421, 0x0007), uint2(0x631ad771, 0x0004), uint2(0x639ace31, 0x0004), uint2(0xa318c62e, 0x0003),
    uint2(0x4217c62f, 0x0000), uint2(0x9358c62e, 0x0005), uint2(0x5257c62f, 0x0004), uint2(0xe107043e, 0x0003),
    uint2(0x0842109f, 0x0001), uint2(0xa318c631, 0x0003), uint2(0x1518c631, 0x0001), uint2(0xab5ac631, 0x0002),
    uint2(0x62a22a31, 0x0004), uint2(0x08422a31, 0x0001), uint2(0xc222221f, 0x0007), uint2(0x8421084e, 0x0003),
    uint2(0x20820821, 0x0004), uint2(0x9084210e, 0x0003), uint2(0x00004544, 0x0000), uint2(0x00000000, 0x00f8),
    uint2(0x00000082, 0x0000), uint2(0xa3e83800, 0x0007), uint2(0xe319b421, 0x0003), uint2(0xa210b800, 0x0003),
    uint2(0xa31cda10, 0x0007), uint2(0x83f8b800, 0x0003), uint2(0x84238a4c, 0x0000), uint2(0xa318f800, 0x0e87),
    uint2(0x6319b421, 0x0004), uint2(0x88421804, 0x0003), uint2(0x10843008, 0x064a), uint2(0x4a32a421, 0x0002),
    uint2(0x88421086, 0x0003), uint2(0x6b5aac00, 0x0005), uint2(0x6319b400, 0x0004), uint2(0xa318b800, 0x0003),
    uint2(0xe318bc00, 0x010b), uint2(0xa318f800, 0x1087), uint2(0x4219b400, 0x0000), uint2(0xe0e0f800, 0x0003),
    uint2(0x24211c42, 0x0003), uint2(0xb318c400, 0x0005), uint2(0x1518c400, 0x0001), uint2(0xab58c400, 0x0002),
    uint2(0x54454400, 0x0004), uint2(0xa318c400, 0x0e87), uint2(0xc4447c00, 0x0007), uint2(0x08419098, 0x0006),
    uint2(0x08421084, 0x0001), uint2(0xc84c1083, 0x0000), uint2(0x008a8800, 0x0000)
};

static const uint CELL_W = 6u;  // 5 dots and a gap
static const uint CELL_H = 12u; // a gap, 7 dots, 2 below the line, 2 gaps

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint cols = p.grid.x, rows = p.grid.y, s = p.grid.z;
    uint2 cell = uint2(CELL_W * s, CELL_H * s);
    if (id.x >= cols * cell.x + s || id.y >= rows * cell.y) return;
    uint col = min(id.x / cell.x, cols - 1u), row = id.y / cell.y;
    // a line's band runs to its last character (and one dot past it)
    uint last = 0u;
    for (uint k = 0u; k < cols; k++) if (chars[row * cols + k] != 0u) last = k + 1u;
    if (id.x >= last * cell.x + s) return; // nothing written here: the picture stays
    int2 px = p.origin.xy + int2(id.xy);
    uint w, h;
    frame_image.GetDimensions(w, h);
    if (px.x < 0 || px.y < 0 || uint(px.x) >= w || uint(px.y) >= h) return;
    float4 under = frame_image[px];
    uint c = chars[row * cols + col];
    uint2 glyph = (c >= 32u && c < 127u) ? FONT[c - 32u] : FONT['?' - 32u];
    uint2 local = id.xy - uint2(col, row) * cell;
    int dx = int(local.x / s) - 1, dy = int(local.y / s) - 1; // a gap's column left, a gap's row above
    bool dot = false;
    if (dx >= 0 && dx < 5 && dy >= 0 && dy < 9) {
        uint bit = uint(dy * 5 + dx);
        dot = ((bit < 32u ? glyph.x >> bit : glyph.y >> (bit - 32u)) & 1u) != 0u;
    }
    frame_image[px] = dot ? float4(1.0, 0.97, 0.88, 1.0) : float4(under.rgb * 0.25, 1.0);
}
