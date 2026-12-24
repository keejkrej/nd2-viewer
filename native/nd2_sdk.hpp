#pragma once

#include <cstddef>
#include <cstdint>

namespace microscopy {

// Minimal C ABI used by the viewer. nd2_sdk.cpp checks the signatures and
// buffer layout against the installed SDK whenever its header is available.
struct NikonPicture {
    uint32_t width, height, bits, channels;
    size_t stride, bytes;
    void *pixels;
};

template<class Picture>
struct NikonApi {
    using File = void *;
    File (*open)(const char *);
    void (*close)(File);
    uint32_t (*sequence_count)(File);
    size_t (*rank)(File);
    uint32_t (*axis)(File, uint32_t, char *, size_t);
    size_t (*coordinates)(File, uint32_t, uint32_t *, size_t);
    int (*sequence)(File, const uint32_t *, size_t, uint32_t *);
    char *(*metadata)(File);
    char *(*attributes)(File);
    char *(*experiment)(File);
    char *(*text_info)(File);
    char *(*frame_metadata)(File, uint32_t);
    void (*free_text)(char *);
    int (*read)(File, uint32_t, Picture *);
    void (*destroy)(Picture *);
};

using NikonSdk = NikonApi<NikonPicture>;
const NikonSdk &nikon_sdk();

} // namespace microscopy
