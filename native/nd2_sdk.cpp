#include "nd2_sdk.hpp"

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <memory>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

#ifdef ND2_VERIFY_SDK_ABI
#include <Nd2ReadSdk.h>
#endif

namespace microscopy {
namespace {
namespace fs = std::filesystem;

#ifdef ND2_VERIFY_SDK_ABI
static_assert(sizeof(NikonPicture) == sizeof(LIMPICTURE));
static_assert(alignof(NikonPicture) == alignof(LIMPICTURE));
#define CHECK_FIELD(local, sdk) \
    static_assert(offsetof(NikonPicture, local) == offsetof(LIMPICTURE, sdk) && \
                  std::is_same_v<decltype(NikonPicture::local), decltype(LIMPICTURE::sdk)>)
CHECK_FIELD(width, uiWidth);
CHECK_FIELD(height, uiHeight);
CHECK_FIELD(bits, uiBitsPerComp);
CHECK_FIELD(channels, uiComponents);
CHECK_FIELD(stride, uiWidthBytes);
CHECK_FIELD(bytes, uiSize);
CHECK_FIELD(pixels, pImageData);
#undef CHECK_FIELD
#endif

#ifdef _WIN32
constexpr auto library_name = "nd2readsdk-shared.dll";
#elif defined(__APPLE__)
constexpr auto library_name = "libnd2readsdk-shared.dylib";
#else
constexpr auto library_name = "libnd2readsdk-shared.so";
#endif

// Locate our own bridge, independent of the working directory, the opened
// image's directory and the caller (which can also be a test executable).
fs::path bridge_directory() {
    static const int anchor = 0;
#ifdef _WIN32
    HMODULE bridge = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&anchor), &bridge))
        return {};
    std::wstring path(32768, L'\0');
    auto size = GetModuleFileNameW(bridge, path.data(), static_cast<DWORD>(path.size()));
    if (!size || size >= path.size()) return {};
    path.resize(size);
    return fs::path(path).parent_path();
#else
    Dl_info info{};
    if (!dladdr(&anchor, &info) || !info.dli_fname) return {};
    return fs::path(info.dli_fname).parent_path();
#endif
}

bool present(const fs::path &file) {
    std::error_code error;
    return file.is_absolute() && fs::is_regular_file(file, error);
}

fs::path runtime(const fs::path &root) {
    for (const auto &folder : {root / "bin", root / "lib", root}) {
        const auto file = folder / library_name;
        if (present(file)) return file;
    }
    return {};
}

std::vector<fs::path> sdk_folders(const fs::path &root) {
    std::vector<fs::path> folders;
    std::error_code error;
    for (fs::directory_iterator it(root, error), end; !error && it != end; it.increment(error)) {
        if (it->path().filename().u8string().rfind(u8"nd2readsdk-", 0) == 0)
            folders.push_back(it->path());
    }
    return folders;
}

// Nikon archives can contain both architectures and both static and shared
// SDKs. Search just the named SDK folders and one level of unpacked parents.
fs::path installed(const fs::path &root, bool named_only = false) {
    if (!root.is_absolute()) return {};
    if (!named_only) {
        if (auto file = runtime(root); !file.empty()) return file;
    }
    if (auto file = runtime(root / "nd2readsdk-shared"); !file.empty()) return file;
    auto candidates = sdk_folders(root);
    const auto parents = candidates.size();
    for (size_t i = 0; i < parents; ++i) {
        auto nested = sdk_folders(candidates[i]);
        candidates.insert(candidates.end(), nested.begin(), nested.end());
    }
    std::sort(candidates.rbegin(), candidates.rend());
    for (const auto &candidate : candidates) {
        const auto name = candidate.filename().u8string();
        if (name.rfind(u8"nd2readsdk-shared-", 0) != 0) continue;
#ifdef __APPLE__
#ifdef __aarch64__
        if (name.find(u8"-Macos-arm") == std::string::npos) continue;
#else
        if (name.find(u8"-Macos-x86_64") == std::string::npos) continue;
#endif
#endif
        if (auto file = runtime(candidate); !file.empty()) return file;
    }
    return {};
}

fs::path locate_sdk() {
#ifdef _WIN32
    const auto root = _wgetenv(L"ND2SDK_ROOT");
#else
    const auto root = std::getenv("ND2SDK_ROOT");
#endif
    if (root && *root) {
        if (auto file = installed(root); !file.empty()) return file;
        throw std::runtime_error("Nikon SDK not found. Set ND2SDK_ROOT to the absolute path of the shared SDK folder.");
    }
    auto local = bridge_directory() / library_name;
    if (present(local)) return local;
#ifdef _WIN32
    if (const auto programs = _wgetenv(L"ProgramFiles")) {
        auto file = installed(fs::path(programs) / "nd2readsdk-shared");
        if (!file.empty()) return file;
    }
    const auto home = _wgetenv(L"USERPROFILE");
#else
    const auto home = std::getenv("HOME");
#endif
    if (home) {
        // Never load a loose library dropped into the user's Documents folder.
        auto file = installed(fs::path(home) / "Documents", true);
        if (!file.empty()) return file;
    }
    throw std::runtime_error("Opening ND2 files requires the Nikon shared SDK. Install it and set ND2SDK_ROOT to its folder.");
}

NikonSdk load_sdk() {
    const auto file = locate_sdk();
#ifdef _WIN32
    // Resolve even indirect dependencies only from this SDK and System32.
    const auto handle = LoadLibraryExW(file.c_str(), nullptr,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!handle) {
        const auto error = GetLastError();
        throw std::runtime_error("Cannot load the Nikon SDK. Check ND2SDK_ROOT and its DLLs (Windows error " +
                                 std::to_string(error) + ").");
    }
    std::unique_ptr<std::remove_pointer_t<HMODULE>, decltype(&FreeLibrary)> library(handle, FreeLibrary);
    auto symbol = [&](const char *name) { return GetProcAddress(handle, name); };
#else
    auto *handle = dlopen(file.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const auto *error = dlerror();
        throw std::runtime_error(std::string("Cannot load the Nikon SDK. Check ND2SDK_ROOT and its libraries. ") +
                                 (error ? error : ""));
    }
    std::unique_ptr<void, decltype(&dlclose)> library(handle, dlclose);
    auto symbol = [&](const char *name) { return dlsym(handle, name); };
#endif
    NikonSdk api{};
#ifdef ND2_VERIFY_SDK_ABI
#define CHECK_TYPE(field, name) static_assert(std::is_same_v<decltype(NikonApi<LIMPICTURE>::field), decltype(&::name)>)
#else
#define CHECK_TYPE(field, name)
#endif
#define BIND(field, name) \
    CHECK_TYPE(field, name); \
    api.field = reinterpret_cast<decltype(api.field)>(symbol(#name)); \
    if (!api.field) throw std::runtime_error("Incompatible Nikon SDK. Check ND2SDK_ROOT. Missing " #name ".")
    BIND(open, Lim_FileOpenForReadUtf8);
    BIND(close, Lim_FileClose);
    BIND(sequence_count, Lim_FileGetSeqCount);
    BIND(rank, Lim_FileGetCoordSize);
    BIND(axis, Lim_FileGetCoordInfo);
    BIND(coordinates, Lim_FileGetCoordsFromSeqIndex);
    BIND(sequence, Lim_FileGetSeqIndexFromCoords);
    BIND(metadata, Lim_FileGetMetadata);
    BIND(attributes, Lim_FileGetAttributes);
    BIND(experiment, Lim_FileGetExperiment);
    BIND(text_info, Lim_FileGetTextinfo);
    BIND(frame_metadata, Lim_FileGetFrameMetadata);
    BIND(free_text, Lim_FileFreeString);
    BIND(read, Lim_FileGetImageData);
    BIND(destroy, Lim_DestroyPicture);
#undef BIND
#undef CHECK_TYPE
    // Readers can outlive this function's static during process shutdown.
    // Release failed loads above, but keep a successful SDK loaded until exit.
    library.release();
    return api;
}

} // namespace

const NikonSdk &nikon_sdk() {
    static const auto sdk = load_sdk();
    return sdk;
}
} // namespace microscopy
