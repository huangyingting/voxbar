/* Streaming speech denoising (sherpa-onnx's DPDFNet) for the microphone in
 * noisy places. VoxBar only lets Silero VAD hear the denoised audio, to
 * tell speech from noise; the recognizer still gets the audio as recorded
 * (denoised audio recognized worse on FLEURS mixed with DEMAND noise). */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "sherpa-onnx/c-api/c-api.h"
#include "voxbar_internal.h"

/* model: a DPDFNet ONNX file (16 kHz). Returns NULL on failure. */
VOXBAR_EXPORT void* voxbar_denoise_open(const char* model, int32_t threads) {
  voxbar_clear_error();
  if (!model || !model[0]) {
    voxbar_set_error("invalid argument", "denoiser model path");
    return NULL;
  }
  SherpaOnnxOnlineSpeechDenoiserConfig config;
  memset(&config, 0, sizeof(config));
  config.model.dpdfnet.model = model;
  config.model.num_threads = threads > 0 ? threads : 1;
  config.model.provider = "cpu";
  const SherpaOnnxOnlineSpeechDenoiser* sd =
      SherpaOnnxCreateOnlineSpeechDenoiser(&config);
  if (!sd) {
    voxbar_set_error("denoise", "could not load the denoiser model");
    return NULL;
  }
  return (void*)sd;
}

/* Denoises n samples (16 kHz, [-1, 1]) into out (cap samples); the output
 * trails the input by the model's delay, and comes in its own chunks.
 * Returns the samples written (0 while the model buffers), or -1. */
VOXBAR_EXPORT int32_t voxbar_denoise_process(void* handle, const float* in,
                                             int32_t n, float* out,
                                             int32_t cap) {
  const SherpaOnnxOnlineSpeechDenoiser* sd =
      (const SherpaOnnxOnlineSpeechDenoiser*)handle;
  if (!sd || !in || !out || n < 0 || cap < 0) return -1;
  if (n == 0) return 0;
  const SherpaOnnxDenoisedAudio* r =
      SherpaOnnxOnlineSpeechDenoiserRun(sd, in, n, 16000);
  if (!r) return 0;
  int32_t written = r->n < cap ? r->n : cap;
  if (written > 0) memcpy(out, r->samples, (size_t)written * sizeof(float));
  SherpaOnnxDestroyDenoisedAudio(r);
  return written;
}

/* Forgets the audio so far (a new stream). */
VOXBAR_EXPORT void voxbar_denoise_reset(void* handle) {
  if (handle) {
    SherpaOnnxOnlineSpeechDenoiserReset(
        (const SherpaOnnxOnlineSpeechDenoiser*)handle);
  }
}

VOXBAR_EXPORT void voxbar_denoise_close(void* handle) {
  if (handle) {
    SherpaOnnxDestroyOnlineSpeechDenoiser(
        (const SherpaOnnxOnlineSpeechDenoiser*)handle);
  }
}
