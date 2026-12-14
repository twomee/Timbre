/*
 * Timbre - system-wide equalizer for rootless jailbreaks (iOS 15-17).
 *
 * Injected into (see Timbre.plist):
 *   audiomxd      iOS 17 audio server (owns playback mixing on most builds)
 *   mediaserverd  pre-iOS 17 audio server; on iOS 17 some paths still live here
 *   SpringBoard   republishes saved settings at boot and on route changes (the
 *                 daemons are sandboxed and cannot read the prefs file)
 *
 * The hook sits on AudioUnitRender. After the original call returns, ioData
 * holds the rendered PCM for that unit; we filter it in place before the
 * caller (the next stage of the server's graph) consumes it.
 *
 * Renders nest: a mixer pulls its inputs, possibly by calling AudioUnitRender
 * on another mixer. Each hooked call pushes a frame (on its own C stack,
 * linked through a pthread key) before %orig, so a nested render can see that
 * an enclosing render will equalize the mix it feeds, and Auto skips it.
 *
 * Realtime rules for everything reached from the AudioUnitRender hook:
 * no Objective-C, no malloc, no blocking locks, no file IO, no logging except
 * the one-time "new unit" diagnostics, which only fire when verbose is on.
 */

#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <notify.h>
#import <os/log.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stddef.h>
#import <sys/resource.h>

#import "../Shared/geq_config_slot.h"
#import "../Shared/geq_cpu.h"
#import "../Shared/geq_policy.h"
#import "../Shared/geq_publish.h"
#import "../Shared/geq_status.h"
#import "../Shared/geq_stream.h"
#import "../Shared/geq_wire.h"
#import "../Shared/TMBPublisher.h"
#import "TMBRouteWatcher.h"

/* The render path casts AudioBufferList buffers to our mirror type. */
_Static_assert(sizeof(geq_audio_buffer) == sizeof(AudioBuffer), "AudioBuffer layout");
_Static_assert(offsetof(geq_audio_buffer, channels) == offsetof(AudioBuffer, mNumberChannels),
	       "AudioBuffer layout");
_Static_assert(offsetof(geq_audio_buffer, byte_size) == offsetof(AudioBuffer, mDataByteSize),
	       "AudioBuffer layout");
_Static_assert(offsetof(geq_audio_buffer, data) == offsetof(AudioBuffer, mData),
	       "AudioBuffer layout");
_Static_assert(kAudioFormatFlagIsFloat == GEQ_FMT_FLAG_FLOAT, "flag mirror");
_Static_assert(kAudioFormatFlagIsBigEndian == GEQ_FMT_FLAG_BIG_ENDIAN, "flag mirror");
_Static_assert(kAudioFormatFlagIsSignedInteger == GEQ_FMT_FLAG_SIGNED_INT, "flag mirror");
_Static_assert(kAudioUnitRenderAction_OutputIsSilence == GEQ_RENDER_FLAG_OUTPUT_IS_SILENCE,
	       "flag mirror");

/* An OUTPUT-role stream rendering within this window makes AUTO skip mixers. */
#define GEQ_OUTPUT_STAGE_WINDOW_NS (1500ULL * 1000ULL * 1000ULL)

static geq_registry gRegistry;
/* The published config: written by gSettingsQueue, read by render threads. */
static geq_config_slot gConfig;
static _Atomic int gTarget; /* geq_target of gConfig, for the per-render policy */
static _Atomic uint64_t gLastOutputStageNs;
/* A config is in gConfig: the hook processes at all. The per-daemon selection
 * is NOT this flag: it is folded into gConfig's `enabled` (see pull_settings),
 * so deselecting fades out instead of cutting off mid-block. */
static _Atomic int gHasConfig;
static _Atomic int gVerbose;
static int gIsAudioDaemon;
static const char *gProcessName = "";
static os_log_t gLog;
static double gTicksToNs = 1.0;
/* Innermost geq_render_frame of the current thread. A pthread key rather than
 * _Thread_local: a dylib's TLV is allocated lazily (malloc) on first access in
 * each thread, which must not happen on the render thread. */
static pthread_key_t gFrameKey;
static int gFrameKeyReady;

/* notifyd tokens of the v2 wire names: [0] header, [1 + i] filter slot i.
 * Registered once in daemon_init, read only on gSettingsQueue. */
#define GEQ_WIRE_TOKEN_COUNT (GEQ_MAX_FILTERS + 1)
static int gWireTokens[GEQ_WIRE_TOKEN_COUNT];
static dispatch_queue_t gSettingsQueue;
static int gReadFailureLogged; /* gSettingsQueue only: one log per failure streak */

/* Status reply ("Check my setup"). Counters are written by render threads
 * (relaxed: diagnostics, nothing orders against them). The rest is touched
 * only on gSettingsQueue. */
static _Atomic uint64_t gLastProcessedNs; /* last render that actually equalized; 0 = never */
static _Atomic int gNestingSeen;          /* a render ran inside a processing render */
static uint16_t gAppliedGeneration;       /* wire generation of the config in gConfig */
static int gSelected;                     /* this daemon is selected in the applied config */
/* Set once in daemon_init before the status handler is registered. */
static int gTokensOk;  /* the wire names are registered */
static int gListening; /* the CHANGED handler is registered */
static char gStatusName[96];              /* GEQ_NOTIFY_STATUS_PREFIX + process name */
static int gStatusToken = NOTIFY_TOKEN_INVALID;

/* CPU meter: wall time spent in Timbre's own code (the AudioUnitRender hook
 * outside %orig, plus pull_settings), in mach ticks, and how many renders were
 * timed. Written with relaxed adds; read on gSettingsQueue for the status
 * reply. Diagnostics only: nothing orders against them. */
static struct {
	/* Own cache line(s): every render thread adds here, so keep it off the
	 * line of the other hot globals. */
	_Alignas(128) _Atomic uint64_t ticks;
	_Atomic uint64_t renders;
} gTimbreMeter;
static char gCpuName[96]; /* GEQ_NOTIFY_CPU_PREFIX + process name */
static int gCpuToken = NOTIFY_TOKEN_INVALID;

static inline uint64_t ns_from_ticks(uint64_t ticks)
{
	return (uint64_t)((double)ticks * gTicksToNs);
}

static inline uint64_t now_ns(void)
{
	return ns_from_ticks(mach_absolute_time());
}

#pragma mark - Settings (non-realtime)

static int wire_get(void *ctx, int slot, uint64_t *word)
{
	const int *tokens = (const int *)ctx;
	if (slot < GEQ_WIRE_SLOT_HDR || slot >= GEQ_MAX_FILTERS) return 0;
	return notify_get_state(tokens[slot + 1], word) == NOTIFY_STATUS_OK;
}

/* The daemons only read; publishing is the Settings pane's and SpringBoard's job. */
static int wire_set_refused(void *ctx, int slot, uint64_t word)
{
	(void)ctx;
	(void)slot;
	(void)word;
	return 0;
}

/* Runs on gSettingsQueue (serial), so gConfig has a single writer. */
static void apply_settings(void)
{
	const geq_wire_io io = {gWireTokens, wire_get, wire_set_refused};
	geq_config cfg;
	uint16_t generation = 0;

	const geq_wire_status status = geq_wire_read(&io, &cfg, &generation);
	switch (status) {
	case GEQ_WIRE_OK:
		gReadFailureLogged = 0;
		/* Same generation as the config already applied: every publish bumps
		 * the generation, so nothing changed (a repeated notification, e.g.
		 * a publish that re-posted the same state). Skip the gain cap and
		 * the store. gHasConfig is cleared on an empty read, so a republish
		 * after the state was lost is never mistaken for "unchanged". */
		if (atomic_load(&gHasConfig) && generation == gAppliedGeneration) break;
		/* The channel is open to any process that can post to notifyd, so
		 * bound what a forged message can do (settings queue, not realtime). */
		if (geq_config_limit_gain(&cfg, GEQ_MAX_PEAK_GAIN_DB))
			os_log(gLog,
			       "[%{public}s] settings generation %u exceeded +%.0f dB total gain: "
			       "limited (preamp %.1f dB, boosts %{public}s, EQ %{public}s)",
			       gProcessName, (unsigned)generation, GEQ_MAX_PEAK_GAIN_DB,
			       cfg.eq.preamp_db, cfg.eq.preamp_db <= -25.5 ? "may be scaled" : "kept",
			       cfg.enabled ? "kept on" : "DISABLED");
		/* A deselected daemon applies the config with enabled = 0, so its
		 * streams fade to bit-exact bypass like a master-off. */
		gSelected = geq_process_enabled(gProcessName, &cfg);
		geq_config_for_process(gProcessName, &cfg);
		/* Config first: by the time a render sees gHasConfig, the slot
		 * already holds what it should fade to. */
		geq_config_slot_store(&gConfig, &cfg);
		gAppliedGeneration = generation;
		atomic_store(&gTarget, (int)cfg.target);
		atomic_store(&gVerbose, cfg.verbose);
		atomic_store(&gHasConfig, 1);
		if (cfg.verbose)
			os_log(gLog,
			       "[%{public}s] settings generation %u count %d enabled %d selected %d "
			       "target %d",
			       gProcessName, (unsigned)generation, cfg.eq.count, cfg.enabled, gSelected,
			       (int)cfg.target);
		break;

	case GEQ_WIRE_EMPTY:
		/* Nothing published yet: stay transparent until the UI or
		 * SpringBoard publishes. Passing audio through untouched is the
		 * only safe default for a system daemon. */
		gReadFailureLogged = 0;
		atomic_store(&gHasConfig, 0);
		break;

	case GEQ_WIRE_TORN:
	case GEQ_WIRE_IO_ERROR:
	default:
		/* Keep the current config; the next notification retries. */
		if (!gReadFailureLogged) {
			gReadFailureLogged = 1;
			os_log_error(gLog, "[%{public}s] settings read failed (%{public}s); keeping current",
				     gProcessName,
				     status == GEQ_WIRE_TORN ? "torn by a concurrent publish"
							     : "notifyd error");
		}
		break;
	}
}

/* The settings-queue entry point: apply_settings, timed for the CPU meter. */
static void pull_settings(void)
{
	const uint64_t start = mach_absolute_time();
	apply_settings();
	atomic_fetch_add_explicit(&gTimbreMeter.ticks, mach_absolute_time() - start,
				  memory_order_relaxed);
}

#pragma mark - Status reply (non-realtime)

/* CPU time (user + system) of this whole process so far, in ns; 0 on failure. */
static uint64_t process_cpu_ns(void)
{
	struct rusage ru;
	if (getrusage(RUSAGE_SELF, &ru) != 0) return 0;
	const uint64_t user =
		(uint64_t)ru.ru_utime.tv_sec * 1000000000ULL + (uint64_t)ru.ru_utime.tv_usec * 1000ULL;
	const uint64_t sys =
		(uint64_t)ru.ru_stime.tv_sec * 1000000000ULL + (uint64_t)ru.ru_stime.tv_usec * 1000ULL;
	return user + sys;
}

/* Publishes the CPU word BEFORE the status post, so a reader that wakes on the
 * status post finds a fresh word. Failure only loses the CPU line. */
static void answer_cpu_request(void)
{
	const geq_cpu_report report = {
		geq_cpu_ms_from_ns(process_cpu_ns()),
		geq_cpu_ms_from_ns(ns_from_ticks(atomic_load_explicit(&gTimbreMeter.ticks,
								      memory_order_relaxed)))};
	/* Public numbers only: no identifiers. One line per user-initiated check. */
	os_log(gLog, "[%{public}s] cpu: process %u ms, timbre %u ms, renders %llu", gProcessName,
	       (unsigned)report.process_cpu_ms, (unsigned)report.timbre_cpu_ms,
	       (unsigned long long)atomic_load_explicit(&gTimbreMeter.renders, memory_order_relaxed));

	if (gCpuToken == NOTIFY_TOKEN_INVALID) return;
	uint32_t rc = notify_set_state(gCpuToken, geq_cpu_pack(&report));
	if (rc == NOTIFY_STATUS_OK) rc = notify_post(gCpuName);
	if (rc != NOTIFY_STATUS_OK)
		os_log_error(gLog, "[%{public}s] cpu reply failed: %u", gProcessName, rc);
}

/* Runs on gSettingsQueue. Answers a "Check my setup" request: a snapshot in
 * one 64-bit state on this process's reply name, then a post. */
static void answer_status_request(void)
{
	if (gStatusToken == NOTIFY_TOKEN_INVALID) return;

	answer_cpu_request();

	geq_status st = {0};
	st.loaded = 1;
	st.active = atomic_load(&gHasConfig) && gSelected;
	geq_registry_role_counts(&gRegistry, &st.mixer_streams, &st.output_streams);
	st.nesting_seen = atomic_load_explicit(&gNestingSeen, memory_order_relaxed);
	st.last_render = geq_age_bucket(
		now_ns(), atomic_load_explicit(&gLastProcessedNs, memory_order_relaxed));
	st.generation = gAppliedGeneration;
	st.tokens_ok = gTokensOk;
	st.listening = gListening;
	const uint64_t word = geq_status_pack(&st);

	uint32_t rc = notify_set_state(gStatusToken, word);
	if (rc != NOTIFY_STATUS_OK) {
		os_log_error(gLog, "[%{public}s] status notify_set_state failed: %u", gProcessName, rc);
		return;
	}
	rc = notify_post(gStatusName);
	if (rc != NOTIFY_STATUS_OK) {
		os_log_error(gLog, "[%{public}s] status notify_post failed: %u", gProcessName, rc);
		return;
	}
	if (atomic_load_explicit(&gVerbose, memory_order_relaxed))
		os_log(gLog,
		       "[%{public}s] status reply 0x%llx: active %d mixers %d outputs %d nesting %d "
		       "age %d generation %u tokens %d listening %d",
		       gProcessName, (unsigned long long)word, st.active, st.mixer_streams,
		       st.output_streams, st.nesting_seen, (int)st.last_render,
		       (unsigned)st.generation, st.tokens_ok, st.listening);
}

/* Registers the reply name once and the request listener on `queue`. */
static void register_status_reply(dispatch_queue_t queue)
{
	const int n = snprintf(gStatusName, sizeof(gStatusName), "%s%s", GEQ_NOTIFY_STATUS_PREFIX,
			       gProcessName);
	if (n < 0 || (size_t)n >= sizeof(gStatusName)) {
		os_log_error(gLog, "[%{public}s] status name too long; status reply off",
			     gProcessName);
		return;
	}
	/* The CPU word is optional: if its name does not register, log once and
	 * keep answering the status request without it. */
	const int cn = snprintf(gCpuName, sizeof(gCpuName), "%s%s", GEQ_NOTIFY_CPU_PREFIX,
				gProcessName);
	if (cn < 0 || (size_t)cn >= sizeof(gCpuName) ||
	    notify_register_check(gCpuName, &gCpuToken) != NOTIFY_STATUS_OK) {
		gCpuToken = NOTIFY_TOKEN_INVALID;
		os_log_error(gLog, "[%{public}s] cpu meter unavailable (name register failed)",
			     gProcessName);
	}

	uint32_t rc = notify_register_check(gStatusName, &gStatusToken);
	if (rc != NOTIFY_STATUS_OK) {
		gStatusToken = NOTIFY_TOKEN_INVALID;
		os_log_error(gLog, "[%{public}s] notify_register_check(%{public}s) failed: %u",
			     gProcessName, gStatusName, rc);
		return;
	}
	int request_token = NOTIFY_TOKEN_INVALID;
	rc = notify_register_dispatch(GEQ_NOTIFY_STATUS_REQUEST, &request_token, queue,
				      ^(int unused) {
					      (void)unused;
					      answer_status_request();
				      });
	if (rc != NOTIFY_STATUS_OK) {
		os_log_error(gLog, "[%{public}s] status request register failed: %u",
			     gProcessName, rc);
		notify_cancel(gStatusToken);
		gStatusToken = NOTIFY_TOKEN_INVALID;
	}
}

#pragma mark - Unit description (render thread, rare)

/* FourCCs are stored as host-endian integers; print them big-endian. */
static void fourcc_str(uint32_t v, char out[5])
{
	for (int i = 0; i < 4; i++) {
		const char c = (char)((v >> (24 - 8 * i)) & 0xFF);
		out[i] = (c >= 32 && c < 127) ? c : '?';
	}
	out[4] = '\0';
}

static void describe_stream(geq_stream *s, AudioUnit unit, UInt32 bus)
{
	geq_role role = GEQ_ROLE_SKIP;
	geq_sample_kind kind = GEQ_KIND_UNSUPPORTED;
	double rate = 0.0;

	AudioComponentDescription desc = {0};
	AudioComponent component = AudioComponentInstanceGetComponent(unit);
	if (component && AudioComponentGetDescription(component, &desc) == noErr)
		role = geq_classify_unit(desc.componentType, desc.componentSubType, bus);

	AudioStreamBasicDescription asbd = {0};
	if (role != GEQ_ROLE_SKIP) {
		UInt32 size = sizeof(asbd);
		if (AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
					 kAudioUnitScope_Output, bus, &asbd, &size) == noErr) {
			kind = geq_sample_kind_for_format(asbd.mFormatID, asbd.mFormatFlags,
							  asbd.mBitsPerChannel);
			rate = asbd.mSampleRate;
		}
		if (kind == GEQ_KIND_UNSUPPORTED) role = GEQ_ROLE_SKIP;
	}

	geq_stream_describe(s, role, kind, rate);

	if (atomic_load_explicit(&gVerbose, memory_order_relaxed)) {
		/* Diagnostic, fires once per unit/format change. View with:
		 *   oslog --process audiomxd | grep Timbre   (or Console.app) */
		char type[5], subtype[5];
		fourcc_str(desc.componentType, type);
		fourcc_str(desc.componentSubType, subtype);
		os_log(gLog,
		       "[%{public}s] unit %p bus %u type %{public}s/%{public}s role %d kind %d "
		       "rate %.0f ch %u flags 0x%x bits %u",
		       gProcessName, unit, (unsigned)bus, type, subtype, role, kind, rate,
		       (unsigned)asbd.mChannelsPerFrame, (unsigned)asbd.mFormatFlags,
		       (unsigned)asbd.mBitsPerChannel);
	}
}

/* Verbose only, once per stream (reset on re-describe): the evidence for
 * whether mixers are chained on this firmware. */
static void report_nesting(geq_stream *s, AudioUnit unit, UInt32 bus,
			   const geq_render_frame *parent, int processes)
{
	if (s->nesting_reported || !atomic_load_explicit(&gVerbose, memory_order_relaxed))
		return;
	s->nesting_reported = 1;
	const geq_render_frame *owner = geq_frame_processing_ancestor(parent);
	os_log(gLog,
	       "[%{public}s] unit %p bus %u renders inside unit %p; equalizing ancestor %p "
	       "-> %{public}s",
	       gProcessName, unit, (unsigned)bus, (void *)parent->unit,
	       (void *)(owner ? owner->unit : 0), processes ? "equalized here" : "skipped");
}

#pragma mark - Hooks

/* Everything the hook does after %orig returns (timed as Timbre's own CPU). */
static OSStatus finish_render(OSStatus status, AudioUnitRenderActionFlags *ioActionFlags,
			      AudioBufferList *ioData, UInt32 inNumberFrames, geq_stream *s,
			      geq_role role, const geq_render_frame *frame, uint64_t t)
{
	if (status != noErr || !ioData || ioData->mNumberBuffers == 0 || inNumberFrames == 0)
		return status;
	if (ioActionFlags && (*ioActionFlags & kAudioUnitRenderAction_OutputIsSilence))
		return status;

	if (role == GEQ_ROLE_OUTPUT)
		atomic_store_explicit(&gLastOutputStageNs, t, memory_order_relaxed);
	if (!frame->processes) return status;

	if (geq_stream_render(s, &gConfig, (geq_audio_buffer *)ioData->mBuffers,
			      ioData->mNumberBuffers, inNumberFrames))
		atomic_store_explicit(&gLastProcessedNs, t, memory_order_relaxed);
	return status;
}

%group AudioDaemon

%hookf(OSStatus, AudioUnitRender, AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames,
       AudioBufferList *ioData)
{
	if (!inUnit || !atomic_load_explicit(&gHasConfig, memory_order_relaxed))
		return %orig;

	/* Decide BEFORE %orig: renders nested inside this one run during %orig
	 * and need to know whether this render will equalize their output. */
	const uint64_t t0 = mach_absolute_time();
	const uint64_t t = ns_from_ticks(t0);
	geq_stream *s = geq_registry_acquire(&gRegistry, (uintptr_t)inUnit, inOutputBusNumber, t);
	if (s && atomic_load_explicit(&s->needs_describe, memory_order_acquire))
		describe_stream(s, inUnit, inOutputBusNumber);
	const geq_role role = s ? s->role : GEQ_ROLE_SKIP;

	const geq_target target = (geq_target)atomic_load_explicit(&gTarget, memory_order_relaxed);

	/* An output-stage render is itself evidence that the output stage is live. */
	const uint64_t last_out = atomic_load_explicit(&gLastOutputStageNs, memory_order_relaxed);
	const int output_stage_active = role == GEQ_ROLE_OUTPUT ||
					(last_out != 0 && t - last_out < GEQ_OUTPUT_STAGE_WINDOW_NS);

	const geq_render_frame *parent =
		gFrameKeyReady ? (const geq_render_frame *)pthread_getspecific(gFrameKey) : NULL;
	const geq_render_frame frame = {
		parent, (uintptr_t)inUnit,
		geq_should_process_in_frame(role, target, output_stage_active, parent)};
	if (parent && role != GEQ_ROLE_SKIP) {
		/* Load first: a store every render would bounce the cache line. */
		if (atomic_load_explicit(&gNestingSeen, memory_order_relaxed) != 1)
			atomic_store_explicit(&gNestingSeen, 1, memory_order_relaxed);
		report_nesting(s, inUnit, inOutputBusNumber, parent, frame.processes);
	}

	if (gFrameKeyReady) pthread_setspecific(gFrameKey, &frame);
	/* CPU meter: our time is entry..here and after-%orig..return. %orig
	 * (the audio server's own work, including nested renders) is excluded. */
	const uint64_t t_before = mach_absolute_time();
	const OSStatus status = %orig;
	const uint64_t t_after = mach_absolute_time();
	if (gFrameKeyReady) pthread_setspecific(gFrameKey, parent);

	const OSStatus result =
		finish_render(status, ioActionFlags, ioData, inNumberFrames, s, role, &frame, t);

	atomic_fetch_add_explicit(&gTimbreMeter.ticks,
				  (t_before - t0) + (mach_absolute_time() - t_after),
				  memory_order_relaxed);
	atomic_fetch_add_explicit(&gTimbreMeter.renders, 1, memory_order_relaxed);
	return result;
}

%hookf(OSStatus, AudioUnitInitialize, AudioUnit inUnit)
{
	const OSStatus status = %orig;
	if (inUnit) geq_registry_invalidate(&gRegistry, (uintptr_t)inUnit);
	return status;
}

%hookf(OSStatus, AudioUnitSetProperty, AudioUnit inUnit, AudioUnitPropertyID inID,
       AudioUnitScope inScope, AudioUnitElement inElement, const void *inData, UInt32 inDataSize)
{
	const OSStatus status = %orig;
	if (inUnit && (inID == kAudioUnitProperty_StreamFormat ||
		       inID == kAudioUnitProperty_SampleRate))
		geq_registry_invalidate(&gRegistry, (uintptr_t)inUnit);
	return status;
}

%hookf(OSStatus, AudioComponentInstanceDispose, AudioComponentInstance inInstance)
{
	if (inInstance) geq_registry_forget(&gRegistry, (uintptr_t)inInstance);
	return %orig;
}

%end

#pragma mark - Process setup

/* Registers every v2 wire name once. 0 (and nothing left registered) on failure. */
static int register_wire_tokens(void)
{
	for (int i = 0; i < GEQ_WIRE_TOKEN_COUNT; i++) {
		char name[32];
		if (i == 0)
			strlcpy(name, GEQ_NOTIFY_V2_HDR, sizeof(name));
		else
			geq_wire_filter_name(i - 1, name);

		gWireTokens[i] = NOTIFY_TOKEN_INVALID;
		const uint32_t status = notify_register_check(name, &gWireTokens[i]);
		if (status != NOTIFY_STATUS_OK) {
			os_log_error(gLog, "[%{public}s] notify_register_check(%{public}s) failed: %u",
				     gProcessName, name, status);
			for (int j = 0; j < i; j++)
				notify_cancel(gWireTokens[j]);
			return 0;
		}
	}
	return 1;
}

static void daemon_init(void)
{
	/* No geq_registry_init: gRegistry is static, so it is already zero (an
	 * empty registry), and a memset would dirty all ~600 KB at load. Pages
	 * become resident only as streams are claimed. */
	geq_config_slot_init(&gConfig);
	atomic_store(&gTarget, (int)GEQ_TARGET_AUTO);
	gSettingsQueue = dispatch_queue_create("com.timbreeq.settings", DISPATCH_QUEUE_SERIAL);

	/* gHasConfig stays 0 (transparent) unless settings are read. */
	gTokensOk = register_wire_tokens();
	if (gTokensOk) {
		/* Register the listener BEFORE the initial read: a change posted
		 * between the read and a later registration would otherwise be
		 * lost. Both run on the serial queue, so they are ordered. */
		int changed_token = NOTIFY_TOKEN_INVALID;
		const uint32_t status = notify_register_dispatch(
			GEQ_NOTIFY_V2_CHANGED, &changed_token, gSettingsQueue, ^(int unused) {
				(void)unused;
				pull_settings();
			});
		gListening = status == NOTIFY_STATUS_OK;
		if (!gListening)
			os_log_error(gLog, "[%{public}s] notify_register_dispatch failed: %u",
				     gProcessName, status);
	}

	/* Always answer "Check my setup", even when settings are unavailable:
	 * that is exactly when the user needs to see why (tokens_ok = 0,
	 * active = 0). The flags above are written before the handler can run. */
	register_status_reply(gSettingsQueue);

	if (!gTokensOk) {
		os_log_error(gLog, "[%{public}s] settings unavailable; staying inactive",
			     gProcessName);
		return;
	}

	/* No prefs-file fallback: the daemons are sandboxed and cannot read it.
	 * Until something is published they stay transparent. */
	dispatch_async(gSettingsQueue, ^{
		pull_settings();
	});

	/* Without the key nesting is invisible and every candidate is processed,
	 * exactly as before nesting detection existed. */
	if (pthread_key_create(&gFrameKey, NULL) == 0)
		gFrameKeyReady = 1;
	else
		os_log_error(gLog, "[%{public}s] pthread_key_create failed; nesting detection off",
			     gProcessName);

	%init(AudioDaemon);
	os_log(gLog, "[%{public}s] Timbre loaded", gProcessName);
}

%ctor
{
	@autoreleasepool {
		mach_timebase_info_data_t info;
		if (mach_timebase_info(&info) == KERN_SUCCESS && info.denom)
			gTicksToNs = (double)info.numer / (double)info.denom;

		gLog = os_log_create("com.timbreeq", "tweak");

		NSString *name = [[NSProcessInfo processInfo] processName] ?: @"";
		gProcessName = strdup(name.UTF8String ?: "");
		gIsAudioDaemon =
			[name isEqualToString:@"audiomxd"] || [name isEqualToString:@"mediaserverd"];

		if (gIsAudioDaemon) {
			daemon_init();
		} else if ([name isEqualToString:@"SpringBoard"]) {
			/* notifyd state does not survive a reboot. The watcher
			 * publishes once at start (off the main thread, unconditionally:
			 * an empty route publishes the speaker profile) and again on every
			 * route change. */
			[TMBRouteWatcher start];
		}
	}
}
