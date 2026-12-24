#pragma once

#include "reader.h"

#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <vector>

namespace microscopy {

using Coordinates = std::vector<uint32_t>;

struct Axis {
    std::string name;
    uint32_t size;
    uint32_t first;
};

struct Channel {
    std::string name;
    uint32_t color;
};

struct Output {
    uint64_t width;
    uint64_t height;
    size_t channels;
    uint16_t *samples;
    uint32_t *words;
};

class Reader {
public:
    std::mutex mutex;
    NvHeader header{};
    int scale = 1;
    std::vector<Axis> axes;
    std::vector<Channel> channels;

    virtual ~Reader() = default;
    virtual NvPlaneBounds occupied(const Coordinates &, bool) const { return {}; }
    virtual void read(const Coordinates &coords, const Output &output) = 0;
    virtual std::string text(NvSection section, const Coordinates &coords) = 0;
};

std::shared_ptr<Reader> open_nd2(const std::string &path);
#ifdef ND2_WITH_CZI
std::shared_ptr<Reader> open_czi(const std::string &path);
#endif

} // namespace microscopy
