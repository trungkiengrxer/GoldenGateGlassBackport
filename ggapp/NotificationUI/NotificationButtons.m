// Brings macOS 27.3 Notification Center glass text buttons ("Clear", "Clear All", "Show Less", "Banners Only", etc.)
// to Intel macOS 26.5 - 26.x without vm_protect.
//
// In 26.6 NotificationCenter.app, NotificationCenterApp.NotificationButtonStyle renders Material.regular +
// NotificationShadowView + resting .quinary, and conforms resiliently to SwiftUI.ButtonStyle (flags 0x30000).
// We validate SwiftUI.ButtonStyle's 3-slot protocol descriptor, all weak-linked SwiftUI symbols, and
// NotificationButtonStyle's 40-byte struct descriptor / __swift5_fieldmd / VWT / field offset vector before calling
// swift_getWitnessTable and replacing its 3 writable heap witness slots (Body: View, Body, makeBody(configuration:)).
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "NotificationButtons.h"

extern const void *swift_getWitnessTable(const void *conformance, const void *type, const void *const *instantiationArgs);
extern const void *swift_getTypeByMangledNameInContext(const char *typeNameStart, size_t typeNameLength,
                                                       const void *context, const void *const *genericArgs);
extern const void *gg_notif_cgfloat_metadata(void);
extern const void *gg_notif_opt_cgfloat_metadata(void);
extern const char *const gg_notif_spi_syms[];

// SwiftUI.ButtonStyle.makeBody(configuration:) x86_64 witness thunk:
//   %rax = indirect return slot (Body = AnyView, 8 bytes)
//   %rdi = const ButtonStyleConfiguration *configuration (@guaranteed, resilient indirect param)
//   %r13 = const NotificationButtonStyle *self (swiftself, 40-byte validated struct)
// Calls gg_notif_button_make_body(configuration, self) -> retained AnyView (+1) in %rax.
__asm__(
    ".text\n"
    ".globl _gg_notif_button_make_body_thunk\n"
    "_gg_notif_button_make_body_thunk:\n"
    "    pushq %rbp\n"
    "    movq %rsp, %rbp\n"
    "    pushq %rbx\n"
    "    pushq %r12\n"
    "    movq %rax, %rbx\n"
    "    movq %r13, %rsi\n"
    "    callq _gg_notif_button_make_body\n"
    "    movq %rax, (%rbx)\n"
    "    popq %r12\n"
    "    popq %rbx\n"
    "    popq %rbp\n"
    "    retq\n");
extern void gg_notif_button_make_body_thunk(void);

static void setReason(const char **out, const char *reason) {
    if (out) *out = reason;
}

static const uint8_t *relp(const void *field) {
    return (const uint8_t *)field + *(const int32_t *)field;
}

/// Indirectable relative pointer: bit 0 set means indirect through a pointer slot (e.g. GOT).
static const void *relIndirect(const void *field) {
    int32_t v = *(const int32_t *)field;
    const uint8_t *p = (const uint8_t *)field + (v & ~1);
    return (v & 1) ? *(const void *const *)p : p;
}

static void logFeature(BOOL on, const char *reason) {
    typedef void (*LogFn)(const char *, BOOL, const char *);
    LogFn fn = (LogFn)dlsym(RTLD_DEFAULT, "gg_legibility_feature");
    if (fn) {
        fn("notificationButtons", on, on ? "checks passed" : (reason ?: "unknown failure"));
        return;
    }
    @autoreleasepool {
        const char *home = getenv("GG_HOME");
        NSString *dir = [(home ? @(home) : NSHomeDirectory()) stringByAppendingPathComponent:@"Library/Logs/GoldenGate"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = [dir stringByAppendingPathComponent:@"ggapp.log"];
        NSString *line = [NSString stringWithFormat:@"%@ [%d] feature notificationButtons=%s (%s)\n",
                          [NSDate date], getpid(), on ? "on" : "off",
                          on ? "checks passed" : (reason ?: "unknown failure")];
        int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
            (void)write(fd, data.bytes, data.length);
            close(fd);
        }
    }
}

static const char *const kExpectedFields[4] = {"height", "width", "cornerRadius", "padding"};
static const uint32_t kExpectedOffsets[4] = {0, 8, 24, 32};

int gg_notif_check_button_style_protocol(const char **reasonOut) {
    // 1. Every weak-linked SwiftUI symbol imported by GGNotificationUI.dylib must resolve.
    for (size_t i = 0; gg_notif_spi_syms[i]; i++) {
        if (!dlsym(RTLD_DEFAULT, gg_notif_spi_syms[i])) {
            setReason(reasonOut, "missing weak-linked SwiftUI symbol");
            return 0;
        }
    }
    // 2. Validate SwiftUI.ButtonStyle protocol descriptor and 3-requirement order across macOS 26.5 - 26.x.
    const uint8_t *mp = (const uint8_t *)dlsym(RTLD_DEFAULT, "$s7SwiftUI11ButtonStyleMp");
    const uint8_t *tn = (const uint8_t *)dlsym(RTLD_DEFAULT, "$s7SwiftUI11ButtonStyleP4BodyAC_AA4ViewTn");
    const uint8_t *tl = (const uint8_t *)dlsym(RTLD_DEFAULT, "$s4Body7SwiftUI11ButtonStylePTl");
    const uint8_t *tq = (const uint8_t *)dlsym(RTLD_DEFAULT, "$s7SwiftUI11ButtonStyleP8makeBody13configuration0F0QzAA0cD13ConfigurationV_tFTq");
    const void *anyView = dlsym(RTLD_DEFAULT, "$s7SwiftUI7AnyViewVN");
    const void *anyViewIsView = dlsym(RTLD_DEFAULT, "$s7SwiftUI7AnyViewVAA0D0AAWP");
    if (!mp || !tn || !tl || !tq || !anyView || !anyViewIsView) {
        setReason(reasonOut, "SwiftUI ButtonStyle/AnyView symbols missing");
        return 0;
    }
    uint32_t nSig = *(const uint32_t *)(mp + 12);
    uint32_t nReq = *(const uint32_t *)(mp + 16);
    if (nSig != 1 || nReq != 3) {
        setReason(reasonOut, "SwiftUI.ButtonStyle requirement count mismatch");
        return 0;
    }
    const uint8_t *reqs = mp + 24 + (size_t)nSig * 12;
    static const uint32_t kReqFlags[3] = {0x8, 0x7, 0x11};
    for (uint32_t i = 0; i < 3; i++) {
        uint32_t flags = *(const uint32_t *)(reqs + (size_t)i * 8);
        if (flags != kReqFlags[i]) {
            setReason(reasonOut, "SwiftUI.ButtonStyle requirement flags mismatch");
            return 0;
        }
    }
    if (tn != reqs + 0 || tl != reqs + 8 || tq != reqs + 16) {
        setReason(reasonOut, "SwiftUI.ButtonStyle requirement anchor order mismatch");
        return 0;
    }
    return 1;
}

static size_t swiftMangledNameLen(const uint8_t *p, size_t maxLen) {
    size_t i = 0;
    while (i < maxLen && p[i] != 0) {
        uint8_t b = p[i];
        if (b >= 0x01 && b <= 0x17) {
            if (i + 5 > maxLen) return 0;
            i += 5;
        } else if (b >= 0x18 && b <= 0x1f) {
            if (i + 9 > maxLen) return 0;
            i += 9;
        } else {
            i += 1;
        }
    }
    return (i < maxLen && p[i] == 0) ? i : 0;
}

static int validateFieldDescriptorBounded(const uint8_t *base, size_t limit, const uint8_t *desc,
                                          const void *metadata, const char **reasonOut) {
    if (!desc) { setReason(reasonOut, "null struct descriptor"); return 0; }
    if (base && (desc < base || (size_t)(desc - base) + 28 > limit)) {
        setReason(reasonOut, "struct descriptor out of bounds");
        return 0;
    }
    uint32_t flags = *(const uint32_t *)(desc + 0);
    if ((flags & 0x1f) != 0x11) {   // ContextDescriptorKind::Struct = 17 (0x11)
        setReason(reasonOut, "target descriptor is not a Swift struct");
        return 0;
    }
    uint32_t numFields = *(const uint32_t *)(desc + 20);
    uint32_t foffvec = *(const uint32_t *)(desc + 24);
    if (numFields != 4 || foffvec == 0) {
        setReason(reasonOut, "NotificationButtonStyle field count or offset vector mismatch");
        return 0;
    }
    const uint8_t *fmd = relp(desc + 16);
    if (base && (fmd < base || (size_t)(fmd - base) + 16 > limit)) {
        setReason(reasonOut, "field descriptor out of bounds");
        return 0;
    }
    uint16_t fmdKind = *(const uint16_t *)(fmd + 8);
    uint16_t recSize = *(const uint16_t *)(fmd + 10);
    uint32_t fmdCount = *(const uint32_t *)(fmd + 12);
    if (fmdKind != 0 || recSize != 12 || fmdCount != 4) {
        setReason(reasonOut, "fieldmd header mismatch");
        return 0;
    }
    if (base && (size_t)(fmd - base) + 16 + (size_t)fmdCount * recSize > limit) {
        setReason(reasonOut, "fieldmd records out of bounds");
        return 0;
    }
    const void *expectedTypes[4] = {NULL, NULL, NULL, NULL};
    if (metadata) {
        const void *cgf = gg_notif_cgfloat_metadata();
        const void *opt = gg_notif_opt_cgfloat_metadata();
        expectedTypes[0] = cgf;
        expectedTypes[1] = opt;
        expectedTypes[2] = cgf;
        expectedTypes[3] = cgf;
    }
    for (uint32_t i = 0; i < 4; i++) {
        const uint8_t *rec = fmd + 16 + (size_t)i * recSize;
        const uint8_t *namePtr = relp(rec + 8);
        if (base) {
            if (namePtr < base || (size_t)(namePtr - base) >= limit) {
                setReason(reasonOut, "field name out of bounds");
                return 0;
            }
            size_t avail = limit - (size_t)(namePtr - base);
            if (!memchr(namePtr, '\0', avail)) {
                setReason(reasonOut, "field name unterminated");
                return 0;
            }
        }
        if (strcmp((const char *)namePtr, kExpectedFields[i]) != 0) {
            setReason(reasonOut, "NotificationButtonStyle field name/order mismatch");
            return 0;
        }
        if (metadata) {
            const uint8_t *typeRef = relp(rec + 4);
            size_t tlen = swiftMangledNameLen(typeRef, 256);
            if (tlen == 0) {
                setReason(reasonOut, "NotificationButtonStyle field mangled type invalid");
                return 0;
            }
            const void *fieldMeta = swift_getTypeByMangledNameInContext((const char *)typeRef, tlen, desc, NULL);
            if (fieldMeta != expectedTypes[i]) {
                setReason(reasonOut, "NotificationButtonStyle field type mismatch");
                return 0;
            }
        }
    }
    if (metadata) {
        const uint8_t *vwt = ((const uint8_t *const *)metadata)[-1];
        if (!vwt) { setReason(reasonOut, "missing value witness table"); return 0; }
        size_t size = *(const size_t *)(vwt + 0x40);
        size_t stride = *(const size_t *)(vwt + 0x48);
        uint32_t vwtFlags = *(const uint32_t *)(vwt + 0x50);
        size_t align = (size_t)(vwtFlags & 0xff) + 1;
        if (size != 40 || stride != 40 || align != 8) {
            setReason(reasonOut, "NotificationButtonStyle VWT size/stride/align mismatch");
            return 0;
        }
        const uint32_t *offsets = (const uint32_t *)((const uint8_t *)metadata + (size_t)foffvec * sizeof(void *));
        for (uint32_t i = 0; i < 4; i++) {
            if (offsets[i] != kExpectedOffsets[i]) {
                setReason(reasonOut, "NotificationButtonStyle field offsets mismatch");
                return 0;
            }
        }
    }
    return 1;
}

int gg_notif_validate_struct_descriptor(const uint8_t *desc, const void *metadata, const char **reasonOut) {
    return validateFieldDescriptorBounded(NULL, 0, desc, metadata, reasonOut);
}

static int cstrMatchesBounded(const uint8_t *base, size_t limit, const uint8_t *p, const char *want) {
    if (p < base || (size_t)(p - base) >= limit) return 0;
    size_t avail = limit - (size_t)(p - base);
    size_t len = strlen(want);
    if (len + 1 > avail) return 0;
    return memcmp(p, want, len + 1) == 0;
}

int gg_notif_validate_macho_image(const struct mach_header_64 *mh, size_t fileSize,
                                  const char *typeName, const char *moduleName, const char **reasonOut) {
    if (!mh || fileSize < sizeof(struct mach_header_64) || !typeName || !moduleName) {
        setReason(reasonOut, "invalid Mach-O input");
        return 0;
    }
    if (mh->magic != MH_MAGIC_64 || mh->cputype != CPU_TYPE_X86_64) {
        setReason(reasonOut, "not an x86_64 Mach-O image");
        return 0;
    }
    const uint8_t *base = (const uint8_t *)mh;
    if (sizeof(struct mach_header_64) + mh->sizeofcmds > fileSize) {
        setReason(reasonOut, "load commands out of bounds");
        return 0;
    }
    uint64_t textFileOff = 0, textFileSize = 0;
    uint32_t protoOff = 0;
    uint64_t protoSize = 0;
    int foundText = 0, foundProto = 0;
    const uint8_t *cmdPtr = base + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cmdPtr;
        if (lc->cmdsize < sizeof(struct load_command)
            || (size_t)(cmdPtr - base) + lc->cmdsize > sizeof(struct mach_header_64) + mh->sizeofcmds) {
            setReason(reasonOut, "corrupt load command");
            return 0;
        }
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strncmp(seg->segname, "__TEXT", 16) == 0) {
                textFileOff = seg->fileoff;
                textFileSize = seg->filesize;
                foundText = 1;
                const struct section_64 *secs = (const struct section_64 *)(seg + 1);
                if (sizeof(struct segment_command_64) + (size_t)seg->nsects * sizeof(struct section_64) <= lc->cmdsize) {
                    for (uint32_t s = 0; s < seg->nsects; s++) {
                        if (strncmp(secs[s].sectname, "__swift5_proto", 16) == 0) {
                            protoOff = secs[s].offset;
                            protoSize = secs[s].size;
                            foundProto = 1;
                        }
                    }
                }
            }
        }
        cmdPtr += lc->cmdsize;
    }
    if (!foundText || !foundProto || textFileOff + textFileSize > fileSize
        || protoOff + protoSize > fileSize || protoSize < 4) {
        setReason(reasonOut, "missing __TEXT,__swift5_proto");
        return 0;
    }
    const uint8_t *textBase = base + textFileOff;
    size_t textLimit = (size_t)textFileSize;
    const uint8_t *sec = base + protoOff;
    const char *lastStructErr = "conformance not found";
    for (uint64_t i = 0; i + 4 <= protoSize; i += 4) {
        const uint8_t *cd = relp(sec + i);
        if (cd < textBase || (size_t)(cd - textBase) + 16 > textLimit) continue;
        uint32_t cflags = *(const uint32_t *)(cd + 12);
        if (((cflags >> 3) & 7) != 0) continue;   // direct type descriptors only
        const uint8_t *desc = relp(cd + 4);
        if (desc < textBase || (size_t)(desc - textBase) + 28 > textLimit) continue;
        if (!cstrMatchesBounded(textBase, textLimit, relp(desc + 8), typeName)) continue;
        int32_t parentRel = *(const int32_t *)(desc + 4);
        if (parentRel & 1) continue;   // module parent inside same binary is direct
        const uint8_t *parent = desc + 4 + parentRel;
        if (parent < textBase || (size_t)(parent - textBase) + 12 > textLimit) continue;
        if ((*(const uint32_t *)parent & 0x1f) != 0) continue;   // ContextDescriptorKind::Module = 0
        if (!cstrMatchesBounded(textBase, textLimit, relp(parent + 8), moduleName)) continue;
        if ((cflags & 0x20000) == 0) {
            lastStructErr = "conformance is not resilient";
            continue;
        }
        if (validateFieldDescriptorBounded(textBase, textLimit, desc, NULL, &lastStructErr)) {
            return 1;
        }
    }
    setReason(reasonOut, lastStructErr);
    return 0;
}

typedef struct { const void *metadata; long state; } MetaResp;

int gg_notif_patch_button_style(const struct mach_header_64 *mh, const char *typeName,
                                const char *moduleName, const char **reasonOut) {
    if (!typeName || !moduleName) { setReason(reasonOut, "invalid arguments"); return 0; }
    if (!gg_notif_check_button_style_protocol(reasonOut)) return 0;

    const struct mach_header_64 *exe = mh;
    if (!exe) {
        for (uint32_t i = 0; i < _dyld_image_count() && !exe; i++) {
            const struct mach_header_64 *h = (const struct mach_header_64 *)_dyld_get_image_header(i);
            if (h && h->filetype == MH_EXECUTE) exe = h;
        }
    }
    if (!exe) { setReason(reasonOut, "main executable image not found"); return 0; }

    unsigned long size = 0;
    const uint8_t *sec = getsectiondata(exe, "__TEXT", "__swift5_proto", &size);
    const void *proto = dlsym(RTLD_DEFAULT, "$s7SwiftUI11ButtonStyleMp");
    void *anyView = dlsym(RTLD_DEFAULT, "$s7SwiftUI7AnyViewVN");
    void *anyViewIsView = dlsym(RTLD_DEFAULT, "$s7SwiftUI7AnyViewVAA0D0AAWP");
    if (!sec || !proto || !anyView || !anyViewIsView) {
        setReason(reasonOut, "missing __swift5_proto or SwiftUI symbols");
        return 0;
    }

    const uint8_t *matchedCD = NULL;
    const uint8_t *matchedDesc = NULL;
    for (unsigned long i = 0; i + 4 <= size; i += 4) {
        const uint8_t *cd = relp(sec + i);
        uint32_t cflags = *(const uint32_t *)(cd + 12);
        if (((cflags >> 3) & 7) != 0) continue;   // direct type descriptors only
        const uint8_t *desc = relp(cd + 4);
        if (strcmp((const char *)relp(desc + 8), typeName) != 0) continue;
        if (relIndirect(cd) != proto) continue;
        const uint8_t *parent = (const uint8_t *)relIndirect(desc + 4);
        if (!parent || (*(const uint32_t *)parent & 0x1f) != 0) continue;
        if (strcmp((const char *)relp(parent + 8), moduleName) != 0) continue;
        if ((cflags & 0x20000) == 0) {
            setReason(reasonOut, "conformance is not resilient");
            return 0;
        }
        matchedCD = cd;
        matchedDesc = desc;
        break;
    }
    if (!matchedCD || !matchedDesc) {
        setReason(reasonOut, "NotificationButtonStyle: ButtonStyle conformance not found");
        return 0;
    }

    MetaResp (*accessor)(long) = (MetaResp (*)(long))relp(matchedDesc + 12);
    const void *meta = accessor ? accessor(0).metadata : NULL;
    if (!meta) { setReason(reasonOut, "metadata accessor returned NULL"); return 0; }
    if (!gg_notif_validate_struct_descriptor(matchedDesc, meta, reasonOut)) return 0;

    void **table = (void **)swift_getWitnessTable(matchedCD, meta, NULL);
    if (!table) { setReason(reasonOut, "swift_getWitnessTable returned NULL"); return 0; }

    // Verified slot order from gg_notif_check_button_style_protocol:
    //   slot 0: conformance descriptor
    //   slot 1: Body: View witness ($s7SwiftUI11ButtonStyleP4BodyAC_AA4ViewTn)
    //   slot 2: Body metadata      ($s4Body7SwiftUI11ButtonStylePTl)
    //   slot 3: makeBody thunk     ($s7SwiftUI11ButtonStyleP8makeBody13configuration0F0QzAA0cD13ConfigurationV_tFTq)
    table[1] = anyViewIsView;
    table[2] = anyView;
    table[3] = (void *)gg_notif_button_make_body_thunk;
    return 1;
}

__attribute__((constructor)) static void ggNotificationUIInit(void) {
    if (getenv("GG_NOTIF_UI_NO_AUTO") != NULL) return;
    char exe[PATH_MAX];
    uint32_t n = sizeof exe;
    if (_NSGetExecutablePath(exe, &n) != 0) return;
    if (!strstr(exe, "/NotificationCenter.app/Contents/MacOS/")) return;
    const char *reason = NULL;
    int ok = gg_notif_patch_button_style(NULL, "NotificationButtonStyle", "NotificationCenterApp", &reason);
    logFeature(ok ? YES : NO, reason);
}
