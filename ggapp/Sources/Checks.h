#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// Small checks shared by the feature installers. Failure logs only the consuming feature.
// Exact type bytes: app.tsv reference encoding supplements A30-A94/A54-A55/A59-A79/A83/A89;
// each feature cites its named Phase 1 contract. Realized ivar offsets are discovered, never asserted constants.
void gg_feature_log(const char *feature, BOOL on, const char *reason);
BOOL ggCheckMethod(const char *feature, const char *cls, const char *selector, const char *encoding, BOOL classMethod);
BOOL ggCheckIvar(const char *feature, const char *cls, const char *name, const char *encoding);
BOOL ggCheckSymbol(const char *feature, const char *symbol);
BOOL ggCheckSPI(const char *feature, const char *typeName);
BOOL ggCheckVWT(const char *feature, const char *accessor, size_t size, size_t stride);
BOOL ggCheckProtocol(const char *feature, const char *symbol, uint32_t signatures, uint32_t requirements,
                     const uint32_t *flags);
BOOL ggCheckRequirement(const char *feature, const char *protocol, const char *requirement, uint32_t index);
