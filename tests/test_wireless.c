#include "ot_wireless.h"
#include <assert.h>

int main(void) {
    assert(ot_wireless_probe(1, 1, 9, 0, 0, 0) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(1, 1, 10, 0, 0, 0) == OT_WIRELESS_START);
    assert(ot_wireless_probe(1, 1, 15, 0, 0, 2) == OT_WIRELESS_START);
    assert(ot_wireless_probe(1, 1, 15, 0, 0, 3) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(1, 1, 15, 1, 0, 1) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(1, 1, 15, 0, 1, 1) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(1, 0, 15, 0, 0, 0) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(0, 1, 15, 0, 0, 0) == OT_WIRELESS_IDLE);
    assert(ot_wireless_probe(0, 0, 15, 1, 0, 1) == OT_WIRELESS_CANCEL);
    ot_wireless_state state = OT_WIRELESS_PENDING;
    assert(!ot_wireless_recover(&state, OT_WIRELESS_FAILED));
    assert(ot_wireless_recover(&state, OT_WIRELESS_READY));
    assert(!ot_wireless_recover(&state, OT_WIRELESS_FAILED));
    state = OT_WIRELESS_PENDING;
    assert(!ot_wireless_recover(&state, OT_WIRELESS_READY));
    assert(ot_wireless_recover(&state, OT_WIRELESS_FAILED));
    assert(!ot_wireless_recover(&state, OT_WIRELESS_FAILED));
    return 0;
}
