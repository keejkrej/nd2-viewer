#include "reader.hpp"

#include <libCZI.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <iomanip>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <sstream>

namespace microscopy {
namespace {
using Dim = libCZI::DimensionIndex;
using Pixel = libCZI::PixelType;
using Pyramid = libCZI::ISingleChannelPyramidLayerTileAccessor;

struct Binding {
    Dim dimension;
    int start;
};

struct Tiles {
    std::vector<int> base;
    std::map<int, std::vector<libCZI::IntRect>> layers;

    // Compare exact unions, including holes. A layer can retile the image,
    // so neither tile counts nor the outer bounding boxes prove coverage.
    bool covers_base(int factor) const {
        if (base.empty()) return true;
        if (!layers.count(factor)) return false;
        struct Edge {
            int64_t x, top, bottom;
            int layer, delta;
        };
        std::vector<Edge> edges;
        for (int i : {0, 1}) {
            for (const auto &r : layers.at(i ? factor : 1)) {
                const int64_t x = r.x, y = r.y;
                edges.push_back({x, y, y + r.h, i, 1});
                edges.push_back({x + r.w, y, y + r.h, i, -1});
            }
        }
        std::sort(edges.begin(), edges.end(), [](const Edge &a, const Edge &b) { return a.x < b.x; });
        // Sweep vertical strips. Only active tile edges contribute to each
        // strip, with one overlap count per layer along the Y axis.
        std::map<int64_t, std::array<int, 2>> changes;
        for (auto it = edges.begin(); it != edges.end();) {
            const auto x = it->x;
            do {
                changes[it->top][it->layer] += it->delta;
                changes[it->bottom][it->layer] -= it->delta;
                ++it;
            } while (it != edges.end() && it->x == x);
            int full = 0, reduced = 0;
            for (auto y = changes.begin(); y != changes.end();) {
                const auto [a, b] = y->second;
                if (!a && !b) {
                    y = changes.erase(y);
                    continue;
                }
                full += a;
                reduced += b;
                if ((full > 0) != (reduced > 0)) return false;
                ++y;
            }
        }
        return true;
    }
};
using Plane = std::map<int, Tiles>;

// One coordinate key per real plane, not the Cartesian product of the
// dimension ranges. Missing planes are read errors.
class Zeiss final : public Reader {
    std::shared_ptr<libCZI::ICZIReader> file = libCZI::CreateCZIReader();
    std::shared_ptr<libCZI::ICziMultiDimensionDocumentInfo> info;
    std::string xml;
    std::vector<Binding> bindings;
    std::map<Coordinates, Plane> planes;
    std::map<Coordinates, NvPlaneBounds> scenes;
    std::set<int> channel_ids;
    libCZI::IntRect bounds{};
    Pixel type = Pixel::Invalid;
    Pyramid::PyramidLayerInfo layer{};
    unsigned components = 1;

    const Plane &plane(const Coordinates &coords) const {
        const auto it = planes.find(coords);
        if (it == planes.end()) throw std::runtime_error("No CZI plane exists for this coordinate.");
        return it->second;
    }

    Coordinates scene_key(Coordinates coords) const {
        for (size_t i = 0; i < bindings.size(); ++i) {
            const auto dim = bindings[i].dimension;
            if (dim == Dim::Z || dim == Dim::T) coords[i] = 0;
        }
        return coords;
    }

    Coordinates coordinate(const libCZI::SubBlockInfo &block) const {
        Coordinates coords;
        for (size_t i = 0; i < bindings.size(); ++i) {
            auto [dim, start] = bindings[i];
            int value = start;
            block.coordinate.TryGetPosition(dim, &value);
            const auto offset = static_cast<int64_t>(value) - start;
            if (offset < 0 || offset >= axes[i].size)
                throw std::runtime_error("CZI sub-block outside the declared dimension bounds.");
            coords.push_back(static_cast<uint32_t>(offset));
        }
        return coords;
    }

    void index_blocks() {
        const auto stats = file->GetStatistics();
        bounds = stats.boundingBoxLayer0Only;
        if (!bounds.IsNonEmpty()) throw std::runtime_error("CZI contains no base-resolution image.");
        const std::pair<Dim, const char *> dimensions[] = {
            {Dim::Z, "ZStackLoop"}, {Dim::T, "TimeLoop"}, {Dim::S, "SceneLoop"},
            {Dim::R, "RotationLoop"}, {Dim::I, "IlluminationLoop"}, {Dim::H, "PhaseLoop"},
            {Dim::V, "ViewLoop"}, {Dim::B, "BlockLoop"},
        };
        for (auto [dim, name] : dimensions) {
            int start, count;
            if (!stats.dimBounds.TryGetInterval(dim, &start, &count) || count <= 1) continue;
            bindings.push_back({dim, start});
            axes.push_back({name, static_cast<uint32_t>(count), 0});
        }
        file->EnumerateSubBlocks([&](int index, const libCZI::SubBlockInfo &b) {
            const auto &rect = b.logicalRect;
            const auto &size = b.physicalSize;
            if (!rect.IsNonEmpty() || !size.w || !size.h)
                throw std::runtime_error("Invalid CZI tile dimensions.");
            int channel = 0;
            b.coordinate.TryGetPosition(Dim::C, &channel);
            auto &tiles = planes[coordinate(b)][channel];
            if (static_cast<unsigned>(rect.w) != size.w || static_cast<unsigned>(rect.h) != size.h) {
                // Non-integral scaling or off-grid placement can drop edge
                // pixels in the pyramid accessor. Fall back if unproven.
                const int factor = static_cast<unsigned>(rect.w) / size.w;
                if (factor > 1 && int64_t(size.w) * factor == rect.w && int64_t(size.h) * factor == rect.h &&
                    (int64_t(rect.x) - bounds.x) % factor == 0 && (int64_t(rect.y) - bounds.y) % factor == 0)
                    tiles.layers[factor].push_back(rect);
                return true;
            }
            if (type == Pixel::Invalid) type = b.pixelType;
            if (type != b.pixelType) throw std::runtime_error("The CZI contains mixed sample formats.");
            channel_ids.insert(channel);
            tiles.base.push_back(index);
            tiles.layers[1].push_back(rect);
            return true;
        });
        for (auto it = planes.begin(); it != planes.end();) {
            const auto &p = it->second;
            if (std::none_of(p.begin(), p.end(), [](const auto &entry) { return !entry.second.base.empty(); }))
                it = planes.erase(it);
            else ++it;
        }
        if (planes.empty()) throw std::runtime_error("No CZI image planes were found.");
        for (size_t i = 0; i < axes.size(); ++i) axes[i].first = planes.begin()->first[i];
        switch (type) {
        case Pixel::Bgr24: components = 3; [[fallthrough]];
        case Pixel::Gray8: header.bits = 8; break;
        case Pixel::Bgr48: components = 3; [[fallthrough]];
        case Pixel::Gray16: header.bits = 16; break;
        case Pixel::Bgr96Float: components = 3; [[fallthrough]];
        case Pixel::Gray32Float: header.bits = 32; header.floating = 1; break;
        default: throw std::runtime_error("Unsupported CZI sample format.");
        }
        header.is_czi = 1;
        header.components = channel_ids.size() * components;
        header.sequences = planes.size();
    }

    void choose_layer() {
        // Only downsample large documents and require an actual matching
        // layer for every non-empty plane/channel, including sparse scenes.
        constexpr int preferred_edge = 2000;
        const auto edge = std::max(bounds.w, bounds.h);
        if (edge <= preferred_edge) return;
        std::map<int, Pyramid::PyramidLayerInfo> candidates;
        const auto pyramid = file->GetPyramidStatistics();
        for (const auto &scene : pyramid.scenePyramidStatistics) {
            for (const auto &entry : scene.second) {
                const auto &l = entry.layerInfo;
                if (l.IsLayer0() || l.IsNotIdentifiedAsPyramidLayer() || l.minificationFactor < 2) continue;
                int64_t factor = 1;
                for (unsigned i = 0; i < l.pyramidLayerNo && factor <= edge; ++i)
                    factor *= l.minificationFactor;
                if (factor > 1 && factor <= std::min(bounds.w, bounds.h))
                    candidates[static_cast<int>(factor)] = {l.minificationFactor, l.pyramidLayerNo};
            }
        }
        for (const auto &item : candidates) {
            const auto factor = item.first;
            const auto shared = std::all_of(planes.begin(), planes.end(), [&](const auto &p) {
                return std::all_of(p.second.begin(), p.second.end(), [&](const auto &channel) {
                    return channel.second.covers_base(factor);
                });
            });
            if (!shared) continue;
            layer = item.second;
            scale = factor;
            if (edge / scale <= preferred_edge) break;
        }
    }

    static double microns(double meters, int factor = 1) {
        const auto length = meters * 1.0e6 * factor;
        return std::isfinite(length) && length > 0 ? length : 0;
    }

    void document_metadata() {
        try {
            if (const auto segment = file->ReadMetadataSegment()) {
                if (const auto meta = segment->CreateMetaFromMetadataSegment()) {
                    xml = meta->GetXml();
                    info = meta->GetDocumentInfo();
                }
            }
            if (info) {
                const auto units = info->GetScalingInfo();
                header.dx = microns(units.scaleX, scale);
                header.dy = microns(units.scaleY, scale);
                header.dz = microns(units.scaleZ);
            }
        } catch (const std::exception &) {
            // Malformed optional XML must not prevent access to the pixels.
            info.reset();
        }
        for (int id : channel_ids) {
            Channel channel{"", UINT32_MAX};
            if (info) {
                try {
                    const auto names = info->GetDimensionChannelsInfo();
                    if (names && id >= 0 && id < names->GetChannelCount()) {
                        const auto item = names->GetChannel(id);
                        std::wstring name;
                        if (item && item->TryGetAttributeName(&name)) channel.name = libCZI::Utils::ConvertToUtf8(name);
                    }
                    if (const auto display = info->GetDisplaySettings()) {
                        const auto setting = display->GetChannelDisplaySettings(id);
                        libCZI::Rgb8Color rgb{};
                        if (setting && setting->TryGetTintingColorRgb8(&rgb))
                            channel.color = (uint32_t(rgb.r) << 16) | (uint32_t(rgb.g) << 8) | rgb.b;
                    }
                } catch (const std::exception &) {
                    // A missing or invalid display setting uses the Blood palette.
                }
            }
            if (components == 1) channels.push_back(channel);
            else {
                const auto prefix = channel.name.empty() ? "" : channel.name + " ";
                channels.push_back({prefix + "Red", 0xff0000});
                channels.push_back({prefix + "Green", 0x00ff00});
                channels.push_back({prefix + "Blue", 0x0000ff});
            }
        }
    }

    std::optional<double> relative_time(const Coordinates &coords) const {
        if (!info) return {};
        for (size_t i = 0; i < bindings.size(); ++i) {
            if (bindings[i].dimension != Dim::T) continue;
            const auto time = info->GetDimensionTInfo();
            if (!time) break;
            std::vector<double> offsets;
            if (time->TryGetOffsetsList(&offsets) && coords[i] < offsets.size()) return offsets[coords[i]] * 1000;
            double start, step;
            if (time->TryGetIntervalDefinition(&start, &step)) return (start + step * coords[i]) * 1000;
        }
        return {};
    }

    std::shared_ptr<libCZI::IBitmapData> compose(const std::vector<int> &blocks,
                                               int64_t &left, int64_t &top) const {
        libCZI::SubBlockInfo first{};
        if (!file->TryGetSubBlockInfo(blocks.front(), &first)) throw std::runtime_error("Missing CZI tile.");
        if (scale == 1 && blocks.size() == 1) {
            const auto block = file->ReadSubBlock(blocks.front());
            if (!block) throw std::runtime_error("Cannot read CZI tile.");
            left = static_cast<int64_t>(first.logicalRect.x) - bounds.x;
            top = static_cast<int64_t>(first.logicalRect.y) - bounds.y;
            return libCZI::CreateBitmapFromSubBlock(block.get());
        }
        int scene;
        std::shared_ptr<libCZI::IIndexSet> filter;
        if (first.coordinate.TryGetPosition(Dim::S, &scene)) {
            filter = libCZI::Utils::IndexSetFromString(std::to_wstring(scene));
            first.coordinate.Clear(Dim::S);
        }
        // libCZI interprets a NaN background color as "do not clear".
        // Supply a prefilled canvas so gaps between float tiles stay NaN
        // without treating measured zeros (or source NaNs) as padding.
        auto site = libCZI::GetDefaultSiteObject(libCZI::SiteObjectType::Default);
        auto canvas = site->CreateBitmap(type, header.width, header.height);
        if (!canvas) throw std::runtime_error("Cannot allocate CZI mosaic.");
        {
            const libCZI::ScopedBitmapLockerSP lock{canvas};
            const auto bytes = header.width * components * (header.bits / 8);
            if (!lock.ptrDataRoi || bytes > lock.stride) throw std::runtime_error("Invalid CZI canvas.");
            for (size_t y = 0; y < header.height; ++y)
                std::memset(static_cast<uint8_t *>(lock.ptrDataRoi) + y * lock.stride,
                            header.floating ? 0xff : 0, bytes);
        }
        if (scale > 1) {
            Pyramid::Options options;
            options.Clear();
            options.sceneFilter = filter;
            auto accessor = file->CreateSingleChannelPyramidLayerTileAccessor();
            accessor->Get(canvas.get(), bounds.x, bounds.y, &first.coordinate, layer, &options);
        } else {
            libCZI::ISingleChannelTileAccessor::Options options;
            options.Clear();
            options.sceneFilter = filter;
            options.useVisibilityCheckOptimization = true;
            auto accessor = file->CreateSingleChannelTileAccessor();
            accessor->Get(canvas.get(), bounds.x, bounds.y, &first.coordinate, &options);
        }
        return canvas;
    }

    void copy_channel(const std::vector<int> &blocks, size_t index, const Output &out) const {
        int64_t left = 0, top = 0;
        auto bitmap = compose(blocks, left, top);
        if (!bitmap || bitmap->GetPixelType() != type) throw std::runtime_error("Failed to decode CZI samples.");
        const auto size = bitmap->GetSize();
        if (left < 0 || top < 0 || uint64_t(left) + size.w > out.width || uint64_t(top) + size.h > out.height)
            throw std::runtime_error("CZI tile outside document bounds.");
        const libCZI::ScopedBitmapLockerSP lock{bitmap};
        const size_t bytes = header.bits / 8;
        if (!lock.ptrDataRoi || size.w > lock.stride / bytes / components)
            throw std::runtime_error("Truncated CZI bitmap.");
        for (size_t y = 0; y < size.h; ++y) {
            const auto *src = static_cast<const uint8_t *>(lock.ptrDataRoi) + y * lock.stride;
            size_t dst = ((top + y) * out.width + left) * out.channels + index;
            for (size_t x = 0; x < size.w; ++x, dst += out.channels) {
                for (unsigned component = 0; component < components; ++component) {
                    // libCZI stores BGR, while the viewer exposes RGB.
                    const auto target = dst + components - component - 1;
                    if (bytes == 1) out.samples[target] = *src;
                    if (bytes == 2) std::memcpy(out.samples + target, src, bytes);
                    if (bytes == 4) std::memcpy(out.words + target, src, bytes);
                    src += bytes;
                }
            }
        }
    }

public:
    explicit Zeiss(const std::string &path) {
        const auto stream = libCZI::StreamsFactory::CreateDefaultStreamForFile(path.c_str());
        if (!file || !stream) throw std::runtime_error("libCZI could not open this file.");
        file->Open(stream);
        index_blocks();
        choose_layer();
        header.width = bounds.w / scale;
        header.height = bounds.h / scale;
        // Anchor the camera to the whole acquisition at this scene, even if
        // individual Z sections are absent or the stage moves during a movie.
        for (const auto &p : planes) {
            const auto b = occupied(p.first, false);
            auto &region = scenes[scene_key(p.first)];
            if (!region.width) {
                region = b;
                continue;
            }
            const auto x = std::min(region.x, b.x), y = std::min(region.y, b.y);
            region = {x, y, std::max(region.x + region.width, b.x + b.width) - x,
                           std::max(region.y + region.height, b.y + b.height) - y};
        }
        document_metadata();
    }

    NvPlaneBounds occupied(const Coordinates &coords, bool scene) const override {
        if (scene) {
            const auto it = scenes.find(scene_key(coords));
            return it != scenes.end() ? it->second : NvPlaneBounds{};
        }
        int64_t left = bounds.w, top = bounds.h, right = 0, bottom = 0;
        for (const auto &channel : plane(coords)) {
            const auto &tiles = channel.second;
            if (tiles.base.empty()) continue;
            for (const auto &rect : tiles.layers.at(scale)) {
                const auto x = int64_t(rect.x) - bounds.x, y = int64_t(rect.y) - bounds.y;
                left = std::min(left, x);
                top = std::min(top, y);
                right = std::max(right, x + rect.w);
                bottom = std::max(bottom, y + rect.h);
            }
        }
        if (left < 0 || top < 0 || right > bounds.w || bottom > bounds.h)
            throw std::runtime_error("CZI tile outside document bounds.");
        return {uint64_t(left / scale), uint64_t(top / scale),
                uint64_t((right - left) / scale), uint64_t((bottom - top) / scale)};
    }

    void read(const Coordinates &coords, const Output &out) override {
        if (out.width != header.width || out.height != header.height || out.channels != header.components ||
            (out.words != nullptr) != (header.bits == 32))
            throw std::runtime_error("CZI output shape or sample type does not match.");
        const auto &p = plane(coords);
        const auto count = out.width * out.height * out.channels;
        // All-one IEEE 754 binary32 is a quiet NaN. It also covers missing
        // channels and the padding around single, offset sub-blocks.
        if (out.words) std::fill_n(out.words, count, UINT32_MAX);
        else std::fill_n(out.samples, count, 0);
        size_t index = 0;
        for (int id : channel_ids) {
            auto it = p.find(id);
            if (it != p.end() && !it->second.base.empty()) copy_channel(it->second.base, index, out);
            index += components;
        }
    }

    std::string text(NvSection section, const Coordinates &coords) override {
        if (section == NV_METADATA) {
            return "CZI base image " + std::to_string(bounds.w) + " × " + std::to_string(bounds.h) +
                   "\nSelected pyramid scale " + std::to_string(scale) +
                   (header.floating ? "\nUnacquired float samples are quiet NaNs, including in raw TIFF exports." : "") +
                   "\n\n" + xml;
        }
        if (section != NV_FRAME) return {};
        std::ostringstream result;
        result.imbue(std::locale::classic());
        result << "{\n";
        if (auto ms = relative_time(coords); ms && std::isfinite(*ms))
            result << "  \"time\": {\"relativeTimeMs\": " << std::setprecision(15) << *ms << "},\n";
        result << "  \"channels\": [";
        bool first = true;
        for (const auto &[id, tiles] : plane(coords)) {
            if (tiles.base.empty()) continue;
            if (!first) result << ",";
            first = false;
            result << "\n    {\"channelIndex\": " << id << ", \"tileCount\": " << tiles.base.size()
                   << ", \"sampledTiles\": [";
            for (size_t i = 0; i < std::min<size_t>(8, tiles.base.size()); ++i) {
                libCZI::SubBlockInfo b{};
                if (!file->TryGetSubBlockInfo(tiles.base[i], &b)) throw std::runtime_error("Missing CZI tile.");
                const auto &r = b.logicalRect;
                if (i) result << ", ";
                result << "{\"index\": " << tiles.base[i] << ", \"x\": " << r.x << ", \"y\": " << r.y
                       << ", \"width\": " << r.w << ", \"height\": " << r.h << "}";
            }
            result << "]}";
        }
        result << "\n  ]\n}";
        return result.str();
    }
};
} // namespace

std::shared_ptr<Reader> open_czi(const std::string &path) {
    return std::make_shared<Zeiss>(path);
}
} // namespace microscopy
