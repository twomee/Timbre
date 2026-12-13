#include "geq_device.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

#define COUNT(a) (sizeof(a) / sizeof((a)[0]))

static const char *or_empty(const char *s)
{
	return s ? s : "";
}

static int is_one_of(const char *s, const char *const *list, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		if (strcmp(s, list[i]) == 0) return 1;
	}
	return 0;
}

/* A headset reports one Bluetooth address with a transport suffix that differs
 * per profile ("AA:BB:CC:DD:EE:FF-tacl" on A2DP, "...-tsco" on HFP, plain on
 * LE). Returns the length of `uid` without one trailing such suffix
 * (case-insensitive). The suffix is only stripped at the very end. */
static size_t bt_uid_base_len(const char *uid)
{
	static const char *const suffixes[] = {"-tacl", "-tsco"};
	size_t len = strlen(uid);
	for (size_t i = 0; i < COUNT(suffixes); i++) {
		size_t n = strlen(suffixes[i]);
		if (len >= n && strncasecmp(uid + len - n, suffixes[i], n) == 0) return len - n;
	}
	return len;
}

static const char *const k_wired[] = {"Headphones", "LineOut"};
static const char *const k_bluetooth[] = {"BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP"};
static const char *const k_call[] = {"BluetoothHFP", "Receiver"};

int geq_device_identify(const char *port_type, const char *uid, const char *name,
                        char id_out[GEQ_DEVICE_ID_MAX], geq_device_kind *kind_out)
{
	const char *port = or_empty(port_type);
	if (port[0] == '\0' || !id_out) return 0;
	uid = or_empty(uid);
	name = or_empty(name);

	geq_device_kind kind = GEQ_DEVICE_OTHER;
	if (strcmp(port, "Speaker") == 0) {
		kind = GEQ_DEVICE_SPEAKER;
		snprintf(id_out, GEQ_DEVICE_ID_MAX, "speaker");
	} else if (is_one_of(port, k_wired, COUNT(k_wired))) {
		kind = GEQ_DEVICE_WIRED;
		snprintf(id_out, GEQ_DEVICE_ID_MAX, "wired");
	} else if (is_one_of(port, k_bluetooth, COUNT(k_bluetooth))) {
		kind = GEQ_DEVICE_BLUETOOTH;
		const size_t uid_len = bt_uid_base_len(uid);
		if (uid_len > 0)
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "bt.%.*s", (int)uid_len, uid);
		else if (name[0])
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "bt.name.%s", name);
		else
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "bt.unknown");
	} else if (strcmp(port, "USBAudio") == 0) {
		kind = GEQ_DEVICE_USB;
		if (uid[0])
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "usb.%s", uid);
		else if (name[0])
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "usb.name.%s", name);
		else
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "usb.unknown");
	} else {
		const char *tail = uid[0] ? uid : name;
		if (tail[0])
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "other.%s.%s", port, tail);
		else
			snprintf(id_out, GEQ_DEVICE_ID_MAX, "other.%s", port);
	}
	if (kind_out) *kind_out = kind;
	return 1;
}

int geq_device_is_call_route(const char *port_type)
{
	return port_type && is_one_of(port_type, k_call, COUNT(k_call));
}
