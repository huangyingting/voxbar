/*
 * VoxBar speech front end, built into voxbar_sherpa:
 *   - Silero VAD speech probabilities (v4 h/c or v5 state models)
 *   - WeSpeaker speaker embeddings (80-dim Kaldi fbank -> 256-dim vector)
 *   - streaming speaker diarization: NVIDIA Sortformer v2 (4/8 speakers, one
 *     ONNX file) and Nemotron 3 (embed.onnx + step_int8.onnx)
 *
 * Runs on the onnxruntime that sherpa-onnx already loads. The streaming
 * logic follows parakeet-rs (Sortformer v2) and the Nemotron 3 model card's
 * reference implementation; per-frame outputs match NeMo's offline pipeline.
 */

#if defined(_MSC_VER) && !defined(_CRT_SECURE_NO_WARNINGS)
#define _CRT_SECURE_NO_WARNINGS
#endif

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <dlfcn.h>
#include <sys/stat.h>
#endif

#include "onnxruntime_c_api.h"
#include "voxbar_internal.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define VS_SR 16000
#define VS_NFFT 512
#define VS_NBINS (VS_NFFT / 2 + 1)
#define VS_HOP 160
#define VS_NMELS 128
#define VS_EMB 512
#define VS_SUB 8 /* mel frames per model frame (80 ms) */

/* ------------------------------------------------------------ onnxruntime */

static const OrtApi* g_ort = NULL;
static OrtEnv* g_env = NULL;
static OrtMemoryInfo* g_mem = NULL;
static float g_empty_f32 = 0.0f; /* backing store for zero-length tensors */

typedef const OrtApiBase*(ORT_API_CALL* vs_get_api_base_fn)(void);

static vs_get_api_base_fn vs_find_ort(void) {
#if defined(_WIN32)
  HMODULE m = GetModuleHandleW(L"onnxruntime.dll");
  if (!m) m = LoadLibraryW(L"onnxruntime.dll");
  return m ? (vs_get_api_base_fn)(void*)GetProcAddress(m, "OrtGetApiBase") : NULL;
#elif defined(__APPLE__)
  return (vs_get_api_base_fn)dlsym(RTLD_DEFAULT, "OrtGetApiBase");
#else
  void* h = dlopen("libonnxruntime.so", RTLD_NOW | RTLD_NOLOAD);
  if (!h) h = dlopen("libonnxruntime.so", RTLD_NOW);
  void* fn = h ? dlsym(h, "OrtGetApiBase") : NULL;
  if (!fn) fn = dlsym(RTLD_DEFAULT, "OrtGetApiBase");
  return (vs_get_api_base_fn)fn;
#endif
}

/* For calls whose failure the caller already copes with. */
static void vs_drop(OrtStatus* status) {
  if (status) g_ort->ReleaseStatus(status);
}

static int vs_ok(OrtStatus* status, const char* stage) {
  if (!status) return 1;
  voxbar_set_error(stage, g_ort->GetErrorMessage(status));
  g_ort->ReleaseStatus(status);
  return 0;
}

/* Must be called with voxbar_lock() held. */
static int vs_init_locked(void) {
  if (g_env) return 1;
  vs_get_api_base_fn get_base = vs_find_ort();
  if (!get_base) {
    voxbar_set_error("onnxruntime not loaded", NULL);
    return 0;
  }
  const OrtApiBase* base = get_base();
  /* The API table only grows; any version >= 11 has every call used here. */
  for (int v = ORT_API_VERSION; v >= 11 && !g_ort; v--) g_ort = base->GetApi(v);
  if (!g_ort) {
    voxbar_set_error("onnxruntime too old", base->GetVersionString());
    return 0;
  }
  if (!vs_ok(g_ort->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "voxbar", &g_env),
             "onnxruntime env")) {
    return 0;
  }
  if (!vs_ok(g_ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault,
                                        &g_mem),
             "onnxruntime memory info")) {
    g_ort->ReleaseEnv(g_env);
    g_env = NULL;
    return 0;
  }
  return 1;
}

static int vs_init(void) {
  voxbar_lock();
  int ok = vs_init_locked();
  voxbar_unlock();
  return ok;
}

static OrtSession* vs_open_session(const char* path, int threads) {
  OrtSessionOptions* so = NULL;
  OrtSession* session = NULL;
  if (!vs_ok(g_ort->CreateSessionOptions(&so), "session options")) return NULL;
  vs_drop(g_ort->SetIntraOpNumThreads(so, threads > 0 && threads <= 32 ? threads : 2));
  vs_drop(g_ort->SetInterOpNumThreads(so, 1));
  /* Idle pool threads sleep instead of spinning: these models run in short
   * bursts (Silero every 32 ms), so spinning only burns CPU and battery. */
  vs_drop(g_ort->AddSessionConfigEntry(so, "session.intra_op.allow_spinning", "0"));
  vs_drop(g_ort->AddSessionConfigEntry(so, "session.inter_op.allow_spinning", "0"));
  if (voxbar_int8_needs_precise_kernels()) {
    vs_drop(g_ort->AddSessionConfigEntry(so, "session.x64quantprecision", "1"));
  }
  vs_drop(g_ort->SetSessionGraphOptimizationLevel(so, ORT_ENABLE_ALL));
#if defined(_WIN32)
  int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  wchar_t* wpath = wlen > 0 ? (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t)) : NULL;
  if (wpath && MultiByteToWideChar(CP_UTF8, 0, path, -1, wpath, wlen) > 0) {
    if (!vs_ok(g_ort->CreateSession(g_env, wpath, so, &session), path)) session = NULL;
  } else {
    voxbar_set_error("invalid model path", path);
  }
  free(wpath);
#else
  if (!vs_ok(g_ort->CreateSession(g_env, path, so, &session), path)) session = NULL;
#endif
  g_ort->ReleaseSessionOptions(so);
  return session;
}

static OrtValue* vs_tensor(void* data, size_t bytes, const int64_t* shape,
                           size_t rank, ONNXTensorElementDataType type) {
  OrtValue* value = NULL;
  if (!data || bytes == 0) data = &g_empty_f32;
  if (!vs_ok(g_ort->CreateTensorWithDataAsOrtValue(g_mem, data, bytes, shape,
                                                   rank, type, &value),
             "create tensor")) {
    return NULL;
  }
  return value;
}

static OrtValue* vs_f32(float* data, const int64_t* shape, size_t rank) {
  size_t n = 1;
  for (size_t i = 0; i < rank; i++) n *= (size_t)shape[i];
  return vs_tensor(data, n * sizeof(float), shape, rank,
                   ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT);
}

static OrtValue* vs_i64(int64_t* data, const int64_t* shape, size_t rank) {
  size_t n = 1;
  for (size_t i = 0; i < rank; i++) n *= (size_t)shape[i];
  return vs_tensor(data, n * sizeof(int64_t), shape, rank,
                   ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64);
}

static void vs_release(OrtValue** values, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (values[i]) g_ort->ReleaseValue(values[i]);
    values[i] = NULL;
  }
}

/* Output data and dims (up to 4) of a float tensor. */
static float* vs_out(OrtValue* value, int64_t* dims, size_t* rank) {
  float* data = NULL;
  OrtTensorTypeAndShapeInfo* info = NULL;
  if (!vs_ok(g_ort->GetTensorMutableData(value, (void**)&data), "output data")) return NULL;
  if (!vs_ok(g_ort->GetTensorTypeAndShape(value, &info), "output shape")) return NULL;
  size_t r = 0;
  vs_drop(g_ort->GetDimensionsCount(info, &r));
  if (r > 4) r = 4;
  vs_drop(g_ort->GetDimensions(info, dims, r));
  g_ort->ReleaseTensorTypeAndShapeInfo(info);
  *rank = r;
  return data;
}

static int vs_has_input(OrtSession* s, const char* name) {
  OrtAllocator* alloc = NULL;
  size_t count = 0;
  int found = 0;
  vs_drop(g_ort->GetAllocatorWithDefaultOptions(&alloc));
  vs_drop(g_ort->SessionGetInputCount(s, &count));
  for (size_t i = 0; i < count && !found; i++) {
    char* n = NULL;
    OrtStatus* st = g_ort->SessionGetInputName(s, i, alloc, &n);
    if (!st && n) {
      found = strcmp(n, name) == 0;
      vs_drop(g_ort->AllocatorFree(alloc, n));
    }
    vs_drop(st);
  }
  return found;
}

static int vs_meta_int(OrtSession* s, const char* key, int fallback) {
  OrtModelMetadata* meta = NULL;
  OrtAllocator* alloc = NULL;
  char* value = NULL;
  int result = fallback;
  vs_drop(g_ort->GetAllocatorWithDefaultOptions(&alloc));
  OrtStatus* st = g_ort->SessionGetModelMetadata(s, &meta);
  if (st || !meta) {
    vs_drop(st);
    return fallback;
  }
  st = g_ort->ModelMetadataLookupCustomMetadataMap(meta, alloc, key, &value);
  if (!st && value) {
    int v = atoi(value);
    if (v > 0) result = v;
    vs_drop(g_ort->AllocatorFree(alloc, value));
  }
  vs_drop(st);
  g_ort->ReleaseModelMetadata(meta);
  return result;
}

/* Size of the last axis of output 0 (speakers), or -1. */
static int64_t vs_output_last_dim(OrtSession* s) {
  OrtTypeInfo* type = NULL;
  const OrtTensorTypeAndShapeInfo* tensor = NULL;
  int64_t dims[4] = {0};
  size_t rank = 0;
  OrtStatus* st = g_ort->SessionGetOutputTypeInfo(s, 0, &type);
  if (st || !type) {
    vs_drop(st);
    return -1;
  }
  vs_drop(g_ort->CastTypeInfoToTensorInfo(type, &tensor));
  if (tensor) {
    vs_drop(g_ort->GetDimensionsCount(tensor, &rank));
    if (rank > 4) rank = 4;
    vs_drop(g_ort->GetDimensions(tensor, dims, rank));
  }
  g_ort->ReleaseTypeInfo(type);
  return rank > 0 ? dims[rank - 1] : -1;
}

/* ------------------------------------------------------------------- FFT */

typedef struct {
  double cos_t[VS_NFFT / 2];
  double sin_t[VS_NFFT / 2];
  int rev[VS_NFFT];
} vs_fft;

static void vs_fft_init(vs_fft* f) {
  int levels = 0;
  while ((1 << levels) < VS_NFFT) levels++;
  for (int i = 0; i < VS_NFFT; i++) {
    int r = 0;
    for (int b = 0; b < levels; b++) r |= ((i >> b) & 1) << (levels - 1 - b);
    f->rev[i] = r;
  }
  for (int i = 0; i < VS_NFFT / 2; i++) {
    f->cos_t[i] = cos(2.0 * M_PI * i / VS_NFFT);
    f->sin_t[i] = sin(2.0 * M_PI * i / VS_NFFT);
  }
}

/* In-place radix-2 FFT, then power spectrum of the first VS_NBINS bins. */
static void vs_power_spectrum(const vs_fft* f, double* re, double* im, double* pow_out) {
  for (int i = 0; i < VS_NFFT; i++) {
    int j = f->rev[i];
    if (j > i) {
      double t = re[i]; re[i] = re[j]; re[j] = t;
      t = im[i]; im[i] = im[j]; im[j] = t;
    }
  }
  for (int size = 2; size <= VS_NFFT; size *= 2) {
    int half = size / 2, step = VS_NFFT / size;
    for (int i = 0; i < VS_NFFT; i += size) {
      for (int j = 0, k = 0; j < half; j++, k += step) {
        int a = i + j, b = a + half;
        double tr = re[b] * f->cos_t[k] + im[b] * f->sin_t[k];
        double ti = -re[b] * f->sin_t[k] + im[b] * f->cos_t[k];
        re[b] = re[a] - tr;
        im[b] = im[a] - ti;
        re[a] += tr;
        im[a] += ti;
      }
    }
  }
  for (int k = 0; k < VS_NBINS; k++) pow_out[k] = re[k] * re[k] + im[k] * im[k];
}

/* ------------------------------------------------------ NeMo log-mel (128) */

typedef struct {
  float filters[VS_NMELS * VS_NBINS];
  int lo[VS_NMELS], hi[VS_NMELS];
  double window[VS_NFFT];
  vs_fft fft;
} vs_melbank;

static double vs_hz_to_mel(double f) {
  const double f_sp = 200.0 / 3, min_log_hz = 1000.0;
  const double min_log_mel = min_log_hz / f_sp, logstep = log(6.4) / 27.0;
  return f >= min_log_hz ? min_log_mel + log(f / min_log_hz) / logstep : f / f_sp;
}

static double vs_mel_to_hz(double m) {
  const double f_sp = 200.0 / 3, min_log_hz = 1000.0;
  const double min_log_mel = min_log_hz / f_sp, logstep = log(6.4) / 27.0;
  return m >= min_log_mel ? min_log_hz * exp(logstep * (m - min_log_mel)) : f_sp * m;
}

/* librosa.filters.mel(sr=16000, n_fft=512, n_mels=128), Slaney scale and
 * norm: identical to Nemotron's mel_filters.bin. */
static void vs_slaney_filters(float* out) {
  double mel_f[VS_NMELS + 2];
  double lo = vs_hz_to_mel(0.0), hi = vs_hz_to_mel(VS_SR / 2.0);
  for (int i = 0; i < VS_NMELS + 2; i++) {
    mel_f[i] = vs_mel_to_hz(lo + (hi - lo) * i / (VS_NMELS + 1));
  }
  for (int m = 0; m < VS_NMELS; m++) {
    double enorm = 2.0 / (mel_f[m + 2] - mel_f[m]);
    for (int k = 0; k < VS_NBINS; k++) {
      double freq = (double)k * VS_SR / VS_NFFT;
      double lower = (freq - mel_f[m]) / (mel_f[m + 1] - mel_f[m]);
      double upper = (mel_f[m + 2] - freq) / (mel_f[m + 2] - mel_f[m + 1]);
      double w = lower < upper ? lower : upper;
      out[m * VS_NBINS + k] = (float)((w > 0 ? w : 0) * enorm);
    }
  }
}

static void vs_melbank_init(vs_melbank* mb, const float* filters) {
  if (filters) {
    memcpy(mb->filters, filters, sizeof(mb->filters));
  } else {
    vs_slaney_filters(mb->filters);
  }
  for (int m = 0; m < VS_NMELS; m++) {
    mb->lo[m] = VS_NBINS;
    mb->hi[m] = 0;
    for (int k = 0; k < VS_NBINS; k++) {
      if (mb->filters[m * VS_NBINS + k] != 0.0f) {
        if (k < mb->lo[m]) mb->lo[m] = k;
        mb->hi[m] = k + 1;
      }
    }
  }
  /* Symmetric hann(400) zero-padded to 512 and centred, as NeMo/torch.stft. */
  memset(mb->window, 0, sizeof(mb->window));
  for (int i = 0; i < 400; i++) {
    mb->window[(VS_NFFT - 400) / 2 + i] = 0.5 - 0.5 * cos(2.0 * M_PI * i / 399.0);
  }
  vs_fft_init(&mb->fft);
}

/* Log-mel frames [f0, f1) of a recording `total` samples long, of which
 * `audio` holds the samples from `base` on. Pre-emphasis 0.97 (first sample
 * kept), centred STFT with zero padding, log(x + 2^-24). out: [f1-f0, 128]. */
static void vs_logmel(const vs_melbank* mb, const float* audio, int64_t base,
                      int64_t total, int64_t f0, int64_t f1, float* out) {
  double re[VS_NFFT], im[VS_NFFT], pw[VS_NBINS];
  for (int64_t f = f0; f < f1; f++) {
    int64_t s = f * VS_HOP - VS_NFFT / 2;
    for (int i = 0; i < VS_NFFT; i++) {
      int64_t j = s + i;
      double x = 0.0;
      if (j == 0) {
        x = audio[-base];
      } else if (j > 0 && j < total) {
        x = (float)(audio[j - base] - 0.97f * audio[j - 1 - base]);
      }
      re[i] = x * mb->window[i];
      im[i] = 0.0;
    }
    vs_power_spectrum(&mb->fft, re, im, pw);
    float* row = out + (f - f0) * VS_NMELS;
    for (int m = 0; m < VS_NMELS; m++) {
      double acc = 0.0;
      const float* w = mb->filters + m * VS_NBINS;
      for (int k = mb->lo[m]; k < mb->hi[m]; k++) acc += w[k] * pw[k];
      row[m] = (float)log(acc + 5.9604644775390625e-8);
    }
  }
}

/* ------------------------------------------------------------ Silero VAD */

typedef struct {
  OrtSession* session;
  int v5; /* state[2,1,128] + 64 context samples instead of h/c[2,1,64] */
  float h[128], c[128], state[256], context[64];
  float pending[512];
  int npending;
} vs_vad;

VOXBAR_EXPORT void* voxbar_vad_open(const char* model_path, int32_t threads) {
  voxbar_clear_error();
  if (!model_path || !model_path[0]) {
    voxbar_set_error("invalid argument", "empty VAD model path");
    return NULL;
  }
  if (!vs_init()) return NULL;
  vs_vad* v = (vs_vad*)calloc(1, sizeof(vs_vad));
  if (!v) return NULL;
  v->session = vs_open_session(model_path, threads > 0 ? threads : 1);
  if (!v->session) {
    free(v);
    return NULL;
  }
  v->v5 = vs_has_input(v->session, "state");
  return v;
}

VOXBAR_EXPORT void voxbar_vad_close(void* handle) {
  vs_vad* v = (vs_vad*)handle;
  if (!v) return;
  if (v->session) g_ort->ReleaseSession(v->session);
  free(v);
}

static int vs_vad_window(vs_vad* v, const float* window, float* prob) {
  int64_t sr = VS_SR;
  int64_t sr_shape[1] = {1};
  OrtValue* in[4] = {NULL, NULL, NULL, NULL};
  OrtValue* out[3] = {NULL, NULL, NULL};
  int ok = 0;
  if (v->v5) {
    float input[576];
    memcpy(input, v->context, sizeof(v->context));
    memcpy(input + 64, window, 512 * sizeof(float));
    int64_t in_shape[2] = {1, 576}, st_shape[3] = {2, 1, 128};
    const char* in_names[3] = {"input", "state", "sr"};
    const char* out_names[2] = {"output", "stateN"};
    in[0] = vs_f32(input, in_shape, 2);
    in[1] = vs_f32(v->state, st_shape, 3);
    in[2] = vs_i64(&sr, sr_shape, 0);
    if (in[0] && in[1] && in[2] &&
        vs_ok(g_ort->Run(v->session, NULL, in_names, (const OrtValue* const*)in, 3,
                         out_names, 2, out),
              "silero vad")) {
      int64_t dims[4];
      size_t rank;
      float* p = vs_out(out[0], dims, &rank);
      float* st = vs_out(out[1], dims, &rank);
      if (p && st) {
        *prob = p[0];
        memcpy(v->state, st, sizeof(v->state));
        memcpy(v->context, window + 512 - 64, sizeof(v->context));
        ok = 1;
      }
    }
    vs_release(in, 3);
    vs_release(out, 2);
  } else {
    int64_t in_shape[2] = {1, 512}, hc_shape[3] = {2, 1, 64};
    const char* in_names[4] = {"input", "sr", "h", "c"};
    const char* out_names[3] = {"output", "hn", "cn"};
    in[0] = vs_f32((float*)window, in_shape, 2);
    in[1] = vs_i64(&sr, sr_shape, 0);
    in[2] = vs_f32(v->h, hc_shape, 3);
    in[3] = vs_f32(v->c, hc_shape, 3);
    if (in[0] && in[1] && in[2] && in[3] &&
        vs_ok(g_ort->Run(v->session, NULL, in_names, (const OrtValue* const*)in, 4,
                         out_names, 3, out),
              "silero vad")) {
      int64_t dims[4];
      size_t rank;
      float* p = vs_out(out[0], dims, &rank);
      float* hn = vs_out(out[1], dims, &rank);
      float* cn = vs_out(out[2], dims, &rank);
      if (p && hn && cn) {
        *prob = p[0];
        memcpy(v->h, hn, sizeof(v->h));
        memcpy(v->c, cn, sizeof(v->c));
        ok = 1;
      }
    }
    vs_release(in, 4);
    vs_release(out, 3);
  }
  return ok;
}

/* Feeds 16 kHz mono samples; writes one speech probability per completed
 * 512-sample (32 ms) window into probs (up to cap). Leftover samples carry
 * over to the next call. Returns the number of probabilities, or -1. */
VOXBAR_EXPORT int32_t voxbar_vad_accept(void* handle, const float* pcm,
                                        int32_t n, float* probs, int32_t cap) {
  voxbar_clear_error();
  vs_vad* v = (vs_vad*)handle;
  if (!v || (!pcm && n > 0) || !probs) {
    voxbar_set_error("invalid argument", "vad handle, audio or output");
    return -1;
  }
  int32_t count = 0;
  for (int32_t i = 0; i < n; i++) {
    v->pending[v->npending++] = pcm[i];
    if (v->npending == 512) {
      v->npending = 0;
      float p = 0.0f;
      if (!vs_vad_window(v, v->pending, &p)) return -1;
      if (count < cap) probs[count] = p;
      count++;
    }
  }
  return count < cap ? count : cap;
}

/* ------------------------------------------------- WeSpeaker (Kaldi fbank) */

#define VS_FB_BINS 80
#define VS_FB_LEN 400

typedef struct {
  float banks[VS_FB_BINS * VS_NBINS];
  double window[VS_FB_LEN];
  vs_fft fft;
} vs_fbank;

static void vs_fbank_init(vs_fbank* fb) {
  double lo = 1127.0 * log(1.0 + 20.0 / 700.0);
  double hi = 1127.0 * log(1.0 + (VS_SR / 2.0) / 700.0);
  double delta = (hi - lo) / (VS_FB_BINS + 1);
  memset(fb->banks, 0, sizeof(fb->banks));
  for (int m = 0; m < VS_FB_BINS; m++) {
    double l = lo + m * delta, c = l + delta, r = c + delta;
    for (int k = 0; k < VS_NFFT / 2; k++) {
      double mel = 1127.0 * log(1.0 + ((double)k * VS_SR / VS_NFFT) / 700.0);
      double up = (mel - l) / (c - l), down = (r - mel) / (r - c);
      double w = up < down ? up : down;
      fb->banks[m * VS_NBINS + k] = (float)(w > 0 ? w : 0);
    }
  }
  for (int i = 0; i < VS_FB_LEN; i++) {
    fb->window[i] = 0.54 - 0.46 * cos(2.0 * M_PI * i / (VS_FB_LEN - 1));
  }
  vs_fft_init(&fb->fft);
}

/* torchaudio.compliance.kaldi.fbank(wave * 32768, num_mel_bins=80,
 * frame_length=25, frame_shift=10, dither=0, window_type='hamming'),
 * then mean normalization over time. Returns frames written to out. */
static int64_t vs_kaldi_fbank(const vs_fbank* fb, const float* audio, int64_t n,
                              float* out) {
  int64_t frames = n >= VS_FB_LEN ? 1 + (n - VS_FB_LEN) / VS_HOP : 0;
  double re[VS_NFFT], im[VS_NFFT], pw[VS_NBINS], x[VS_FB_LEN];
  for (int64_t f = 0; f < frames; f++) {
    const float* src = audio + f * VS_HOP;
    double mean = 0.0;
    for (int i = 0; i < VS_FB_LEN; i++) {
      x[i] = src[i] * 32768.0;
      mean += x[i];
    }
    mean /= VS_FB_LEN;
    for (int i = 0; i < VS_FB_LEN; i++) x[i] -= mean;
    for (int i = VS_FB_LEN - 1; i > 0; i--) x[i] -= 0.97 * x[i - 1];
    x[0] -= 0.97 * x[0];
    for (int i = 0; i < VS_NFFT; i++) {
      re[i] = i < VS_FB_LEN ? x[i] * fb->window[i] : 0.0;
      im[i] = 0.0;
    }
    vs_power_spectrum(&fb->fft, re, im, pw);
    for (int m = 0; m < VS_FB_BINS; m++) {
      double acc = 0.0;
      for (int k = 0; k < VS_NBINS; k++) acc += fb->banks[m * VS_NBINS + k] * pw[k];
      out[f * VS_FB_BINS + m] = (float)log(acc > 1.1920929e-07 ? acc : 1.1920929e-07);
    }
  }
  for (int m = 0; m < VS_FB_BINS && frames > 0; m++) {
    double mean = 0.0;
    for (int64_t f = 0; f < frames; f++) mean += out[f * VS_FB_BINS + m];
    mean /= (double)frames;
    for (int64_t f = 0; f < frames; f++) out[f * VS_FB_BINS + m] -= (float)mean;
  }
  return frames;
}

static OrtSession* g_spk_session = NULL;
static char* g_spk_path = NULL;
static int g_spk_threads = 0;
static vs_fbank* g_fbank = NULL;

VOXBAR_EXPORT void voxbar_speaker_release(void) {
  voxbar_lock();
  if (g_spk_session) g_ort->ReleaseSession(g_spk_session);
  g_spk_session = NULL;
  free(g_spk_path);
  g_spk_path = NULL;
  voxbar_unlock();
}

/* L2-normalized speaker embedding of 16 kHz mono audio (at least 25 ms).
 * Writes up to cap values; returns the embedding size, or -1. */
VOXBAR_EXPORT int32_t voxbar_speaker_embed(const char* model_path,
                                           const float* pcm, int32_t n,
                                           float* out, int32_t cap,
                                           int32_t threads) {
  voxbar_clear_error();
  if (!model_path || !model_path[0] || !pcm || n < VS_FB_LEN || !out) {
    voxbar_set_error("invalid argument", "speaker model, audio (>= 25 ms) or output");
    return -1;
  }
  voxbar_lock();
  int32_t result = -1;
  float* feats = NULL;
  OrtValue* in[1] = {NULL};
  OrtValue* outs[1] = {NULL};
  if (!vs_init_locked()) goto done;
  if (!g_fbank) {
    g_fbank = (vs_fbank*)malloc(sizeof(vs_fbank));
    if (!g_fbank) goto done;
    vs_fbank_init(g_fbank);
  }
  if (!g_spk_session || !g_spk_path || strcmp(g_spk_path, model_path) != 0 ||
      g_spk_threads != threads) {
    if (g_spk_session) g_ort->ReleaseSession(g_spk_session);
    free(g_spk_path);
    g_spk_path = NULL;
    g_spk_session = vs_open_session(model_path, threads);
    if (!g_spk_session) goto done;
    size_t len = strlen(model_path);
    g_spk_path = (char*)malloc(len + 1);
    if (g_spk_path) memcpy(g_spk_path, model_path, len + 1);
    g_spk_threads = threads;
  }
  int64_t frames = 1 + ((int64_t)n - VS_FB_LEN) / VS_HOP;
  feats = (float*)malloc((size_t)frames * VS_FB_BINS * sizeof(float));
  if (!feats) goto done;
  vs_kaldi_fbank(g_fbank, pcm, n, feats);
  int64_t shape[3] = {1, frames, VS_FB_BINS};
  const char* in_names[1] = {"feats"};
  const char* out_names[1] = {"embs"};
  in[0] = vs_f32(feats, shape, 3);
  if (!in[0] || !vs_ok(g_ort->Run(g_spk_session, NULL, in_names,
                                  (const OrtValue* const*)in, 1, out_names, 1, outs),
                       "speaker embedding")) {
    goto done;
  }
  int64_t dims[4];
  size_t rank;
  float* e = vs_out(outs[0], dims, &rank);
  if (!e || rank < 2) goto done;
  int32_t dim = (int32_t)dims[rank - 1];
  double norm = 0.0;
  for (int32_t i = 0; i < dim; i++) norm += (double)e[i] * e[i];
  norm = sqrt(norm) + 1e-9;
  for (int32_t i = 0; i < dim && i < cap; i++) out[i] = (float)(e[i] / norm);
  result = dim;
done:
  vs_release(in, 1);
  vs_release(outs, 1);
  free(feats);
  voxbar_unlock();
  return result;
}

/* ---------------------------------------------------- speaker diarization */

enum { VS_SORTFORMER = 1, VS_NEMOTRON = 2 };

typedef struct {
  int kind;
  OrtSession* step;  /* Sortformer graph, or Nemotron step_int8.onnx */
  OrtSession* embed; /* Nemotron embed.onnx */
  int nspk;
  int chunk, rc, fifo_cap, cache_cap, update, sil_per_spk;
  vs_melbank* mel;
  float silence[VS_EMB]; /* Nemotron: learned; Sortformer: running mean */
  int64_t n_sil;
  /* speaker cache and FIFO of 80 ms embeddings, with their predictions */
  float* cache;
  float* cache_p;
  int ncache;
  int cache_p_valid; /* Sortformer: cache predictions tracked */
  float* fifo;
  float* fifo_p;
  int nfifo;
  /* audio from sample `base` on; `total` samples received so far */
  float* audio;
  int64_t base, total;
  size_t audio_cap;
  int64_t next; /* next chunk start, in 80 ms frames */
  /* frames produced by the current call */
  float* out;
  int64_t nout;
  size_t out_cap;
} vs_diar;

static int vs_grow(float** buf, size_t* cap, size_t need) {
  if (need <= *cap) return 1;
  size_t next = *cap ? *cap : 4096;
  while (next < need) next *= 2;
  float* p = (float*)realloc(*buf, next * sizeof(float));
  if (!p) return 0;
  *buf = p;
  *cap = next;
  return 1;
}

static int vs_emit(vs_diar* d, const float* frames, int n) {
  size_t cap = d->out_cap;
  if (!vs_grow(&d->out, &cap, (size_t)(d->nout + n) * d->nspk)) return 0;
  d->out_cap = cap;
  memcpy(d->out + d->nout * d->nspk, frames, (size_t)n * d->nspk * sizeof(float));
  d->nout += n;
  return 1;
}

static int vs_file_exists(const char* path) {
#if defined(_WIN32)
  int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  if (wlen <= 0) return 0;
  wchar_t* w = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
  if (!w) return 0;
  MultiByteToWideChar(CP_UTF8, 0, path, -1, w, wlen);
  DWORD attr = GetFileAttributesW(w);
  free(w);
  return attr != INVALID_FILE_ATTRIBUTES && !(attr & FILE_ATTRIBUTE_DIRECTORY);
#else
  struct stat st;
  return stat(path, &st) == 0 && S_ISREG(st.st_mode);
#endif
}

static FILE* vs_fopen(const char* path) {
#if defined(_WIN32)
  int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  if (wlen <= 0) return NULL;
  wchar_t* w = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
  if (!w) return NULL;
  MultiByteToWideChar(CP_UTF8, 0, path, -1, w, wlen);
  FILE* f = _wfopen(w, L"rb");
  free(w);
  return f;
#else
  return fopen(path, "rb");
#endif
}

static int vs_read_floats(const char* path, float* out, size_t n) {
  FILE* f = vs_fopen(path);
  if (!f) return 0;
  size_t got = fread(out, sizeof(float), n, f);
  fclose(f);
  return got == n;
}

VOXBAR_EXPORT void voxbar_diar_close(void* handle) {
  vs_diar* d = (vs_diar*)handle;
  if (!d) return;
  if (d->step) g_ort->ReleaseSession(d->step);
  if (d->embed) g_ort->ReleaseSession(d->embed);
  free(d->mel);
  free(d->cache);
  free(d->cache_p);
  free(d->fifo);
  free(d->fifo_p);
  free(d->audio);
  free(d->out);
  free(d);
}

/* Clears the stream so the next feed starts a new recording. */
VOXBAR_EXPORT void voxbar_diar_reset(void* handle) {
  vs_diar* d = (vs_diar*)handle;
  if (!d) return;
  d->ncache = d->nfifo = 0;
  d->cache_p_valid = 0;
  d->base = d->total = 0;
  d->next = 0;
  if (d->kind == VS_SORTFORMER) {
    memset(d->silence, 0, sizeof(d->silence));
    d->n_sil = 0;
  }
}

/* `path` is a Sortformer v2 .onnx file or a Nemotron 3 folder (embed.onnx,
 * step_int8.onnx, mel_filters.bin, silence_embeds.bin). `chunk_frames`
 * (Sortformer; 0 = the model's own) sets how many 80 ms frames each step
 * adds: each step also runs over the speaker cache and FIFO, so longer
 * chunks cost less per second of audio (248 instead of 124: about 40% less
 * CPU at the same speaker accuracy) and give speakers a little later. */
VOXBAR_EXPORT void* voxbar_diar_open(const char* path, int32_t threads,
                                     int32_t chunk_frames) {
  voxbar_clear_error();
  if (!path || !path[0]) {
    voxbar_set_error("invalid argument", "empty diarizer path");
    return NULL;
  }
  if (!vs_init()) return NULL;
  vs_diar* d = (vs_diar*)calloc(1, sizeof(vs_diar));
  if (!d) return NULL;
  d->mel = (vs_melbank*)malloc(sizeof(vs_melbank));
  if (!d->mel) goto fail;
  if (vs_file_exists(path)) {
    d->kind = VS_SORTFORMER;
    d->step = vs_open_session(path, threads);
    if (!d->step) goto fail;
    d->nspk = (int)vs_output_last_dim(d->step);
    d->chunk = vs_meta_int(d->step, "chunk_len", 124);
    if (chunk_frames >= 16 && chunk_frames <= 1000) d->chunk = chunk_frames;
    d->fifo_cap = vs_meta_int(d->step, "fifo_len", 124);
    d->cache_cap = vs_meta_int(d->step, "spkcache_len", 188);
    d->rc = vs_meta_int(d->step, "right_context", 1);
    d->sil_per_spk = 3;
    vs_melbank_init(d->mel, NULL);
  } else {
    char p[2048];
    float* filters = (float*)malloc(sizeof(float) * VS_NMELS * VS_NBINS);
    d->kind = VS_NEMOTRON;
    snprintf(p, sizeof(p), "%s/mel_filters.bin", path);
    if (!filters || !vs_read_floats(p, filters, (size_t)VS_NMELS * VS_NBINS)) {
      free(filters);
      voxbar_set_error("Nemotron mel_filters.bin missing", p);
      goto fail;
    }
    vs_melbank_init(d->mel, filters);
    free(filters);
    snprintf(p, sizeof(p), "%s/silence_embeds.bin", path);
    if (!vs_read_floats(p, d->silence, VS_EMB)) {
      voxbar_set_error("Nemotron silence_embeds.bin missing", p);
      goto fail;
    }
    snprintf(p, sizeof(p), "%s/embed.onnx", path);
    d->embed = vs_open_session(p, threads);
    if (!d->embed) goto fail;
    snprintf(p, sizeof(p), "%s/step_int8.onnx", path);
    d->step = vs_open_session(p, threads);
    if (!d->step) goto fail;
    d->nspk = (int)vs_output_last_dim(d->step);
    d->chunk = 340;
    d->rc = 40;
    d->fifo_cap = 40;
    d->update = 300;
    d->cache_cap = 264;
    d->sil_per_spk = 1;
  }
  if (d->nspk <= 0 || d->nspk > 16) {
    voxbar_set_error("unsupported diarizer output", path);
    goto fail;
  }
  size_t cache_floats = (size_t)(d->cache_cap + d->fifo_cap + 2 * d->chunk + d->update + 64);
  d->cache = (float*)malloc(cache_floats * VS_EMB * sizeof(float));
  d->cache_p = (float*)malloc(cache_floats * d->nspk * sizeof(float));
  d->fifo = (float*)malloc(cache_floats * VS_EMB * sizeof(float));
  d->fifo_p = (float*)malloc(cache_floats * d->nspk * sizeof(float));
  if (!d->cache || !d->cache_p || !d->fifo || !d->fifo_p) goto fail;
  voxbar_diar_reset(d);
  return d;
fail:
  voxbar_diar_close(d);
  return NULL;
}

VOXBAR_EXPORT int32_t voxbar_diar_num_speakers(void* handle) {
  vs_diar* d = (vs_diar*)handle;
  return d ? d->nspk : 0;
}

/* Seconds of audio buffered before the first speaker frames come out. */
VOXBAR_EXPORT float voxbar_diar_latency(void* handle) {
  vs_diar* d = (vs_diar*)handle;
  return d ? (float)(d->chunk + d->rc) * 0.08f : 0.0f;
}

/* --- speaker cache compression (NeMo streaming Sortformer) */

typedef struct {
  double v;
  int64_t i;
} vs_scored;

static int vs_cmp_scored(const void* a, const void* b) {
  const vs_scored* x = (const vs_scored*)a;
  const vs_scored* y = (const vs_scored*)b;
  if (x->v > y->v) return -1;
  if (x->v < y->v) return 1;
  return x->i < y->i ? -1 : (x->i > y->i ? 1 : 0);
}

static int vs_cmp_i64(const void* a, const void* b) {
  int64_t x = *(const int64_t*)a, y = *(const int64_t*)b;
  return x < y ? -1 : (x > y ? 1 : 0);
}

/* Keeps cache_cap of the n cached frames (embs/preds) that best represent
 * each speaker; unused slots get the silence embedding. */
static int vs_compress(vs_diar* d, float* embs, float* preds, int n) {
  const int S = d->nspk, L = d->cache_cap;
  const int per = L / S - d->sil_per_spk;
  const int strong = (int)(per * 0.75), weak = (int)(per * 1.5);
  const int min_pos = (int)(per * 0.5);
  const int n_scored = n + d->sil_per_spk;
  double* sc = (double*)malloc((size_t)n_scored * S * sizeof(double));
  vs_scored* col = (vs_scored*)malloc((size_t)n_scored * S * sizeof(vs_scored));
  int64_t* picked = (int64_t*)malloc((size_t)L * sizeof(int64_t));
  float* new_e = (float*)malloc((size_t)L * VS_EMB * sizeof(float));
  float* new_p = (float*)calloc((size_t)L * S, sizeof(float));
  int* pos = (int*)calloc((size_t)S, sizeof(int));
  int ok = sc && col && picked && new_e && new_p && pos;
  if (!ok) goto done;
  for (int t = 0; t < n; t++) {
    const float* p = preds + (size_t)t * S;
    double sum_lc = 0.0;
    for (int s = 0; s < S; s++) {
      double q = p[s] > 0.25f ? p[s] : 0.25;
      double lc = 1.0 - q > 0.25 ? log(1.0 - q) : log(0.25);
      sum_lc += lc;
    }
    for (int s = 0; s < S; s++) {
      double q = p[s] > 0.25f ? p[s] : 0.25;
      double lc = 1.0 - q > 0.25 ? log(1.0 - q) : log(0.25);
      double v = log(q) - lc + sum_lc - log(0.5);
      if (!(p[s] > 0.5f)) v = -INFINITY;
      sc[(size_t)t * S + s] = v;
      if (v > 0) pos[s]++;
    }
  }
  for (int t = 0; t < n; t++) {
    for (int s = 0; s < S; s++) {
      double v = sc[(size_t)t * S + s];
      if (!(v > 0) && preds[(size_t)t * S + s] > 0.5f && pos[s] >= min_pos) {
        sc[(size_t)t * S + s] = -INFINITY;
      }
    }
  }
  if (d->kind == VS_NEMOTRON) {
    for (int t = L; t < n; t++)
      for (int s = 0; s < S; s++) sc[(size_t)t * S + s] += 0.05;
  }
  for (int pass = 0; pass < 2; pass++) {
    int k = pass == 0 ? strong : weak;
    double amount = (pass == 0 ? -2.0 : -1.0) * log(0.5);
    if (k > n) k = n;
    for (int s = 0; s < S; s++) {
      for (int t = 0; t < n; t++) {
        col[t].v = sc[(size_t)t * S + s];
        col[t].i = t;
      }
      qsort(col, (size_t)n, sizeof(vs_scored), vs_cmp_scored);
      for (int i = 0; i < k; i++) {
        double* v = &sc[(size_t)col[i].i * S + s];
        if (*v != -INFINITY) *v += amount;
      }
    }
  }
  for (int t = n; t < n_scored; t++)
    for (int s = 0; s < S; s++) sc[(size_t)t * S + s] = INFINITY;
  for (int s = 0; s < S; s++) {
    for (int t = 0; t < n_scored; t++) {
      col[(size_t)s * n_scored + t].v = sc[(size_t)t * S + s];
      col[(size_t)s * n_scored + t].i = (int64_t)s * n_scored + t;
    }
  }
  qsort(col, (size_t)n_scored * S, sizeof(vs_scored), vs_cmp_scored);
  const int64_t sentinel = (int64_t)n_scored * S;
  for (int i = 0; i < L; i++) {
    picked[i] = (i < n_scored * S && col[i].v != -INFINITY) ? col[i].i : sentinel;
  }
  qsort(picked, (size_t)L, sizeof(int64_t), vs_cmp_i64);
  for (int i = 0; i < L; i++) {
    int64_t f = picked[i] == sentinel ? n : picked[i] % n_scored;
    if (f >= n) {
      memcpy(new_e + (size_t)i * VS_EMB, d->silence, VS_EMB * sizeof(float));
    } else {
      memcpy(new_e + (size_t)i * VS_EMB, embs + (size_t)f * VS_EMB, VS_EMB * sizeof(float));
      memcpy(new_p + (size_t)i * S, preds + (size_t)f * S, (size_t)S * sizeof(float));
    }
  }
  memcpy(d->cache, new_e, (size_t)L * VS_EMB * sizeof(float));
  memcpy(d->cache_p, new_p, (size_t)L * S * sizeof(float));
  d->ncache = L;
done:
  free(sc);
  free(col);
  free(picked);
  free(new_e);
  free(new_p);
  free(pos);
  if (!ok) voxbar_set_error("out of memory", "speaker cache");
  return ok;
}

/* Appends `pop` FIFO frames to the cache and compresses it when full. */
static int vs_cache_append(vs_diar* d, const float* e, const float* p, int pop,
                           const float* initial_p, int initial_n) {
  const int S = d->nspk;
  if (!d->cache_p_valid && initial_p) {
    memcpy(d->cache_p, initial_p, (size_t)initial_n * S * sizeof(float));
  }
  memcpy(d->cache + (size_t)d->ncache * VS_EMB, e, (size_t)pop * VS_EMB * sizeof(float));
  memcpy(d->cache_p + (size_t)d->ncache * S, p, (size_t)pop * S * sizeof(float));
  d->ncache += pop;
  if (d->ncache > d->cache_cap) {
    d->cache_p_valid = 1;
    return vs_compress(d, d->cache, d->cache_p, d->ncache);
  }
  return 1;
}

/* One Sortformer step over mel frames [8*next, 8*next + cur). */
static int vs_sortformer_step(vs_diar* d, float* feat, int64_t cur) {
  const int S = d->nspk;
  const int64_t feed = (int64_t)(d->chunk + d->rc) * VS_SUB;
  int64_t cl = d->ncache, fl = d->nfifo;
  int64_t chunk_len = cur, cache_len = cl, fifo_len = fl;
  int64_t len_shape[1] = {1};
  int64_t chunk_shape[3] = {1, feed, VS_NMELS};
  int64_t cache_shape[3] = {1, cl, VS_EMB};
  int64_t fifo_shape[3] = {1, fl, VS_EMB};
  const char* in_names[6] = {"chunk", "chunk_lengths", "spkcache",
                             "spkcache_lengths", "fifo", "fifo_lengths"};
  const char* out_names[2] = {"spkcache_fifo_chunk_preds", "chunk_pre_encode_embs"};
  OrtValue* in[6] = {vs_f32(feat, chunk_shape, 3), vs_i64(&chunk_len, len_shape, 1),
                     vs_f32(d->cache, cache_shape, 3), vs_i64(&cache_len, len_shape, 1),
                     vs_f32(d->fifo, fifo_shape, 3), vs_i64(&fifo_len, len_shape, 1)};
  OrtValue* out[2] = {NULL, NULL};
  int ok = 0;
  for (int i = 0; i < 6; i++)
    if (!in[i]) goto done;
  if (!vs_ok(g_ort->Run(d->step, NULL, in_names, (const OrtValue* const*)in, 6,
                        out_names, 2, out),
             "sortformer")) {
    goto done;
  }
  int64_t pd[4], ed[4];
  size_t pr, er;
  float* preds = vs_out(out[0], pd, &pr);
  float* embs = vs_out(out[1], ed, &er);
  if (!preds || !embs) goto done;
  int valid = (int)((cur + VS_SUB - 1) / VS_SUB);
  int keep = d->chunk < valid ? d->chunk : valid;
  const float* chunk_p = preds + (size_t)(cl + fl) * S;
  if (!vs_emit(d, chunk_p, keep)) goto done;
  /* FIFO += chunk; its predictions become this step's FIFO + chunk rows */
  memcpy(d->fifo + (size_t)fl * VS_EMB, embs, (size_t)keep * VS_EMB * sizeof(float));
  memcpy(d->fifo_p, preds + (size_t)cl * S, (size_t)(fl + keep) * S * sizeof(float));
  d->nfifo = (int)(fl + keep);
  if (d->nfifo > d->fifo_cap) {
    int pop = d->chunk;
    int extra = (valid > d->fifo_cap ? valid - d->fifo_cap : 0) + (int)fl;
    if (extra > pop) pop = extra;
    if (pop > d->nfifo) pop = d->nfifo;
    for (int t = 0; t < pop; t++) {
      const float* p = d->fifo_p + (size_t)t * S;
      float sum = 0.0f;
      for (int s = 0; s < S; s++) sum += p[s];
      if (sum < 0.2f) {
        const float* e = d->fifo + (size_t)t * VS_EMB;
        for (int i = 0; i < VS_EMB; i++) {
          d->silence[i] = (float)((d->silence[i] * d->n_sil + e[i]) / (d->n_sil + 1));
        }
        d->n_sil++;
      }
    }
    /* cache predictions start tracking from this step's cache rows */
    if (!vs_cache_append(d, d->fifo, d->fifo_p, pop, d->cache_p_valid ? NULL : preds,
                         (int)cl)) {
      goto done;
    }
    memmove(d->fifo, d->fifo + (size_t)pop * VS_EMB,
            (size_t)(d->nfifo - pop) * VS_EMB * sizeof(float));
    memmove(d->fifo_p, d->fifo_p + (size_t)pop * S,
            (size_t)(d->nfifo - pop) * S * sizeof(float));
    d->nfifo -= pop;
  }
  ok = 1;
done:
  vs_release(in, 6);
  vs_release(out, 2);
  return ok;
}

/* One Nemotron step: model frames [next, next + n_chunk), right context up
 * to emb_end; mel frames [8*next, mel_end). */
static int vs_nemotron_step(vs_diar* d, const float* feat, int64_t n_mel, int n_chunk) {
  const int S = d->nspk;
  int64_t feat_shape[3] = {1, n_mel, VS_NMELS};
  const char* e_in[1] = {"features"};
  const char* e_out[1] = {"embeds"};
  const char* s_in[1] = {"embeds"};
  const char* s_out[1] = {"logits"};
  OrtValue* in[1] = {vs_f32((float*)feat, feat_shape, 3)};
  OrtValue* out[1] = {NULL};
  OrtValue* sin_[1] = {NULL};
  OrtValue* sout[1] = {NULL};
  float* input = NULL;
  float* pooled = NULL;
  int ok = 0;
  if (!in[0] || !vs_ok(g_ort->Run(d->embed, NULL, e_in, (const OrtValue* const*)in, 1,
                                  e_out, 1, out),
                       "nemotron embed")) {
    goto done;
  }
  int64_t ed[4];
  size_t er;
  float* chunk = vs_out(out[0], ed, &er);
  if (!chunk) goto done;
  int n_new = (int)ed[1];
  int nc = d->ncache, nf = d->nfifo;
  int T = nc + nf + n_new;
  input = (float*)malloc((size_t)T * VS_EMB * sizeof(float));
  pooled = (float*)malloc((size_t)T * S * sizeof(float));
  if (!input || !pooled) goto done;
  memcpy(input, d->cache, (size_t)nc * VS_EMB * sizeof(float));
  memcpy(input + (size_t)nc * VS_EMB, d->fifo, (size_t)nf * VS_EMB * sizeof(float));
  memcpy(input + (size_t)(nc + nf) * VS_EMB, chunk, (size_t)n_new * VS_EMB * sizeof(float));
  int64_t in_shape[3] = {1, T, VS_EMB};
  sin_[0] = vs_f32(input, in_shape, 3);
  if (!sin_[0] || !vs_ok(g_ort->Run(d->step, NULL, s_in, (const OrtValue* const*)sin_, 1,
                                    s_out, 1, sout),
                         "nemotron step")) {
    goto done;
  }
  int64_t ld[4];
  size_t lr;
  float* logits = vs_out(sout[0], ld, &lr); /* [T*8, S] */
  if (!logits) goto done;
  for (int t = 0; t < T; t++) {
    for (int s = 0; s < S; s++) {
      double acc = 0.0;
      for (int k = 0; k < VS_SUB; k++) {
        acc += 1.0 / (1.0 + exp(-logits[((size_t)t * VS_SUB + k) * S + s]));
      }
      pooled[(size_t)t * S + s] = (float)(acc / VS_SUB);
    }
  }
  if (!vs_emit(d, pooled + (size_t)(nc + nf) * S, n_chunk)) goto done;
  /* speaker cache update (arrival order) */
  memcpy(d->fifo + (size_t)nf * VS_EMB, input + (size_t)(nc + nf) * VS_EMB,
         (size_t)n_chunk * VS_EMB * sizeof(float));
  int lf = nf + n_chunk;
  int popped = 0;
  if (lf > d->fifo_cap) {
    popped = d->update > lf - d->fifo_cap ? d->update : lf - d->fifo_cap;
    if (popped > lf) popped = lf;
  }
  if (popped) {
    const float* fifo_p = pooled + (size_t)nc * S; /* FIFO + chunk rows */
    if (!d->cache_p_valid) memcpy(d->cache_p, pooled, (size_t)nc * S * sizeof(float));
    memcpy(d->cache + (size_t)nc * VS_EMB, d->fifo, (size_t)popped * VS_EMB * sizeof(float));
    memcpy(d->cache_p + (size_t)nc * S, fifo_p, (size_t)popped * S * sizeof(float));
    d->ncache = nc + popped;
    if (d->ncache > d->cache_cap) {
      if (!vs_compress(d, d->cache, d->cache_p, d->ncache)) goto done;
      d->cache_p_valid = 1;
    }
    memmove(d->fifo, d->fifo + (size_t)popped * VS_EMB,
            (size_t)(lf - popped) * VS_EMB * sizeof(float));
  }
  d->nfifo = lf - popped;
  ok = 1;
done:
  vs_release(in, 1);
  vs_release(out, 1);
  vs_release(sin_, 1);
  vs_release(sout, 1);
  free(input);
  free(pooled);
  return ok;
}

/* Runs every chunk that is complete (or, when final, every remaining one). */
static int vs_diar_process(vs_diar* d, int final) {
  const int64_t sub = VS_SUB;
  int64_t n_mel_total = d->kind == VS_SORTFORMER ? 1 + d->total / VS_HOP : d->total / VS_HOP;
  int64_t n_model = (n_mel_total + sub - 1) / sub;
  float* feat = NULL;
  size_t feat_cap = 0;
  for (;;) {
    int64_t f0 = d->next * sub;
    int64_t want_end = (d->next + d->chunk + d->rc) * sub; /* exclusive mel frame */
    int64_t f1;
    int n_chunk;
    if (!final) {
      /* every sample the frames read must have arrived */
      if ((want_end - 1) * VS_HOP + VS_NFFT / 2 >= d->total) break;
      f1 = want_end;
      n_chunk = d->chunk;
    } else {
      if (f0 >= n_mel_total || d->next >= n_model) break;
      f1 = want_end < n_mel_total ? want_end : n_mel_total;
      int64_t end = d->next + d->chunk < n_model ? d->next + d->chunk : n_model;
      n_chunk = (int)(end - d->next);
    }
    int64_t cur = f1 - f0;
    int64_t rows = d->kind == VS_SORTFORMER ? (d->chunk + d->rc) * sub : cur;
    size_t cap = feat_cap;
    if (!vs_grow(&feat, &cap, (size_t)rows * VS_NMELS)) {
      free(feat);
      return 0;
    }
    feat_cap = cap;
    memset(feat, 0, (size_t)rows * VS_NMELS * sizeof(float));
    vs_logmel(d->mel, d->audio, d->base, final ? d->total : INT64_MAX, f0, f1, feat);
    int ok = d->kind == VS_SORTFORMER ? vs_sortformer_step(d, feat, cur)
                                      : vs_nemotron_step(d, feat, cur, n_chunk);
    if (!ok) {
      free(feat);
      return 0;
    }
    d->next += d->chunk;
    /* drop audio no later frame reads */
    int64_t keep_from = d->next * sub * VS_HOP - VS_NFFT / 2 - 1;
    if (keep_from > d->base) {
      int64_t drop = keep_from - d->base;
      if (drop > d->total - d->base) drop = d->total - d->base;
      memmove(d->audio, d->audio + drop, (size_t)(d->total - d->base - drop) * sizeof(float));
      d->base += drop;
    }
  }
  free(feat);
  return 1;
}

static float* vs_take_output(vs_diar* d, int32_t* frames) {
  float* result = NULL;
  *frames = (int32_t)d->nout;
  if (d->nout > 0) {
    size_t bytes = (size_t)d->nout * d->nspk * sizeof(float);
    result = (float*)malloc(bytes);
    if (result) memcpy(result, d->out, bytes);
  }
  d->nout = 0;
  return result;
}

/* Feeds 16 kHz mono samples. Returns the speaker probabilities that became
 * final, [frames, speakers] at 80 ms per frame and consecutive from the start
 * of the stream (free with voxbar_free_string), or NULL with *frames = 0. On
 * failure returns NULL with *frames = -1. */
VOXBAR_EXPORT float* voxbar_diar_feed(void* handle, const float* pcm, int32_t n,
                                      int32_t* frames) {
  voxbar_clear_error();
  vs_diar* d = (vs_diar*)handle;
  if (!frames) return NULL;
  *frames = -1;
  if (!d || (!pcm && n > 0) || n < 0) {
    voxbar_set_error("invalid argument", "diarizer handle or audio");
    return NULL;
  }
  size_t cap = d->audio_cap;
  if (!vs_grow(&d->audio, &cap, (size_t)(d->total - d->base + n))) {
    voxbar_set_error("out of memory", "diarizer audio");
    return NULL;
  }
  d->audio_cap = cap;
  memcpy(d->audio + (d->total - d->base), pcm, (size_t)n * sizeof(float));
  d->total += n;
  d->nout = 0;
  if (!vs_diar_process(d, 0)) return NULL;
  return vs_take_output(d, frames);
}

/* Ends the stream: returns the remaining frames (as voxbar_diar_feed) and
 * resets the handle for a new recording. */
VOXBAR_EXPORT float* voxbar_diar_flush(void* handle, int32_t* frames) {
  voxbar_clear_error();
  vs_diar* d = (vs_diar*)handle;
  if (!frames) return NULL;
  *frames = -1;
  if (!d) {
    voxbar_set_error("invalid argument", "diarizer handle");
    return NULL;
  }
  d->nout = 0;
  int ok = d->total > 0 ? vs_diar_process(d, 1) : 1;
  float* result = ok ? vs_take_output(d, frames) : NULL;
  voxbar_diar_reset(d);
  return result;
}
