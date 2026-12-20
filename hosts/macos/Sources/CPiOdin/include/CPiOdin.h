#pragma once

#include "../../../../../odin/abi/pi_odin.h"

/* Swift's MemoryLayout size omits tail padding; ABI struct_size must be C sizeof. */
static inline uint32_t pi_odin_sizeof_host(void) { return (uint32_t)sizeof(pi_odin_host); }
static inline uint32_t pi_odin_sizeof_surface_desc(void) { return (uint32_t)sizeof(pi_odin_surface_desc); }
static inline uint32_t pi_odin_sizeof_pointer(void) { return (uint32_t)sizeof(pi_odin_pointer); }
static inline uint32_t pi_odin_sizeof_key(void) { return (uint32_t)sizeof(pi_odin_key); }

/* Shim-only per-view render diagnostics. Real libpi_odin.a need not provide these. */
uint64_t pi_odin_shim_view_frames(pi_odin_view *view);
uint64_t pi_odin_shim_view_drawables(pi_odin_view *view);
