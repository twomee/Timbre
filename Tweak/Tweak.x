/*
 * GlobalEQ - system-wide equalizer for rootless jailbreaks (iOS 15-17).
 *
 * Injected into (see GlobalEQ.plist):
 *   audiomxd      iOS 17 audio server (owns playback mixing on most builds)
 *   mediaserverd  pre-iOS 17 audio server; on iOS 17 some paths still live here
 *   SpringBoard   republishes saved settings at boot (the daemons are
 *                 sandboxed and cannot read the preferences file themselves)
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

#import "../Shared/geq_policy.h"
#import "../Shared/geq_settings.h"
#import "../Shared/geq_stream.h"
#import "../Shared/GEQPrefsBridge.h"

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
static _Atomic uint64_t gSettingsWord;
static _Atomic uint64_t gLastOutputStageNs;
static _Atomic int gProcessEnabled; /* this daemon is selected in settings */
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

static inline uint64_t now_ns(void)
{
	return (uint64_t)((double)mach_absolute_time() * gTicksToNs);
}

#pragma mark - Settings (non-realtime)

static void apply_settings_word(uint64_t word)
{
	geq_settings s;
	if (!geq_settings_unpack(word, &s)) {
		/* Nothing published yet: stay transparent until the UI or
		 * SpringBoard publishes. Passing audio through untouched is the
		 * only safe default for a system daemon. */
		atomic_store(&gProcessEnabled, 0);
		return;
	}

	atomic_store(&gVerbose, s.verbose);
	atomic_store(&gProcessEnabled, geq_process_enabled(gProcessName, &s));
	atomic_store(&gSettingsWord, word);

	if (s.verbose)
		os_log(gLog, "[%{public}s] settings 0x%016llx enabled=%d target=%d active=%d",
		       gProcessName, word, s.eq.enabled, s.target,
		       atomic_load(&gProcessEnabled));
}

static void pull_settings_from_notifyd(int token)
{
	uint64_t word = 0;
	const uint32_t status = notify_get_state(token, &word);
	if (status != NOTIFY_STATUS_OK) {
		os_log_error(gLog, "[%{public}s] notify_get_state failed: %u", gProcessName,
			     status);
		return;
	}
	apply_settings_word(word);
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
		 *   oslog --process audiomxd | grep GlobalEQ   (or Console.app) */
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

%group AudioDaemon

%hookf(OSStatus, AudioUnitRender, AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames,
       AudioBufferList *ioData)
{
	if (!inUnit || !atomic_load_explicit(&gProcessEnabled, memory_order_relaxed))
		return %orig;

	/* Decide BEFORE %orig: renders nested inside this one run during %orig
	 * and need to know whether this render will equalize their output. */
	const uint64_t t = now_ns();
	geq_stream *s = geq_registry_acquire(&gRegistry, (uintptr_t)inUnit, inOutputBusNumber, t);
	if (s && atomic_load_explicit(&s->needs_describe, memory_order_acquire))
		describe_stream(s, inUnit, inOutputBusNumber);
	const geq_role role = s ? s->role : GEQ_ROLE_SKIP;

	const uint64_t word = atomic_load_explicit(&gSettingsWord, memory_order_relaxed);
	geq_settings settings;
	geq_settings_unpack(word, &settings);

	/* An output-stage render is itself evidence that the output stage is live. */
	const uint64_t last_out = atomic_load_explicit(&gLastOutputStageNs, memory_order_relaxed);
	const int output_stage_active = role == GEQ_ROLE_OUTPUT ||
					(last_out != 0 && t - last_out < GEQ_OUTPUT_STAGE_WINDOW_NS);

	const geq_render_frame *parent =
		gFrameKeyReady ? (const geq_render_frame *)pthread_getspecific(gFrameKey) : NULL;
	const geq_render_frame frame = {
		parent, (uintptr_t)inUnit,
		geq_should_process_in_frame(role, settings.target, output_stage_active, parent)};
	if (parent && role != GEQ_ROLE_SKIP)
		report_nesting(s, inUnit, inOutputBusNumber, parent, frame.processes);

	if (gFrameKeyReady) pthread_setspecific(gFrameKey, &frame);
	const OSStatus status = %orig;
	if (gFrameKeyReady) pthread_setspecific(gFrameKey, parent);

	if (status != noErr || !ioData || ioData->mNumberBuffers == 0 || inNumberFrames == 0)
		return status;
	if (ioActionFlags && (*ioActionFlags & kAudioUnitRenderAction_OutputIsSilence))
		return status;

	if (role == GEQ_ROLE_OUTPUT)
		atomic_store_explicit(&gLastOutputStageNs, t, memory_order_relaxed);
	if (!frame.processes) return status;

	geq_stream_render(s, word, (geq_audio_buffer *)ioData->mBuffers, ioData->mNumberBuffers,
			  inNumberFrames);
	return status;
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

static void daemon_init(void)
{
	geq_registry_init(&gRegistry);

	int token = NOTIFY_TOKEN_INVALID;
	if (notify_register_check(GEQ_NOTIFY_STATE, &token) != NOTIFY_STATUS_OK) {
		os_log_error(gLog, "[%{public}s] notify_register_check failed; staying inactive",
			     gProcessName);
		return;
	}

	/* Prefer notifyd; fall back to the prefs file if notifyd has nothing yet
	 * (e.g. the daemon restarted before SpringBoard published). */
	pull_settings_from_notifyd(token);
	if (atomic_load(&gSettingsWord) == 0) {
		/* Usually sandbox-denied in the daemons; then we get defaults
		 * (flat), which is transparent anyway. */
		geq_settings fallback = [GEQPrefsBridge readSettings];
		apply_settings_word(geq_settings_pack(&fallback));
	}

	int changed_token = NOTIFY_TOKEN_INVALID;
	const uint32_t status = notify_register_dispatch(
		GEQ_NOTIFY_CHANGED, &changed_token,
		dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(int unused) {
			(void)unused;
			pull_settings_from_notifyd(token);
		});
	if (status != NOTIFY_STATUS_OK)
		os_log_error(gLog, "[%{public}s] notify_register_dispatch failed: %u",
			     gProcessName, status);

	/* Without the key nesting is invisible and every candidate is processed,
	 * exactly as before nesting detection existed. */
	if (pthread_key_create(&gFrameKey, NULL) == 0)
		gFrameKeyReady = 1;
	else
		os_log_error(gLog, "[%{public}s] pthread_key_create failed; nesting detection off",
			     gProcessName);

	%init(AudioDaemon);
	os_log(gLog, "[%{public}s] GlobalEQ loaded", gProcessName);
}

%ctor
{
	@autoreleasepool {
		mach_timebase_info_data_t info;
		if (mach_timebase_info(&info) == KERN_SUCCESS && info.denom)
			gTicksToNs = (double)info.numer / (double)info.denom;

		gLog = os_log_create("com.globaleq", "tweak");

		NSString *name = [[NSProcessInfo processInfo] processName] ?: @"";
		gProcessName = strdup(name.UTF8String ?: "");
		gIsAudioDaemon =
			[name isEqualToString:@"audiomxd"] || [name isEqualToString:@"mediaserverd"];

		if (gIsAudioDaemon) {
			daemon_init();
		} else if ([name isEqualToString:@"SpringBoard"]) {
			/* notifyd state does not survive a reboot. */
			if (![GEQPrefsBridge publishFromPreferences])
				os_log_error(gLog, "[SpringBoard] failed to publish settings");
		}
	}
}
