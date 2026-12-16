/* Helpers shared by the translation units of a VoxBar shim. They are not
 * exported from the shared library (hidden visibility). */
#ifndef VOXBAR_INTERNAL_H
#define VOXBAR_INTERNAL_H

#if defined(_WIN32)
#define VOXBAR_EXPORT __declspec(dllexport)
#else
#define VOXBAR_EXPORT __attribute__((visibility("default")))
#endif

/* Process-wide lock for cached models. */
void voxbar_lock(void);
void voxbar_unlock(void);

/* Per-thread failure description returned by voxbar_last_error(). */
void voxbar_clear_error(void);
void voxbar_set_error(const char* stage, const char* detail);

/* Whether onnxruntime must use its slower, exact kernels for INT8 models
 * (session.x64quantprecision): x86 without VNNI. */
int voxbar_int8_needs_precise_kernels(void);

#endif
