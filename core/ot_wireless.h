#ifndef OT_WIRELESS_H
#define OT_WIRELESS_H

typedef enum {
    OT_WIRELESS_IDLE,
    OT_WIRELESS_START,
    OT_WIRELESS_CANCEL
} ot_wireless_action;

static inline ot_wireless_action ot_wireless_probe(int direct, int active, long ios, int running,
                                                   int reached, unsigned attempts) {
    if (!direct) return running ? OT_WIRELESS_CANCEL : OT_WIRELESS_IDLE;
    if (!active || ios < 10 || running || reached || attempts >= 3) return OT_WIRELESS_IDLE;
    return OT_WIRELESS_START;
}

/* the socket failure and the system session response can arrive in either order */
typedef enum {
    OT_WIRELESS_PENDING,
    OT_WIRELESS_FAILED,
    OT_WIRELESS_READY
} ot_wireless_state;

static inline int ot_wireless_recover(ot_wireless_state *state, ot_wireless_state event) {
    int retry = (*state == OT_WIRELESS_FAILED && event == OT_WIRELESS_READY) ||
                (*state == OT_WIRELESS_READY && event == OT_WIRELESS_FAILED);
    *state = retry ? OT_WIRELESS_PENDING : event;
    return retry;
}

#endif
