#pragma once

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#define NV_API __declspec(dllexport)
#else
#define NV_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Mirrors ReaderHeader in viewer/reader.blood. ND2 supplies image attributes,
// channels and calibration in the SDK JSON, which is decoded on the Blood side.
typedef struct {
    uint64_t sequences, axes, is_czi;
    uint64_t width, height, components, bits, floating;
    double dx, dy, dz;
} NvHeader;

// Bounding box of acquired tiles in the selected layer's canvas coordinates.
typedef struct {
    uint64_t x, y, width, height;
} NvPlaneBounds;

enum NvSection { NV_METADATA, NV_ATTRIBUTES, NV_EXPERIMENT, NV_TEXTINFO, NV_FRAME };

// A handle is a token, never a pointer into a Blood allocation. Buffers are
// caller-owned and valid for one call only. Strings are length-delimited UTF-8.
NV_API uint64_t nv_open(const uint8_t *path, size_t len, NvHeader *header);
NV_API void nv_close(uint64_t handle);

// String getters return the byte count required, negative on error. If capacity
// is too small, retry with the returned count. nv_error describes the last
// failed call on this thread.
NV_API int64_t nv_axis(uint64_t handle, uint64_t index, uint64_t *size, uint64_t *first,
                       uint8_t *name, size_t capacity);
NV_API int64_t nv_channel(uint64_t handle, uint64_t index, uint32_t *color,
                          uint8_t *name, size_t capacity);
NV_API int64_t nv_text(uint64_t handle, uint32_t section, const uint64_t *coords, size_t rank,
                       uint8_t *out, size_t capacity);
NV_API size_t nv_error(uint8_t *out, size_t capacity);
NV_API uint64_t nv_pyramid_scale(uint64_t handle);
NV_API int32_t nv_bounds(uint64_t handle, const uint64_t *coords, size_t rank, NvPlaneBounds *out);
// Union across all Z and T at fixed other coordinates, even if this plane is missing.
NV_API int32_t nv_scene_bounds(uint64_t handle, const uint64_t *coords, size_t rank, NvPlaneBounds *out);

// Return zero on success. Never silently narrow 32-bit data. The second
// variant returns the original word bits, including IEEE float payloads.
NV_API int32_t nv_read(uint64_t handle, const uint64_t *coords, size_t rank,
                       uint64_t width, uint64_t height, uint16_t *out, size_t count);
NV_API int32_t nv_read32(uint64_t handle, const uint64_t *coords, size_t rank,
                         uint64_t width, uint64_t height, uint32_t *out, size_t count);

#ifdef __cplusplus
}
#endif
