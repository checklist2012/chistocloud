#include "ot_metadata.h"
#include <assert.h>
#include <string.h>

static int parse(const char *s, long long *out) {
    return ot_metadata_id(s, strlen(s), out);
}
int main(void) {
    long long id = 0;
    assert(parse("42", &id) && id == 42);
    assert(parse("9223372036854775807", &id) && id == LLONG_MAX);
    assert(!parse("9223372036854775808", &id));
    assert(!parse("0", &id));
    assert(!parse("1.0", &id));
    assert(!parse("1e3", &id));
    assert(!parse("-1", &id));
    assert(!parse("+1", &id));
    assert(!parse(" 1", &id));
    assert(!parse("1 ", &id));
    assert(!ot_metadata_id("12\0x", 4, &id));
    assert(!parse("", &id));
    assert(!parse("12345678901234567890", &id));
    assert(ot_metadata_display_duration(30, 180) == 30);
    assert(ot_metadata_display_duration(0, 180) == 180);
    assert(ot_metadata_display_duration(NAN, 180) == 180);
    assert(ot_metadata_display_duration(0, NAN) == 0);
    return 0;
}
