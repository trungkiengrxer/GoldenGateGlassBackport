// No-window table tests read every retained SkyLight image, never load them.
#import <Foundation/Foundation.h>
#import <mach-o/loader.h>
#import <dlfcn.h>
#if __has_include("../Sources/GGGlass/SkyLightTable.h")
#include "../Sources/GGGlass/SkyLightTable.h"
#define HAVE_SKYLIGHT_TABLE 1
#endif

int main(int argc, const char **argv) {
    @autoreleasepool {
#ifndef HAVE_SKYLIGHT_TABLE
        fprintf(stderr, "FAIL feature compatibility: SkyLight UUID table is absent\n");
        return 1;
#else
        int failures = 0, builds = 0;
        if (ggSkyLightProfile((const uint8_t[16]){0})) {
            puts("FAIL unknown UUID accepted"); failures++;
        } else puts("OK  unknown UUID rejected");
        uuid_t uuid2674;
        uuid_parse("965F63FC-F704-315B-86B9-D432C002E8FB", uuid2674);
        const GGSkyLightProfile *p2674 = ggSkyLightProfile(uuid2674);
        if (!p2674 || p2674->cell != 0x31a18 || p2674->xpost != 0x482fe2 ||
            p2674->cgx != 0x277fda || p2674->resume != 0x2780b8 || p2674->connection != 0x26e44c) {
            puts("FAIL 25G429 SkyLight profile"); failures++;
        } else puts("OK  25G429 SkyLight profile");
        if (failures || (argc > 1 && !strcmp(argv[1], "--profiles-only"))) return failures ? 1 : 0;
        NSString *root = argc > 1 ? @(argv[1]) : @"apple-bin";
        if (![[NSFileManager defaultManager] fileExistsAtPath:root]) {
            puts("SKIP offline SkyLight (apple-bin absent)"); return 0;
        }
        NSArray *directories = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil];
        for (NSString *dir in directories) {
            if (![dir hasPrefix:@"macos26."] || [dir hasSuffix:@"-supplemental"]) continue;
            NSString *path = [root stringByAppendingPathComponent:[dir stringByAppendingPathComponent:@"dyld-extract/SkyLight/SkyLight"]];
            // Reference extracts store SkyLight directly, OTA extracts use a bundle directory.
            if (![[NSFileManager defaultManager] fileExistsAtPath:path])
                path = [root stringByAppendingPathComponent:[dir stringByAppendingPathComponent:@"dyld-extract/SkyLight"]];
            NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
            const struct mach_header_64 *h = data.bytes;
            const struct segment_command_64 *text = NULL, *dc = NULL;
            const uint8_t *uuid = NULL;
            if (data.length < sizeof(*h) || h->magic != MH_MAGIC_64 || sizeof(*h) + h->sizeofcmds > data.length) {
                printf("FAIL %s missing SkyLight image\n", dir.UTF8String); failures++; continue;
            }
            const struct load_command *lc = (const void *)(h + 1);
            for (uint32_t j = 0; j < h->ncmds; j++) {
                if (lc->cmd == LC_UUID) uuid = ((const struct uuid_command *)lc)->uuid;
                if (lc->cmd == LC_SEGMENT_64) {
                    const struct segment_command_64 *s = (const void *)lc;
                    if (!strcmp(s->segname, "__TEXT")) text = s;
                    if (!strcmp(s->segname, "__DATA_CONST")) dc = s;
                }
                lc = (const void *)((const uint8_t *)lc + lc->cmdsize);
            }
            const GGSkyLightProfile *p = uuid ? ggSkyLightProfile(uuid) : NULL;
            if (!p || !text || !dc || text->fileoff + text->filesize > data.length || dc->fileoff + dc->filesize > data.length ||
                !ggSkyLightGuards((const uint8_t *)data.bytes + text->fileoff, text->filesize, p) ||
                !ggSkyLightMigDescriptor((const uint8_t *)data.bytes + dc->fileoff, dc->filesize, p)) {
                printf("FAIL %s coordinatedGlass offline contract\n", dir.UTF8String); failures++; continue;
            }
            printf("OK  %s coordinatedGlass UUID/segments/guards/MIG\n", dir.UTF8String); builds++;
            NSMutableData *bad = [NSMutableData dataWithBytes:(const uint8_t *)data.bytes + text->fileoff length:text->filesize];
            ((uint8_t *)bad.mutableBytes)[p->xpost] ^= 1;
            if (ggSkyLightGuards(bad.bytes, bad.length, p)) { puts("FAIL changed opcode accepted"); failures++; }
            else puts("OK  changed opcode rejected");
            memcpy(bad.mutableBytes, (const uint8_t *)data.bytes + text->fileoff, text->filesize);
            // glass.tsv G02: GOT rel32 operand is masked; this mutation must remain acceptable.
            ((uint8_t *)bad.mutableBytes)[p->xpost + 98] ^= 1;
            if (!ggSkyLightGuards(bad.bytes, bad.length, p)) { puts("FAIL relocated GOT operand rejected"); failures++; }
            else puts("OK  relocated GOT operand accepted");
        }
        printf("TOTAL: %d build images, %d failures\n", builds, failures);
        return failures || builds != 10 + [directories containsObject:@"macos26.7.4-25G429"] + [directories containsObject:@"macos26.7.5-25G450"];
#endif
    }
}
