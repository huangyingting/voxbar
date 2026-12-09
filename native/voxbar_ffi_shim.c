/*
 * VoxBar Unified Mobile/Desktop AI FFI C Shim (libvoxbar_ai)
 *
 * Exposes ABI-stable C entrypoints consumed by Dart's MobileFfiEngineService:
 *   - voxbar_shim_capabilities()
 *   - voxbar_whisper_transcribe_pcm16(...)
 *   - voxbar_crispasr_transcribe_pcm16(...)
 *   - voxbar_sherpa_transcribe_pcm16(...)
 *   - voxbar_llama_generate(...)
 *   - voxbar_free_string(...)
 *
 * Compile with scripts/build_mobile_runtimes.sh against whisper.cpp,
 * CrispASR (libcrispasr for Cohere Transcribe 2.0 Nano GGUF), sherpa-onnx,
 * and llama.cpp headers/libraries for Android (arm64-v8a), iOS (arm64
 * XCFramework), Windows (x64 DLL), and Linux (x64 .so).
 */

#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define VOXBAR_EXPORT __declspec(dllexport)
#define VOXBAR_STRDUP _strdup
#else
#define VOXBAR_EXPORT __attribute__((visibility("default")))
#define VOXBAR_STRDUP strdup
#endif

#ifdef VOXBAR_WITH_WHISPER
#include "whisper.h"
#endif

#ifdef VOXBAR_WITH_CRISPASR
#include "crispasr.h"
#include "crispasr_session.h"
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
#include "sherpa-onnx/c-api/c-api.h"
#endif

#ifdef VOXBAR_WITH_LLAMA
#include "llama.h"
#endif

/* Bitmask returned by voxbar_shim_capabilities(). */
#define VOXBAR_CAP_WHISPER  1
#define VOXBAR_CAP_SHERPA   2
#define VOXBAR_CAP_LLAMA    4
#define VOXBAR_CAP_CRISPASR 8

#if defined(VOXBAR_WITH_WHISPER) || defined(VOXBAR_WITH_LLAMA) || defined(VOXBAR_WITH_CRISPASR)
/* Safe growable UTF-8 string builder to eliminate unbounded strcat/stack overflows. */
typedef struct {
  char* data;
  size_t len;
  size_t cap;
} voxbar_strbuf;

static int voxbar_strbuf_append(voxbar_strbuf* sb, const char* src, size_t n) {
  if (!sb || !src || n == 0) return 1;
  if (sb->len + n + 1 < sb->len) return 0; /* overflow */
  if (sb->len + n + 1 > sb->cap) {
    size_t next_cap = sb->cap == 0 ? 256 : sb->cap * 2;
    while (next_cap < sb->len + n + 1) {
      if (next_cap > (size_t)64 * 1024 * 1024) return 0;
      next_cap *= 2;
    }
    char* grown = (char*)realloc(sb->data, next_cap);
    if (!grown) return 0;
    sb->data = grown;
    sb->cap = next_cap;
  }
  memcpy(sb->data + sb->len, src, n);
  sb->len += n;
  sb->data[sb->len] = '\0';
  return 1;
}
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
static int voxbar_file_exists(const char* path) {
  if (!path || !path[0]) return 0;
  FILE* f = fopen(path, "rb");
  if (!f) return 0;
  fclose(f);
  return 1;
}
#endif

VOXBAR_EXPORT int32_t voxbar_shim_capabilities(void) {
  int32_t caps = 0;
#ifdef VOXBAR_WITH_WHISPER
  caps |= VOXBAR_CAP_WHISPER;
#endif
#ifdef VOXBAR_WITH_SHERPA_ONNX
  caps |= VOXBAR_CAP_SHERPA;
#endif
#ifdef VOXBAR_WITH_LLAMA
  caps |= VOXBAR_CAP_LLAMA;
#endif
#ifdef VOXBAR_WITH_CRISPASR
  caps |= VOXBAR_CAP_CRISPASR;
#endif
  return caps;
}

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
  if (!model_path || !model_path[0] || !pcm_float || sample_count <= 0) {
    return NULL;
  }
  struct whisper_context_params cparams = whisper_context_default_params();
  struct whisper_context* ctx = whisper_init_from_file_with_params(model_path, cparams);
  if (!ctx) return NULL;

  struct whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  wparams.n_threads = (threads > 0 && threads <= 32) ? threads : 4;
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
  voxbar_strbuf sb = {NULL, 0, 0};
  for (int i = 0; i < n_segments; i++) {
    const char* seg = whisper_full_get_segment_text(ctx, i);
    if (seg && seg[0]) {
      if (!voxbar_strbuf_append(&sb, seg, strlen(seg))) {
        free(sb.data);
        whisper_free(ctx);
        return NULL;
      }
    }
  }
  whisper_free(ctx);
  return sb.data;
#else
  (void)model_path;
  (void)pcm_float;
  (void)sample_count;
  (void)language;
  (void)threads;
  return NULL;
#endif
}

VOXBAR_EXPORT char* voxbar_crispasr_transcribe_pcm16(
    const char* model_path,
    const float* pcm_float,
    int32_t sample_count,
    int32_t sample_rate,
    const char* language,
    int32_t threads) {
#ifdef VOXBAR_WITH_CRISPASR
  if (!model_path || !model_path[0] || !pcm_float || sample_count <= 0) {
    return NULL;
  }
  if (sample_rate <= 0 || sample_rate > 192000) {
    sample_rate = 16000;
  }
  int n_threads = (threads > 0 && threads <= 32) ? threads : 4;
  const float* audio_ptr = pcm_float;
  int audio_len = sample_count;
  float* resampled = NULL;
  if (sample_rate != 16000) {
    int out_len = 0;
    if (crispasr_audio_resample(pcm_float, sample_count, sample_rate, 16000,
                                &resampled, &out_len) != 0 ||
        !resampled || out_len <= 0) {
      if (resampled) crispasr_audio_free(resampled);
      return NULL;
    }
    audio_ptr = resampled;
    audio_len = out_len;
  }

  crispasr_session* session = crispasr_session_open(model_path, n_threads);
  if (!session) {
    if (resampled) crispasr_audio_free(resampled);
    return NULL;
  }

  crispasr_session_result* res = NULL;
  if (language && language[0] && strcmp(language, "auto") != 0) {
    res = crispasr_session_transcribe_lang(session, audio_ptr, audio_len, language);
  } else {
    res = crispasr_session_transcribe(session, audio_ptr, audio_len);
  }
  if (resampled) crispasr_audio_free(resampled);
  if (!res) {
    crispasr_session_close(session);
    return NULL;
  }

  int n_segments = crispasr_session_result_n_segments(res);
  voxbar_strbuf sb = {NULL, 0, 0};
  for (int i = 0; i < n_segments; i++) {
    const char* seg = crispasr_session_result_segment_text(res, i);
    if (seg && seg[0]) {
      if (sb.len > 0 && sb.data[sb.len - 1] != ' ' && seg[0] != ' ') {
        if (!voxbar_strbuf_append(&sb, " ", 1)) {
          free(sb.data);
          crispasr_session_result_free(res);
          crispasr_session_close(session);
          return NULL;
        }
      }
      if (!voxbar_strbuf_append(&sb, seg, strlen(seg))) {
        free(sb.data);
        crispasr_session_result_free(res);
        crispasr_session_close(session);
        return NULL;
      }
    }
  }
  crispasr_session_result_free(res);
  crispasr_session_close(session);
  return sb.data;
#else
  (void)model_path;
  (void)pcm_float;
  (void)sample_count;
  (void)sample_rate;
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
  if (!model_dir || !model_dir[0] || !pcm_float || sample_count <= 0) {
    return NULL;
  }
  if (sample_rate <= 0 || sample_rate > 192000) {
    sample_rate = 16000;
  }
  SherpaOnnxOfflineRecognizerConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  char model_path[2048];
  char encoder_path[2048];
  char decoder_path[2048];
  char joiner_path[2048];
  char joiner_int8_path[2048];
  char tokens_path[2048];
  int t_len = snprintf(tokens_path, sizeof(tokens_path), "%s/tokens.txt", model_dir);
  if (t_len < 0 || (size_t)t_len >= sizeof(tokens_path) ||
      !voxbar_file_exists(tokens_path)) {
    return NULL;
  }

  int configured = 0;
#ifdef VOXBAR_WITH_SHERPA_COHERE
  /* Cohere Transcribe 2.0 Nano ONNX bundle: encoder.onnx + decoder.onnx + tokens.txt
   * (no transducer joiner). Compile with -DVOXBAR_WITH_SHERPA_COHERE when linking
   * sherpa-onnx >= 1.12.39 that exposes model_config.cohere_transcribe. */
  int e_len = snprintf(encoder_path, sizeof(encoder_path), "%s/encoder.onnx", model_dir);
  int d_len = snprintf(decoder_path, sizeof(decoder_path), "%s/decoder.onnx", model_dir);
  int j_len = snprintf(joiner_path, sizeof(joiner_path), "%s/joiner.onnx", model_dir);
  int ji_len = snprintf(joiner_int8_path, sizeof(joiner_int8_path), "%s/joiner.int8.onnx", model_dir);
  if (e_len > 0 && (size_t)e_len < sizeof(encoder_path) &&
      d_len > 0 && (size_t)d_len < sizeof(decoder_path) &&
      j_len > 0 && (size_t)j_len < sizeof(joiner_path) &&
      ji_len > 0 && (size_t)ji_len < sizeof(joiner_int8_path) &&
      voxbar_file_exists(encoder_path) &&
      voxbar_file_exists(decoder_path) &&
      !voxbar_file_exists(joiner_path) &&
      !voxbar_file_exists(joiner_int8_path)) {
    cfg.model_config.cohere_transcribe.encoder = encoder_path;
    cfg.model_config.cohere_transcribe.decoder = decoder_path;
    cfg.model_config.cohere_transcribe.language =
        (language && language[0] && strcmp(language, "auto") != 0) ? language : "en";
    cfg.model_config.cohere_transcribe.use_punct = 1;
    cfg.model_config.cohere_transcribe.use_itn = 1;
    configured = 1;
  }
#else
  (void)encoder_path;
  (void)decoder_path;
  (void)joiner_path;
  (void)joiner_int8_path;
#endif

  if (!configured) {
    int m_len = snprintf(model_path, sizeof(model_path), "%s/model.int8.onnx", model_dir);
    if (m_len < 0 || (size_t)m_len >= sizeof(model_path)) {
      return NULL;
    }
    /* Fall back to full-precision model.onnx when quantized file is not present. */
    if (!voxbar_file_exists(model_path)) {
      m_len = snprintf(model_path, sizeof(model_path), "%s/model.onnx", model_dir);
      if (m_len < 0 || (size_t)m_len >= sizeof(model_path) || !voxbar_file_exists(model_path)) {
        return NULL;
      }
    }
    cfg.model_config.sense_voice.model = model_path;
    cfg.model_config.sense_voice.language =
        (language && strcmp(language, "auto") != 0) ? language : "";
    cfg.model_config.sense_voice.use_itn = 1;
  }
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
  SherpaOnnxAcceptWaveformOffline(stream, sample_rate, pcm_float, sample_count);
  SherpaOnnxDecodeOfflineStream(rec, stream);
  const SherpaOnnxOfflineRecognizerResult* res = SherpaOnnxGetOfflineStreamResult(stream);
  char* out = NULL;
  if (res && res->text) {
    out = VOXBAR_STRDUP(res->text);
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
  if (!model_path || !model_path[0] || !user_prompt || !user_prompt[0]) {
    return NULL;
  }
  int32_t clamped_max = max_tokens;
  if (clamped_max < 16) clamped_max = 16;
  if (clamped_max > 2048) clamped_max = 2048;

  llama_backend_init();
  struct llama_model_params mparams = llama_model_default_params();
  struct llama_model* model = llama_model_load_from_file(model_path, mparams);
  if (!model) return NULL;

  const struct llama_vocab* vocab = llama_model_get_vocab(model);
  struct llama_context_params cparams = llama_context_default_params();
  cparams.n_ctx = 4096;
  cparams.n_threads = (threads > 0 && threads <= 32) ? threads : 4;
  struct llama_context* ctx = llama_init_from_model(model, cparams);
  if (!ctx || !vocab) {
    if (ctx) llama_free(ctx);
    llama_model_free(model);
    return NULL;
  }

  /* Build ChatML prompt compatible with Qwen3 / Qwen3.5 GGUF models. */
  voxbar_strbuf prompt = {NULL, 0, 0};
  const char* sys = (system_prompt && system_prompt[0])
      ? system_prompt
      : "You are VoxBar, a concise local-first meeting assistant.";
  const char* p1 = "<|im_start|>system\n";
  const char* p2 = "<|im_end|>\n<|im_start|>user\n";
  const char* p3 = "<|im_end|>\n<|im_start|>assistant\n";
  if (!voxbar_strbuf_append(&prompt, p1, strlen(p1)) ||
      !voxbar_strbuf_append(&prompt, sys, strlen(sys)) ||
      !voxbar_strbuf_append(&prompt, p2, strlen(p2)) ||
      !voxbar_strbuf_append(&prompt, user_prompt, strlen(user_prompt)) ||
      !voxbar_strbuf_append(&prompt, p3, strlen(p3))) {
    free(prompt.data);
    llama_free(ctx);
    llama_model_free(model);
    return NULL;
  }

  int32_t n_prompt = -llama_tokenize(
      vocab, prompt.data, (int32_t)prompt.len, NULL, 0, true, true);
  if (n_prompt <= 0 || n_prompt > (int32_t)cparams.n_ctx - 32) {
    free(prompt.data);
    llama_free(ctx);
    llama_model_free(model);
    return NULL;
  }

  llama_token* tokens = (llama_token*)malloc((size_t)n_prompt * sizeof(llama_token));
  if (!tokens) {
    free(prompt.data);
    llama_free(ctx);
    llama_model_free(model);
    return NULL;
  }
  int32_t tokenized = llama_tokenize(
      vocab, prompt.data, (int32_t)prompt.len, tokens, n_prompt, true, true);
  free(prompt.data);
  if (tokenized <= 0) {
    free(tokens);
    llama_free(ctx);
    llama_model_free(model);
    return NULL;
  }

  struct llama_sampler* sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
  llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.2f));
  llama_sampler_chain_add(sampler, llama_sampler_init_greedy());

  voxbar_strbuf out = {NULL, 0, 0};
  struct llama_batch batch = llama_batch_get_one(tokens, tokenized);
  if (llama_decode(ctx, batch) == 0) {
    for (int32_t step = 0; step < clamped_max; step++) {
      llama_token next_tok = llama_sampler_sample(sampler, ctx, -1);
      if (llama_vocab_is_eog(vocab, next_tok)) {
        break;
      }
      char piece[256];
      int32_t n_piece = llama_token_to_piece(
          vocab, next_tok, piece, (int32_t)sizeof(piece), 0, true);
      if (n_piece > 0) {
        if (!voxbar_strbuf_append(&out, piece, (size_t)n_piece)) {
          free(out.data);
          out.data = NULL;
          break;
        }
      }
      batch = llama_batch_get_one(&next_tok, 1);
      if (llama_decode(ctx, batch) != 0) {
        break;
      }
    }
  }

  llama_sampler_free(sampler);
  free(tokens);
  llama_free(ctx);
  llama_model_free(model);
  return out.data;
#else
  (void)model_path;
  (void)system_prompt;
  (void)user_prompt;
  (void)max_tokens;
  (void)threads;
  return NULL;
#endif
}
