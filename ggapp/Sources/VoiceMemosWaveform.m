// Voice Memos Live Activity bridge for GGIsland (ControlCenter), mirroring macOS 27.3 RCActivityWaveformProcessor
// (RE-27-BEHAVIOR s22.22). 27.3 VMAudioService creates an RCActivityWaveformProcessor for every new recorder
// (_prepareNewRecorderWithTitleBase:recordingID:error:, objc_opt_new 0x10005cc28); -[VMRecordingEngine inputNode:]'s tap
// then prepares it once and feeds it every buffer. 26.6 has the same tap and classes but never creates the processor (no
// caller of setActivityWaveformProcessor:), so the getter here creates it when the engine asks. Once audio arrives,
// VoiceMemosActivity.swift publishes the live SwiftUI views through IslandActivityKit, sampling
// RCActivityWaveformDataProvider every display frame; a 1 s idle check ends the activity when recording stops.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Checks.h"

BOOL ggSwizzle(Class c, SEL s, IMP imp, IMP *orig);
void ggLog(NSString *fmt, ...);
void gg_vm_activity_start(id processor, id provider);
void gg_vm_activity_end(void);

typedef struct { double start, end; } GGTimeRange;   // {?=dd}

static IMP oProcessor, oPrepare;
static __weak id gRecorder;      // VMAudioRecorderImp (kept weakly for Task 8 stop button)
static __weak id gProc;          // processor of the recording in progress (owned by VMAudioRecorderImp)
static id gProvider;             // its data provider (holds the processor weakly)
static dispatch_source_t gTimer;
static double gLastEnd = -1;

static double dget(id o, const char *sel) { return ((double (*)(id, SEL))objc_msgSend)(o, sel_registerName(sel)); }

/// Recording time using Voice Memos' own VMRecordingEngine clock (27.3 -[VMAudioRecorderImp monitorRecordingTime:duration:]
/// 0x10003e5d8 -> -[VMRecordingEngine sampleRecordingTime:] 0x100007c60: frameCount / sampleRate + punchInTime +
/// +[AVAudioTime secondsForHostTime:mach_absolute_time() - hostTime], stopping automatically when paused).
/// Falls back to inverting RCActivityWaveformProcessor.availableRangeEnd (27.3 0x10027a4d0, 26.6 0x1001EA408).
double gg_vm_recording_time(id proc) {
    id rec = gRecorder;
    SEL monitor = sel_registerName("monitorRecordingTime:duration:");
    if (rec && [rec respondsToSelector:monitor]) {
        double time = 0, duration = 0;
        BOOL ok = ((BOOL (*)(id, SEL, double *, double *))objc_msgSend)(rec, monitor, &time, &duration);
        if (ok && isfinite(time) && time >= 0) return time;
    }
    if (!proc) return 0;
    return dget(proc, "availableRangeEnd") - dget(proc, "recordingStartTime") + dget(proc, "punchInTime") + 0.1;
}

double gg_vm_slice_amplitude(id provider, double start, double end, BOOL *fullOut) {
    if (!provider) {
        if (fullOut) *fullOut = NO;
        return 0;
    }
    BOOL full = NO;
    GGTimeRange r = { start, end };
    double v = ((double (*)(id, SEL, GGTimeRange, BOOL *))objc_msgSend)(
        provider, sel_registerName("amplitudeForSliceWithTimeRange:fullTimeRangeSampled:"), r, &full);
    if (fullOut) *fullOut = full;
    return v;
}

static void stopTimer(void) {
    if (gTimer) dispatch_source_cancel(gTimer);
    gTimer = nil;
}

static void idleTick(void) {
    id proc = gProc;
    if (!proc || !gProvider) {
        stopTimer();
        gg_vm_activity_end();
        return;
    }
    double end = dget(proc, "availableRangeEnd");
    if (end == gLastEnd) {   // no audio for 1 s: paused or stopped; the next prepare restarts the activity
        stopTimer();
        gg_vm_activity_end();
        return;
    }
    gLastEnd = end;
}

static void startIdleCheck(void) {
    if (gTimer) return;
    gLastEnd = -1;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    uint64_t d = 1 * NSEC_PER_SEC;
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)d), d, d / 10);
    dispatch_source_set_event_handler(gTimer, ^{ idleTick(); });
    dispatch_resume(gTimer);
}

/// -[VMAudioRecorderImp activityWaveformProcessor]: create the processor 27.3 would have created.
static id hProcessor(id self, SEL _cmd) {
    gRecorder = self;
    id p = ((id (*)(id, SEL))oProcessor)(self, _cmd);
    if (p) return p;
    Class pc = NSClassFromString(@"RCActivityWaveformProcessor"), dc = NSClassFromString(@"RCActivityWaveformDataProvider");
    if (!pc || !dc) return nil;
    p = [pc new];
    ((void (*)(id, SEL, id))objc_msgSend)(self, sel_registerName("setActivityWaveformProcessor:"), p);
    gProc = p;
    gProvider = ((id (*)(id, SEL, id))objc_msgSend)([dc alloc], sel_registerName("initWithWaveformProcessor:"), p);
    gLastEnd = -1;
    return p;
}

/// -[RCActivityWaveformProcessor prepareToProcessWithFormat:audioTime:punchInTime:]: the tap starts feeding audio.
static void hPrepare(id self, SEL _cmd, id format, id time, double punchIn) {
    ((void (*)(id, SEL, id, id, double))oPrepare)(self, _cmd, format, time, punchIn);
    if (self != gProc) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        id proc = gProc;
        if (!proc || !gProvider) return;
        gLastEnd = -1;
        gg_vm_activity_start(proc, gProvider);
        startIdleCheck();
    });
}

/// Task 8: stop recording via VMAudioRecorder protocol (27.3 VoiceMemos.objc.txt line 1627 / 12722).
void gg_vm_stop(void) {
    id rec = gRecorder;
    SEL sel = sel_registerName("stopRecording");
    if (!rec) { ggLog(@"voice memos stop: no recorder"); return; }
    if (![rec respondsToSelector:sel]) {
        ggLog(@"voice memos stop: stopRecording missing on %@", NSStringFromClass([rec class]));
        return;
    }
    BOOL ok = ((BOOL (*)(id, SEL))objc_msgSend)(rec, sel);
    ggLog(@"voice memos stop: stopRecording -> %d", ok);
}

static BOOL voiceMemosWaveformCheck(void) {
    // app.tsv A82-A92, rows 84-94: exact recorder, processor and range ABI.
    if (!ggCheckMethod("voiceMemosWaveform", "VMAudioRecorderImp", "activityWaveformProcessor", "@16@0:8", NO)
        || !ggCheckMethod("voiceMemosWaveform", "VMAudioRecorderImp", "setActivityWaveformProcessor:", "v24@0:8@16", NO)
        || !ggCheckMethod("voiceMemosWaveform", "VMAudioRecorderImp", "monitorRecordingTime:duration:", "c32@0:8o^d16o^d24", NO)
        || !ggCheckMethod("voiceMemosWaveform", "VMAudioRecorderImp", "stopRecording", "c16@0:8", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformProcessor", "prepareToProcessWithFormat:audioTime:punchInTime:", "v40@0:8@16@24d32", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformProcessor", "availableRangeEnd", "d16@0:8", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformProcessor", "recordingStartTime", "d16@0:8", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformProcessor", "punchInTime", "d16@0:8", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformDataProvider", "initWithWaveformProcessor:", "@24@0:8@16", NO)
        || !ggCheckMethod("voiceMemosWaveform", "RCActivityWaveformDataProvider", "amplitudeForSliceWithTimeRange:fullTimeRangeSampled:", "d40@0:8{?=dd}16*32", NO)) return NO;
    return YES;
}

void gg_voicememos_install(void) {
    static BOOL done;
    if (done || ![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.VoiceMemos"]) return;
    done = YES;
    if (!voiceMemosWaveformCheck()) return;
    BOOL a = ggSwizzle(NSClassFromString(@"VMAudioRecorderImp"), sel_registerName("activityWaveformProcessor"), (IMP)hProcessor, &oProcessor);
    BOOL b = ggSwizzle(NSClassFromString(@"RCActivityWaveformProcessor"), sel_registerName("prepareToProcessWithFormat:audioTime:punchInTime:"),
                       (IMP)hPrepare, &oPrepare);
    ggLog(@"voice memos activity: processor %d prepare %d", a, b);
    gg_feature_log("voiceMemosWaveform", a && b, "Voice Memos swizzle failed");
}
