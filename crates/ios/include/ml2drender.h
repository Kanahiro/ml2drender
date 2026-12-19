// C-ABI of ml2drender for iOS (crates/ios/src/lib.rs). A renderer is used from one thread at a time.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct Ml2dRenderer Ml2dRenderer;

// Owned bytes; free with ml2d_bytes_free. A null ptr is an error: see ml2d_last_error.
typedef struct {
  uint8_t *ptr;
  size_t len;
} Ml2dBytes;

// The last error on this thread; valid until the next error on it.
const char *ml2d_last_error(void);
void ml2d_bytes_free(Ml2dBytes bytes);

// A renderer of the style (JSON text), or NULL on error.
Ml2dRenderer *ml2d_renderer_new(const uint8_t *style, size_t len);
void ml2d_renderer_free(Ml2dRenderer *r);

// A Web Mercator camera; `tiled` for a tile of a grid (labels placed so tiles join).
void ml2d_renderer_set_view(Ml2dRenderer *r, double lng, double lat, double zoom, double bearing,
                            uint32_t width, uint32_t height, double pixel_ratio, uint32_t margin, bool tiled);
// XYZ tile z/x/y of tile_size CSS pixels, drawn at pixel_ratio (tiled).
void ml2d_renderer_set_tile(Ml2dRenderer *r, uint8_t z, uint32_t x, uint32_t y, uint32_t tile_size,
                            double pixel_ratio);
// For renders that overlap on one renderer: tiles needed or provided from now on are kept for `ticket`.
void ml2d_renderer_set_ticket(Ml2dRenderer *r, uint64_t ticket);

// URLs still needed, newline-separated; empty when ready to render.
Ml2dBytes ml2d_renderer_needs(Ml2dRenderer *r);
// Bytes of a URL from needs; found = false for a 404 / failed fetch.
void ml2d_renderer_provide(Ml2dRenderer *r, const uint8_t *url, size_t url_len, const uint8_t *data,
                           size_t data_len, bool found);
// RGBA8 (straight alpha), keeping the tiles of tickets `oldest` and later. Call when needs is empty.
Ml2dBytes ml2d_renderer_render(Ml2dRenderer *r, uint64_t oldest);

Ml2dBytes ml2d_encode_png(const uint8_t *rgba, size_t len, uint32_t width, uint32_t height);
