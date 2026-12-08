#ifndef WS_REMOTE_LANGUAGE_H
#define WS_REMOTE_LANGUAGE_H
#include "Chord.h"
typedef enum { WSRemotePass, WSRemoteHold, WSRemoteFlush, WSRemoteFire } WSRemoteResult;
typedef struct { WSChord chord; bool captured; } WSRemoteLanguage;
static inline uint32_t WSRemoteTarget(int choice) {
    return WS_SHIFT | (choice==1 ? WS_OPTION : choice==2 ? WS_CONTROL : WS_COMMAND);
}
static inline void WSRemoteReset(WSRemoteLanguage *state,int choice) {
    WSReset(&state->chord,WSRemoteTarget(choice)); state->captured=false;
}
static inline bool WSRemoteInterrupt(WSRemoteLanguage *state) {
    bool captured=state->captured;
    WSInterrupt(&state->chord); state->captured=false; return captured;
}
static inline WSRemoteResult WSRemoteFlags(WSRemoteLanguage *state,uint32_t flags,bool keyHeld) {
    bool beginning=!state->chord.previous && flags;
    bool fire=WSFlags(&state->chord,flags);
    if(beginning && keyHeld) WSInterrupt(&state->chord);
    if(state->chord.cancelled && state->captured) {
        state->captured=false; return WSRemoteFlush;
    }
    if(state->chord.armed) state->captured=true;
    if(fire) { state->captured=false; return WSRemoteFire; }
    return state->captured ? WSRemoteHold : WSRemotePass;
}
#endif
