// GGIcon.h: public entry points for GGIcon.dylib (macOS 27.3 icon glass style & icon pack redirect).
#ifndef GG_ICON_H
#define GG_ICON_H

#ifdef __cplusplus
extern "C" {
#endif

// Idempotent installer called by GGApp.dylib (for in-process IconRendering/IconServices) or GGIcon's constructor
// when loaded into iconservicesagent by GGAppLoader.dylib.
void gg_icon_install(void);

// Returns a static status string for tests ("loaded", "active", "inactive:arch", "inactive:disabled", "inactive:guard", "inactive:host").
const char *gg_icon_state(void);

#ifdef __cplusplus
}
#endif

#endif
