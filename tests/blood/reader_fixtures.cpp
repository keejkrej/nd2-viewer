// Deterministic edge cases for reader_cases.py. Run only in its temporary directory.
#include <libCZI.h>

#include <cstdint>
#include <limits>
#include <vector>

namespace {
using namespace libCZI;

struct Fixture {
    std::shared_ptr<ICziWriter> writer = CreateCZIWriter();

    explicit Fixture(const char *name) {
        writer->Create(CreateOutputStreamForFileUtf8(name, false), nullptr);
    }

    template<typename T>
    void plane(int z, int t, int c, int width, int scale, const std::vector<T> &samples,
               int x = 0, int y = 0, int tile = 0, int scene = -1) {
        AddSubBlockInfoStridedBitmap b;
        b.Clear();
        b.coordinate = CDimCoordinate{{DimensionIndex::Z, z}, {DimensionIndex::T, t}, {DimensionIndex::C, c}};
        if (scene >= 0) b.coordinate.Set(DimensionIndex::S, scene);
        b.mIndexValid = true;
        b.mIndex = tile;
        b.x = x;
        b.y = y;
        b.physicalWidth = width;
        b.physicalHeight = samples.size() / width;
        b.logicalWidth = width * scale;
        b.logicalHeight = b.physicalHeight * scale;
        b.PixelType = sizeof(T) == 4 ? PixelType::Gray32Float : PixelType::Gray16;
        b.ptrBitmap = samples.data();
        b.strideBitmap = width * sizeof(T);
        writer->SyncAddSubBlock(b);
    }

    void finish() {
        auto metadata = writer->GetPreparedMetadata(PrepareMetadataInfo{});
        ScalingInfo units{};
        units.scaleX = 0.25e-6;
        units.scaleY = 0.5e-6;
        units.scaleZ = 2e-6;
        MetadataUtils::WriteScalingInfo(metadata.get(), units);
        auto xml = metadata->GetXml();
        WriteMetadataInfo block;
        block.Clear();
        block.szMetadata = xml.c_str();
        block.szMetadataSize = xml.size();
        writer->SyncWriteMetadata(block);
        writer->Close();
    }
};
} // namespace

int main() {
    for (bool complete : {false, true}) {
        Fixture stack(complete ? "shared.czi" : "incomplete.czi");
        for (int z : {0, 1}) {
            stack.plane(z, 0, 0, 2048, 1, std::vector<uint16_t>(2048 * 8, 100 + z));
            if (complete || !z)
                stack.plane(z, 0, 0, 1024, 2, std::vector<uint16_t>(1024 * 4, 200 + z));
        }
        stack.finish();

        // Both layers have every Z. The partial layer loses the right tile,
        // while the complete layer repacks the two base tiles as one.
        Fixture mosaic(complete ? "retiled.czi" : "partial-tiles.czi");
        for (int z : {0, 1}) {
            for (int tile : {0, 1})
                mosaic.plane(z, 0, 0, 1024, 1, std::vector<uint16_t>(1024 * 8, 100 + 100 * tile + z),
                             -1024 + tile * 1024, -4, tile);
            const int width = complete ? 1024 : 512;
            mosaic.plane(z, 0, 0, width, 2, std::vector<uint16_t>(width * 4, 300 + z), -1024, -4);
        }
        mosaic.finish();
    }

    // The same outer extent can also conceal an unacquired interior strip.
    Fixture missing_strip("interior-gap.czi");
    missing_strip.plane(0, 0, 0, 2048, 1, std::vector<uint16_t>(2048 * 8, 77), -1024, -4);
    for (int tile : {0, 1})
        missing_strip.plane(0, 0, 0, 480, 2, std::vector<uint16_t>(480 * 4, 99),
                            -1024 + tile * 1088, -4, tile);
    missing_strip.finish();

    Fixture sparse("sparse.czi");
    sparse.plane(3, 2, 3, 4, 1, std::vector<uint16_t>(16, 323));
    sparse.plane(4, 1, 2, 4, 1, std::vector<uint16_t>(16, 412));
    sparse.plane(4, 2, 3, 4, 1, std::vector<uint16_t>(16, 423));
    sparse.finish();

    Fixture gaps("signed.czi");
    gaps.plane(0, 0, 0, 2, 1, std::vector<float>(4, -2), -4, -2, 0);
    gaps.plane(0, 0, 0, 2, 1, std::vector<float>(4, -1), 2, -2, 1);
    gaps.plane(1, 0, 1, 2, 1, std::vector<float>{-2, -1, -0.5f, 0}, 0, -2);
    gaps.finish();

    // Scene 0 moves independently along T and Z. Scene 1 stays fixed
    // elsewhere on the same canvas and must not influence camera framing.
    Fixture shift("shift.czi");
    std::vector<uint16_t> ramp(16 * 12);
    for (size_t i = 0; i < ramp.size(); ++i) ramp[i] = i + 1;
    for (int t : {0, 1}) {
        for (int z : {0, 1}) {
            shift.plane(z, t, 0, 16, 1, ramp, -16 + 16*t, -8 + 4*z, 0, 0);
            shift.plane(z, t, 0, 16, 1, ramp, 64, 24, 0, 1);
        }
    }
    shift.finish();

    Fixture sparse_layer("sparse-layer.czi");
    for (int tile : {0, 1}) {
        const int x = -1024 + tile * 1040;
        sparse_layer.plane(0, 0, 0, 1024, 1, std::vector<float>(1024 * 8, -1), x, -4, tile);
        sparse_layer.plane(0, 0, 0, 512, 2, std::vector<float>(512 * 4, -2), x, -4, tile);
    }
    sparse_layer.finish();

    Fixture raw("float.czi");
    const auto inf = std::numeric_limits<float>::infinity();
    const auto nan = std::numeric_limits<float>::quiet_NaN();
    for (int z : {0, 1})
        raw.plane(z, 0, 0, 3, 1, std::vector<float>{nan, inf, -inf, -1, 0, z ? 10000.f : 1.f});
    raw.finish();
}
