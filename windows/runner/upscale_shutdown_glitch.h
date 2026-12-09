#pragma once

#include <windows.h>

inline void ShutdownUpscaleGlitch() {
  const auto library = GetModuleHandleW(L"rust_lib_mangayomi.dll");
  if (library) {
    const auto shutdown = reinterpret_cast<void (*)()>(
        GetProcAddress(library, "glitch_upscale_shutdown"));
    if (shutdown) shutdown();
  }
}
