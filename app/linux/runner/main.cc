#include "my_application.h"

#include <dirent.h>
#if defined(__GLIBC__)
#include <execinfo.h>
#endif
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>

#include <cctype>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

static bool is_drm_card_name(const char* name) {
  if (std::strncmp(name, "card", 4) != 0 || name[4] == '\0') {
    return false;
  }
  for (const char* p = name + 4; *p != '\0'; ++p) {
    if (!std::isdigit(static_cast<unsigned char>(*p))) {
      return false;
    }
  }
  return true;
}

static bool read_sysfs_hex(const std::string& path, unsigned int* out) {
  FILE* f = std::fopen(path.c_str(), "r");
  if (f == nullptr) {
    return false;
  }
  char buf[64];
  const bool got = std::fgets(buf, sizeof(buf), f) != nullptr;
  std::fclose(f);
  if (!got) {
    return false;
  }
  const char* p = buf;
  while (*p != '\0' && std::isspace(static_cast<unsigned char>(*p))) {
    ++p;
  }
  if (*p == '\0' || *p == '+' || *p == '-') {
    return false;
  }
  errno = 0;
  char* end = nullptr;
  const unsigned long val = std::strtoul(p, &end, 16);
  if (end == p || errno != 0 || val > 0xffffUL) {
    return false;
  }
  while (*end != '\0' && std::isspace(static_cast<unsigned char>(*end))) {
    ++end;
  }
  if (*end != '\0') {
    return false;
  }
  *out = static_cast<unsigned int>(val);
  return true;
}

static bool is_intel_gen4_pci_id(unsigned int device_id) {
  switch (device_id) {
    case 0x2972u:
    case 0x2982u:
    case 0x2992u:
    case 0x29a2u:
    case 0x29b2u:
    case 0x29c2u:
    case 0x29d2u:
    case 0x2a02u:
    case 0x2a12u:
    case 0x2a42u:
    case 0x2e02u:
    case 0x2e12u:
    case 0x2e22u:
    case 0x2e32u:
    case 0x2e42u:
    case 0x2e92u:
      return true;
    default:
      return false;
  }
}

static bool is_intel_gen4_only_gpu() {
  DIR* dir = opendir("/sys/class/drm");
  if (dir == nullptr) {
    return false;
  }
  bool found_gen4 = false;
  bool found_other = false;
  while (struct dirent* ent = readdir(dir)) {
    if (!is_drm_card_name(ent->d_name)) {
      continue;
    }
    const std::string base = std::string("/sys/class/drm/") + ent->d_name;
    unsigned int vendor = 0;
    unsigned int device = 0;
    if (!read_sysfs_hex(base + "/device/vendor", &vendor) ||
        !read_sysfs_hex(base + "/device/device", &device)) {
      continue;
    }
    if (vendor == 0x8086u && is_intel_gen4_pci_id(device)) {
      found_gen4 = true;
    } else {
      found_other = true;
    }
  }
  closedir(dir);
  return found_gen4 && !found_other;
}

// Intel Gen4 i915 lacks engine-only reset, so Mesa crocus shader hangs trigger
// full-chip resets that blank the display. Fall back to Mesa llvmpipe and Skia
// before GTK, GLX, EGL, or Mesa initialize, avoiding GPU submission and reducing
// RAM usage. Set REHLSW_HW_GL=1 or LIBGL_ALWAYS_SOFTWARE=0 to override.
static void apply_intel_gen4_gl_guard() {
  const char* sw = std::getenv("LIBGL_ALWAYS_SOFTWARE");
  const char* hw = std::getenv("REHLSW_HW_GL");
  const bool sw_set = sw != nullptr && sw[0] != '\0';
  const bool hw_force = hw != nullptr && std::strcmp(hw, "1") == 0;
  if (sw_set || hw_force || !is_intel_gen4_only_gpu()) {
    return;
  }
  setenv("LIBGL_ALWAYS_SOFTWARE", "1", 0);
  setenv("REHLSW_INJECTED_SW_GL", "1", 1);
  const char* imp = std::getenv("REHLSW_IMPELLER");
  const char* no_imp = std::getenv("REHLSW_NO_IMPELLER");
  const bool imp_force = imp != nullptr && std::strcmp(imp, "1") == 0;
  const bool no_imp_set = no_imp != nullptr && no_imp[0] != '\0';
  if (!imp_force && !no_imp_set) {
    setenv("REHLSW_NO_IMPELLER", "1", 0);
  }
}

static volatile sig_atomic_t g_in_fatal_signal = 0;

static void write_stderr_raw(const char* buf, size_t len) {
  while (len > 0) {
    const ssize_t written = write(STDERR_FILENO, buf, len);
    if (written <= 0) {
      break;
    }
    buf += written;
    len -= static_cast<size_t>(written);
  }
}

static const char* fatal_signal_name(int sig) {
  switch (sig) {
    case SIGSEGV:
      return "SIGSEGV";
    case SIGABRT:
      return "SIGABRT";
    case SIGBUS:
      return "SIGBUS";
    case SIGFPE:
      return "SIGFPE";
    default:
      return "SIGNAL";
  }
}

static void fatal_signal_handler(int sig) {
  if (g_in_fatal_signal == 0) {
    g_in_fatal_signal = 1;
    static const char kHeader[] = "\nrehlsw: fatal signal ";
    static const char kNewline[] = "\n";
    const char* name = fatal_signal_name(sig);
    size_t name_len = 0;
    while (name[name_len] != '\0') {
      ++name_len;
    }
    write_stderr_raw(kHeader, sizeof(kHeader) - 1);
    write_stderr_raw(name, name_len);
    write_stderr_raw(kNewline, sizeof(kNewline) - 1);
#if defined(__GLIBC__)
    void* frames[64];
    const int frame_count = backtrace(frames, 64);
    if (frame_count > 0) {
      backtrace_symbols_fd(frames, frame_count, STDERR_FILENO);
    }
#endif
  }
  struct sigaction sa = {};
  sa.sa_handler = SIG_DFL;
  sigemptyset(&sa.sa_mask);
  sigaction(sig, &sa, nullptr);
  raise(sig);
}

static void install_fatal_signal_handlers() {
#if defined(__GLIBC__)
  // Preload libgcc_s before a crash so backtrace() avoids dlopen in signal context.
  void* warmup[1];
  (void)backtrace(warmup, 1);
#endif
  struct sigaction sa = {};
  sa.sa_handler = fatal_signal_handler;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESETHAND;
  sigaction(SIGSEGV, &sa, nullptr);
  sigaction(SIGABRT, &sa, nullptr);
  sigaction(SIGBUS, &sa, nullptr);
  sigaction(SIGFPE, &sa, nullptr);
}

int main(int argc, char** argv) {
  install_fatal_signal_handlers();
  apply_intel_gen4_gl_guard();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
