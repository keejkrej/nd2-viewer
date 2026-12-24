#include "reader.hpp"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <unordered_map>

namespace {
using namespace microscopy;

// Short-lived locks on the registry protect close vs. queued operations.
// Once a read starts, its own reference keeps the SDK handle alive.
std::mutex registry_mutex;
std::unordered_map<uint64_t, std::shared_ptr<Reader>> documents;
uint64_t next_token = 1;
thread_local char last_error[1024];

std::shared_ptr<Reader> lookup(uint64_t handle) {
    const std::lock_guard lock(registry_mutex);
    auto it = documents.find(handle);
    if (it == documents.end()) throw std::runtime_error("Document is no longer open.");
    return it->second;
}

template<class T, class F>
T guarded(T failure, F action) noexcept {
    try {
        return action();
    } catch (const std::exception &e) {
        std::snprintf(last_error, sizeof last_error, "%s", e.what());
    } catch (...) {
        std::snprintf(last_error, sizeof last_error, "Unexpected error in microscopy reader.");
    }
    return failure;
}

int64_t copy_text(const std::string &s, uint8_t *out, size_t capacity) {
    if (out && s.size() <= capacity) std::memcpy(out, s.data(), s.size());
    return static_cast<int64_t>(s.size());
}

Coordinates selection(const Reader &doc, const uint64_t *coords, size_t rank) {
    if (rank != doc.axes.size() || (rank && !coords))
        throw std::runtime_error("Incorrect number of coordinates.");
    Coordinates result;
    result.reserve(rank);
    for (size_t i = 0; i < rank; ++i) {
        if (coords[i] >= doc.axes[i].size) throw std::runtime_error("Coordinate outside acquisition.");
        result.push_back(static_cast<uint32_t>(coords[i]));
    }
    return result;
}

int32_t read_plane(uint64_t handle, const uint64_t *coords, size_t rank, uint64_t width, uint64_t height,
                   uint16_t *samples, uint32_t *words, size_t count) {
    return guarded<int32_t>(-1, [&] {
        if ((!samples && !words) || !width || !height || !count || height > count / width ||
            count % (width * height) != 0)
            throw std::runtime_error("Invalid plane buffer.");
        const auto doc = lookup(handle);
        const std::lock_guard lock(doc->mutex);
        doc->read(selection(*doc, coords, rank), {width, height, count / (width * height), samples, words});
        return 0;
    });
}
} // namespace

uint64_t nv_open(const uint8_t *path, size_t len, NvHeader *header) {
    return guarded<uint64_t>(0, [&] {
        if (!path || !len || !header || std::memchr(path, 0, len))
            throw std::runtime_error("Invalid file path.");
        const std::string file(reinterpret_cast<const char *>(path), len);
        std::string ext = file.size() >= 4 ? file.substr(file.size() - 4) : "";
        for (auto &c : ext) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        std::shared_ptr<Reader> doc;
        if (ext == ".nd2") {
            doc = open_nd2(file);
        } else if (ext == ".czi") {
#ifdef ND2_WITH_CZI
            doc = open_czi(file);
#else
            throw std::runtime_error("CZI support requires a build with libCZI enabled.");
#endif
        } else {
            throw std::runtime_error("Choose a Nikon ND2 or Zeiss CZI file.");
        }
        *header = doc->header;
        header->axes = doc->axes.size();
        const std::lock_guard lock(registry_mutex);
        const auto token = next_token++;
        documents.emplace(token, std::move(doc));
        return token;
    });
}

void nv_close(uint64_t handle) {
    std::shared_ptr<Reader> doc;
    const std::lock_guard lock(registry_mutex);
    if (auto it = documents.find(handle); it != documents.end()) {
        doc = std::move(it->second);
        documents.erase(it);
    }
}

int64_t nv_axis(uint64_t handle, uint64_t index, uint64_t *size, uint64_t *first,
                uint8_t *name, size_t capacity) {
    return guarded<int64_t>(-1, [&] {
        const auto doc = lookup(handle);
        const auto &axis = doc->axes.at(index);
        *size = axis.size;
        *first = axis.first;
        return copy_text(axis.name, name, capacity);
    });
}

int64_t nv_channel(uint64_t handle, uint64_t index, uint32_t *color,
                   uint8_t *name, size_t capacity) {
    return guarded<int64_t>(-1, [&] {
        const auto doc = lookup(handle);
        const auto &channel = doc->channels.at(index);
        if (channel.color != UINT32_MAX) *color = channel.color;
        return copy_text(channel.name, name, capacity);
    });
}

int64_t nv_text(uint64_t handle, uint32_t section, const uint64_t *coords, size_t rank,
                uint8_t *out, size_t capacity) {
    return guarded<int64_t>(-1, [&] {
        const auto doc = lookup(handle);
        const std::lock_guard lock(doc->mutex);
        if (section > NV_FRAME) throw std::runtime_error("Unknown metadata section.");
        const auto key = section == NV_FRAME ? selection(*doc, coords, rank) : Coordinates{};
        return copy_text(doc->text(static_cast<NvSection>(section), key), out, capacity);
    });
}

size_t nv_error(uint8_t *out, size_t capacity) {
    const auto n = std::min(capacity, std::strlen(last_error));
    if (out) std::memcpy(out, last_error, n);
    return n;
}

uint64_t nv_pyramid_scale(uint64_t handle) {
    return guarded<uint64_t>(0, [&] { return lookup(handle)->scale; });
}

static int32_t query_bounds(uint64_t handle, const uint64_t *coords, size_t rank, NvPlaneBounds *out, bool scene) {
    return guarded<int32_t>(-1, [&] {
        if (!out) throw std::runtime_error("Invalid bounds buffer.");
        const auto doc = lookup(handle);
        *out = doc->occupied(selection(*doc, coords, rank), scene);
        return 0;
    });
}

int32_t nv_bounds(uint64_t handle, const uint64_t *coords, size_t rank, NvPlaneBounds *out) {
    return query_bounds(handle, coords, rank, out, false);
}

int32_t nv_scene_bounds(uint64_t handle, const uint64_t *coords, size_t rank, NvPlaneBounds *out) {
    return query_bounds(handle, coords, rank, out, true);
}

int32_t nv_read(uint64_t handle, const uint64_t *coords, size_t rank,
                uint64_t width, uint64_t height, uint16_t *out, size_t count) {
    return read_plane(handle, coords, rank, width, height, out, nullptr, count);
}

int32_t nv_read32(uint64_t handle, const uint64_t *coords, size_t rank,
                  uint64_t width, uint64_t height, uint32_t *out, size_t count) {
    return read_plane(handle, coords, rank, width, height, nullptr, out, count);
}
