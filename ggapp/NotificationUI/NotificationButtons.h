// macOS 27.3 Notification Center glass text buttons backport (GGNotificationUI.dylib).
// Patches NotificationCenterApp.NotificationButtonStyle : SwiftUI.ButtonStyle resilient heap witness table.
#ifndef GG_NOTIFICATION_BUTTONS_H
#define GG_NOTIFICATION_BUTTONS_H

#include <mach-o/loader.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Validates SwiftUI.ButtonStyle protocol descriptor, requirement flags/anchors, AnyView symbols,
/// and all weak-linked SwiftUI SPI symbols imported by GGNotificationUI.dylib.
/// Returns 1 on success, 0 on failure (writing a static/thread-safe reason string to *reasonOut if non-NULL).
int gg_notif_check_button_style_protocol(const char **reasonOut);

/// Validates a Swift StructDescriptor + __swift5_fieldmd (and optional live metadata VWT + field offset vector)
/// against the exact 40-byte NotificationButtonStyle {height, width?, cornerRadius, padding} layout.
/// Returns 1 on success, 0 on failure.
int gg_notif_validate_struct_descriptor(const uint8_t *desc, const void *metadata, const char **reasonOut);

/// Validates a raw (un-executed) x86_64 Mach-O image buffer for a direct resilient conformance of
/// <moduleName>.<typeName> with the exact 4-field NotificationButtonStyle struct layout.
/// Returns 1 on success, 0 on failure.
int gg_notif_validate_macho_image(const struct mach_header_64 *mh, size_t fileSize,
                                  const char *typeName, const char *moduleName, const char **reasonOut);

/// Patches <moduleName>.<typeName> : SwiftUI.ButtonStyle in image mh (or MH_EXECUTE when mh == NULL)
/// so makeBody(configuration:) returns macOS 27.3 _Glass.regular button style wrapped in AnyView.
/// Returns 1 when patched, 0 when any contract check fails (fail-closed).
int gg_notif_patch_button_style(const struct mach_header_64 *mh, const char *typeName,
                                const char *moduleName, const char **reasonOut);

#ifdef __cplusplus
}
#endif

#endif
