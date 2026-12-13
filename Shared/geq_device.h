/* Device identity: maps an audio output port to a stable profile ID. Pure C,
 * no allocation, so it is host-testable and safe to share across processes. */
#ifndef GEQ_DEVICE_H
#define GEQ_DEVICE_H

#define GEQ_DEVICE_ID_MAX 128

typedef enum {
	GEQ_DEVICE_SPEAKER = 0,
	GEQ_DEVICE_BLUETOOTH = 1,
	GEQ_DEVICE_WIRED = 2,
	GEQ_DEVICE_USB = 3,
	GEQ_DEVICE_OTHER = 4,
} geq_device_kind;

/* Maps an AVAudioSession output port to a stable profile ID. `port_type` is the
 * AVAudioSessionPort string value (e.g. "Speaker", "Headphones",
 * "BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP", "USBAudio", "Receiver",
 * "AirPlay", "CarAudio", "HDMIOutput", "LineOut"), matched exactly. NULL
 * strings are treated as "". For Bluetooth ports one trailing "-tacl" or
 * "-tsco" (case-insensitive) is stripped from `uid` first, so a headset's
 * A2DP ("...-tacl"), HFP ("...-tsco") and LE (plain) UIDs give the same ID;
 * if that leaves nothing, the name/unknown fallback applies as for an empty
 * uid. Writes a NUL-terminated ID (truncated to
 * GEQ_DEVICE_ID_MAX - 1 bytes, never empty) and the kind. Returns 0 only when
 * port_type is NULL/empty (outputs are then left untouched). */
int geq_device_identify(const char *port_type, const char *uid, const char *name,
                        char id_out[GEQ_DEVICE_ID_MAX], geq_device_kind *kind_out);

/* 1 for ports that carry call audio only (BluetoothHFP, Receiver): the route
 * watcher ignores them, so a call never switches the playback EQ. */
int geq_device_is_call_route(const char *port_type);

#endif
