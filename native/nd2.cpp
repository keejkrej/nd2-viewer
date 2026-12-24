#include "reader.hpp"

#include <Nd2ReadSdk.h>

#include <algorithm>
#include <cstring>

namespace microscopy {
namespace {
using File = std::unique_ptr<void, decltype(&Lim_FileClose)>;
using SdkText = std::unique_ptr<char, decltype(&Lim_FileFreeString)>;

struct Picture {
    LIMPICTURE data{};
    ~Picture() { Lim_DestroyPicture(&data); }
};

class Nikon final : public Reader {
    File file;

    LIMUINT sequence(const Coordinates &coords) const {
        if (coords.empty()) return 0;
        LIMUINT seq = 0;
        if (!Lim_FileGetSeqIndexFromCoords(file.get(), coords.data(), coords.size(), &seq) ||
            seq >= header.sequences)
            throw std::runtime_error("No plane exists for this acquisition coordinate.");
        return seq;
    }

public:
    explicit Nikon(const std::string &path)
        : file(Lim_FileOpenForReadUtf8(path.c_str()), Lim_FileClose) {
        if (!file) throw std::runtime_error("The Nikon SDK could not open this ND2 file.");
        header.sequences = Lim_FileGetSeqCount(file.get());
        if (!header.sequences) throw std::runtime_error("This ND2 file has no image frames.");
        const auto rank = Lim_FileGetCoordSize(file.get());
        Coordinates first(rank);
        if (rank && Lim_FileGetCoordsFromSeqIndex(file.get(), 0, first.data(), rank) != rank)
            throw std::runtime_error("Cannot determine the first ND2 coordinate.");
        for (size_t i = 0; i < rank; ++i) {
            char type[256]{};
            const auto size = Lim_FileGetCoordInfo(file.get(), static_cast<LIMUINT>(i), type, sizeof type - 1);
            if (!size || first[i] >= size) throw std::runtime_error("Invalid ND2 coordinate bounds.");
            axes.push_back({type, size, first[i]});
        }
    }

    std::string text(NvSection section, const Coordinates &coords) override {
        LIMSTR s = nullptr;
        switch (section) {
        case NV_METADATA:   s = Lim_FileGetMetadata(file.get()); break;
        case NV_ATTRIBUTES: s = Lim_FileGetAttributes(file.get()); break;
        case NV_EXPERIMENT: s = Lim_FileGetExperiment(file.get()); break;
        case NV_TEXTINFO:   s = Lim_FileGetTextinfo(file.get()); break;
        case NV_FRAME:      s = Lim_FileGetFrameMetadata(file.get(), sequence(coords)); break;
        }
        const SdkText text(s, Lim_FileFreeString);
        return text ? text.get() : "";
    }

    void read(const Coordinates &coords, const Output &output) override {
        const auto seq = sequence(coords);
        Picture picture;
        auto &p = picture.data;
        const LIMRESULT code = Lim_FileGetImageData(file.get(), seq, &p);
        if (code != LIM_OK)
            throw std::runtime_error("Nikon SDK failed to read sequence " + std::to_string(seq) +
                                     " (error " + std::to_string(code) + ").");
        const auto bytes = (p.uiBitsPerComp + 7) / 8;
        if (!p.pImageData || p.uiWidth != output.width || p.uiHeight != output.height ||
            p.uiComponents != output.channels || (output.words ? bytes != 4 : bytes != 1 && bytes != 2))
            throw std::runtime_error("ND2 plane dimensions or sample type differ from the file attributes.");
        const size_t row_count = output.width * output.channels;
        if (row_count > p.uiWidthBytes / bytes || p.uiWidthBytes > p.uiSize / p.uiHeight)
            throw std::runtime_error("Nikon SDK returned a truncated plane.");
        // LIMPICTURE rows are padded to four bytes. Blood expects a packed buffer.
        for (size_t y = 0; y < p.uiHeight; ++y) {
            const auto *src = static_cast<const uint8_t *>(p.pImageData) + y * p.uiWidthBytes;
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
