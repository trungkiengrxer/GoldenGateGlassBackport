// Keep a dedicated notify registration alive across child loads, like existing app subscribers.
#import <Foundation/Foundation.h>
#import <notify.h>

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 4) return 2;
        NSString *build = @(argv[1]), *source = @(argv[2]), *root = @(argv[3]);
        NSString *name = [NSString stringWithFormat:@"com.goldengate.tests.glass.handshake.%d", getpid()];
        int token, failures = 0;
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 2;
        for (NSString *mode in @[@"load-only", @"glass_abi", @"success"]) {
            notify_set_state(token, 2);
            NSString *stateRoot = [root stringByAppendingPathComponent:mode];
            [[NSFileManager defaultManager] createDirectoryAtPath:stateRoot withIntermediateDirectories:YES attributes:nil error:nil];
            NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
            env[@"GG_ROOT"] = stateRoot; env[@"GG_STATE"] = stateRoot; env[@"GG_SOURCE"] = source; env[@"GG_ABI_NAME"] = name;
            env[@"DYLD_INSERT_LIBRARIES"] = [NSString stringWithFormat:@"%@/fault.dylib:%@/GGGlass.dylib", build, build];
            if ([mode isEqual:@"load-only"]) env[@"GG_HOST_NO_REQUEST"] = @"1";
            if ([mode isEqual:@"glass_abi"]) env[@"GG_FAULT"] = mode;
            NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:[build stringByAppendingPathComponent:@"host"]];
            task.environment = env; task.standardOutput = [NSFileHandle fileHandleWithNullDevice]; task.standardError = task.standardOutput;
            BOOL launched = [task launchAndReturnError:nil];
            if (launched) [task waitUntilExit];
            uint64_t value = 99; notify_get_state(token, &value);
            BOOL ok = launched && task.terminationStatus == 0 && value == ([mode isEqual:@"success"] ? 2 : 0);
            printf("%s ABI stale-state %s (state %llu)\n", ok ? "OK " : "FAIL", mode.UTF8String, value);
            if (!ok) failures++;
        }
        notify_cancel(token);
        return failures ? 1 : 0;
    }
}
