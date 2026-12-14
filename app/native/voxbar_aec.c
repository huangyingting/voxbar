/* Acoustic echo cancellation for the microphone channel: the system audio
 * (what the speakers play) is the reference, and speexdsp's MDF adaptive
 * filter removes its echo from the microphone. VoxBar uses what it leaves to
 * tell echo (little left) from the user's voice (left at full strength);
 * no residual suppression, which also takes the voice down in double-talk. */

#include <stdint.h>
#include <stdlib.h>

#include "speex/speex_echo.h"
#include "voxbar_internal.h"

typedef struct {
  SpeexEchoState* echo;
  int frame;
  spx_int32_t* response;
  int response_len;
} vx_aec;

/* frame: samples per step (e.g. 160 = 10 ms at 16 kHz); filter: the echo
 * tail covered, in samples (e.g. 8000 = 500 ms). */
VOXBAR_EXPORT void* voxbar_aec_open(int32_t frame, int32_t filter,
                                    int32_t sample_rate) {
  voxbar_clear_error();
  if (frame <= 0 || filter < frame || sample_rate <= 0) {
    voxbar_set_error("invalid argument", "aec frame, filter or rate");
    return NULL;
  }
  vx_aec* a = (vx_aec*)calloc(1, sizeof(vx_aec));
  if (!a) return NULL;
  a->frame = frame;
  a->echo = speex_echo_state_init(frame, filter);
  if (!a->echo) {
    free(a);
    voxbar_set_error("aec", "could not create the echo canceller");
    return NULL;
  }
  spx_int32_t rate = sample_rate;
  speex_echo_ctl(a->echo, SPEEX_ECHO_SET_SAMPLING_RATE, &rate);
  return a;
}

/* Removes the echo of ref from mic into out; n samples, a multiple of the
 * frame. Returns the frames processed, or -1. */
VOXBAR_EXPORT int32_t voxbar_aec_process(void* handle, const int16_t* mic,
                                         const int16_t* ref, int16_t* out,
                                         int32_t n) {
  voxbar_clear_error();
  vx_aec* a = (vx_aec*)handle;
  if (!a || !mic || !ref || !out || n < 0 || n % a->frame != 0) {
    voxbar_set_error("invalid argument", "aec handle, audio or length");
    return -1;
  }
  int32_t frames = n / a->frame;
  for (int32_t f = 0; f < frames; f++) {
    const int32_t at = f * a->frame;
    speex_echo_cancellation(a->echo, mic + at, ref + at, out + at);
  }
  return frames;
}

/* Where the learned echo path is strongest: its delay behind the
 * reference in samples, and in *share the part of the path's energy within
 * 2 ms of it (near 0: nothing learned yet). Returns -1 on failure. */
VOXBAR_EXPORT int32_t voxbar_aec_peak(void* handle, float* share) {
  vx_aec* a = (vx_aec*)handle;
  if (!a || !share) return -1;
  if (!a->response) {
    spx_int32_t len = 0;
    speex_echo_ctl(a->echo, SPEEX_ECHO_GET_IMPULSE_RESPONSE_SIZE, &len);
    if (len <= 0) return -1;
    a->response = (spx_int32_t*)calloc((size_t)len, sizeof(spx_int32_t));
    if (!a->response) return -1;
    a->response_len = len;
  }
  speex_echo_ctl(a->echo, SPEEX_ECHO_GET_IMPULSE_RESPONSE, a->response);
  double total = 0.0, best = -1.0;
  int32_t peak = 0;
  for (int i = 0; i < a->response_len; i++) {
    const double v = (double)a->response[i] * (double)a->response[i];
    total += v;
    if (v > best) {
      best = v;
      peak = i;
    }
  }
  double near = 0.0;
  const int span = 32; /* 2 ms at 16 kHz */
  for (int i = peak - span; i <= peak + span; i++) {
    if (i < 0 || i >= a->response_len) continue;
    near += (double)a->response[i] * (double)a->response[i];
  }
  *share = total > 0.0 ? (float)(near / total) : 0.0f;
  return peak;
}

/* Forgets the learned echo path (after the delay between the channels
 * changed). */
VOXBAR_EXPORT void voxbar_aec_reset(void* handle) {
  vx_aec* a = (vx_aec*)handle;
  if (a) speex_echo_state_reset(a->echo);
}

VOXBAR_EXPORT void voxbar_aec_close(void* handle) {
  vx_aec* a = (vx_aec*)handle;
  if (!a) return;
  speex_echo_state_destroy(a->echo);
  free(a->response);
  free(a);
}
