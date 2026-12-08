#ifndef WS_ENERGY_POLICY_H
#define WS_ENERGY_POLICY_H
#include <stdbool.h>
static inline bool WSPointerMonitoringWanted(bool enabled,bool localEnabled,bool remote,bool keyboardTapEnabled,unsigned int modifiers) {
    return enabled && localEnabled && !remote && keyboardTapEnabled && modifiers!=0;
}
#endif
