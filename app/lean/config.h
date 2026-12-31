// Lean's build settings for the badge: plain malloc, no mimalloc.
#pragma once
#include <lean/version.h>
#define LEAN_IS_STAGE0 0
#ifndef NDEBUG
#define NDEBUG // build.sh removes this line for the checked build
#endif
// 32-bit: without this, lean.h packs constant scalars as 64-bit pointers and
// half of each one is lost (LEAN_SCALAR_PTR_LITERAL).
#define LEAN_EMSCRIPTEN
_Static_assert(sizeof(void *) == 4, "the badge is 32-bit");
