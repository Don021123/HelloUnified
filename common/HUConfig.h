#pragma once
#import <Foundation/Foundation.h>
#include <notify.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#endif

static NSString *const kHUPrefsDomain = @"com.custom.hellounified";
static const char *const kHUNotifyPrefsChanged = "com.custom.hellounified.prefsChanged";
static const char *const kHUNotifySimNominal   = "com.custom.hellounified.sim.nominal";
static const char *const kHUNotifySimPowerSave = "com.custom.hellounified.sim.powersave";

// Preference keys
static NSString *const kHUKeyEnable            = @"wantsEnable";
static NSString *const kHUKeyFPS               = @"wantsFPS";
static NSString *const kHUKeyDebugHUD          = @"showDebugHUD";
static NSString *const kHUKeySystemOnly        = @"systemOnlyMode";
static NSString *const kHUKeyExcludedApps      = @"excludedApps";
static NSString *const kHUKeyCPUEnable         = @"cpuEnabled";
static NSString *const kHUKeyHoldCC            = @"wantsHoldCC";
static NSString *const kHUKeyNoFixBattery      = @"noFixBatteryHealth";
static NSString *const kHUKeyPowerSaveLevel    = @"powerSaveLevel";

static inline NSString *HUJBRootPath(const char *path) {
#if __has_include(<roothide.h>)
    const char *rp = jbroot(path);
    if (rp) return [NSString stringWithUTF8String:rp];
#endif
    return [NSString stringWithUTF8String:path];
}

static inline NSString *HUPrefsPath(void) {
    return HUJBRootPath("/var/mobile/Library/Preferences/com.custom.hellounified.plist");
}

static inline NSDictionary *HUDefaultConfig(void) {
    return @{
        kHUKeyEnable: @YES,
        kHUKeyFPS: @120,
        kHUKeyDebugHUD: @NO,
        kHUKeySystemOnly: @NO,
        kHUKeyExcludedApps: @[],
        kHUKeyCPUEnable: @YES,
        kHUKeyHoldCC: @NO,
        kHUKeyNoFixBattery: @NO,
        kHUKeyPowerSaveLevel: @"heavy"
    };
}

static inline NSMutableDictionary *HUReadConfig(void) {
    NSMutableDictionary *cfg = [HUDefaultConfig() mutableCopy];
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:HUPrefsPath()];
    if ([disk isKindOfClass:[NSDictionary class]]) {
        [cfg addEntriesFromDictionary:disk];
    }
    return cfg;
}

static inline BOOL HUWriteConfig(NSDictionary *cfg) {
    if (![cfg isKindOfClass:[NSDictionary class]]) return NO;
    NSString *path = HUPrefsPath();
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:cfg
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:nil];
    if (!data) return NO;
    BOOL ok = [data writeToFile:path options:NSDataWritingAtomic error:nil];
    if (ok) {
        notify_post(kHUNotifyPrefsChanged);
    }
    return ok;
}
