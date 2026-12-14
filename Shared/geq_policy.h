/*
 * geq_policy - decides WHICH AudioUnitRender calls inside the audio daemon get
 * equalized. Pure functions over plain integers so they can be unit tested on
 * any host without AudioToolbox.
 *
 * Inside audiomxd/mediaserverd AudioUnitRender is called many times per IO
 * cycle on many units: per-client converters, mixers, the output stage and the
 * microphone path. Equalizing the wrong one either does nothing audible, EQs
 * the microphone, or applies the EQ twice. See docs/ARCHITECTURE.md.
 */
#ifndef GEQ_POLICY_H
#define GEQ_POLICY_H

#include <stdint.h>

#include "geq_settings.h"
#include "geq_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

#define GEQ_FOURCC(a, b, c, d)                                                                     \
	(((uint32_t)(a) << 24) | ((uint32_t)(b) << 16) | ((uint32_t)(c) << 8) | (uint32_t)(d))

/* Mirrors of the AudioToolbox constants we need (values are ABI-stable). */
#define GEQ_AU_TYPE_OUTPUT      GEQ_FOURCC('a', 'u', 'o', 'u')
#define GEQ_AU_TYPE_MIXER       GEQ_FOURCC('a', 'u', 'm', 'x')
#define GEQ_AU_SUBTYPE_REMOTEIO GEQ_FOURCC('r', 'i', 'o', 'c')
#define GEQ_AU_SUBTYPE_VPIO     GEQ_FOURCC('v', 'p', 'i', 'o')
#define GEQ_AU_SUBTYPE_HAL      GEQ_FOURCC('a', 'h', 'a', 'l')
#define GEQ_FORMAT_LPCM         GEQ_FOURCC('l', 'p', 'c', 'm')

#define GEQ_FMT_FLAG_FLOAT      (1u << 0)
#define GEQ_FMT_FLAG_BIG_ENDIAN (1u << 1)
#define GEQ_FMT_FLAG_SIGNED_INT (1u << 2)

#define GEQ_RENDER_FLAG_OUTPUT_IS_SILENCE (1u << 4)

typedef enum {
	GEQ_ROLE_SKIP = 0,
	GEQ_ROLE_MIXER = 1,  /* a mixer's output: a mix of several clients */
	GEQ_ROLE_OUTPUT = 2, /* an output-type unit's bus 0: the final stage */
} geq_role;

typedef enum {
	GEQ_KIND_UNSUPPORTED = 0,
	GEQ_KIND_F32,
	GEQ_KIND_S16,
	GEQ_KIND_S32,
} geq_sample_kind;

/* What the unit is, from its AudioComponentDescription and the bus rendered. */
geq_role geq_classify_unit(uint32_t component_type, uint32_t component_subtype, uint32_t bus);

/* Which sample kind a stream format is, or UNSUPPORTED. */
geq_sample_kind geq_sample_kind_for_format(uint32_t format_id, uint32_t format_flags,
                                           uint32_t bits_per_channel);

/*
 * Whether a stream with `role` should be processed under `target`.
 * `output_stage_active` tells AUTO mode that an OUTPUT-role stream rendered
 * recently, in which case mixers are left alone so audio is not EQ'd twice.
 */
int geq_should_process(geq_role role, geq_target target, int output_stage_active);

/*
 * One hooked AudioUnitRender in progress on a thread. The hook keeps these on
 * its own C stack and links each to the render it was called from, so the
 * chain mirrors the call nesting with no allocation (render-thread safe).
 */
typedef struct geq_render_frame {
	const struct geq_render_frame *parent;
	uintptr_t unit;
	int processes; /* this render will equalize its output */
} geq_render_frame;

/* Longest chain walked; a corrupted (cyclic) chain cannot hang the thread. */
#define GEQ_MAX_RENDER_NESTING 16

/* The nearest enclosing frame that equalizes its output, or NULL. */
const geq_render_frame *geq_frame_processing_ancestor(const geq_render_frame *parent);

/*
 * geq_should_process, plus nesting: in AUTO a render running inside a render
 * that equalizes is skipped, because the outer output already contains it
 * (two chained mixers would otherwise get the EQ twice). MIXER / OUTPUT / ALL
 * stay raw for diagnosis. `parent` is NULL for a top-level render.
 */
int geq_should_process_in_frame(geq_role role, geq_target target, int output_stage_active,
                                const geq_render_frame *parent);

/* Whether this process is one the user enabled processing for. */
int geq_process_enabled(const char *process_name, const geq_config *c);

/* Folds the per-daemon selection into the config a daemon applies:
 * c->enabled = c->enabled && geq_process_enabled(process_name, c). Nothing
 * else changes. A deselected daemon then fades to bit-exact bypass like a
 * master-off, instead of cutting the EQ mid-block. */
void geq_config_for_process(const char *process_name, geq_config *c);

#ifdef __cplusplus
}
#endif

#endif /* GEQ_POLICY_H */
