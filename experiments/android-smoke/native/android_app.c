// JNI bridge for the MA2 android smoke app. Keeps the Java side trivial:
// nativeInit hands the ANativeWindow to the shared host (nh_init_android),
// nativeFrame drives begin/instances/lights/present with a fixed scene.
//
// The atlas for the smoke quads is generated here in C (solid tiles + radial
// glow) mirroring runtime/atlas.blood's palette for the five tiles used -
// smoke-only duplication, documented; the real game path uploads the Blood
// synth atlas through nh_upload_atlas.
#include <jni.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <stdint.h>
#include <string.h>
#include <math.h>

extern int nh_init_android(void *awin, int w, int h);
extern int nh_begin_frame(void);
extern int nh_draw_instances(const float *inst, uint64_t n, int offscreen);
extern int nh_draw_lights(const float *inst, uint64_t n);
extern int nh_present(void);
extern int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h);

#define SMOKE_ATLAS_PX 256
#define SMOKE_TILE 32
#define SMOKE_N 8

// Mirrors runtime/atlas.blood atlas_tile_color for the tiles we use.
static void smoke_tile_rgb(uint32_t tile, uint8_t *r, uint8_t *g, uint8_t *b) {
    if (tile == 2u) { *r = 242u; *g = 115u; *b = 140u; }
    else if (tile == 3u) { *r = 89u; *g = 191u; *b = 242u; }
    else if (tile == 4u) { *r = 140u; *g = 216u; *b = 115u; }
    else if (tile == 7u) { *r = 255u; *g = 255u; *b = 255u; }
    else { *r = 0u; *g = 0u; *b = 0u; }
}

static uint8_t g_atlas[SMOKE_ATLAS_PX * SMOKE_ATLAS_PX * 4];
static int g_atlas_ready = 0;

static void smoke_build_atlas(void) {
    if (g_atlas_ready) return;
    g_atlas_ready = 1;
    for (uint32_t y = 0; y < SMOKE_ATLAS_PX; y++) {
        for (uint32_t x = 0; x < SMOKE_ATLAS_PX; x++) {
            uint32_t tile = (y / SMOKE_TILE) * SMOKE_N + (x / SMOKE_TILE);
            uint32_t lx = x % SMOKE_TILE;
            uint32_t ly = y % SMOKE_TILE;
            uint8_t r, g, b;
            smoke_tile_rgb(tile, &r, &g, &b);
            uint8_t a = 255u;
            if (tile == 7u) {
                // Radial glow falloff, same shape as the runtime atlas.
                float cx = (float)lx + 0.5f - (float)SMOKE_TILE / 2.0f;
                float cy = (float)ly + 0.5f - (float)SMOKE_TILE / 2.0f;
                float half = (float)SMOKE_TILE / 2.0f;
                float d = sqrtf(cx * cx + cy * cy) / half;
                float fall = d > 1.0f ? 0.0f : (1.0f - d) * (1.0f - d);
                a = (uint8_t)(fall * 255.0f);
            }
            uint32_t i = (y * SMOKE_ATLAS_PX + x) * 4u;
            g_atlas[i] = r;
            g_atlas[i + 1u] = g;
            g_atlas[i + 2u] = b;
            g_atlas[i + 3u] = a;
        }
    }
}

// Instance layout (9 floats): center xy, half xy, rgb, uv0 xy (cell origin).
static const float g_inst[3 * 9] = {
    120.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.25f, 0.03125f,
    240.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.375f, 0.03125f,
    360.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.5f, 0.03125f,
};
static const float g_lights[9] = {
    240.0f, 160.0f, 60.0f, 60.0f, 1.0f, 0.9f, 0.5f, 0.875f, 0.109375f,
};

JNIEXPORT jint JNICALL Java_niubee_smoke_MainActivity_nativeInit(JNIEnv *env, jobject thiz, jobject surface, jint w, jint h) {
    (void)thiz;
    ANativeWindow *win = ANativeWindow_fromSurface(env, surface);
    if (win == NULL) return 1;
    smoke_build_atlas();
    if (nh_upload_atlas(g_atlas, SMOKE_ATLAS_PX, SMOKE_ATLAS_PX) <= 0) return 1;
    return nh_init_android((void *)win, (int)w, (int)h);
}

JNIEXPORT jint JNICALL Java_niubee_smoke_MainActivity_nativeFrame(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    if (nh_begin_frame() != 0) return 1;
    if (nh_draw_instances(g_inst, 3u, 0) != 0) return 1;
    if (nh_draw_lights(g_lights, 1u) != 0) return 1;
    return nh_present();
}
