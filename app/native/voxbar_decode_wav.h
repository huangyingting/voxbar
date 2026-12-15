/* Shared by the audio file decoders: a streaming 16 kHz mono PCM16 WAV
 * writer, and (for decoders that hand back the file's own rate and
 * channels) downmixing and resampling to it. */
#ifndef VOXBAR_DECODE_WAV_H
#define VOXBAR_DECODE_WAV_H

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define VX_DEC_RATE 16000

typedef struct {
  FILE* f;
  uint32_t data_bytes;
} vx_wav;

static inline void vx_wav_u32(unsigned char* p, uint32_t v) {
  p[0] = (unsigned char)v;
  p[1] = (unsigned char)(v >> 8);
  p[2] = (unsigned char)(v >> 16);
  p[3] = (unsigned char)(v >> 24);
}

static inline void vx_wav_header(vx_wav* w) {
  unsigned char h[44];
  memcpy(h, "RIFF", 4);
  vx_wav_u32(h + 4, 36 + w->data_bytes);
  memcpy(h + 8, "WAVEfmt ", 8);
  vx_wav_u32(h + 16, 16);
  h[20] = 1; h[21] = 0;           /* PCM */
  h[22] = 1; h[23] = 0;           /* mono */
  vx_wav_u32(h + 24, VX_DEC_RATE);
  vx_wav_u32(h + 28, VX_DEC_RATE * 2);
  h[32] = 2; h[33] = 0;           /* block align */
  h[34] = 16; h[35] = 0;          /* bits */
  memcpy(h + 36, "data", 4);
  vx_wav_u32(h + 40, w->data_bytes);
  fseek(w->f, 0, SEEK_SET);
  fwrite(h, 1, 44, w->f);
  fseek(w->f, 0, SEEK_END);
}

static inline int vx_wav_open(vx_wav* w, FILE* f) {
  w->f = f;
  w->data_bytes = 0;
  if (!f) return 0;
  vx_wav_header(w);
  return 1;
}

static inline void vx_wav_write(vx_wav* w, const int16_t* s, size_t n) {
  if (n == 0) return;
  fwrite(s, sizeof(int16_t), n, w->f);
  w->data_bytes += (uint32_t)(n * sizeof(int16_t));
}

/* Returns the duration in ms. */
static inline int32_t vx_wav_close(vx_wav* w) {
  vx_wav_header(w);
  fclose(w->f);
  w->f = NULL;
  return (int32_t)((int64_t)w->data_bytes / 2 * 1000 / VX_DEC_RATE);
}

/* Mono float input at any rate in, 16 kHz PCM16 out: windowed-sinc
 * interpolation (cutoff below both Nyquist rates) from a table of 256
 * fractional phases. */
#define VX_RS_TAPS 16
#define VX_RS_PHASES 256

typedef struct {
  double ratio;       /* input samples per output sample */
  double pos;         /* next output position, in input samples */
  int half, taps;
  float* table;       /* [VX_RS_PHASES][taps] */
  float* hist;        /* the input still needed */
  size_t hist_len, hist_cap;
  int64_t hist_start; /* input index of hist[0] */
  int16_t out[4096];
  size_t out_len;
} vx_resampler;

static inline double vx_sinc(double x) {
  if (fabs(x) < 1e-9) return 1.0;
  return sin(M_PI * x) / (M_PI * x);
}

static inline int vx_rs_init(vx_resampler* r, int in_rate) {
  memset(r, 0, sizeof(*r));
  r->ratio = (double)in_rate / VX_DEC_RATE;
  const double cutoff = r->ratio > 1.0 ? 0.92 / r->ratio : 0.92;
  r->half = VX_RS_TAPS * (r->ratio > 1.0 ? (int)ceil(r->ratio) : 1);
  r->taps = 2 * r->half;
  r->table = (float*)malloc(sizeof(float) * VX_RS_PHASES * (size_t)r->taps);
  if (!r->table) return 0;
  for (int p = 0; p < VX_RS_PHASES; p++) {
    const double frac = (double)p / VX_RS_PHASES;
    double sum = 0.0;
    for (int t = 0; t < r->taps; t++) {
      const double d = frac - (double)(t - r->half + 1);
      const double win = 0.5 + 0.5 * cos(M_PI * d / (r->half + 1));
      const double c = cutoff * vx_sinc(cutoff * d) * win;
      r->table[p * r->taps + t] = (float)c;
      sum += c;
    }
    for (int t = 0; t < r->taps; t++) {
      r->table[p * r->taps + t] = (float)(r->table[p * r->taps + t] / sum);
    }
  }
  return 1;
}

static inline void vx_rs_free(vx_resampler* r) {
  free(r->hist);
  free(r->table);
  r->hist = NULL;
  r->table = NULL;
}

static inline void vx_rs_flush_out(vx_resampler* r, vx_wav* w) {
  vx_wav_write(w, r->out, r->out_len);
  r->out_len = 0;
}

/* Adds [n] input samples; with [final] the tail is drained. */
static inline int vx_rs_push(vx_resampler* r, const float* in, size_t n, int final,
                      vx_wav* w) {
  if (r->hist_len + n > r->hist_cap) {
    size_t cap = (r->hist_len + n) * 2 + 64;
    float* grown = (float*)realloc(r->hist, cap * sizeof(float));
    if (!grown) return 0;
    r->hist = grown;
    r->hist_cap = cap;
  }
  if (n) memcpy(r->hist + r->hist_len, in, n * sizeof(float));
  r->hist_len += n;
  for (;;) {
    const double center = r->pos - (double)r->hist_start;
    const int64_t base = (int64_t)floor(center);
    if (!final && base + r->half >= (int64_t)r->hist_len) break;
    if (center >= (double)r->hist_len) break;
    int p = (int)((center - (double)base) * VX_RS_PHASES);
    if (p >= VX_RS_PHASES) p = VX_RS_PHASES - 1;
    const float* c = r->table + p * r->taps;
    const int64_t first = base - r->half + 1;
    double acc = 0.0;
    for (int t = 0; t < r->taps; t++) {
      const int64_t k = first + t;
      if (k >= 0 && k < (int64_t)r->hist_len) acc += c[t] * r->hist[k];
    }
    if (acc > 1.0) acc = 1.0;
    if (acc < -1.0) acc = -1.0;
    r->out[r->out_len++] = (int16_t)lrint(acc * 32767.0);
    if (r->out_len == sizeof(r->out) / sizeof(r->out[0])) vx_rs_flush_out(r, w);
    r->pos += r->ratio;
  }
  /* Drop input no longer reachable. */
  const int64_t keep_from =
      (int64_t)floor(r->pos - (double)r->hist_start) - r->half;
  if (keep_from > 0 && (size_t)keep_from < r->hist_len) {
    memmove(r->hist, r->hist + keep_from,
            (r->hist_len - (size_t)keep_from) * sizeof(float));
    r->hist_len -= (size_t)keep_from;
    r->hist_start += keep_from;
  }
  if (final) vx_rs_flush_out(r, w);
  return 1;
}

#endif
