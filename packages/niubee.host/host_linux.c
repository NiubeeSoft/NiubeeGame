// Linux link stubs: the bench path never calls into the host, but dyld/ld
// still need the symbols to resolve. Every entry returns "unavailable".
#include <stdint.h>
#include <stddef.h>

int nh_init_offscreen(int w, int h) { (void)w; (void)h; return 0; }
int nh_draw_offscreen(const float *v, uint64_t n) { (void)v; (void)n; return 1; }
int nh_copy_pixels(uint8_t *d, size_t n) { (void)d; (void)n; return 1; }
uint64_t nh_pixel_bytes(void) { return 0; }
double nh_display_hz(void) { return 0.0; }
int nh_init(int w, int h, const char *t) { (void)w; (void)h; (void)t; return 0; }
int nh_begin_frame(void) { return 1; }
int nh_submit_quads(const float *v, uint64_t n) { (void)v; (void)n; return 1; }
uint32_t nh_keys(void) { return 0; }
int nh_should_quit(void) { return 1; }
void nh_shutdown(void) {}
int nh_play(const char *p) { (void)p; return 0; }
int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h) { (void)px; (void)w; (void)h; return 0; }
int nh_draw_instances(const float *i, uint64_t n, int o) { (void)i; (void)n; (void)o; return 1; }
uint64_t nh_gamepad_buttons(void) { return 0; }
int nh_gamepad_axes(float *out, int n) { for (int i = 0; i < n; i++) out[i] = 0.0f; return 0; }
void nh_set_gi(float amb) { (void)amb; }
int nh_draw_lights(const float *i, uint64_t n) { (void)i; (void)n; return 1; }
int nh_composite(void) { return 1; }
int nh_present(void) { return 1; }
void nh_rumble(int ms, float strong, float weak) { (void)ms; (void)strong; (void)weak; }
