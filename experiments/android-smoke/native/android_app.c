// JNI bridge for the MA2+ android smoke app. Keeps the Java side trivial:
// nativeInit hands the ANativeWindow to the shared host (nh_init_android),
// nativeFrame drives begin/instances/lights/present with a fixed scene plus
// MA3 input feedback and MA4 audio.
//
// Mirrors (documented, smoke-only):
// - the atlas palette mirrors runtime/atlas.blood for the five tiles used;
// - the touch zone mapping mirrors runtime/touch.blood v1 (the Blood function
//   stays canonical for game paths; the engine C header path (--emit-header)
//   requires @export/cdylib mode which demo entries do not have yet).
//
// MA3: onTouchEvent -> nativeTouch stores points; each frame reads a PadState
// mirror: the glow instance x follows left_x (visible stick feedback) and a
// btn_a press edge triggers the MA4 beep. onPause/onResume flip g_paused so
// the frame loop exits cleanly and can be restarted on resume.
// MA4: a generated 440Hz square-wave beep (no asset file) played through an
// AAudio PCM16 stream on the btn_a edge.
#include <jni.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <aaudio/AAudio.h>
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
#define SMOKE_MAX_TOUCH 8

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

// ---- MA3 touch state + zone mirror of runtime/touch.blood v1 ----
static float g_tx[SMOKE_MAX_TOUCH];
static float g_ty[SMOKE_MAX_TOUCH];
static int g_tn = 0;
static float g_sw = 480.0f;
static float g_sh = 320.0f;
static int g_paused = 0;

struct smoke_pad {
    float left_x;
    int btn_a;
    int btn_b;
    int btn_start;
};

static struct smoke_pad smoke_read_pad(void) {
    struct smoke_pad p;
    p.left_x = 0.0f;
    p.btn_a = 0;
    p.btn_b = 0;
    p.btn_start = 0;
    int has_left = 0;
    float best_lx = 0.0f;
    for (int i = 0; i < g_tn; i++) {
        float x = g_tx[i];
        float y = g_ty[i];
        if (x < g_sw * 0.5f) {
            float raw = (x - g_sw * 0.25f) / (g_sw * 0.25f);
            float cx = raw < -1.0f ? -1.0f : (raw > 1.0f ? 1.0f : raw);
            if (!has_left || cx < best_lx) {
                best_lx = cx;
                has_left = 1;
            }
        } else if (y < g_sh * 0.25f) {
            p.btn_start = 1;
        } else if (y < g_sh * 0.75f) {
            p.btn_b = 1;
        } else {
            p.btn_a = 1;
        }
    }
    if (has_left) p.left_x = best_lx;
    return p;
}

// ---- MA4 generated beep via AAudio ----
#define BEEP_RATE 44100
#define BEEP_HZ 440.0f
#define BEEP_SAMPLES (BEEP_RATE * 12 / 100) // 120ms
static int16_t g_beep[BEEP_SAMPLES];
static int64_t g_beep_pos = 0;
static AAudioStream *g_beep_stream = NULL;

static void smoke_beep_build(void) {
    for (int i = 0; i < BEEP_SAMPLES; i++) {
        float t = (float)i / (float)BEEP_RATE;
        float ph = sinf(2.0f * 3.14159265f * BEEP_HZ * t);
        float amp = 12000.0f;
        // 5ms fades avoid clicks at both ends.
        float fi = (float)i / (float)(BEEP_RATE / 200);
        float fo = (float)(BEEP_SAMPLES - i) / (float)(BEEP_RATE / 200);
        if (fi < 1.0f) amp *= fi;
        if (fo < 1.0f) amp *= fo;
        g_beep[i] = (int16_t)(ph >= 0.0f ? amp : -amp);
    }
}

static int smoke_beep_cb(AAudioStream *stream, void *opaque, void *data, int32_t num_frames) {
    (void)stream;
    (void)opaque;
    int16_t *out = (int16_t *)data;
    for (int32_t i = 0; i < num_frames; i++) {
        out[i] = g_beep_pos < BEEP_SAMPLES ? g_beep[g_beep_pos++] : 0;
    }
    return AAUDIO_CALLBACK_RESULT_CONTINUE;
}

static void smoke_beep_play(void) {
    if (g_beep_stream == NULL) {
        AAudioStreamBuilder *b = NULL;
        if (AAudio_createStreamBuilder(&b) != AAUDIO_OK) return;
        AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_I16);
        AAudioStreamBuilder_setChannelCount(b, 1);
        AAudioStreamBuilder_setSampleRate(b, BEEP_RATE);
        AAudioStreamBuilder_setDataCallback(b, smoke_beep_cb, NULL);
        AAudioStream *s = NULL;
        if (AAudioStreamBuilder_openStream(b, &s) != AAUDIO_OK) {
            AAudioStreamBuilder_delete(b);
            return;
        }
        AAudioStreamBuilder_delete(b);
        g_beep_stream = s;
        AAudioStream_requestStart(s);
        return;
    }
    g_beep_pos = 0;
}

// Instance layout (9 floats): center xy, half xy, rgb, uv0 xy (cell origin).
static const float g_inst[3 * 9] = {
    120.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.25f, 0.03125f,
    240.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.375f, 0.03125f,
    360.0f, 160.0f, 40.0f, 30.0f, 1.0f, 1.0f, 1.0f, 0.5f, 0.03125f,
};
static float g_lights[9] = {
    240.0f, 160.0f, 60.0f, 60.0f, 1.0f, 0.9f, 0.5f, 0.875f, 0.109375f,
};
static int g_prev_a = 0;

JNIEXPORT jint JNICALL Java_niubee_smoke_MainActivity_nativeInit(JNIEnv *env, jobject thiz, jobject surface, jint w, jint h) {
    (void)thiz;
    ANativeWindow *win = ANativeWindow_fromSurface(env, surface);
    if (win == NULL) return 1;
    g_sw = (float)w;
    g_sh = (float)h;
    smoke_build_atlas();
    smoke_beep_build();
    if (nh_upload_atlas(g_atlas, SMOKE_ATLAS_PX, SMOKE_ATLAS_PX) <= 0) return 1;
    return nh_init_android((void *)win, (int)w, (int)h);
}

JNIEXPORT void JNICALL Java_niubee_smoke_MainActivity_nativeTouch(JNIEnv *env, jobject thiz, jintArray xs, jintArray ys) {
    (void)thiz;
    if (xs == NULL || ys == NULL) { g_tn = 0; return; }
    jsize n = (*env)->GetArrayLength(env, xs);
    if (n > SMOKE_MAX_TOUCH) n = SMOKE_MAX_TOUCH;
    jint *xi = (*env)->GetIntArrayElements(env, xs, NULL);
    jint *yi = (*env)->GetIntArrayElements(env, ys, NULL);
    if (xi == NULL || yi == NULL) {
        if (xi != NULL) (*env)->ReleaseIntArrayElements(env, xs, xi, 0);
        if (yi != NULL) (*env)->ReleaseIntArrayElements(env, ys, yi, 0);
        g_tn = 0;
        return;
    }
    for (jsize i = 0; i < n; i++) {
        g_tx[i] = (float)xi[i];
        g_ty[i] = (float)yi[i];
    }
    g_tn = (int)n;
    (*env)->ReleaseIntArrayElements(env, xs, xi, JNI_ABORT);
    (*env)->ReleaseIntArrayElements(env, ys, yi, JNI_ABORT);
}

JNIEXPORT void JNICALL Java_niubee_smoke_MainActivity_nativePause(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    g_paused = 1;
}

JNIEXPORT void JNICALL Java_niubee_smoke_MainActivity_nativeResume(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    g_paused = 0;
}

JNIEXPORT jint JNICALL Java_niubee_smoke_MainActivity_nativeFrame(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    if (g_paused) return 1;
    if (nh_begin_frame() != 0) return 1;
    struct smoke_pad p = smoke_read_pad();
    // Visible stick feedback: the glow instance tracks left_x.
    g_lights[0] = 240.0f + p.left_x * 120.0f;
    if (p.btn_a && !g_prev_a) smoke_beep_play();
    g_prev_a = p.btn_a;
    if (nh_draw_instances(g_inst, 3u, 0) != 0) return 1;
    if (nh_draw_lights(g_lights, 1u) != 0) return 1;
    return nh_present();
}