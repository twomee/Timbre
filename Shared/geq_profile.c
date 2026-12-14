#include "geq_profile.h"

#include "geq_publish.h"

geq_profile_status geq_profile_resolve(const geq_profile_input *in, geq_config *out)
{
	if (!out) return GEQ_PROFILE_OK; /* programmer error: nothing to fill */

	geq_config_default(out);
	out->enabled = 0;
	if (!in) return GEQ_PROFILE_OK;

	out->enabled = (in->enabled && in->profile_enabled) ? 1 : 0;
	out->target = in->target;
	out->process_audiomxd = in->process_audiomxd;
	out->process_mediaserverd = in->process_mediaserverd;
	out->verbose = in->verbose;

	geq_filter_set merged;
	geq_merge_status ms = geq_merge_layers(in->correction, in->sound, &merged);
	double correction_preamp = in->correction ? in->correction->preamp_db : 0.0;
	/* On OVER_BUDGET `merged` is the correction alone, i.e. what is sent. */
	merged.preamp_db = geq_compute_preamp_db(&merged, in->auto_preamp, in->manual_preamp_db,
	                                         correction_preamp);
	out->eq = merged;
	return ms == GEQ_MERGE_OVER_BUDGET ? GEQ_PROFILE_SOUND_DROPPED : GEQ_PROFILE_OK;
}
