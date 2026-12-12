/*
 * VoxBar Native AI FFI C Shim (libvoxbar_whisper / libvoxbar_llm / libvoxbar_sherpa / libvoxbar_crispasr)
 *
 * Exposes ABI-stable C entrypoints consumed by Dart's NativeFfiEngineService:
 *   - voxbar_shim_capabilities()
 *   - voxbar_whisper_transcribe_pcm16(...)
 *   - voxbar_crispasr_transcribe_pcm16(...)
 *   - voxbar_sherpa_transcribe_pcm16(...)
 *   - voxbar_llama_generate(...)
 *   - voxbar_release_cached_models()
 *   - voxbar_free_string(...)
 *
 * Loaded models/sessions are cached in-process under a cross-platform mutex so
 * consecutive VAD segments and repeated prompts avoid reloading multi-hundred-MB
 * weights on every call. Call voxbar_release_cached_models() when a recording
 * session ends or under memory pressure to reclaim native RAM.
 *
 * Compile with scripts/build_native_runtimes.sh against whisper.cpp,
 * CrispASR (libcrispasr for Cohere Transcribe 2.0 Nano GGUF), sherpa-onnx,
 * and llama.cpp headers/libraries for Android (arm64-v8a), iOS (arm64
 * XCFramework), Windows (x64 DLL), and Linux (x64 .so).
 */

#if defined(_MSC_VER) && !defined(_CRT_SECURE_NO_WARNINGS)
#define _CRT_SECURE_NO_WARNINGS
#endif

#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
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

#ifdef VOXBAR_WITH_CRISPASR
#include "crispasr_session.h"
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
#include "sherpa-onnx/c-api/c-api.h"
#if !defined(_WIN32)
#include <dirent.h>
#include <sys/stat.h>
#endif
#endif

#ifdef VOXBAR_WITH_LLAMA
#include "llama.h"
#endif

#if defined(VOXBAR_WITH_WHISPER) || defined(VOXBAR_WITH_CRISPASR) || \
    defined(VOXBAR_WITH_SHERPA_ONNX) || defined(VOXBAR_WITH_LLAMA)
#define VOXBAR_HAS_ANY_ENGINE 1
#endif

#ifdef VOXBAR_HAS_ANY_ENGINE
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
static SRWLOCK g_voxbar_cache_lock = SRWLOCK_INIT;
static void voxbar_lock(void) { AcquireSRWLockExclusive(&g_voxbar_cache_lock); }
static void voxbar_unlock(void) { ReleaseSRWLockExclusive(&g_voxbar_cache_lock); }
#else
#include <pthread.h>
static pthread_mutex_t g_voxbar_cache_lock = PTHREAD_MUTEX_INITIALIZER;
static void voxbar_lock(void) { pthread_mutex_lock(&g_voxbar_cache_lock); }
static void voxbar_unlock(void) { pthread_mutex_unlock(&g_voxbar_cache_lock); }
#endif

static char* voxbar_strdup(const char* src) {
  if (!src) return NULL;
  size_t len = strlen(src);
  char* copy = (char*)malloc(len + 1);
  if (!copy) return NULL;
  memcpy(copy, src, len + 1);
  return copy;
}

static int voxbar_str_eq(const char* a, const char* b) {
  if (a == b) return 1;
  if (!a || !b) return 0;
  return strcmp(a, b) == 0;
}
#endif

/* Per-thread description of the most recent failure so Dart can surface why a
 * call returned NULL (model load failure vs. decode failure vs. bad input)
 * instead of silently falling back. Read it via voxbar_last_error() from the
 * same isolate turn that made the failing call. */
#if defined(_MSC_VER)
#define VOXBAR_THREAD_LOCAL __declspec(thread)
#else
#define VOXBAR_THREAD_LOCAL _Thread_local
#endif
static VOXBAR_THREAD_LOCAL char g_voxbar_last_error[512];

static void voxbar_clear_error(void) { g_voxbar_last_error[0] = '\0'; }

static void voxbar_set_error(const char* stage, const char* detail) {
  snprintf(g_voxbar_last_error, sizeof(g_voxbar_last_error), "%s%s%s",
           stage ? stage : "error", detail ? ": " : "", detail ? detail : "");
}

#if defined(VOXBAR_WITH_WHISPER) || defined(VOXBAR_WITH_CRISPASR) || \
    defined(VOXBAR_WITH_SHERPA_ONNX)
static const char* voxbar_normalize_lang_code(
    const char* raw,
    char* out,
    size_t out_size,
    const char* fallback) {
  if (!raw || !out || out_size < 2) {
    return fallback;
  }
  while (*raw == ' ' || *raw == '\t') {
    raw++;
  }
  if (!raw[0]) {
    return fallback;
  }
  size_t n = 0;
  while (raw[n] && raw[n] != '-' && raw[n] != '_' && raw[n] != ' ' &&
         raw[n] != '\t' && n + 1 < out_size) {
    char c = raw[n];
    if (c >= 'A' && c <= 'Z') {
      c = (char)(c - 'A' + 'a');
    }
    out[n++] = c;
  }
  out[n] = '\0';
  if (n == 0 || strcmp(out, "auto") == 0) {
    return fallback;
  }
  return out;
}
#endif

#ifdef VOXBAR_WITH_WHISPER
static struct whisper_context* g_whisper_ctx = NULL;
static char* g_whisper_path = NULL;

static const char* voxbar_normalize_whisper_lang(
    const char* raw,
    char* out,
    size_t out_size) {
  return voxbar_normalize_lang_code(raw, out, out_size, "auto");
}

static struct whisper_context* voxbar_whisper_load_locked(
    const char* model_path) {
  if (!model_path || !model_path[0]) {
    return NULL;
  }
  if (g_whisper_ctx && voxbar_str_eq(g_whisper_path, model_path)) {
    return g_whisper_ctx;
  }
  if (g_whisper_ctx) {
    whisper_free(g_whisper_ctx);
    g_whisper_ctx = NULL;
  }
  free(g_whisper_path);
  g_whisper_path = NULL;

  struct whisper_context_params cparams = whisper_context_default_params();
  struct whisper_context* ctx =
      whisper_init_from_file_with_params(model_path, cparams);

#if defined(_WIN32)
  /* Windows fopen() uses the active ANSI code page, so non-ASCII user paths
   * (e.g. C:\Users\张三\...) can fail in whisper_init_from_file_with_params.
   * Fall back to UTF-8 -> UTF-16 _wfopen() and load from memory buffer. */
  if (!ctx) {
    int wlen = MultiByteToWideChar(CP_UTF8, 0, model_path, -1, NULL, 0);
    if (wlen > 0) {
      wchar_t* wpath = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
      if (wpath) {
        if (MultiByteToWideChar(CP_UTF8, 0, model_path, -1, wpath, wlen) > 0) {
          FILE* f = _wfopen(wpath, L"rb");
          if (f) {
            if (_fseeki64(f, 0, SEEK_END) == 0) {
              __int64 fsize = _ftelli64(f);
              if (fsize > 0 && _fseeki64(f, 0, SEEK_SET) == 0) {
                size_t byte_len = (size_t)fsize;
                void* buf = malloc(byte_len);
                if (buf) {
                  size_t got = fread(buf, 1, byte_len, f);
                  if (got == byte_len) {
                    ctx = whisper_init_from_buffer_with_params(
                        buf, byte_len, cparams);
                  }
                  free(buf);
                }
              }
            }
            fclose(f);
          }
        }
        free(wpath);
      }
    }
  }
#endif

  if (!ctx) {
    voxbar_set_error("whisper model load failed", model_path);
    return NULL;
  }
  char* path_copy = voxbar_strdup(model_path);
  if (!path_copy) {
    whisper_free(ctx);
    voxbar_set_error("out of memory", "whisper model path");
    return NULL;
  }
  g_whisper_ctx = ctx;
  g_whisper_path = path_copy;
  return g_whisper_ctx;
}
#endif

#ifdef VOXBAR_WITH_CRISPASR
static crispasr_session* g_crispasr_session = NULL;
static char* g_crispasr_path = NULL;
static int32_t g_crispasr_threads = 0;
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
static const SherpaOnnxOfflineRecognizer* g_sherpa_rec = NULL;
static char* g_sherpa_dir = NULL;
static char* g_sherpa_lang = NULL;
#endif

#ifdef VOXBAR_WITH_LLAMA
static int g_llama_backend_ready = 0;
static struct llama_model* g_llama_model = NULL;
static char* g_llama_path = NULL;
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

#ifdef VOXBAR_WITH_CRISPASR
static int voxbar_resample_linear(
    const float* in_pcm,
    int32_t in_len,
    int32_t in_rate,
    int32_t out_rate,
    float** out_pcm,
    int32_t* out_len) {
  if (!in_pcm || in_len <= 0 || in_rate <= 0 || out_rate <= 0 ||
      !out_pcm || !out_len) {
    return -1;
  }
  int64_t computed = ((int64_t)in_len * (int64_t)out_rate + (in_rate / 2)) /
                     (int64_t)in_rate;
  if (computed <= 0 || computed > (int64_t)INT32_MAX / 2) {
    return -1;
  }
  int32_t target_len = (int32_t)computed;
  float* buf = (float*)malloc((size_t)target_len * sizeof(float));
  if (!buf) {
    return -1;
  }
  if (in_len == 1 || target_len == 1) {
    for (int32_t i = 0; i < target_len; i++) {
      buf[i] = in_pcm[0];
    }
  } else {
    double ratio = (double)in_rate / (double)out_rate;
    for (int32_t i = 0; i < target_len; i++) {
      double pos = (double)i * ratio;
      int32_t idx = (int32_t)pos;
      if (idx < 0) idx = 0;
      if (idx >= in_len - 1) {
        buf[i] = in_pcm[in_len - 1];
      } else {
        double frac = pos - (double)idx;
        buf[i] = (float)((double)in_pcm[idx] * (1.0 - frac) +
                         (double)in_pcm[idx + 1] * frac);
      }
    }
  }
  *out_pcm = buf;
  *out_len = target_len;
  return 0;
}
#endif

#ifdef VOXBAR_WITH_SHERPA_ONNX
static char voxbar_ascii_lower(char c) {
  return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
}

static int voxbar_strcasestr(const char* haystack, const char* needle) {
  if (!haystack || !needle || !needle[0]) return 0;
  size_t nlen = strlen(needle);
  for (const char* p = haystack; *p; p++) {
    size_t i = 0;
    while (i < nlen && p[i] &&
           voxbar_ascii_lower(p[i]) == voxbar_ascii_lower(needle[i])) {
      i++;
    }
    if (i == nlen) return 1;
  }
  return 0;
}

static int voxbar_starts_with_ci(const char* s, const char* prefix) {
  if (!s || !prefix) return 0;
  while (*prefix) {
    if (!*s || voxbar_ascii_lower(*s) != voxbar_ascii_lower(*prefix)) {
      return 0;
    }
    s++;
    prefix++;
  }
  return 1;
}

static int voxbar_ends_with_ci(const char* s, const char* suffix) {
  if (!s || !suffix) return 0;
  size_t slen = strlen(s);
  size_t flen = strlen(suffix);
  if (flen > slen) return 0;
  return voxbar_starts_with_ci(s + (slen - flen), suffix);
}

static int voxbar_join_path(
    char* out,
    size_t out_size,
    const char* dir,
    const char* name) {
  if (!out || out_size < 2 || !dir || !name || !name[0]) return 0;
  size_t dlen = strlen(dir);
  while (dlen > 1 && (dir[dlen - 1] == '/' || dir[dlen - 1] == '\\')) {
    dlen--;
  }
  int n = snprintf(out, out_size, "%.*s/%s", (int)dlen, dir, name);
  return (n > 0 && (size_t)n < out_size);
}

static int voxbar_path_is_dir(const char* path) {
  if (!path || !path[0]) return 0;
#if defined(_WIN32)
  int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  if (wlen <= 0) return 0;
  wchar_t* wpath = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
  if (!wpath) return 0;
  int ok = 0;
  if (MultiByteToWideChar(CP_UTF8, 0, path, -1, wpath, wlen) > 0) {
    DWORD attrs = GetFileAttributesW(wpath);
    if (attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
      ok = 1;
    }
  }
  free(wpath);
  return ok;
#else
  struct stat st;
  return (stat(path, &st) == 0 && S_ISDIR(st.st_mode));
#endif
}

static int voxbar_path_is_file(const char* path) {
  if (!path || !path[0]) return 0;
#if defined(_WIN32)
  int wlen = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  if (wlen <= 0) return 0;
  wchar_t* wpath = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
  if (!wpath) return 0;
  int ok = 0;
  if (MultiByteToWideChar(CP_UTF8, 0, path, -1, wpath, wlen) > 0) {
    DWORD attrs = GetFileAttributesW(wpath);
    if (attrs != INVALID_FILE_ATTRIBUTES &&
        !(attrs & FILE_ATTRIBUTE_DIRECTORY)) {
      ok = 1;
    }
  }
  free(wpath);
  return ok;
#else
  struct stat st;
  return (stat(path, &st) == 0 && S_ISREG(st.st_mode));
#endif
}

typedef struct {
  char resolved_dir[2048];
  char tokens[2048];
  char encoder[2048];
  char decoder[2048];
  char joiner[2048];
  char single_model[2048];
  int tokens_rank;
  int encoder_is_int8;
  int decoder_is_int8;
  int joiner_is_int8;
  int single_is_int8;
  int has_decoder_joint;
  int onnx_count;
} voxbar_sherpa_files;

static int voxbar_sherpa_is_aux_onnx(const char* name) {
  return voxbar_strcasestr(name, "nemo128") ||
         voxbar_strcasestr(name, "preprocessor") ||
         voxbar_strcasestr(name, "feature_extractor") ||
         voxbar_strcasestr(name, "silero_vad") ||
         voxbar_strcasestr(name, "ten-vad") ||
         voxbar_strcasestr(name, "ten_vad");
}

static int voxbar_paths_equal(const char* a, const char* b) {
  if (!a || !b) return 0;
  while (*a && *b) {
    unsigned char ca = (unsigned char)*a++;
    unsigned char cb = (unsigned char)*b++;
#if defined(_WIN32)
    if (ca == '\\') ca = '/';
    if (cb == '\\') cb = '/';
    if (tolower(ca) != tolower(cb)) return 0;
#else
    if (ca != cb) return 0;
#endif
  }
  return *a == '\0' && *b == '\0';
}

static void voxbar_sherpa_consider_file(
    voxbar_sherpa_files* out,
    const char* dir,
    const char* name,
    const char* preferred_file) {
  if (!name || !name[0] || name[0] == '.') return;
  char full[2048];
  if (!voxbar_join_path(full, sizeof(full), dir, name)) return;

  if (voxbar_ends_with_ci(name, ".txt")) {
    int rank = 0;
    if (voxbar_starts_with_ci(name, "tokens.txt") && strlen(name) == 10) {
      rank = 4;
    } else if (voxbar_starts_with_ci(name, "vocab.txt") && strlen(name) == 9) {
      rank = 3;
    } else if (voxbar_strcasestr(name, "tokens")) {
      rank = 2;
    } else if (voxbar_strcasestr(name, "vocab")) {
      rank = 1;
    }
    if (rank > out->tokens_rank) {
      snprintf(out->tokens, sizeof(out->tokens), "%s", full);
      out->tokens_rank = rank;
    }
    return;
  }

  if (!voxbar_ends_with_ci(name, ".onnx")) return;
  if (voxbar_sherpa_is_aux_onnx(name)) return;

  out->onnx_count++;
  int is_int8 = voxbar_strcasestr(name, ".int8.onnx") ||
                voxbar_strcasestr(name, "-int8.onnx") ||
                voxbar_strcasestr(name, "_int8.onnx");

  if (voxbar_strcasestr(name, "decoder_joint") ||
      voxbar_strcasestr(name, "decoder-joint")) {
    out->has_decoder_joint = 1;
    return;
  }
  if (voxbar_starts_with_ci(name, "encoder")) {
    if (!out->encoder[0] || (is_int8 && !out->encoder_is_int8)) {
      snprintf(out->encoder, sizeof(out->encoder), "%s", full);
      out->encoder_is_int8 = is_int8;
    }
    return;
  }
  if (voxbar_starts_with_ci(name, "decoder")) {
    if (!out->decoder[0] || (is_int8 && !out->decoder_is_int8)) {
      snprintf(out->decoder, sizeof(out->decoder), "%s", full);
      out->decoder_is_int8 = is_int8;
    }
    return;
  }
  if (voxbar_starts_with_ci(name, "joiner")) {
    if (!out->joiner[0] || (is_int8 && !out->joiner_is_int8)) {
      snprintf(out->joiner, sizeof(out->joiner), "%s", full);
      out->joiner_is_int8 = is_int8;
    }
    return;
  }

  int is_preferred = (preferred_file && preferred_file[0] &&
                      voxbar_paths_equal(preferred_file, full));
  if (!out->single_model[0] || is_preferred ||
      (is_int8 && !out->single_is_int8)) {
    snprintf(out->single_model, sizeof(out->single_model), "%s", full);
    out->single_is_int8 = is_int8;
  }
}

static int voxbar_sherpa_scan_one_dir(
    const char* dir,
    const char* preferred_file,
    voxbar_sherpa_files* out,
    char* single_subdir,
    size_t single_subdir_size,
    int* subdir_count) {
  memset(out, 0, sizeof(*out));
  snprintf(out->resolved_dir, sizeof(out->resolved_dir), "%s", dir);
  if (single_subdir && single_subdir_size > 0) single_subdir[0] = '\0';
  if (subdir_count) *subdir_count = 0;

#if defined(_WIN32)
  char pattern[2064];
  size_t dlen = strlen(dir);
  while (dlen > 1 && (dir[dlen - 1] == '/' || dir[dlen - 1] == '\\')) {
    dlen--;
  }
  int plen = snprintf(pattern, sizeof(pattern), "%.*s\\*", (int)dlen, dir);
  if (plen <= 0 || (size_t)plen >= sizeof(pattern)) return 0;

  int wlen = MultiByteToWideChar(CP_UTF8, 0, pattern, -1, NULL, 0);
  if (wlen <= 0) return 0;
  wchar_t* wpat = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
  if (!wpat) return 0;
  if (MultiByteToWideChar(CP_UTF8, 0, pattern, -1, wpat, wlen) <= 0) {
    free(wpat);
    return 0;
  }

  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(wpat, &fd);
  free(wpat);
  if (h == INVALID_HANDLE_VALUE) return 0;
  do {
    char name[1024];
    int ulen = WideCharToMultiByte(
        CP_UTF8, 0, fd.cFileName, -1, name, (int)sizeof(name), NULL, NULL);
    if (ulen <= 0 || name[0] == '.') continue;
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      if (subdir_count) {
        (*subdir_count)++;
        if (*subdir_count == 1 && single_subdir) {
          voxbar_join_path(single_subdir, single_subdir_size, dir, name);
        }
      }
    } else {
      voxbar_sherpa_consider_file(out, dir, name, preferred_file);
    }
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  return 1;
#else
  DIR* dp = opendir(dir);
  if (!dp) return 0;
  struct dirent* ent;
  while ((ent = readdir(dp)) != NULL) {
    const char* name = ent->d_name;
    if (!name || !name[0] || name[0] == '.') continue;
    char full[2048];
    if (!voxbar_join_path(full, sizeof(full), dir, name)) continue;
    if (voxbar_path_is_dir(full)) {
      if (subdir_count) {
        (*subdir_count)++;
        if (*subdir_count == 1 && single_subdir) {
          snprintf(single_subdir, single_subdir_size, "%s", full);
        }
      }
    } else if (voxbar_path_is_file(full)) {
      voxbar_sherpa_consider_file(out, dir, name, preferred_file);
    }
  }
  closedir(dp);
  return 1;
#endif
}

static int voxbar_sherpa_discover(
    const char* input_path,
    voxbar_sherpa_files* out) {
  if (!input_path || !input_path[0] || !out) return 0;
  char base_dir[2048];
  char preferred_file[2048];
  preferred_file[0] = '\0';

  if (voxbar_path_is_dir(input_path)) {
    snprintf(base_dir, sizeof(base_dir), "%s", input_path);
  } else if (voxbar_path_is_file(input_path)) {
    snprintf(preferred_file, sizeof(preferred_file), "%s", input_path);
    const char* slash = strrchr(input_path, '/');
    const char* bslash = strrchr(input_path, '\\');
    const char* sep = (bslash && (!slash || bslash > slash)) ? bslash : slash;
    if (!sep || sep == input_path) return 0;
    size_t dlen = (size_t)(sep - input_path);
    if (dlen >= sizeof(base_dir)) return 0;
    memcpy(base_dir, input_path, dlen);
    base_dir[dlen] = '\0';
  } else {
    return 0;
  }

  /* Unwrap up to 2 levels of single nested archive subdirectories
   * (e.g. parakeetV3/parakeet-tdt-0.6b-v3-int8/encoder.onnx). */
  char cur_dir[2048];
  snprintf(cur_dir, sizeof(cur_dir), "%s", base_dir);
  for (int depth = 0; depth < 3; depth++) {
    char sub[2048];
    int subdir_count = 0;
    if (!voxbar_sherpa_scan_one_dir(
            cur_dir, preferred_file, out, sub, sizeof(sub), &subdir_count)) {
      return 0;
    }
    if (out->onnx_count > 0) {
      return out->tokens[0] != '\0';
    }
    if (subdir_count == 1 && sub[0]) {
      snprintf(cur_dir, sizeof(cur_dir), "%s", sub);
    } else {
      break;
    }
  }
  return 0;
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

VOXBAR_EXPORT void voxbar_release_cached_models(void) {
#ifdef VOXBAR_HAS_ANY_ENGINE
  voxbar_lock();
#ifdef VOXBAR_WITH_WHISPER
  if (g_whisper_ctx) {
    whisper_free(g_whisper_ctx);
    g_whisper_ctx = NULL;
  }
  free(g_whisper_path);
  g_whisper_path = NULL;
#endif
#ifdef VOXBAR_WITH_CRISPASR
  if (g_crispasr_session) {
    crispasr_session_close(g_crispasr_session);
    g_crispasr_session = NULL;
  }
  free(g_crispasr_path);
  g_crispasr_path = NULL;
  g_crispasr_threads = 0;
#endif
#ifdef VOXBAR_WITH_SHERPA_ONNX
  if (g_sherpa_rec) {
    SherpaOnnxDestroyOfflineRecognizer(g_sherpa_rec);
    g_sherpa_rec = NULL;
  }
  free(g_sherpa_dir);
  g_sherpa_dir = NULL;
  free(g_sherpa_lang);
  g_sherpa_lang = NULL;
#endif
#ifdef VOXBAR_WITH_LLAMA
  if (g_llama_model) {
    llama_model_free(g_llama_model);
    g_llama_model = NULL;
  }
  free(g_llama_path);
  g_llama_path = NULL;
#endif
  voxbar_unlock();
#endif
}

VOXBAR_EXPORT void voxbar_free_string(char* ptr) {
  if (ptr != NULL) {
    free(ptr);
  }
}

/* Returns the calling thread's last failure description ("" when none). The
 * pointer stays owned by the shim; do not free it. */
VOXBAR_EXPORT const char* voxbar_last_error(void) {
  return g_voxbar_last_error;
}

VOXBAR_EXPORT int32_t voxbar_whisper_warmup(const char* model_path) {
  voxbar_clear_error();
#ifdef VOXBAR_WITH_WHISPER
  if (!model_path || !model_path[0]) {
    voxbar_set_error("invalid argument", "empty model path");
    return 0;
  }
  voxbar_lock();
  struct whisper_context* ctx = voxbar_whisper_load_locked(model_path);
  voxbar_unlock();
  return ctx != NULL ? 1 : 0;
#else
  (void)model_path;
  voxbar_set_error("whisper backend not compiled into this shim", NULL);
  return 0;
#endif
}

VOXBAR_EXPORT char* voxbar_whisper_transcribe_pcm16(
    const char* model_path,
    const float* pcm_float,
    int32_t sample_count,
    const char* language,
    int32_t threads) {
  voxbar_clear_error();
#ifdef VOXBAR_WITH_WHISPER
  if (!model_path || !model_path[0] || !pcm_float || sample_count <= 0) {
    voxbar_set_error("invalid argument", "empty model path or audio");
    return NULL;
  }
  voxbar_lock();
  if (!voxbar_whisper_load_locked(model_path)) {
    voxbar_unlock();
    return NULL;
  }

  struct whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  wparams.n_threads = (threads > 0 && threads <= 32) ? threads : 4;
  wparams.print_progress = false;
  wparams.print_realtime = false;
  wparams.print_timestamps = false;
  wparams.print_special = false;
  wparams.no_timestamps = true;
  /* Each VAD segment is independent; never condition on the previous call's
   * text (the context is cached across calls and would leak/loop text). */
  wparams.no_context = true;
  wparams.suppress_blank = true;

  char lang_buf[16];
  wparams.language = voxbar_normalize_whisper_lang(
      language, lang_buf, sizeof(lang_buf));

  int rc = whisper_full(g_whisper_ctx, wparams, pcm_float, sample_count);
  if (rc != 0) {
    char rc_buf[32];
    snprintf(rc_buf, sizeof(rc_buf), "rc=%d", rc);
    voxbar_set_error("whisper_full failed", rc_buf);
    voxbar_unlock();
    return NULL;
  }

  int n_segments = whisper_full_n_segments(g_whisper_ctx);
  voxbar_strbuf sb = {NULL, 0, 0};
  for (int i = 0; i < n_segments; i++) {
    const char* seg = whisper_full_get_segment_text(g_whisper_ctx, i);
    if (seg && seg[0]) {
      if (!voxbar_strbuf_append(&sb, seg, strlen(seg))) {
        free(sb.data);
        voxbar_unlock();
        return NULL;
      }
    }
  }
  voxbar_unlock();
  return sb.data;
#else
  (void)model_path;
  (void)pcm_float;
  (void)sample_count;
  (void)language;
  (void)threads;
  voxbar_set_error("whisper backend not compiled into this shim", NULL);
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
  voxbar_clear_error();
#ifdef VOXBAR_WITH_CRISPASR
  if (!model_path || !model_path[0] || !pcm_float || sample_count <= 0) {
    voxbar_set_error("invalid argument", "empty model path or audio");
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
    int32_t out_len = 0;
    if (voxbar_resample_linear(pcm_float, sample_count, sample_rate, 16000,
                               &resampled, &out_len) != 0 ||
        !resampled || out_len <= 0) {
      free(resampled);
      return NULL;
    }
    audio_ptr = resampled;
    audio_len = out_len;
  }

  char lang_buf[16];
  const char* norm_lang =
      voxbar_normalize_lang_code(language, lang_buf, sizeof(lang_buf), "");

  voxbar_lock();
  if (!g_crispasr_session ||
      !voxbar_str_eq(g_crispasr_path, model_path) ||
      g_crispasr_threads != n_threads) {
    if (g_crispasr_session) {
      crispasr_session_close(g_crispasr_session);
      g_crispasr_session = NULL;
    }
    free(g_crispasr_path);
    g_crispasr_path = NULL;
    g_crispasr_threads = 0;

    crispasr_session* session = crispasr_session_open(model_path, n_threads);
    if (!session) {
      voxbar_set_error("crispasr model load failed", model_path);
      voxbar_unlock();
      free(resampled);
      return NULL;
    }
    char* path_copy = voxbar_strdup(model_path);
    if (!path_copy) {
      crispasr_session_close(session);
      voxbar_unlock();
      free(resampled);
      return NULL;
    }
    g_crispasr_session = session;
    g_crispasr_path = path_copy;
    g_crispasr_threads = n_threads;
  }

  crispasr_session_result* res = NULL;
  if (norm_lang[0]) {
    res = crispasr_session_transcribe_lang(g_crispasr_session, audio_ptr, audio_len, norm_lang);
  } else {
    res = crispasr_session_transcribe(g_crispasr_session, audio_ptr, audio_len);
  }
  free(resampled);
  if (!res) {
    voxbar_set_error("crispasr transcription failed", NULL);
    voxbar_unlock();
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
          voxbar_unlock();
          return NULL;
        }
      }
      if (!voxbar_strbuf_append(&sb, seg, strlen(seg))) {
        free(sb.data);
        crispasr_session_result_free(res);
        voxbar_unlock();
        return NULL;
      }
    }
  }
  crispasr_session_result_free(res);
  voxbar_unlock();
  return sb.data;
#else
  (void)model_path;
  (void)pcm_float;
  (void)sample_count;
  (void)sample_rate;
  (void)language;
  (void)threads;
  voxbar_set_error("crispasr backend not compiled into this shim", NULL);
  return NULL;
#endif
}

VOXBAR_EXPORT char* voxbar_sherpa_transcribe_pcm16(
    const char* model_dir,
    const float* pcm_float,
    int32_t sample_count,
    int32_t sample_rate,
    const char* language) {
  voxbar_clear_error();
#ifdef VOXBAR_WITH_SHERPA_ONNX
  if (!model_dir || !model_dir[0] || !pcm_float || sample_count <= 0) {
    voxbar_set_error("invalid argument", "empty model path or audio");
    return NULL;
  }
  if (sample_rate <= 0 || sample_rate > 192000) {
    sample_rate = 16000;
  }
  char lang_buf[16];
  const char* lang_key =
      voxbar_normalize_lang_code(language, lang_buf, sizeof(lang_buf), "");

  voxbar_lock();
  if (!g_sherpa_rec ||
      !voxbar_str_eq(g_sherpa_dir, model_dir) ||
      !voxbar_str_eq(g_sherpa_lang, lang_key)) {
    if (g_sherpa_rec) {
      SherpaOnnxDestroyOfflineRecognizer(g_sherpa_rec);
      g_sherpa_rec = NULL;
    }
    free(g_sherpa_dir);
    g_sherpa_dir = NULL;
    free(g_sherpa_lang);
    g_sherpa_lang = NULL;

    voxbar_sherpa_files files;
    if (!voxbar_sherpa_discover(model_dir, &files)) {
      voxbar_set_error("sherpa model files not found (need *.onnx + tokens.txt)", model_dir);
      voxbar_unlock();
      return NULL;
    }

    SherpaOnnxOfflineRecognizerConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.feat_config.sample_rate = 16000;
    cfg.feat_config.feature_dim = 80;
    cfg.model_config.tokens = files.tokens;
    cfg.model_config.num_threads = 4;
    cfg.model_config.provider = "cpu";
    cfg.model_config.debug = 0;

    int configured = 0;
    if (files.encoder[0] && files.decoder[0] && files.joiner[0]) {
      /* 3-file Transducer (e.g. NVIDIA Parakeet TDT v3 / NeMo Transducer). */
      cfg.model_config.transducer.encoder = files.encoder;
      cfg.model_config.transducer.decoder = files.decoder;
      cfg.model_config.transducer.joiner = files.joiner;
      if (voxbar_strcasestr(files.resolved_dir, "parakeet") ||
          voxbar_strcasestr(files.resolved_dir, "nemo") ||
          voxbar_strcasestr(files.resolved_dir, "tdt")) {
        cfg.model_config.model_type = "nemo_transducer";
      }
      cfg.decoding_method = "greedy_search";
      configured = 1;
    } else if (files.encoder[0] && files.decoder[0] && !files.has_decoder_joint) {
      /* 2-file Encoder-Decoder: NVIDIA Canary or Cohere Transcribe ONNX. */
      if (voxbar_strcasestr(files.resolved_dir, "canary")) {
        const char* canary_lang = lang_key[0] ? lang_key : "en";
        cfg.model_config.canary.encoder = files.encoder;
        cfg.model_config.canary.decoder = files.decoder;
        cfg.model_config.canary.src_lang = canary_lang;
        cfg.model_config.canary.tgt_lang = canary_lang;
        cfg.model_config.canary.use_pnc = 1;
        configured = 1;
      } else {
#ifdef VOXBAR_WITH_SHERPA_COHERE
        cfg.model_config.cohere_transcribe.encoder = files.encoder;
        cfg.model_config.cohere_transcribe.decoder = files.decoder;
        cfg.model_config.cohere_transcribe.language = lang_key[0] ? lang_key : "en";
        cfg.model_config.cohere_transcribe.use_punct = 1;
        cfg.model_config.cohere_transcribe.use_itn = 1;
        configured = 1;
#endif
      }
    } else if (files.single_model[0] && !files.has_decoder_joint) {
      /* Single-file ONNX: SenseVoice or NeMo CTC (GigaAM v3). */
      if (voxbar_strcasestr(files.resolved_dir, "sensevoice") ||
          voxbar_strcasestr(files.resolved_dir, "sense-voice") ||
          voxbar_strcasestr(files.resolved_dir, "sense_voice") ||
          voxbar_strcasestr(files.single_model, "sensevoice") ||
          voxbar_strcasestr(files.single_model, "sense-voice") ||
          voxbar_strcasestr(files.single_model, "sense_voice")) {
        cfg.model_config.sense_voice.model = files.single_model;
        cfg.model_config.sense_voice.language = lang_key;
        cfg.model_config.sense_voice.use_itn = 1;
        configured = 1;
      } else {
        cfg.model_config.nemo_ctc.model = files.single_model;
        cfg.decoding_method = "greedy_search";
        configured = 1;
      }
    }

    if (!configured) {
      voxbar_set_error("unsupported sherpa model layout", files.resolved_dir);
      voxbar_unlock();
      return NULL;
    }

    const SherpaOnnxOfflineRecognizer* rec = SherpaOnnxCreateOfflineRecognizer(&cfg);
    if (!rec) {
      voxbar_set_error("sherpa recognizer creation failed", files.resolved_dir);
      voxbar_unlock();
      return NULL;
    }
    char* dir_copy = voxbar_strdup(model_dir);
    char* lang_copy = voxbar_strdup(lang_key);
    if (!dir_copy || !lang_copy) {
      free(dir_copy);
      free(lang_copy);
      SherpaOnnxDestroyOfflineRecognizer(rec);
      voxbar_unlock();
      return NULL;
    }
    g_sherpa_rec = rec;
    g_sherpa_dir = dir_copy;
    g_sherpa_lang = lang_copy;
  }

  const SherpaOnnxOfflineStream* stream = SherpaOnnxCreateOfflineStream(g_sherpa_rec);
  if (!stream) {
    voxbar_unlock();
    return NULL;
  }
  SherpaOnnxAcceptWaveformOffline(stream, sample_rate, pcm_float, sample_count);
  SherpaOnnxDecodeOfflineStream(g_sherpa_rec, stream);
  const SherpaOnnxOfflineRecognizerResult* res = SherpaOnnxGetOfflineStreamResult(stream);
  char* out = NULL;
  if (res && res->text) {
    out = voxbar_strdup(res->text);
  }
  if (res) SherpaOnnxDestroyOfflineRecognizerResult(res);
  SherpaOnnxDestroyOfflineStream(stream);
  voxbar_unlock();
  return out;
#else
  (void)model_dir;
  (void)pcm_float;
  (void)sample_count;
  (void)sample_rate;
  (void)language;
  voxbar_set_error("sherpa-onnx backend not compiled into this shim", NULL);
  return NULL;
#endif
}

VOXBAR_EXPORT char* voxbar_llama_generate(
    const char* model_path,
    const char* system_prompt,
    const char* user_prompt,
    int32_t max_tokens,
    int32_t threads) {
  voxbar_clear_error();
#ifdef VOXBAR_WITH_LLAMA
  if (!model_path || !model_path[0] || !user_prompt || !user_prompt[0]) {
    voxbar_set_error("invalid argument", "empty model path or prompt");
    return NULL;
  }
  int32_t clamped_max = max_tokens;
  if (clamped_max < 16) clamped_max = 16;
  if (clamped_max > 2048) clamped_max = 2048;

  voxbar_lock();
  if (!g_llama_backend_ready) {
    llama_backend_init();
    g_llama_backend_ready = 1;
  }
  if (!g_llama_model || !voxbar_str_eq(g_llama_path, model_path)) {
    if (g_llama_model) {
      llama_model_free(g_llama_model);
      g_llama_model = NULL;
    }
    free(g_llama_path);
    g_llama_path = NULL;

    struct llama_model_params mparams = llama_model_default_params();
    struct llama_model* model = llama_model_load_from_file(model_path, mparams);
    if (!model) {
      voxbar_set_error("llama model load failed", model_path);
      voxbar_unlock();
      return NULL;
    }
    char* path_copy = voxbar_strdup(model_path);
    if (!path_copy) {
      llama_model_free(model);
      voxbar_unlock();
      return NULL;
    }
    g_llama_model = model;
    g_llama_path = path_copy;
  }

  const struct llama_vocab* vocab = llama_model_get_vocab(g_llama_model);
  struct llama_context_params cparams = llama_context_default_params();
  cparams.n_ctx = 4096;
  cparams.n_threads = (threads > 0 && threads <= 32) ? threads : 4;
  struct llama_context* ctx = llama_init_from_model(g_llama_model, cparams);
  if (!ctx || !vocab) {
    if (ctx) llama_free(ctx);
    voxbar_set_error("llama context creation failed", NULL);
    voxbar_unlock();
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
    voxbar_unlock();
    return NULL;
  }

  int32_t n_prompt = -llama_tokenize(
      vocab, prompt.data, (int32_t)prompt.len, NULL, 0, true, true);
  if (n_prompt <= 0 || n_prompt > (int32_t)cparams.n_ctx - 32) {
    voxbar_set_error("prompt exceeds llama context window", NULL);
    free(prompt.data);
    llama_free(ctx);
    voxbar_unlock();
    return NULL;
  }

  llama_token* tokens = (llama_token*)malloc((size_t)n_prompt * sizeof(llama_token));
  if (!tokens) {
    free(prompt.data);
    llama_free(ctx);
    voxbar_unlock();
    return NULL;
  }
  int32_t tokenized = llama_tokenize(
      vocab, prompt.data, (int32_t)prompt.len, tokens, n_prompt, true, true);
  free(prompt.data);
  if (tokenized <= 0) {
    free(tokens);
    llama_free(ctx);
    voxbar_unlock();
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
  voxbar_unlock();
  return out.data;
#else
  (void)model_path;
  (void)system_prompt;
  (void)user_prompt;
  (void)max_tokens;
  (void)threads;
  voxbar_set_error("llama.cpp backend not compiled into this shim", NULL);
  return NULL;
#endif
}

/* Pre-loads a GGUF LLM into the cached llama_model handle so subsequent
 * generations skip disk I/O and weight initialization. Returns 1 on success,
 * 0 if llama.cpp is not compiled in or the model file cannot be loaded. */
VOXBAR_EXPORT int32_t voxbar_llama_warmup(const char* model_path) {
  voxbar_clear_error();
#ifdef VOXBAR_WITH_LLAMA
  if (!model_path || !model_path[0]) {
    voxbar_set_error("invalid argument", "empty model path");
    return 0;
  }
  voxbar_lock();
  if (!g_llama_backend_ready) {
    llama_backend_init();
    g_llama_backend_ready = 1;
  }
  if (!g_llama_model || !voxbar_str_eq(g_llama_path, model_path)) {
    if (g_llama_model) {
      llama_model_free(g_llama_model);
      g_llama_model = NULL;
    }
    free(g_llama_path);
    g_llama_path = NULL;

    struct llama_model_params mparams = llama_model_default_params();
    struct llama_model* model = llama_model_load_from_file(model_path, mparams);
    if (!model) {
      voxbar_set_error("llama model load failed", model_path);
      voxbar_unlock();
      return 0;
    }
    char* path_copy = voxbar_strdup(model_path);
    if (!path_copy) {
      llama_model_free(model);
      voxbar_unlock();
      return 0;
    }
    g_llama_model = model;
    g_llama_path = path_copy;
  }
  voxbar_unlock();
  return 1;
#else
  (void)model_path;
  voxbar_set_error("llama.cpp backend not compiled into this shim", NULL);
  return 0;
#endif
}
