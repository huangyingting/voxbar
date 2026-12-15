/* Native crash capture: when the speech engines (sherpa-onnx, CrispASR,
 * onnxruntime) or VoxBar's own native code crash, a short record is
 * written before the process dies: the signal or exception, the faulting
 * address, what each part of the app was doing (notes the app keeps with
 * voxbar_crash_note) and the stack. VoxBar reads it on the next launch.
 *
 * POSIX: a handler for SIGSEGV, SIGBUS, SIGILL, SIGFPE and SIGABRT that
 * writes with async-signal-safe calls, puts the previous handler back and
 * lets the fault happen again, so the OS crash reporter (and Android's
 * debuggerd) still run. The stack is resolved last (dladdr isn't strictly
 * async-signal-safe): what comes before it is on disk first.
 * Windows: an unhandled-exception filter, chaining the previous one. */

#if !defined(_WIN32) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE /* dladdr's Dl_info on glibc */
#endif

#include <stdint.h>
#include <string.h>

#include "voxbar_internal.h"

#define VX_SLOTS 8
#define VX_SLOT_LEN 120
#define VX_FRAMES 48

static char vx_slots[VX_SLOTS][VX_SLOT_LEN];
static char vx_path[1024];
static volatile int vx_installed = 0;
static volatile int vx_crashing = 0;

/* What part [slot] of the app is doing (empty: nothing native). */
VOXBAR_EXPORT void voxbar_crash_note(int32_t slot, const char* text) {
  if (slot < 0 || slot >= VX_SLOTS) return;
  char* s = vx_slots[slot];
  size_t n = 0;
  if (text) {
    while (text[n] && n < VX_SLOT_LEN - 1) {
      s[n] = text[n];
      n++;
    }
  }
  s[n] = '\0';
}

#if defined(_WIN32)

#include <windows.h>

static LPTOP_LEVEL_EXCEPTION_FILTER vx_previous = NULL;

static void vx_put(HANDLE f, const char* s) {
  DWORD written;
  WriteFile(f, s, (DWORD)strlen(s), &written, NULL);
}

static void vx_put_hex(HANDLE f, uint64_t v) {
  char buf[19] = "0x";
  for (int i = 0; i < 16; i++) {
    const int d = (int)((v >> (60 - 4 * i)) & 0xF);
    buf[2 + i] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
  }
  buf[18] = '\0';
  vx_put(f, buf);
}

static LONG WINAPI vx_on_exception(EXCEPTION_POINTERS* info) {
  if (!vx_crashing && vx_path[0]) {
    vx_crashing = 1;
    HANDLE f = CreateFileA(vx_path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, NULL);
    if (f != INVALID_HANDLE_VALUE) {
      vx_put(f, "exception ");
      vx_put_hex(f, info->ExceptionRecord->ExceptionCode);
      vx_put(f, "\naddress ");
      vx_put_hex(f, (uint64_t)(uintptr_t)info->ExceptionRecord->ExceptionAddress);
      vx_put(f, "\n");
      for (int i = 0; i < VX_SLOTS; i++) {
        if (!vx_slots[i][0]) continue;
        vx_put(f, "doing ");
        vx_put(f, vx_slots[i]);
        vx_put(f, "\n");
      }
      vx_put(f, "stack\n");
      void* frames[VX_FRAMES];
      const USHORT n = CaptureStackBackTrace(0, VX_FRAMES, frames, NULL);
      for (USHORT i = 0; i < n; i++) {
        vx_put(f, "  ");
        vx_put_hex(f, (uint64_t)(uintptr_t)frames[i]);
        HMODULE module = NULL;
        char name[MAX_PATH];
        if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                   GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                               (LPCSTR)frames[i], &module) &&
            GetModuleFileNameA(module, name, MAX_PATH)) {
          const char* base = strrchr(name, '\\');
          vx_put(f, " ");
          vx_put(f, base ? base + 1 : name);
          vx_put(f, "+");
          vx_put_hex(f, (uint64_t)((uintptr_t)frames[i] - (uintptr_t)module));
        }
        vx_put(f, "\n");
      }
      CloseHandle(f);
    }
  }
  return vx_previous ? vx_previous(info) : EXCEPTION_CONTINUE_SEARCH;
}

VOXBAR_EXPORT int32_t voxbar_crash_guard_install(const char* path) {
  if (!path || !path[0] || strlen(path) >= sizeof(vx_path)) return 0;
  memcpy(vx_path, path, strlen(path) + 1);
  if (!vx_installed) {
    vx_installed = 1;
    vx_previous = SetUnhandledExceptionFilter(vx_on_exception);
  }
  return 1;
}

#else

#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <unwind.h>

static const int vx_signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT};
#define VX_NSIG 5
static struct sigaction vx_old[VX_NSIG];

static void vx_put(int fd, const char* s) {
  size_t n = strlen(s);
  while (n > 0) {
    const ssize_t w = write(fd, s, n);
    if (w <= 0) return;
    s += w;
    n -= (size_t)w;
  }
}

static void vx_put_hex(int fd, uintptr_t v) {
  char buf[2 + 2 * sizeof(uintptr_t) + 1];
  buf[0] = '0';
  buf[1] = 'x';
  const int digits = 2 * (int)sizeof(uintptr_t);
  for (int i = 0; i < digits; i++) {
    const int d = (int)((v >> (4 * (digits - 1 - i))) & 0xF);
    buf[2 + i] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
  }
  buf[2 + digits] = '\0';
  vx_put(fd, buf);
}

static void vx_put_dec(int fd, long v) {
  char buf[24];
  int i = 23;
  buf[i] = '\0';
  const int neg = v < 0;
  unsigned long u = neg ? (unsigned long)(-v) : (unsigned long)v;
  do {
    buf[--i] = (char)('0' + u % 10);
    u /= 10;
  } while (u && i > 1);
  if (neg) buf[--i] = '-';
  vx_put(fd, buf + i);
}

static const char* vx_signal_name(int sig) {
  switch (sig) {
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS: return "SIGBUS";
    case SIGILL: return "SIGILL";
    case SIGFPE: return "SIGFPE";
    case SIGABRT: return "SIGABRT";
  }
  return "signal";
}

typedef struct {
  uintptr_t pcs[VX_FRAMES];
  int count;
} vx_stack;

static _Unwind_Reason_Code vx_unwind(struct _Unwind_Context* ctx, void* arg) {
  vx_stack* st = (vx_stack*)arg;
  const uintptr_t pc = (uintptr_t)_Unwind_GetIP(ctx);
  if (pc && st->count < VX_FRAMES) st->pcs[st->count++] = pc;
  return st->count < VX_FRAMES ? _URC_NO_REASON : _URC_END_OF_STACK;
}

static void vx_on_signal(int sig, siginfo_t* info, void* uctx) {
  (void)uctx;
  int index = -1;
  for (int i = 0; i < VX_NSIG; i++) {
    if (vx_signals[i] == sig) index = i;
  }
  if (!vx_crashing && vx_path[0]) {
    vx_crashing = 1;
    const int fd = open(vx_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd >= 0) {
      vx_put(fd, "signal ");
      vx_put_dec(fd, sig);
      vx_put(fd, " ");
      vx_put(fd, vx_signal_name(sig));
      vx_put(fd, "\naddress ");
      vx_put_hex(fd, info ? (uintptr_t)info->si_addr : 0);
      vx_put(fd, "\ntime ");
      vx_put_dec(fd, (long)time(NULL));
      vx_put(fd, "\n");
      for (int i = 0; i < VX_SLOTS; i++) {
        if (!vx_slots[i][0]) continue;
        vx_put(fd, "doing ");
        vx_put(fd, vx_slots[i]);
        vx_put(fd, "\n");
      }
      vx_put(fd, "stack\n");
      vx_stack st;
      st.count = 0;
      _Unwind_Backtrace(vx_unwind, &st);
      for (int i = 0; i < st.count; i++) {
        vx_put(fd, "  ");
        vx_put_hex(fd, st.pcs[i]);
        Dl_info dl;
        if (dladdr((void*)st.pcs[i], &dl) && dl.dli_fname) {
          const char* base = strrchr(dl.dli_fname, '/');
          vx_put(fd, " ");
          vx_put(fd, base ? base + 1 : dl.dli_fname);
          vx_put(fd, "+");
          vx_put_hex(fd, st.pcs[i] - (uintptr_t)dl.dli_fbase);
          if (dl.dli_sname) {
            vx_put(fd, " ");
            vx_put(fd, dl.dli_sname);
          }
        }
        vx_put(fd, "\n");
      }
      close(fd);
    }
  }
  /* The handler from before takes over: a fault happens again as the
   * instruction runs again; a signal that was sent is sent again. */
  if (index >= 0) sigaction(sig, &vx_old[index], NULL);
  if (!info || info->si_code <= 0 || sig == SIGABRT) raise(sig);
}

VOXBAR_EXPORT int32_t voxbar_crash_guard_install(const char* path) {
  if (!path || !path[0] || strlen(path) >= sizeof(vx_path)) return 0;
  memcpy(vx_path, path, strlen(path) + 1);
  if (vx_installed) return 1;
  vx_installed = 1;
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_sigaction = vx_on_signal;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
  for (int i = 0; i < VX_NSIG; i++) {
    sigaction(vx_signals[i], &sa, &vx_old[i]);
  }
  return 1;
}

#endif

/* Crashes on purpose (tests): 0 writes through a null pointer, 1 aborts. */
VOXBAR_EXPORT void voxbar_crash_guard_test(int32_t kind) {
  if (kind == 1) {
#if defined(_WIN32)
    RaiseException(0xE0000001, EXCEPTION_NONCONTINUABLE, 0, NULL);
#else
    raise(SIGABRT);
#endif
    return;
  }
  volatile int* volatile nowhere = NULL;
  *nowhere = 42;
}
