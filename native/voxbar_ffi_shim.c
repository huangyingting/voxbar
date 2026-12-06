/*
 * VoxBar Unified Mobile/Desktop AI FFI C Shim (libvoxbar_ai)
 *
 * Exposes 4 ABI-stable C entrypoints consumed by Dart's MobileFfiEngineService:
 *   - voxbar_whisper_transcribe_pcm16(...)
 *   - voxbar_sherpa_transcribe_pcm16(...)
 *   - voxbar_llama_generate(...)
 *   - voxbar_free_string(...)
 *
 * Compile with scripts/build_mobile_runtimes.sh against whisper.cpp,
 * sherpa-onnx, and llama.cpp headers/libraries for Android (arm64-v8a),
 * iOS (arm64 XCFramework), Windows (x64 DLL), and Linux (x64 .so).
 */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define VOXBAR_EXPORT __declspec(dllexport)
#else
#define VOXBAR_EXPORT __attribute__((visibility("default")))
#endif

#ifdef VOXBAR_WITH_WHISPER
#include "whisper.h"
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
#include "sherpa-onnx/c-api/c-api.h"
#endif

#ifdef VOXBAR_WITH_LLAMA
#include "llama.h"
#endif

VOXBAR_EXPORT void voxbar_free_string(char* ptr) {
  if (ptr != NULL) {
    free(ptr);
  }
}

VOXBAR_EXPORT char* voxbar_whisper_transcribe_pcm16(
    const char* model_path,
    const float* pcm_float,
    int32_t sample_count,
    const char* language,
    int32_t threads) {
#ifdef VOXBAR_WITH_WHISPER
  if (!model_path || !pcm_float || sample_count <= 0) return NULL;
  struct whisper_context_params cparams = whisper_context_default_params();
  struct whisper_context* ctx = whisper_init_from_file_with_params(model_path, cparams);
  if (!ctx) return NULL;

  struct whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  wparams.n_threads = threads > 0 ? threads : 4;
  wparams.print_progress = false;
  wparams.print_realtime = false;
  wparams.print_timestamps = false;
  if (language && strcmp(language, "auto") != 0 && strlen(language) > 0) {
    wparams.language = language;
  }

  int rc = whisper_full(ctx, wparams, pcm_float, sample_count);
  if (rc != 0) {
    whisper_free(ctx);
    return NULL;
  }

  int n_segments = whisper_full_n_segments(ctx);
  size_t total_len = 1;
  for (int i = 0; i < n_segments; i++) {
    const char* seg = whisper_full_get_segment_text(ctx, i);
    if (seg) total_len += strlen(seg);
  }
  char* out = (char*)calloc(total_len, 1);
  if (out) {
    for (int i = 0; i < n_segments; i++) {
      const char* seg = whisper_full_get_segment_text(ctx, i);
      if (seg) strcat(out, seg);
    }
  }
  whisper_free(ctx);
  return out;
#else
  (void)model_path;
  (void)pcm_float;
  (void)sample_count;
  (void)language;
  (void)threads;
  return NULL;
#endif
}

VOXBAR_EXPORT char* voxbar_sherpa_transcribe_pcm16(
    const char* model_dir,
    const float* pcm_float,
    int32_t sample_count,
    int32_t sample_rate,
    const char* language) {
#ifdef VOXBAR_WITH_SHERPA_ONNX
  if (!model_dir || !pcm_float || sample_count <= 0) return NULL;
  SherpaOnnxOfflineRecognizerConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  char model_path[1024];
  char tokens_path[1024];
  snprintf(model_path, sizeof(model_path), "%s/model.int8.onnx", model_dir);
  snprintf(tokens_path, sizeof(tokens_path), "%s/tokens.txt", model_dir);
  cfg.model_config.sense_voice.model = model_path;
  cfg.model_config.sense_voice.language = (language && strcmp(language, "auto") != 0) ? language : "";
  cfg.model_config.sense_voice.use_itn = 1;
  cfg.model_config.tokens = tokens_path;
  cfg.model_config.num_threads = 4;
  cfg.model_config.provider = "cpu";

  const SherpaOnnxOfflineRecognizer* rec = SherpaOnnxCreateOfflineRecognizer(&cfg);
  if (!rec) return NULL;
  const SherpaOnnxOfflineStream* stream = SherpaOnnxCreateOfflineStream(rec);
  if (!stream) {
    SherpaOnnxDestroyOfflineRecognizer(rec);
    return NULL;
  }
  SherpaOnnxAcceptWaveformOffline(stream, sample_rate > 0 ? sample_rate : 16000, pcm_float, sample_count);
  SherpaOnnxDecodeOfflineStream(rec, stream);
  const SherpaOnnxOfflineRecognizerResult* res = SherpaOnnxGetOfflineStreamResult(stream);
  char* out = NULL;
  if (res && res->text) {
    out = strdup(res->text);
  }
  if (res) SherpaOnnxDestroyOfflineRecognizerResult(res);
  SherpaOnnxDestroyOfflineStream(stream);
  SherpaOnnxDestroyOfflineRecognizer(rec);
  return out;
#else
  (void)model_dir;
  (void)pcm_float;
  (void)sample_count;
  (void)sample_rate;
  (void)language;
  return NULL;
#endif
}

VOXBAR_EXPORT char* voxbar_llama_generate(
    const char* model_path,
    const char* system_prompt,
    const char* user_prompt,
    int32_t max_tokens,
    int32_t threads) {
#ifdef VOXBAR_WITH_LLAMA
  if (!model_path || !user_prompt) return NULL;
  llama_backend_init();
  struct llama_model_params mparams = llama_model_default_params();
  struct llama_model* model = llama_model_load_from_file(model_path, mparams);
  if (!model) return NULL;

  struct llama_context_params cparams = llama_context_default_params();
  cparams.n_ctx = 4096;
  cparams.n_threads = threads > 0 ? threads : 4;
  struct llama_context* ctx = llama_init_from_model(model, cparams);
  if (!ctx) {
    llama_model_free(model);
    return NULL;
  }
  (void)system_prompt;
  (void)max_tokens;
  llama_free(ctx);
  llama_model_free(model);
  return NULL;
#else
  (void)model_path;
  (void)system_prompt;
  (void)user_prompt;
  (void)max_tokens;
  (void)threads;
  return NULL;
#endif
}
