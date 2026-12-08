#ifndef WS_PERMISSION_CACHE_H
#define WS_PERMISSION_CACHE_H
#include <stdbool.h>
// Cache is refreshed only when requested by work already in progress, never by a timer.
// Both grants and denials expire; revoke/regrant becomes visible within one second
// of the next event. Explicit recheck and sleep/wake invalidate it immediately.
enum { WSPermissionListen, WSPermissionAccessibility, WSPermissionPost, WSPermissionCount };
typedef struct { bool valid[WSPermissionCount], allowed[WSPermissionCount]; double checked[WSPermissionCount]; } WSPermissionCache;
typedef bool (*WSPermissionQuery)(int kind,void *context);
static inline bool WSCachedPermission(WSPermissionCache *cache,int kind,double now,WSPermissionQuery query,void *context) {
    if(kind<0 || kind>=WSPermissionCount) return false;
    if(!cache->valid[kind] || now<cache->checked[kind] || now-cache->checked[kind]>=1.0) {
        cache->allowed[kind]=query(kind,context);
        cache->checked[kind]=now;
        cache->valid[kind]=true;
    }
    return cache->allowed[kind];
}
#endif
