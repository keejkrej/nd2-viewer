// Blood 0.0.22 refuses Clang's inline assembly in <intrin.h>, which recent
// Windows SDKs include from <wchar.h>. See https://github.com/anomalyco/blood/issues/214.
// Keep the real UCRT declarations and wmemchr implementation. Its SSE2 path
// also avoids the _Avx2WmemEnabled linker alias suppressed by -fno-autolink.
#pragma once
#if !defined(__clang__)
#error "The Blood UI build requires Clang."
#elif defined(_M_X64) && defined(COBJMACROS) && !defined(__cplusplus) && !__has_extension(gnu_asm)
#pragma push_macro("__INTRIN_H")
#pragma push_macro("__AVX2__")
#define __INTRIN_H
#undef __AVX2__
#include <emmintrin.h>
#include_next <wchar.h>
#pragma pop_macro("__AVX2__")
#pragma pop_macro("__INTRIN_H")
#else
#include_next <wchar.h>
#endif
