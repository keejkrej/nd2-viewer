#include "reader.hpp"
#include "nd2_sdk.hpp"

#include <algorithm>
#include <cstring>

namespace microscopy {
namespace {
using File = std::unique_ptr<void, decltype(NikonSdk::close)>;
using SdkText = std::unique_ptr<char, decltype(NikonSdk::free_text)>;

struct Picture {
    const NikonSdk &sdk;
    NikonPicture data{};
    ~Picture() { sdk.destroy(&data); }
};

class Nikon final : public Reader {
    const NikonSdk &sdk = nikon_sdk();
    File file;

    uint32_t sequence(const Coordinates &coords) const {
        if (coords.empty()) return 0;
        uint32_t seq = 0;
        if (!sdk.sequence(file.get(), coords.data(), coords.size(), &seq) ||
            seq >= header.sequences)
            throw std::runtime_error("No plane exists for this acquisition coordinate.");
        return seq;
    }

public:
    explicit Nikon(const std::string &path)
        : file(sdk.open(path.c_str()), sdk.close) {
        if (!file) throw std::runtime_error("The Nikon SDK could not open this ND2 file.");
        header.sequences = sdk.sequence_count(file.get());
        if (!header.sequences) throw std::runtime_error("This ND2 file has no image frames.");
        const auto rank = sdk.rank(file.get());
        Coordinates first(rank);
        if (rank && sdk.coordinates(file.get(), 0, first.data(), rank) != rank)
            throw std::runtime_error("Cannot determine the first ND2 coordinate.");
        for (size_t i = 0; i < rank; ++i) {
            char type[256]{};
            const auto size = sdk.axis(file.get(), static_cast<uint32_t>(i), type, sizeof type - 1);
            if (!size || first[i] >= size) throw std::runtime_error("Invalid ND2 coordinate bounds.");
            axes.push_back({type, size, first[i]});
        }
    }

    std::string text(NvSection section, const Coordinates &coords) override {
        char *s = nullptr;
        switch (section) {
        case NV_METADATA:   s = sdk.metadata(file.get()); break;
        case NV_ATTRIBUTES: s = sdk.attributes(file.get()); break;
        case NV_EXPERIMENT: s = sdk.experiment(file.get()); break;
        case NV_TEXTINFO:   s = sdk.text_info(file.get()); break;
        case NV_FRAME:      s = sdk.frame_metadata(file.get(), sequence(coords)); break;
        }
        const SdkText text(s, sdk.free_text);
        return text ? text.get() : "";
    }

    void read(const Coordinates &coords, const Output &output) override {
        const auto seq = sequence(coords);
        Picture picture{sdk};
        auto &p = picture.data;
        const int code = sdk.read(file.get(), seq, &p);
        if (code != 0)
            throw std::runtime_error("Nikon SDK failed to read sequence " + std::to_string(seq) +
                                     " (error " + std::to_string(code) + ").");
        const auto bytes = (p.bits + 7) / 8;
        if (!p.pixels || p.width != output.width || p.height != output.height ||
            p.channels != output.channels || (output.words ? bytes != 4 : bytes != 1 && bytes != 2))
            throw std::runtime_error("ND2 plane dimensions or sample type differ from the file attributes.");
        const size_t row_count = output.width * output.channels;
        if (row_count > p.stride / bytes || p.stride > p.bytes / p.height)
            throw std::runtime_error("Nikon SDK returned a truncated plane.");
        // Nikon image rows are padded to four bytes. Blood expects a packed buffer.
        for (size_t y = 0; y < p.height; ++y) {
            const auto *src = static_cast<const uint8_t *>(p.pixels) + y * p.stride;
            if (bytes == 1) std::copy_n(src, row_count, output.samples + y * row_count);
            if (bytes == 2) std::memcpy(output.samples + y * row_count, src, row_count * bytes);
            if (bytes == 4) std::memcpy(output.words + y * row_count, src, row_count * bytes);
        }
    }
};
} // namespace

std::shared_ptr<Reader> open_nd2(const std::string &path) {
    return std::make_shared<Nikon>(path);
}
} // namespace microscopy
