#ifndef GG_SKYLIGHT_TABLE_H
#define GG_SKYLIGHT_TABLE_H
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <uuid/uuid.h>
#include <mach-o/loader.h>

typedef struct {
    const char *uuid;
    size_t cell, xpost, cgx, resume, connection;
} GGSkyLightProfile;

// glass.tsv G01-G06, each named build: G01 is DATA_CONST-relative; G02-G05 are TEXT-relative.
static const GGSkyLightProfile ggSkyLightProfiles[] = {
    { "3B74F3A1-9AE8-3D2B-9807-02E6496B6331", 0x31a08, 0x481489, 0x277cd2, 0x277db0, 0x26e144 }, // 25F71/80/84
    { "A44EDDA5-09BB-366A-A020-FDA7EB8627BA", 0x319e8, 0x48188a, 0x277eaa, 0x277f88, 0x26e31c }, // 25G72/76
    { "7B70D8DF-984A-3FA9-829E-C26AFC896D9D", 0x319e8, 0x48188a, 0x277eaa, 0x277f88, 0x26e31c }, // 25G83
    { "038F2E24-7102-302E-B90F-0AA2CC349717", 0x319e8, 0x481a76, 0x277fe6, 0x2780c4, 0x26e458 }, // 25G229/241
    { "9A58D46F-26DB-327E-BDFE-A465F001452F", 0x31a18, 0x482fd6, 0x277fda, 0x2780b8, 0x26e44c }, // 25G332/342
    { "965F63FC-F704-315B-86B9-D432C002E8FB", 0x31a18, 0x482fe2, 0x277fda, 0x2780b8, 0x26e44c }, // 25G429/450
};
static const GGSkyLightProfile *ggSkyLightProfile(const uint8_t uuid[16]) {
    char name[37]; uuid_unparse_upper(uuid, name);
    for (size_t i = 0; i < sizeof(ggSkyLightProfiles) / sizeof(*ggSkyLightProfiles); i++)
        if (!strcmp(name, ggSkyLightProfiles[i].uuid)) return &ggSkyLightProfiles[i];
    return NULL;
}

// glass.tsv 25G72 G02-G05 literal bytes; all ten build rows identify the rel32 operand slots below.
static const char kXPostHead[] =
    "554889e54156534889f3b8d0feffff833f0079664989fe837f1801755d41837e043c7556410fb74e26c1e110b8d4feffff81f900001100"
    "7541418b7e0ce850cadeff418b561c418b7630f2410f104634488d4b244889c7e8c465dfff894320488b0d40659d36488b0948894b1885"
    "c0751ac743042c000000eb11894320488b0522659d36488b00488943185b415e5dc3";
static const char kCGXHead[] =
    "554889e54157415641554154534881ec88000000f20f118558ffffff488b057be8bd36488b00488945d0bbeb0300004885ff0f84a5030000"
    "4989cd4189d48d46fb83f8030f8786000000f68788000000020f84860300004889bd70ffffff4889b568ffffff4531f64531ff31db4d85ff"
    "744a4d8b3f4d85ff0f84ab02000041f687f002000010750a41f6878b0000001074db4c89ffe806ffffff84c074cf4889df4c89fee8faced8"
    "ff4889c34c89f74c89fee8ecced8ff4989c6ebb1488b056bc4783a488b40204c8bb8b0000000eba2bbe903000083fe0a0f87ff020000";
static const char kCGXResumeHead[] = "4889bd70ffffff4889b568ffffffe8032f0a00488b084889c7ff91e800000048";
static const char kConnHead[] = "554889e541565389fbe84e000000488b48084883c0084885c974234989c631d2";

static bool ggSkyLightHex(const uint8_t *bytes, const char *hex, const uint16_t *slots, size_t count) {
    for (size_t i = 0; i < strlen(hex) / 2; i++) {
        bool masked = false;
        for (size_t j = 0; j < count; j++) if (i >= slots[j] && i < slots[j] + 4) masked = true;
        if (masked) continue;
        unsigned expected = 0;
        if (sscanf(hex + i * 2, "%2x", &expected) != 1 || bytes[i] != expected) return false;
    }
    return true;
}
static bool ggSkyLightGuards(const uint8_t *text, size_t size, const GGSkyLightProfile *p) {
    if (!p || size < 222 || p->xpost > size - 144 || p->cgx > size - 222 ||
        p->resume > size - 32 || p->connection > size - 32 || p->resume != p->cgx + 0xde) return false;
    const uint16_t xslots[] = {62, 88, 98, 128}, cslots[] = {31, 150, 165, 179, 191}, rslots[] = {15};
    if (!ggSkyLightHex(text + p->xpost, kXPostHead, xslots, 4) ||
        !ggSkyLightHex(text + p->cgx, kCGXHead, cslots, 5) ||
        !ggSkyLightHex(text + p->resume, kCGXResumeHead, rslots, 1) ||
        !ggSkyLightHex(text + p->connection, kConnHead, NULL, 0)) return false;
    int32_t connection, cgx;
    memcpy(&connection, text + p->xpost + 62, 4); memcpy(&cgx, text + p->xpost + 88, 4);
    return (int64_t)p->xpost + 66 + connection == p->connection && (int64_t)p->xpost + 92 + cgx == p->cgx;
}
static bool ggSkyLightMigDescriptor(const uint8_t *dc, size_t size, const GGSkyLightProfile *p) {
    // glass.tsv G01/G08 on every build: subsystem header and msgh_id 30591 descriptor.
    if (!p || p->cell < 0x5c80 || size < 32 || p->cell > size - 32) return false;
    uint32_t start, end, args, reply;
    memcpy(&start, dc + p->cell - 0x5c80 + 8, 4);
    memcpy(&end, dc + p->cell - 0x5c80 + 12, 4);
    memcpy(&args, dc + p->cell + 8, 4); memcpy(&reply, dc + p->cell + 24, 4);
    return start == 30000 && end == 30637 && args == 6 && reply == 44;
}

static bool ggSkyLightSegments(const struct mach_header_64 *h, const GGSkyLightProfile **profile,
                              const uint8_t **text, size_t *textSize, const uint8_t **dc, size_t *dcSize) {
    if (!h || h->magic != MH_MAGIC_64) return false;
    const struct segment_command_64 *t = NULL, *d = NULL;
    const uint8_t *uuid = NULL, *cursor = (const void *)(h + 1), *end = cursor + h->sizeofcmds;
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if ((size_t)(end - cursor) < sizeof(struct load_command)) return false;
        const struct load_command *lc = (const void *)cursor;
        if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > (size_t)(end - cursor)) return false;
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) uuid = ((const struct uuid_command *)lc)->uuid;
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *s = (const void *)lc;
            if (!strcmp(s->segname, "__TEXT")) t = s;
            if (!strcmp(s->segname, "__DATA_CONST")) d = s;
        }
        cursor += lc->cmdsize;
    }
    *profile = uuid ? ggSkyLightProfile(uuid) : NULL;
    // Live shared-cache headers retain cache file offsets; only vmaddr differences locate loaded segments.
    if (!*profile || !t || !d || d->vmaddr < t->vmaddr) return false;
    *text = (const void *)h; *textSize = t->vmsize;
    *dc = (const uint8_t *)h + (d->vmaddr - t->vmaddr); *dcSize = d->vmsize;
    return true;
}
#endif
