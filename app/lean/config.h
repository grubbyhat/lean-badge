// Lean's build settings for the badge: plain malloc, no mimalloc.
#pragma once
#include <lean/version.h>
#define LEAN_IS_STAGE0 0
#ifndef NDEBUG
#define NDEBUG // build.sh removes this line for the checked build
#endif
