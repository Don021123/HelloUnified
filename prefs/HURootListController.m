#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSListItemsController.h>
#include <dlfcn.h>
#include <notify.h>
#include <spawn.h>
#include <unistd.h>
#import "HUConfig.h"

extern char **environ;

// ---------- Runtime CARenderServer Debug Option (0, 36) ----------
typedef BOOL (*hu_ca_get_opt_fn)(int, int);
typedef void (*hu_ca_set_opt_fn)(int, int, BOOL);

static BOOL HUGetCARenderDebugHUD(void) {
    static hu_ca_get_opt_fn fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        fn = (hu_ca_get_opt_fn)dlsym(RTLD_DEFAULT, "CARenderServerGetDebugOption");
    });
    return fn ? fn(0, 36) : NO;
}

static void HUSetCARenderDebugHUD(BOOL enabled) {
    static hu_ca_set_opt_fn fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        fn = (hu_ca_set_opt_fn)dlsym(RTLD_DEFAULT, "CARenderServerSetDebugOption");
    });
    if (fn) fn(0, 36, enabled);
}

// ---------- Runtime IOKit & IOReport readers (zero private TBD link deps) ----------
typedef uint32_t hu_io_obj_t;
typedef CFMutableDictionaryRef (*hu_io_match_fn)(const char *);
typedef hu_io_obj_t (*hu_io_get_svc_fn)(uint32_t, CFDictionaryRef);
typedef CFTypeRef (*hu_io_create_prop_fn)(hu_io_obj_t, CFStringRef, CFAllocatorRef, uint32_t);
typedef int (*hu_io_release_fn)(hu_io_obj_t);

typedef CFDictionaryRef (*hu_ior_copy_fn)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef CFTypeRef (*hu_ior_sub_fn)(CFTypeRef, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
typedef CFDictionaryRef (*hu_ior_sample_fn)(CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
typedef CFDictionaryRef (*hu_ior_delta_fn)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef int (^hu_ior_iter_blk_t)(CFDictionaryRef);
typedef void (*hu_ior_iter_fn)(CFDictionaryRef, hu_ior_iter_blk_t);
typedef CFStringRef (*hu_ior_str_fn)(CFDictionaryRef);
typedef int32_t (*hu_ior_cnt_fn)(CFDictionaryRef);
typedef CFStringRef (*hu_ior_sname_fn)(CFDictionaryRef, int32_t);
typedef int64_t (*hu_ior_sres_fn)(CFDictionaryRef, int32_t);

static NSString *HUReadBatteryText(void) {
    static hu_io_match_fn pMatch = NULL;
    static hu_io_get_svc_fn pGetSvc = NULL;
    static hu_io_create_prop_fn pProp = NULL;
    static hu_io_release_fn pRel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        pMatch  = (hu_io_match_fn)dlsym(RTLD_DEFAULT, "IOServiceMatching");
        pGetSvc = (hu_io_get_svc_fn)dlsym(RTLD_DEFAULT, "IOServiceGetMatchingService");
        pProp   = (hu_io_create_prop_fn)dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
        pRel    = (hu_io_release_fn)dlsym(RTLD_DEFAULT, "IOObjectRelease");
    });
    if (!pMatch || !pGetSvc || !pProp || !pRel) return @"不可用";

    hu_io_obj_t svc = pGetSvc(0, pMatch("AppleSmartBattery"));
    if (!svc) return @"未读取到电池节点";

    id ampObj = CFBridgingRelease(pProp(svc, CFSTR("InstantAmperage"), NULL, 0));
    if (!ampObj) ampObj = CFBridgingRelease(pProp(svc, CFSTR("Amperage"), NULL, 0));
    id tmpObj = CFBridgingRelease(pProp(svc, CFSTR("Temperature"), NULL, 0));
    pRel(svc);

    NSString *ampStr = [ampObj respondsToSelector:@selector(longLongValue)]
        ? [NSString stringWithFormat:@"%lld mA", [ampObj longLongValue]]
        : @"-- mA";
    NSString *tmpStr = [tmpObj respondsToSelector:@selector(doubleValue)]
        ? [NSString stringWithFormat:@"%.2f°C", [tmpObj doubleValue] / 100.0]
        : @"--°C";
    return [NSString stringWithFormat:@"%@ / %@", ampStr, tmpStr];
}

static NSString *HUReadScreenText(void) {
    static hu_io_match_fn pMatch = NULL;
    static hu_io_get_svc_fn pGetSvc = NULL;
    static hu_io_create_prop_fn pProp = NULL;
    static hu_io_release_fn pRel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        pMatch  = (hu_io_match_fn)dlsym(RTLD_DEFAULT, "IOServiceMatching");
        pGetSvc = (hu_io_get_svc_fn)dlsym(RTLD_DEFAULT, "IOServiceGetMatchingService");
        pProp   = (hu_io_create_prop_fn)dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
        pRel    = (hu_io_release_fn)dlsym(RTLD_DEFAULT, "IOObjectRelease");
    });

    if (pMatch && pGetSvc && pProp && pRel) {
        const char *services[] = { "AppleARMBacklight", "IOMobileFramebufferAP" };
        for (size_t i = 0; i < sizeof(services) / sizeof(services[0]); i++) {
            hu_io_obj_t svc = pGetSvc(0, pMatch(services[i]));
            if (!svc) continue;
            id params = CFBridgingRelease(pProp(svc, CFSTR("IODisplayParameters"), NULL, 0));
            id milliNits = CFBridgingRelease(pProp(svc, CFSTR("BrightnessMilliNits"), NULL, 0));
            pRel(svc);
            if ([milliNits respondsToSelector:@selector(doubleValue)]) {
                return [NSString stringWithFormat:@"%.2f nits", [milliNits doubleValue] / 1000.0];
            }
            if ([params isKindOfClass:[NSDictionary class]]) {
                id bDict = params[@"BrightnessMilliNits"];
                if ([bDict isKindOfClass:[NSDictionary class]] && [bDict[@"value"] respondsToSelector:@selector(doubleValue)]) {
                    double cur = [bDict[@"value"] doubleValue] / 1000.0;
                    double mx = [bDict[@"max"] respondsToSelector:@selector(doubleValue)] ? ([bDict[@"max"] doubleValue] / 1000.0) : 0;
                    return mx > 0 ? [NSString stringWithFormat:@"%.2f / %.2f nits", cur, mx]
                                  : [NSString stringWithFormat:@"%.2f nits", cur];
                }
            }
        }
    }
    CGFloat pct = [UIScreen mainScreen].brightness * 100.0;
    return [NSString stringWithFormat:@"亮度 %.0f%%（待校准 nits 键）", pct];
}

static NSString *HUReadECorePeakText(void) {
    static hu_ior_copy_fn pCopy = NULL;
    static hu_ior_sub_fn pSub = NULL;
    static hu_ior_sample_fn pSample = NULL;
    static hu_ior_delta_fn pDelta = NULL;
    static hu_ior_iter_fn pIter = NULL;
    static hu_ior_str_fn pSubGrp = NULL;
    static hu_ior_str_fn pChName = NULL;
    static hu_ior_cnt_fn pStateCnt = NULL;
    static hu_ior_sname_fn pStateName = NULL;
    static hu_ior_sres_fn pStateRes = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
        pCopy      = (hu_ior_copy_fn)dlsym(RTLD_DEFAULT, "IOReportCopyChannelsInGroup");
        pSub       = (hu_ior_sub_fn)dlsym(RTLD_DEFAULT, "IOReportCreateSubscription");
        pSample    = (hu_ior_sample_fn)dlsym(RTLD_DEFAULT, "IOReportCreateSamples");
        pDelta     = (hu_ior_delta_fn)dlsym(RTLD_DEFAULT, "IOReportCreateSamplesDelta");
        pIter      = (hu_ior_iter_fn)dlsym(RTLD_DEFAULT, "IOReportIterate");
        pSubGrp    = (hu_ior_str_fn)dlsym(RTLD_DEFAULT, "IOReportChannelGetSubGroup");
        pChName    = (hu_ior_str_fn)dlsym(RTLD_DEFAULT, "IOReportChannelGetChannelName");
        pStateCnt  = (hu_ior_cnt_fn)dlsym(RTLD_DEFAULT, "IOReportStateGetCount");
        pStateName = (hu_ior_sname_fn)dlsym(RTLD_DEFAULT, "IOReportStateGetNameForIndex");
        pStateRes  = (hu_ior_sres_fn)dlsym(RTLD_DEFAULT, "IOReportStateGetResidency");
    });
    if (!pCopy || !pSub || !pSample || !pDelta || !pIter || !pStateCnt || !pStateName || !pStateRes) {
        return @"不可用";
    }

    CFDictionaryRef rawCh = pCopy(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
    if (!rawCh) return @"不可用";
    CFMutableDictionaryRef mutCh = CFDictionaryCreateMutableCopy(NULL, 0, rawCh);
    CFRelease(rawCh);
    if (!mutCh) return @"不可用";

    CFMutableDictionaryRef subbed = NULL;
    CFTypeRef sub = pSub(NULL, mutCh, &subbed, 0, NULL);
    CFRelease(mutCh);
    if (!sub || !subbed) {
        if (sub) CFRelease(sub);
        if (subbed) CFRelease(subbed);
        return @"不可用";
    }

    CFDictionaryRef s1 = pSample(sub, subbed, NULL);
    usleep(180000);
    CFDictionaryRef s2 = pSample(sub, subbed, NULL);
    CFDictionaryRef delta = (s1 && s2) ? pDelta(s1, s2, NULL) : NULL;
    if (s1) CFRelease(s1);
    if (s2) CFRelease(s2);
    CFRelease(sub);
    CFRelease(subbed);
    if (!delta) return @"待采样";

    __block double peakMHz = 0;
    pIter(delta, ^int(CFDictionaryRef sample) {
        NSString *sg = pSubGrp ? (__bridge NSString *)pSubGrp(sample) : @"";
        NSString *cn = pChName ? (__bridge NSString *)pChName(sample) : @"";
        if ([cn rangeOfString:@"ECPU" options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [sg rangeOfString:@"ECPU" options:NSCaseInsensitiveSearch].location == NSNotFound) {
            return 0;
        }
        int32_t cnt = pStateCnt(sample);
        for (int32_t i = 0; i < cnt; i++) {
            int64_t res = pStateRes(sample, i);
            if (res <= 0) continue;
            NSString *nm = (__bridge NSString *)pStateName(sample, i);
            if (!nm) continue;
            double v = [nm doubleValue];
            if (v > peakMHz) peakMHz = v;
        }
        return 0;
    });
    CFRelease(delta);

    return peakMHz > 0 ? [NSString stringWithFormat:@"%.0f MHz", peakMHz] : @"待校准通道";
}

// ---------- Floating Stats Window ----------
static UIWindow *gHUDWindow = nil;
static UILabel *gHUDLabel = nil;
static NSTimer *gHUDTimer = nil;

@interface HURootListController : PSListController
@property (nonatomic, copy) NSString *ecoreText;
@property (nonatomic, copy) NSString *screenText;
@property (nonatomic, copy) NSString *batteryText;
@end

@implementation HURootListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hello Unified";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"注销"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(respringAction)];
    self.ecoreText = @"待采样";
    self.screenText = @"待采样";
    self.batteryText = @"待采样";
    [self refreshMetricsAction];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 同步 AltList 可能写入 CFPreferences 的屏蔽应用列表
    id cfVal = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)kHUKeyExcludedApps,
                                                           (__bridge CFStringRef)kHUPrefsDomain));
    if ([cfVal isKindOfClass:[NSArray class]]) {
        NSMutableDictionary *cfg = HUReadConfig();
        if (![cfg[kHUKeyExcludedApps] isEqualToArray:cfVal]) {
            cfg[kHUKeyExcludedApps] = cfVal;
            HUWriteConfig(cfg);
        }
    }
    [self reloadSpecifiers];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return [specifier propertyForKey:@"default"];
    if ([key isEqualToString:kHUKeyDebugHUD]) {
        return @(HUGetCARenderDebugHUD());
    }
    NSDictionary *cfg = HUReadConfig();
    id val = cfg[key];
    return val ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key || !value) return;
    if ([key isEqualToString:kHUKeyDebugHUD]) {
        HUSetCARenderDebugHUD([value boolValue]);
    }
    NSMutableDictionary *cfg = HUReadConfig();
    cfg[key] = value;
    HUWriteConfig(cfg);
    if ([key isEqualToString:kHUKeyExcludedApps]) {
        CFPreferencesSetAppValue((__bridge CFStringRef)kHUKeyExcludedApps,
                                 (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)kHUPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kHUPrefsDomain);
    }
}

- (NSString *)getECoreText:(PSSpecifier *)spec { return self.ecoreText ?: @"待采样"; }
- (NSString *)getScreenText:(PSSpecifier *)spec { return self.screenText ?: @"待采样"; }
- (NSString *)getBatteryText:(PSSpecifier *)spec { return self.batteryText ?: @"待采样"; }

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *list = [NSMutableArray array];
        NSDictionary *cfg = HUReadConfig();
        BOOL sysOnly = [cfg[kHUKeySystemOnly] boolValue];
        NSArray *excluded = [cfg[kHUKeyExcludedApps] isKindOfClass:[NSArray class]] ? cfg[kHUKeyExcludedApps] : @[];

        // Group 1: 刷新率设置
        PSSpecifier *g1 = [PSSpecifier groupSpecifierWithName:@"刷新率设置"];
        [g1 setProperty:@"启用调整与优选帧率更改后建议注销生效。" forKey:@"footerText"];
        [list addObject:g1];

        PSSpecifier *sEn = [PSSpecifier preferenceSpecifierNamed:@"启用调整"
                                                          target:self
                                                             set:@selector(setPreferenceValue:specifier:)
                                                             get:@selector(readPreferenceValue:)
                                                          detail:Nil
                                                            cell:PSSwitchCell
                                                            edit:Nil];
        [sEn setProperty:kHUKeyEnable forKey:@"key"];
        [sEn setProperty:@YES forKey:@"default"];
        [sEn setProperty:kHUPrefsDomain forKey:@"defaults"];
        [list addObject:sEn];

        PSSpecifier *sFPS = [PSSpecifier preferenceSpecifierNamed:@"优选帧率"
                                                           target:self
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:[PSListItemsController class]
                                                             cell:PSLinkListCell
                                                             edit:Nil];
        [sFPS setProperty:kHUKeyFPS forKey:@"key"];
        [sFPS setProperty:@120 forKey:@"default"];
        [sFPS setProperty:kHUPrefsDomain forKey:@"defaults"];
        [sFPS setValues:@[@10, @30, @60, @80, @120]
                 titles:@[@"10 Hz", @"30 Hz", @"60 Hz", @"80 Hz", @"120 Hz"]];
        [list addObject:sFPS];

        PSSpecifier *sHUD = [PSSpecifier preferenceSpecifierNamed:@"显示调试信息"
                                                           target:self
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:Nil
                                                             cell:PSSwitchCell
                                                             edit:Nil];
        [sHUD setProperty:kHUKeyDebugHUD forKey:@"key"];
        [sHUD setProperty:@NO forKey:@"default"];
        [sHUD setProperty:kHUPrefsDomain forKey:@"defaults"];
        [list addObject:sHUD];

        // Group 2: 应用兼容性
        PSSpecifier *g2 = [PSSpecifier groupSpecifierWithName:@"应用兼容性"];
        [g2 setProperty:sysOnly ? @"当前模式：仅系统进程" : @"当前模式：全局应用（已屏蔽名单除外）" forKey:@"footerText"];
        [list addObject:g2];

        dlopen(HUJBRootPath("/Library/Frameworks/AltList.framework/AltList").UTF8String, RTLD_LAZY);
        Class atlCls = NSClassFromString(@"ATLApplicationListMultiSelectionController");
        NSString *exclTitle = [NSString stringWithFormat:@"屏蔽异常（%lu 个）", (unsigned long)excluded.count];
        if (atlCls) {
            PSSpecifier *sApp = [PSSpecifier preferenceSpecifierNamed:exclTitle
                                                               target:self
                                                                  set:nil
                                                                  get:nil
                                                               detail:atlCls
                                                                 cell:PSLinkCell
                                                                 edit:Nil];
            [sApp setProperty:kHUKeyExcludedApps forKey:@"key"];
            [sApp setProperty:kHUPrefsDomain forKey:@"defaults"];
            [sApp setProperty:[NSString stringWithUTF8String:kHUNotifyPrefsChanged] forKey:@"PostNotification"];
            [sApp setProperty:@YES forKey:@"useSearchBar"];
            [sApp setProperty:@YES forKey:@"hideSearchBarWhileScrolling"];
            [sApp setProperty:@[ @{ @"sectionType": @"Visible" } ] forKey:@"sections"];
            [list addObject:sApp];
        } else {
            PSSpecifier *sApp = [PSSpecifier preferenceSpecifierNamed:@"屏蔽异常（缺少 AltList）"
                                                               target:self
                                                                  set:nil
                                                                  get:nil
                                                               detail:Nil
                                                                 cell:PSButtonCell
                                                                 edit:Nil];
            [sApp setButtonAction:@selector(missingAltListAlert)];
            [list addObject:sApp];
        }

        PSSpecifier *bDefaultScope = [PSSpecifier preferenceSpecifierNamed:sysOnly ? @"切换回全局应用范围" : @"恢复默认范围（仅系统进程）"
                                                                    target:self
                                                                       set:nil
                                                                       get:nil
                                                                    detail:Nil
                                                                      cell:PSButtonCell
                                                                      edit:Nil];
        [bDefaultScope setButtonAction:@selector(toggleScopeAction)];
        [list addObject:bDefaultScope];

        // Group 3: 温控与电池
        PSSpecifier *g3 = [PSSpecifier groupSpecifierWithName:@"温控与电池"];
        [g3 setProperty:@"打开解除温控开关后，将在 thermalmonitord 内尝试维持 nominal 状态（无需常驻 helper）。" forKey:@"footerText"];
        [list addObject:g3];

        PSSpecifier *sCPU = [PSSpecifier preferenceSpecifierNamed:@"代码生效开关"
                                                           target:self
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:Nil
                                                             cell:PSSwitchCell
                                                             edit:Nil];
        [sCPU setProperty:kHUKeyCPUEnable forKey:@"key"];
        [sCPU setProperty:@YES forKey:@"default"];
        [sCPU setProperty:kHUPrefsDomain forKey:@"defaults"];
        [list addObject:sCPU];

        PSSpecifier *sHold = [PSSpecifier preferenceSpecifierNamed:@"解除温控开关"
                                                            target:self
                                                               set:@selector(setPreferenceValue:specifier:)
                                                               get:@selector(readPreferenceValue:)
                                                            detail:Nil
                                                              cell:PSSwitchCell
                                                              edit:Nil];
        [sHold setProperty:kHUKeyHoldCC forKey:@"key"];
        [sHold setProperty:@NO forKey:@"default"];
        [sHold setProperty:kHUPrefsDomain forKey:@"defaults"];
        [list addObject:sHold];

        PSSpecifier *sBatFix = [PSSpecifier preferenceSpecifierNamed:@"不修复健康值"
                                                              target:self
                                                                 set:@selector(setPreferenceValue:specifier:)
                                                                 get:@selector(readPreferenceValue:)
                                                              detail:Nil
                                                                cell:PSSwitchCell
                                                                edit:Nil];
        [sBatFix setProperty:kHUKeyNoFixBattery forKey:@"key"];
        [sBatFix setProperty:@NO forKey:@"default"];
        [sBatFix setProperty:kHUPrefsDomain forKey:@"defaults"];
        [list addObject:sBatFix];

        // Group 4: 实时数据与模式模拟
        PSSpecifier *g4 = [PSSpecifier groupSpecifierWithName:@"实时数据与模式模拟"];
        [g4 setProperty:@"省电模式默认向 thermalmonitord 传入 heavy；如需调整可在配置文件修改 powerSaveLevel。" forKey:@"footerText"];
        [list addObject:g4];

        PSSpecifier *vE = [PSSpecifier preferenceSpecifierNamed:@"小核频率峰值"
                                                         target:self set:nil get:@selector(getECoreText:)
                                                         detail:Nil cell:PSTitleValueCell edit:Nil];
        [list addObject:vE];

        PSSpecifier *vS = [PSSpecifier preferenceSpecifierNamed:@"屏幕当前信息"
                                                         target:self set:nil get:@selector(getScreenText:)
                                                         detail:Nil cell:PSTitleValueCell edit:Nil];
        [list addObject:vS];

        PSSpecifier *vB = [PSSpecifier preferenceSpecifierNamed:@"电池当前信息"
                                                         target:self set:nil get:@selector(getBatteryText:)
                                                         detail:Nil cell:PSTitleValueCell edit:Nil];
        [list addObject:vB];

        PSSpecifier *bRef = [PSSpecifier preferenceSpecifierNamed:@"刷新当前数据"
                                                           target:self set:nil get:nil
                                                           detail:Nil cell:PSButtonCell edit:Nil];
        [bRef setButtonAction:@selector(refreshMetricsAction)];
        [list addObject:bRef];

        PSSpecifier *bNom = [PSSpecifier preferenceSpecifierNamed:@"模拟常温模式"
                                                           target:self set:nil get:nil
                                                           detail:Nil cell:PSButtonCell edit:Nil];
        [bNom setButtonAction:@selector(simNominalAction)];
        [list addObject:bNom];

        PSSpecifier *bPS = [PSSpecifier preferenceSpecifierNamed:@"模拟省电模式"
                                                          target:self set:nil get:nil
                                                          detail:Nil cell:PSButtonCell edit:Nil];
        [bPS setButtonAction:@selector(simPowerSaveAction)];
        [list addObject:bPS];

        PSSpecifier *bHUD = [PSSpecifier preferenceSpecifierNamed:(gHUDWindow ? @"停止统计信息" : @"开始统计信息")
                                                           target:self set:nil get:nil
                                                           detail:Nil cell:PSButtonCell edit:Nil];
        [bHUD setButtonAction:@selector(toggleStatsHUDAction)];
        [list addObject:bHUD];

        // Group 5: 设置管理
        PSSpecifier *g5 = [PSSpecifier groupSpecifierWithName:@"设置管理"];
        [list addObject:g5];

        PSSpecifier *bExp = [PSSpecifier preferenceSpecifierNamed:@"导出配置"
                                                           target:self set:nil get:nil
                                                           detail:Nil cell:PSButtonCell edit:Nil];
        [bExp setButtonAction:@selector(exportConfigAction)];
        [list addObject:bExp];

        PSSpecifier *bRst = [PSSpecifier preferenceSpecifierNamed:@"重置设置"
                                                           target:self set:nil get:nil
                                                           detail:Nil cell:PSButtonCell edit:Nil];
        [bRst setButtonAction:@selector(resetConfigAction)];
        [list addObject:bRst];

        _specifiers = list;
    }
    return _specifiers;
}

- (void)showTip:(NSString *)title msg:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)missingAltListAlert {
    [self showTip:@"缺少依赖" msg:@"未加载 AltList.framework，无法打开应用选择列表。"];
}

- (void)toggleScopeAction {
    NSMutableDictionary *cfg = HUReadConfig();
    BOOL next = ![cfg[kHUKeySystemOnly] boolValue];
    cfg[kHUKeySystemOnly] = @(next);
    HUWriteConfig(cfg);
    [self reloadSpecifiers];
    [self showTip:@"已切换作用域" msg:next ? @"已设为仅系统进程（注销后生效）。" : @"已恢复为全局应用模式（注销后生效）。"];
}

- (void)refreshMetricsAction {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *e = HUReadECorePeakText();
        NSString *s = HUReadScreenText();
        NSString *b = HUReadBatteryText();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.ecoreText = e;
            self.screenText = s;
            self.batteryText = b;
            [self reloadSpecifiers];
        });
    });
}

- (void)simNominalAction {
    notify_post(kHUNotifySimNominal);
    [self showTip:@"模拟常温模式" msg:@"已发送 nominal 指令至 thermalmonitord，请等待 10~30 秒后刷新数据查看。"];
}

- (void)simPowerSaveAction {
    notify_post(kHUNotifySimPowerSave);
    [self showTip:@"模拟省电模式" msg:@"已发送省电降频指令至 thermalmonitord，请等待 10~30 秒后刷新数据查看。"];
}

- (void)handleHUDPan:(UIPanGestureRecognizer *)pan {
    if (!gHUDWindow) return;
    CGPoint t = [pan translationInView:gHUDWindow];
    gHUDWindow.center = CGPointMake(gHUDWindow.center.x + t.x, gHUDWindow.center.y + t.y);
    [pan setTranslation:CGPointZero inView:gHUDWindow];
}

- (void)updateHUDText {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *e = HUReadECorePeakText();
        NSString *s = HUReadScreenText();
        NSString *b = HUReadBatteryText();
        NSString *txt = [NSString stringWithFormat:@"小核: %@\n屏幕: %@\n电池: %@", e, s, b];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gHUDLabel) gHUDLabel.text = txt;
        });
    });
}

- (void)toggleStatsHUDAction {
    if (gHUDWindow) {
        [gHUDTimer invalidate];
        gHUDTimer = nil;
        gHUDWindow.hidden = YES;
        gHUDWindow = nil;
        gHUDLabel = nil;
        [self reloadSpecifiers];
        return;
    }

    UIWindowScene *activeScene = nil;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]] && sc.activationState == UISceneActivationStateForegroundActive) {
            activeScene = (UIWindowScene *)sc;
            break;
        }
    }
    CGRect frame = CGRectMake(16, 120, 210, 68);
    gHUDWindow = activeScene ? [[UIWindow alloc] initWithWindowScene:activeScene] : [[UIWindow alloc] initWithFrame:frame];
    gHUDWindow.frame = frame;
    gHUDWindow.windowLevel = UIWindowLevelStatusBar + 50.0;
    gHUDWindow.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.72];
    gHUDWindow.layer.cornerRadius = 10.0;
    gHUDWindow.clipsToBounds = YES;

    gHUDLabel = [[UILabel alloc] initWithFrame:CGRectInset(gHUDWindow.bounds, 8, 6)];
    gHUDLabel.numberOfLines = 3;
    gHUDLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];
    gHUDLabel.textColor = [UIColor whiteColor];
    gHUDLabel.text = @"正在采样...";
    [gHUDWindow addSubview:gHUDLabel];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleHUDPan:)];
    [gHUDWindow addGestureRecognizer:pan];
    gHUDWindow.hidden = NO;

    [self updateHUDText];
    gHUDTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(updateHUDText) userInfo:nil repeats:YES];
    [self reloadSpecifiers];
}

- (void)exportConfigAction {
    NSDictionary *cfg = HUReadConfig();
    NSData *json = [NSJSONSerialization dataWithJSONObject:cfg options:NSJSONWritingPrettyPrinted error:nil];
    if (!json) {
        [self showTip:@"导出失败" msg:@"无法序列化当前配置。"];
        return;
    }
    NSString *outPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"HelloUnified_config.json"];
    [json writeToFile:outPath atomically:YES];
    NSURL *url = [NSURL fileURLWithPath:outPath];
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = self.view;
    [self presentViewController:avc animated:YES completion:nil];
}

- (void)resetConfigAction {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"重置设置"
                                                                message:@"确认恢复全部设置项为默认值吗？"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"重置" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        HUSetCARenderDebugHUD(NO);
        HUWriteConfig(HUDefaultConfig());
        CFPreferencesSetAppValue((__bridge CFStringRef)kHUKeyExcludedApps,
                                 (__bridge CFPropertyListRef)@[],
                                 (__bridge CFStringRef)kHUPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kHUPrefsDomain);
        [self reloadSpecifiers];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)respringAction {
    pid_t pid = 0;
    NSString *sb = HUJBRootPath("/usr/bin/sbreload");
    if (access(sb.UTF8String, X_OK) == 0) {
        const char *args[] = { sb.UTF8String, NULL };
        posix_spawn(&pid, sb.UTF8String, NULL, NULL, (char *const *)args, environ);
        return;
    }
    NSString *ka = HUJBRootPath("/usr/bin/killall");
    const char *args[] = { ka.UTF8String, "-9", "SpringBoard", NULL };
    posix_spawn(&pid, ka.UTF8String, NULL, NULL, (char *const *)args, environ);
}

@end
