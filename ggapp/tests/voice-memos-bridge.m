// Exercise the shipped in-process stop/time/sample bridge without launching Voice Memos or recording audio.
#import "../Sources/VoiceMemosWaveform.m"
#include <stdio.h>

static int failures, stops;
static int methodChecks;
static const char *failingSelector;
static void check(BOOL value, const char *name) {
    printf("%s voiceBridge.%s\n", value ? "OK  " : "FAIL", name);
    if (!value) failures++;
}
void ggLog(NSString *format, ...) {}
void gg_feature_log(const char *feature, BOOL on, const char *reason) {}
BOOL ggCheckMethod(const char *feature, const char *cls, const char *selector, const char *encoding, BOOL classMethod) {
    methodChecks++;
    return !failingSelector || strcmp(selector, failingSelector) != 0;
}
BOOL ggSwizzle(Class c, SEL s, IMP imp, IMP *orig) { return NO; }
void gg_vm_activity_start(id processor, id provider) {}
void gg_vm_activity_end(void) {}

@interface VMTestRecorder : NSObject
@property double time;
@property BOOL validTime;
@end
@implementation VMTestRecorder
- (BOOL)stopRecording { stops++; return YES; }
- (BOOL)monitorRecordingTime:(double *)time duration:(double *)duration {
    *time = self.time; *duration = self.time;
    return self.validTime;
}
@end

@interface VMTestProcessor : NSObject
@end
@implementation VMTestProcessor
- (double)availableRangeEnd { return 20; }
- (double)recordingStartTime { return 5; }
- (double)punchInTime { return 2; }
@end

@interface VMTestProvider : NSObject
@end
@implementation VMTestProvider
- (double)amplitudeForSliceWithTimeRange:(GGTimeRange)range fullTimeRangeSampled:(BOOL *)full {
    *full = YES;
    return range.end - range.start;
}
@end

int main(void) { @autoreleasepool {
    check(voiceMemosWaveformCheck() && methodChecks == 10, "checksAllRecorderAndWaveformContracts");
    failingSelector = "stopRecording";
    check(!voiceMemosWaveformCheck(), "missingStopContractDisablesFeature");
    failingSelector = NULL;
    gRecorder = nil;
    gg_vm_stop();
    check(stops == 0, "missingRecorderSafe");
    NSObject *unrelated = [NSObject new];
    gRecorder = unrelated;
    gg_vm_stop();
    check(stops == 0, "missingStopSelectorSafe");
    VMTestRecorder *recorder = [VMTestRecorder new];
    recorder.validTime = YES; recorder.time = 12.5;
    gRecorder = recorder;
    gg_vm_stop();
    check(stops == 1, "clientStopsOwnRecorder");
    check(gg_vm_recording_time(nil) == 12.5, "recorderClockPreferred");
    VMTestProcessor *processor = [VMTestProcessor new];
    recorder.validTime = NO;
    check(fabs(gg_vm_recording_time(processor) - 17.1) < 1e-9, "processorClockFallback");
    recorder.validTime = YES; recorder.time = NAN;
    check(fabs(gg_vm_recording_time(processor) - 17.1) < 1e-9, "invalidRecorderClockFallback");
    gRecorder = nil;
    check(gg_vm_recording_time(nil) == 0, "missingClockSafe");
    BOOL full = YES;
    check(gg_vm_slice_amplitude(nil, 0, 0.125, &full) == 0 && !full, "missingProviderSafe");
    VMTestProvider *provider = [VMTestProvider new];
    check(gg_vm_slice_amplitude(provider, 1, 1.125, &full) == 0.125 && full, "sampleRangeAndFinalization");
    check(gg_vm_slice_amplitude(provider, 1, 1.125, NULL) == 0.125, "optionalFinalizationOutput");
    return failures ? 1 : 0;
} }
