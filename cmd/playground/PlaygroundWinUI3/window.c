/* Window placement, client size, scripted exit and window capture for the
 * WinUI 3 playground entry. */
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

static double o11y_dpi_scale(HWND hwnd) {
  HMODULE u32 = GetModuleHandleW(L"user32.dll");
  if (u32) {
    typedef UINT(WINAPI * pfn_dpi)(HWND);
    pfn_dpi fn = (pfn_dpi)GetProcAddress(u32, "GetDpiForWindow");
    if (fn) {
      UINT dpi = fn(hwnd);
      if (dpi > 0) return (double)dpi / 96.0;
    }
  }
  return 1.0;
}

MOONBIT_FFI_EXPORT void o11y_winui3_place(uint64_t hwnd_u64, int32_t w, int32_t h) {
  HWND hwnd = (HWND)(uintptr_t)hwnd_u64;
  if (!hwnd) return;
  double s = o11y_dpi_scale(hwnd);
  int pw = (int)(w * s), ph = (int)(h * s);
  int sw = GetSystemMetrics(SM_CXSCREEN), sh = GetSystemMetrics(SM_CYSCREEN);
  if (sw > 200 && pw > sw) pw = sw;
  if (sh > 200 && ph > sh - 40) ph = sh - 40;
  SetWindowPos(hwnd, HWND_TOP, 0, 0, pw, ph, SWP_SHOWWINDOW);
  SetForegroundWindow(hwnd);
}

MOONBIT_FFI_EXPORT double o11y_winui3_client_w(uint64_t hwnd_u64) {
  HWND hwnd = (HWND)(uintptr_t)hwnd_u64;
  RECT rc;
  if (!hwnd || !GetClientRect(hwnd, &rc)) return 0.0;
  return (double)(rc.right - rc.left) / o11y_dpi_scale(hwnd);
}

MOONBIT_FFI_EXPORT double o11y_winui3_client_h(uint64_t hwnd_u64) {
  HWND hwnd = (HWND)(uintptr_t)hwnd_u64;
  RECT rc;
  if (!hwnd || !GetClientRect(hwnd, &rc)) return 0.0;
  return (double)(rc.bottom - rc.top) / o11y_dpi_scale(hwnd);
}

MOONBIT_FFI_EXPORT double o11y_winui3_dpi(uint64_t hwnd_u64) {
  return o11y_dpi_scale((HWND)(uintptr_t)hwnd_u64);
}

/* IApplication::Exit (WinMD slot 17), then leave the message loop. */
MOONBIT_FFI_EXPORT void o11y_winui3_exit(uint64_t app_raw) {
  if (app_raw) {
    typedef HRESULT(STDMETHODCALLTYPE * pfn_exit)(void *);
    void *app = (void *)(uintptr_t)app_raw;
    ((pfn_exit)(*(void ***)app)[17])(app);
  }
  PostQuitMessage(0);
}

/* Capture the window (composition content included) into a 32-bit BMP at
 * `path`. Returns the number of distinct colours sampled on a 64 x 64 grid
 * (0 = failed), so a blank capture is visible to the caller. */
MOONBIT_FFI_EXPORT int32_t o11y_winui3_capture(uint64_t hwnd_u64, moonbit_bytes_t path) {
  HWND hwnd = (HWND)(uintptr_t)hwnd_u64;
  RECT r;
  if (!hwnd || !GetWindowRect(hwnd, &r)) return 0;
  int w = r.right - r.left, h = r.bottom - r.top;
  if (w <= 0 || h <= 0) return 0;
  HDC wdc = GetDC(NULL);
  HDC mdc = CreateCompatibleDC(wdc);
  BITMAPINFO bi;
  ZeroMemory(&bi, sizeof(bi));
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = w;
  bi.bmiHeader.biHeight = -h;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void *bits = NULL;
  HBITMAP bmp = CreateDIBSection(mdc, &bi, DIB_RGB_COLORS, &bits, NULL, 0);
  HGDIOBJ old = SelectObject(mdc, bmp);
  BOOL ok = PrintWindow(hwnd, mdc, 2 /* PW_RENDERFULLCONTENT */);
  GdiFlush();
  int32_t distinct = 0;
  if (ok && bits) {
    uint32_t seen[64];
    int nseen = 0;
    const uint32_t *px = (const uint32_t *)bits;
    for (int gy = 0; gy < 64; gy++) {
      for (int gx = 0; gx < 64; gx++) {
        uint32_t c = px[(size_t)(gy * h / 64) * w + (gx * w / 64)] & 0xFFFFFF;
        int found = 0;
        for (int k = 0; k < nseen; k++) if (seen[k] == c) { found = 1; break; }
        if (!found && nseen < 64) seen[nseen++] = c;
      }
    }
    distinct = nseen;
    char p[1024];
    int n = (int)Moonbit_array_length(path);
    if (n > 1023) n = 1023;
    memcpy(p, path, n);
    p[n] = 0;
    FILE *f = fopen(p, "wb");
    if (f) {
      BITMAPFILEHEADER fh;
      DWORD img = (DWORD)w * h * 4;
      fh.bfType = 0x4D42;
      fh.bfSize = sizeof(fh) + sizeof(BITMAPINFOHEADER) + img;
      fh.bfReserved1 = 0;
      fh.bfReserved2 = 0;
      fh.bfOffBits = sizeof(fh) + sizeof(BITMAPINFOHEADER);
      fwrite(&fh, sizeof(fh), 1, f);
      fwrite(&bi.bmiHeader, sizeof(BITMAPINFOHEADER), 1, f);
      fwrite(bits, 1, img, f);
      fclose(f);
    } else {
      distinct = 0;
    }
  }
  SelectObject(mdc, old);
  DeleteObject(bmp);
  DeleteDC(mdc);
  ReleaseDC(NULL, wdc);
  return distinct;
}
#else
MOONBIT_FFI_EXPORT void o11y_winui3_place(uint64_t h, int32_t w, int32_t hh) { (void)h; (void)w; (void)hh; }
MOONBIT_FFI_EXPORT double o11y_winui3_client_w(uint64_t h) { (void)h; return 0.0; }
MOONBIT_FFI_EXPORT double o11y_winui3_client_h(uint64_t h) { (void)h; return 0.0; }
MOONBIT_FFI_EXPORT double o11y_winui3_dpi(uint64_t h) { (void)h; return 1.0; }
MOONBIT_FFI_EXPORT void o11y_winui3_exit(uint64_t a) { (void)a; }
MOONBIT_FFI_EXPORT int32_t o11y_winui3_capture(uint64_t h, moonbit_bytes_t p) { (void)h; (void)p; return 0; }
#endif
