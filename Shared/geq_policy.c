#include "geq_policy.h"

#include <string.h>

geq_role geq_classify_unit(uint32_t component_type, uint32_t component_subtype, uint32_t bus)
{
	if (component_type == GEQ_AU_TYPE_MIXER) return bus == 0 ? GEQ_ROLE_MIXER : GEQ_ROLE_SKIP;

	if (component_type == GEQ_AU_TYPE_OUTPUT) {
		/* On IO units element 1 is the INPUT element: rendering it pulls
		 * microphone audio. Never touch it. */
		const int is_io = component_subtype == GEQ_AU_SUBTYPE_REMOTEIO ||
		                  component_subtype == GEQ_AU_SUBTYPE_VPIO ||
		                  component_subtype == GEQ_AU_SUBTYPE_HAL;
		if (is_io && bus != 0) return GEQ_ROLE_SKIP;
		return bus == 0 ? GEQ_ROLE_OUTPUT : GEQ_ROLE_SKIP;
	}

	/* Converters, effects, generators: per-client stages, not the mix. */
	return GEQ_ROLE_SKIP;
}

geq_sample_kind geq_sample_kind_for_format(uint32_t format_id, uint32_t format_flags,
                                           uint32_t bits_per_channel)
{
	if (format_id != GEQ_FORMAT_LPCM) return GEQ_KIND_UNSUPPORTED;
	if (format_flags & GEQ_FMT_FLAG_BIG_ENDIAN) return GEQ_KIND_UNSUPPORTED;

	if (format_flags & GEQ_FMT_FLAG_FLOAT)
		return bits_per_channel == 32 ? GEQ_KIND_F32 : GEQ_KIND_UNSUPPORTED;

	if (!(format_flags & GEQ_FMT_FLAG_SIGNED_INT)) return GEQ_KIND_UNSUPPORTED;
	if (bits_per_channel == 16) return GEQ_KIND_S16;
	if (bits_per_channel == 32) return GEQ_KIND_S32;
	return GEQ_KIND_UNSUPPORTED;
}

int geq_should_process(geq_role role, geq_target target, int output_stage_active)
{
	if (role == GEQ_ROLE_SKIP) return 0;

	switch (target) {
	case GEQ_TARGET_MIXER:
		return role == GEQ_ROLE_MIXER;
	case GEQ_TARGET_OUTPUT:
		return role == GEQ_ROLE_OUTPUT;
	case GEQ_TARGET_ALL:
		return 1;
	case GEQ_TARGET_AUTO:
	default:
		return output_stage_active ? role == GEQ_ROLE_OUTPUT : role == GEQ_ROLE_MIXER;
	}
}

const geq_render_frame *geq_frame_processing_ancestor(const geq_render_frame *parent)
{
	for (int depth = 0; parent && depth < GEQ_MAX_RENDER_NESTING; depth++) {
		if (parent->processes) return parent;
		parent = parent->parent;
	}
	return NULL;
}

int geq_should_process_in_frame(geq_role role, geq_target target, int output_stage_active,
                                const geq_render_frame *parent)
{
	if (!geq_should_process(role, target, output_stage_active)) return 0;
	if (target != GEQ_TARGET_AUTO) return 1;
	return geq_frame_processing_ancestor(parent) == NULL;
}

int geq_process_enabled(const char *process_name, const geq_config *c)
{
	if (!process_name || !c) return 0;
	if (strcmp(process_name, "audiomxd") == 0) return c->process_audiomxd;
	if (strcmp(process_name, "mediaserverd") == 0) return c->process_mediaserverd;
	return 0;
}

void geq_config_for_process(const char *process_name, geq_config *c)
{
	if (!c) return;
	c->enabled = c->enabled && geq_process_enabled(process_name, c);
}
