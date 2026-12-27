// M3 swapchain experiment: drive host.m's WINDOWED API (CAMetalLayer +
// wgpu-native surface) and log every frame outcome to a file, so the probe
// can be launched via `open` (LaunchServices GUI session) where stdout is
// unavailable. Hypothesis under test: the wgpu CLI-occlusion bug
// (gfx-rs/wgpu#9410) only bites CLI-launched processes; a LaunchServices
// launch sees a visible window and acquires drawables normally.
#include <stdio.h>
#include <stdint.h>

extern int nh_init(int w, int h, const char *title);
extern int nh_begin_frame(void);
extern int nh_submit_quads(const float *verts, uint64_t n);
extern void nh_shutdown(void);

static void quad(float *v, float x, float y, float hw, float hh, float r, float g, float b) {
    v[0] = x - hw; v[1] = y - hh; v[2] = r; v[3] = g; v[4] = b; v[5] = 1.0f;
    v[6] = x + hw; v[7] = y - hh; v[8] = r; v[9] = g; v[10] = b; v[11] = 1.0f;
    v[12] = x + hw; v[13] = y + hh; v[14] = r; v[15] = g; v[16] = b; v[17] = 1.0f;
    v[18] = x - hw; v[19] = y - hh; v[20] = r; v[21] = g; v[22] = b; v[23] = 1.0f;
    v[24] = x + hw; v[25] = y + hh; v[26] = r; v[27] = g; v[28] = b; v[29] = 1.0f;
    v[30] = x - hw; v[31] = y + hh; v[32] = r; v[33] = g; v[34] = b; v[35] = 1.0f;
}

int main(void) {
    FILE *log = fopen("/tmp/swap_probe.log", "w");
    if (!log) return 1;
    fprintf(log, "probe: start\n"); fflush(log);
    int rc = nh_init(480, 360, "Niubee swap probe");
    fprintf(log, "probe: init rc=%d\n", rc); fflush(log);
    if (rc <= 0) { fclose(log); return 2; }
    float q[36];
    long ok = 0, skip = 0;
    for (int f = 0; f < 180; f++) {
        if (nh_begin_frame()) { fprintf(log, "probe: quit at frame %d\n", f); break; }
        quad(q, 60.0f + f * 1.5f, 180.0f, 24.0f, 24.0f, 0.91f, 0.72f, 0.25f);
        if (nh_submit_quads(q, 6)) skip++; else ok++;
        if (f == 0 || f == 5 || f == 60) fprintf(log, "probe: frame %d ok=%ld skip=%ld\n", f, ok, skip); fflush(log);
    }
    fprintf(log, "probe: done ok=%ld skip=%ld\n", ok, skip); fflush(log);
    nh_shutdown();
    fclose(log);
    return 0;
}