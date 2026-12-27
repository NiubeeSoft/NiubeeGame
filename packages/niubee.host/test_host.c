// Offscreen-only validation for the niubee_host shim (M2b): renders two
// frames through the wgpu-native pipeline and checks readback pixels.
// No AppKit window is created, so exit cannot trip scene-lifecycle checks.
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>

extern int nh_init_offscreen(int w, int h);
extern int nh_draw_offscreen(const float *verts, uint64_t n);
extern int nh_copy_pixels(uint8_t *dst, size_t n);
extern uint64_t nh_pixel_bytes(void);

static void quad(float *v, float x, float y, float hw, float hh, float r, float g, float b) {
    v[0] = x - hw; v[1] = y - hh; v[2] = r; v[3] = g; v[4] = b; v[5] = 1.0f;
    v[6] = x + hw; v[7] = y - hh; v[8] = r; v[9] = g; v[10] = b; v[11] = 1.0f;
    v[12] = x + hw; v[13] = y + hh; v[14] = r; v[15] = g; v[16] = b; v[17] = 1.0f;
    v[18] = x - hw; v[19] = y - hh; v[20] = r; v[21] = g; v[22] = b; v[23] = 1.0f;
    v[24] = x + hw; v[25] = y + hh; v[26] = r; v[27] = g; v[28] = b; v[29] = 1.0f;
    v[30] = x - hw; v[31] = y + hh; v[32] = r; v[33] = g; v[34] = b; v[35] = 1.0f;
}

int main(void) {
    const int W = 256, H = 256;
    if (!nh_init_offscreen(W, H)) { fprintf(stderr, "nh_init_offscreen failed\n"); return 1; }
    static uint8_t px[256 * 256 * 4];

    // Frame 1: orange quad centered.
    float q[36];
    quad(q, 128.0f, 128.0f, 64.0f, 64.0f, 1.0f, 0.5f, 0.0f);
    if (nh_draw_offscreen(q, 6)) { fprintf(stderr, "draw1 failed\n"); return 2; }
    if (nh_copy_pixels(px, sizeof(px))) { fprintf(stderr, "copy1 failed\n"); return 3; }
    uint32_t c1 = ((uint32_t *)px)[128 * 256 + 128];
    unsigned char b1 = c1 & 0xff, g1 = (c1 >> 8) & 0xff, r1 = (c1 >> 16) & 0xff, a1 = (c1 >> 24) & 0xff;
    int ok1 = r1 > 200 && g1 > 100 && g1 < 160 && b1 < 60 && a1 > 200;
    printf("frame1 center=rgba(%u,%u,%u,%u) %s\n", r1, g1, b1, a1, ok1 ? "PASS" : "FAIL");

    // Frame 2: quad moved right; old center must show background, new spot blue.
    quad(q, 200.0f, 128.0f, 32.0f, 32.0f, 0.0f, 0.6f, 1.0f);
    if (nh_draw_offscreen(q, 6)) { fprintf(stderr, "draw2 failed\n"); return 2; }
    if (nh_copy_pixels(px, sizeof(px))) { fprintf(stderr, "copy2 failed\n"); return 3; }
    uint32_t c2 = ((uint32_t *)px)[128 * 256 + 128];
    uint32_t c3 = ((uint32_t *)px)[128 * 256 + 200];
    unsigned char b2 = c2 & 0xff, g2 = (c2 >> 8) & 0xff, r2 = (c2 >> 16) & 0xff;
    unsigned char b3 = c3 & 0xff, g3 = (c3 >> 8) & 0xff, r3 = (c3 >> 16) & 0xff;
    int old_gone = !(r2 > 200 && g2 > 140 && g2 < 220 && b2 < 60);
    int blue_ok = r3 < 80 && g3 > 100 && g3 < 200 && b3 > 200;
    printf("frame2 old_center_cleared=%s moved_quad_blue=%s %s\n",
           old_gone ? "yes" : "no", blue_ok ? "yes" : "no", (old_gone && blue_ok) ? "PASS" : "FAIL");
    printf("pixel_bytes=%llu\n", (unsigned long long)nh_pixel_bytes());
    return (ok1 && old_gone && blue_ok) ? 0 : 4;
}
