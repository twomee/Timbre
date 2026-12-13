/* Tests for device identity (output port -> profile ID). */
#include <string.h>

#include "../Shared/geq_device.h"
#include "check.h"

static int identify(const char *port, const char *uid, const char *name, char *id,
                    geq_device_kind *kind)
{
	return geq_device_identify(port, uid, name, id, kind);
}

static void test_device_speaker_and_wired(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	CHECK(identify("Speaker", "", "", id, &k) == 1);
	CHECK(strcmp(id, "speaker") == 0 && k == GEQ_DEVICE_SPEAKER);
	CHECK(identify("Headphones", "u", "n", id, &k) == 1);
	CHECK(strcmp(id, "wired") == 0 && k == GEQ_DEVICE_WIRED);
	CHECK(identify("LineOut", NULL, NULL, id, &k) == 1);
	CHECK(strcmp(id, "wired") == 0 && k == GEQ_DEVICE_WIRED);
}

static void test_device_bluetooth_uses_uid(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	CHECK(identify("BluetoothA2DPOutput", "AA:BB", "Buds", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BB") == 0 && k == GEQ_DEVICE_BLUETOOTH);
	CHECK(identify("BluetoothLE", "AA:BB", "Buds", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BB") == 0 && k == GEQ_DEVICE_BLUETOOTH);
	CHECK(identify("BluetoothA2DPOutput", "", "Buds", id, &k) == 1);
	CHECK(strcmp(id, "bt.name.Buds") == 0 && k == GEQ_DEVICE_BLUETOOTH);
	CHECK(identify("BluetoothA2DPOutput", "", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.unknown") == 0 && k == GEQ_DEVICE_BLUETOOTH);
}

static void test_device_hfp_shares_bluetooth_id(void)
{
	char a[GEQ_DEVICE_ID_MAX], h[GEQ_DEVICE_ID_MAX], l[GEQ_DEVICE_ID_MAX];
	geq_device_kind ka, kh, kl;
	CHECK(identify("BluetoothA2DPOutput", "AA:BB:CC:DD:EE:FF-tacl", "Buds", a, &ka) == 1);
	CHECK(identify("BluetoothHFP", "AA:BB:CC:DD:EE:FF-tsco", "Buds", h, &kh) == 1);
	CHECK(identify("BluetoothLE", "AA:BB:CC:DD:EE:FF", "Buds", l, &kl) == 1);
	CHECK(strcmp(a, "bt.AA:BB:CC:DD:EE:FF") == 0);
	CHECK(strcmp(a, h) == 0 && strcmp(a, l) == 0);
	CHECK(ka == kh && kh == kl && kl == GEQ_DEVICE_BLUETOOTH);
}

static void test_device_bluetooth_suffix_edges(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	/* Case-insensitive. */
	CHECK(identify("BluetoothA2DPOutput", "AA:BB-TACL", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BB") == 0);
	CHECK(identify("BluetoothHFP", "AA:BB-TsCo", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BB") == 0);
	/* Only one suffix is stripped. */
	CHECK(identify("BluetoothHFP", "AA:BB-tacl-tsco", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BB-tacl") == 0);
	/* A uid that is only the suffix falls back like an empty uid. */
	CHECK(identify("BluetoothA2DPOutput", "-tacl", "Buds", id, &k) == 1);
	CHECK(strcmp(id, "bt.name.Buds") == 0);
	CHECK(identify("BluetoothHFP", "-tsco", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.unknown") == 0);
	/* "tacl" elsewhere, or without the dash, is untouched. */
	CHECK(identify("BluetoothA2DPOutput", "tacl-AA:BB", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.tacl-AA:BB") == 0);
	CHECK(identify("BluetoothA2DPOutput", "AA:BBtacl", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA:BBtacl") == 0);
	CHECK(identify("BluetoothA2DPOutput", "AA-tacl:BB", "", id, &k) == 1);
	CHECK(strcmp(id, "bt.AA-tacl:BB") == 0);
	/* Only Bluetooth ports are normalised. */
	CHECK(identify("USBAudio", "dac-tacl", "", id, &k) == 1);
	CHECK(strcmp(id, "usb.dac-tacl") == 0);
}

static void test_device_call_routes(void)
{
	CHECK(geq_device_is_call_route("BluetoothHFP") == 1);
	CHECK(geq_device_is_call_route("Receiver") == 1);
	CHECK(geq_device_is_call_route("BluetoothA2DPOutput") == 0);
	CHECK(geq_device_is_call_route("Speaker") == 0);
	CHECK(geq_device_is_call_route("bluetoothhfp") == 0); /* case-sensitive */
	CHECK(geq_device_is_call_route(NULL) == 0);
	CHECK(geq_device_is_call_route("") == 0);
}

static void test_device_usb_without_uid_or_name(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	CHECK(identify("USBAudio", "u1", "DAC", id, &k) == 1);
	CHECK(strcmp(id, "usb.u1") == 0 && k == GEQ_DEVICE_USB);
	CHECK(identify("USBAudio", "", "DAC", id, &k) == 1);
	CHECK(strcmp(id, "usb.name.DAC") == 0 && k == GEQ_DEVICE_USB);
	CHECK(identify("USBAudio", NULL, NULL, id, &k) == 1);
	CHECK(strcmp(id, "usb.unknown") == 0 && k == GEQ_DEVICE_USB);
}

static void test_device_other_ports(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	CHECK(identify("AirPlay", "x", "TV", id, &k) == 1);
	CHECK(strcmp(id, "other.AirPlay.x") == 0 && k == GEQ_DEVICE_OTHER);
	CHECK(identify("CarAudio", "", "Car", id, &k) == 1);
	CHECK(strcmp(id, "other.CarAudio.Car") == 0 && k == GEQ_DEVICE_OTHER);
	CHECK(identify("HDMIOutput", "", "", id, &k) == 1);
	CHECK(strcmp(id, "other.HDMIOutput") == 0 && k == GEQ_DEVICE_OTHER);
	CHECK(identify("Receiver", "r", "", id, &k) == 1);
	CHECK(strcmp(id, "other.Receiver.r") == 0 && k == GEQ_DEVICE_OTHER);
	CHECK(identify("Mystery", "", "", id, &k) == 1);
	CHECK(strcmp(id, "other.Mystery") == 0 && k == GEQ_DEVICE_OTHER);
	CHECK(identify("speaker", "", "", id, &k) == 1); /* exact match only */
	CHECK(strcmp(id, "other.speaker") == 0 && k == GEQ_DEVICE_OTHER);
}

static void test_device_truncates_long_ids(void)
{
	char uid[301], id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k;
	memset(uid, 'a', 300);
	uid[300] = '\0';
	memset(id, 0xAA, sizeof id);
	CHECK(identify("BluetoothA2DPOutput", uid, "", id, &k) == 1);
	CHECK(strlen(id) == GEQ_DEVICE_ID_MAX - 1);
	CHECK(id[GEQ_DEVICE_ID_MAX - 1] == '\0');
	CHECK(strncmp(id, "bt.aaa", 6) == 0);
	CHECK(identify("AirPlay", uid, "", id, &k) == 1);
	CHECK(strlen(id) == GEQ_DEVICE_ID_MAX - 1);
}

static void test_device_null_inputs(void)
{
	char id[GEQ_DEVICE_ID_MAX];
	geq_device_kind k = GEQ_DEVICE_USB;
	strcpy(id, "keep");
	CHECK(identify(NULL, "u", "n", id, &k) == 0);
	CHECK(identify("", "u", "n", id, &k) == 0);
	CHECK(strcmp(id, "keep") == 0 && k == GEQ_DEVICE_USB); /* untouched on failure */
	CHECK(identify("BluetoothA2DPOutput", NULL, "N", id, &k) == 1);
	CHECK(strcmp(id, "bt.name.N") == 0);
	CHECK(geq_device_identify("Speaker", NULL, NULL, id, NULL) == 1); /* kind optional */
	CHECK(strcmp(id, "speaker") == 0);
}

void run_device_tests(void)
{
	RUN(test_device_speaker_and_wired);
	RUN(test_device_bluetooth_uses_uid);
	RUN(test_device_hfp_shares_bluetooth_id);
	RUN(test_device_bluetooth_suffix_edges);
	RUN(test_device_call_routes);
	RUN(test_device_usb_without_uid_or_name);
	RUN(test_device_other_ports);
	RUN(test_device_truncates_long_ids);
	RUN(test_device_null_inputs);
}
