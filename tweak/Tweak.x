#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#include <notify.h>
#include <stdlib.h>
#include <string.h>
#import "HUConfig.h"

static BOOL gDisplayEnabled = YES;
static NSInteger gTargetFPS = 120;
static BOOL gSystemOnly = NO;
static BOOL gCPUEnabled = YES;
static BOOL gHoldCC = NO;
static BOOL gNoFixBattery = NO;
static NSString *gPowerSaveLevel = @"heavy";
static NSString *gSimOverride = nil;

static BOOL gDisplayInited = NO;
static BOOL gThermalInited = NO;
static BOOL gBatteryBundleHooked = NO;
static BOOL gBatteryClassInited = NO;

static __weak id gThermalInstance = nil;
static void (*orig_putThermalMode)(id, SEL, id) = NULL;
static id (*orig_initProduct)(id, SEL, id) = NULL;

static dispatch_queue_t gThermalQueue = nil;

static BOOL hu_is_system_display_proc(void) {
    const char *p = getprogname();
    if (!p) return NO;
    return (strcmp(p, "SpringBoard") == 0 ||
            strcmp(p, "backboardd") == 0 ||
            strcmp(p, "replayd") == 0);
}

static BOOL hu_has_own_method(Class cls, SEL sel) {
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    BOOL found = NO;
    if (list) {
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(list[i]) == sel) {
                found = YES;
                break;
            }
        }
        free(list);
    }
    return found;
}

static void hu_reload_config(void) {
    NSDictionary *cfg = HUReadConfig();
    gDisplayEnabled = [cfg[kHUKeyEnable] boolValue];
    NSInteger fps = [cfg[kHUKeyFPS] integerValue];
    if (fps == 10 || fps == 30 || fps == 60 || fps == 80 || fps == 120) {
        gTargetFPS = fps;
    } else {
        gTargetFPS = 120;
    }
    gSystemOnly = [cfg[kHUKeySystemOnly] boolValue];
    gCPUEnabled = [cfg[kHUKeyCPUEnable] boolValue];
    gHoldCC = [cfg[kHUKeyHoldCC] boolValue];
    gNoFixBattery = [cfg[kHUKeyNoFixBattery] boolValue];
    NSString *lvl = cfg[kHUKeyPowerSaveLevel];
    gPowerSaveLevel = ([lvl isKindOfClass:[NSString class]] && lvl.length > 0) ? [lvl copy] : @"heavy";
}

static BOOL hu_should_apply_display_in_current_proc(void) {
    const char *p = getprogname();
    if (!p) return NO;
    if (strcmp(p, "thermalmonitord") == 0) return NO;
    if (hu_is_system_display_proc()) return YES;
    if (gSystemOnly) return NO;

    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if (!bid.length) return NO;
    NSDictionary *cfg = HUReadConfig();
    NSArray *excluded = cfg[kHUKeyExcludedApps];
    if ([excluded isKindOfClass:[NSArray class]] && [excluded containsObject:bid]) {
        return NO;
    }
    return YES;
}

// ---------- Display / 120Hz Group ----------
%group HUDisplay

%hook CADisplayLink
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    if (@available(iOS 15.0, *)) {
        if (gDisplayEnabled && gTargetFPS > 0 && hu_should_apply_display_in_current_proc()) {
            float fps = (float)gTargetFPS;
            %orig(CAFrameRateRangeMake(fps, fps, fps));
            return;
        }
    }
    %orig(range);
}

+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel {
    CADisplayLink *link = %orig(target, sel);
    if (@available(iOS 15.0, *)) {
        if (link && gDisplayEnabled && gTargetFPS > 0 && hu_should_apply_display_in_current_proc()) {
            float fps = (float)gTargetFPS;
            [link setPreferredFrameRateRange:CAFrameRateRangeMake(fps, fps, fps)];
        }
    }
    return link;
}
%end

%end

// ---------- Thermal Group (thermalmonitord only) ----------
static void hu_apply_thermal_mode_locked(NSString *mode) {
    id target = gThermalInstance;
    if (!target || !orig_putThermalMode || !mode) return;
    SEL sel = sel_registerName("putDeviceInThermalSimulationMode:");
    @try {
        orig_putThermalMode(target, sel, mode);
    } @catch (__unused NSException *e) {
    }
}

static void hook_putThermalMode(id self, SEL _cmd, id mode) {
    gThermalInstance = self;
    if (gCPUEnabled) {
        if (gSimOverride.length > 0) {
            orig_putThermalMode(self, _cmd, gSimOverride);
            return;
        }
        if (gHoldCC) {
            orig_putThermalMode(self, _cmd, @"nominal");
            return;
        }
    }
    orig_putThermalMode(self, _cmd, mode);
}

static id hook_initProduct(id self, SEL _cmd, id arg) {
    id ret = orig_initProduct ? orig_initProduct(self, _cmd, arg) : self;
    if (ret && [ret respondsToSelector:sel_registerName("putDeviceInThermalSimulationMode:")]) {
        gThermalInstance = ret;
    }
    return ret;
}

static void hu_try_install_thermal_hooks(void) {
    if (gThermalInited) return;
    SEL putSel = sel_registerName("putDeviceInThermalSimulationMode:");
    SEL initSel = sel_registerName("initProduct:");
    int numClasses = objc_getClassList(NULL, 0);
    if (numClasses <= 0) return;

    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)numClasses);
    if (!classes) return;
    numClasses = objc_getClassList(classes, numClasses);

    for (int i = 0; i < numClasses; i++) {
        Class cls = classes[i];
        if (!hu_has_own_method(cls, putSel)) continue;
        Method m = class_getInstanceMethod(cls, putSel);
        if (!m) continue;
        const char *enc = method_getTypeEncoding(m);
        if (!enc) continue;
        // 确认带对象参数再 Hook，避免签名不匹配崩溃
        if (strchr(enc, '@') == NULL) continue;

        MSHookMessageEx(cls, putSel, (IMP)hook_putThermalMode, (IMP *)&orig_putThermalMode);
        if (hu_has_own_method(cls, initSel)) {
            MSHookMessageEx(cls, initSel, (IMP)hook_initProduct, (IMP *)&orig_initProduct);
        }
        gThermalInited = YES;
        break;
    }
    free(classes);
}

static void hu_setup_thermal_notifications(void) {
    if (!gThermalQueue) {
        gThermalQueue = dispatch_queue_create("com.custom.hellounified.thermal", DISPATCH_QUEUE_SERIAL);
    }
    int tokPrefs = 0, tokNom = 0, tokPS = 0;
    notify_register_dispatch(kHUNotifyPrefsChanged, &tokPrefs, gThermalQueue, ^(__unused int t) {
        hu_reload_config();
        if (gCPUEnabled && gHoldCC) {
            gSimOverride = nil;
            hu_apply_thermal_mode_locked(@"nominal");
        }
    });
    notify_register_dispatch(kHUNotifySimNominal, &tokNom, gThermalQueue, ^(__unused int t) {
        hu_reload_config();
        gSimOverride = @"nominal";
        hu_apply_thermal_mode_locked(@"nominal");
    });
    notify_register_dispatch(kHUNotifySimPowerSave, &tokPS, gThermalQueue, ^(__unused int t) {
        hu_reload_config();
        gSimOverride = gPowerSaveLevel ?: @"heavy";
        hu_apply_thermal_mode_locked(gSimOverride);
    });
}

// ---------- BatteryUsageUI Group (Preferences lazy load skeleton) ----------
static BOOL (*orig_battery_load)(id, SEL) = NULL;
static BOOL (*orig_battery_loadErr)(id, SEL, id *) = NULL;

static void hu_try_install_battery_hooks(void) {
    if (gBatteryClassInited) return;
    // 在 M2 完成 0HelloCPU.dylib 0x3b84c 返回值校准后，在此接入 genuineBatteryStatus / getBatteryHealthServiceState 等具体覆写
    SEL healthSel = sel_registerName("genuineBatteryStatus");
    int numClasses = objc_getClassList(NULL, 0);
    if (numClasses <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)numClasses);
    if (!classes) return;
    numClasses = objc_getClassList(classes, numClasses);
    for (int i = 0; i < numClasses; i++) {
        if (hu_has_own_method(classes[i], healthSel)) {
            gBatteryClassInited = YES;
            break;
        }
    }
    free(classes);
}

static BOOL hook_bundle_load(id self, SEL _cmd) {
    BOOL ok = orig_battery_load ? orig_battery_load(self, _cmd) : NO;
    if (ok && !gBatteryClassInited) hu_try_install_battery_hooks();
    return ok;
}

static BOOL hook_bundle_loadErr(id self, SEL _cmd, id *err) {
    BOOL ok = orig_battery_loadErr ? orig_battery_loadErr(self, _cmd, err) : NO;
    if (ok && !gBatteryClassInited) hu_try_install_battery_hooks();
    return ok;
}

%ctor {
    @autoreleasepool {
        hu_reload_config();
        const char *proc = getprogname();
        if (!proc) return;

        if (strcmp(proc, "thermalmonitord") == 0) {
            hu_setup_thermal_notifications();
            hu_try_install_thermal_hooks();
            if (!gThermalInited) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), gThermalQueue, ^{
                    hu_try_install_thermal_hooks();
                });
            }
            return;
        }

        if (strcmp(proc, "Preferences") == 0 && !gBatteryBundleHooked) {
            gBatteryBundleHooked = YES;
            Class nsBundle = objc_getClass("NSBundle");
            if (nsBundle) {
                MSHookMessageEx(nsBundle, sel_registerName("load"), (IMP)hook_bundle_load, (IMP *)&orig_battery_load);
                MSHookMessageEx(nsBundle, sel_registerName("loadAndReturnError:"), (IMP)hook_bundle_loadErr, (IMP *)&orig_battery_loadErr);
            }
        }

        if (!gDisplayInited && hu_should_apply_display_in_current_proc()) {
            gDisplayInited = YES;
            %init(HUDisplay);
            int tok = 0;
            notify_register_dispatch(kHUNotifyPrefsChanged, &tok, dispatch_get_main_queue(), ^(__unused int t) {
                hu_reload_config();
            });
        }
    }
}
