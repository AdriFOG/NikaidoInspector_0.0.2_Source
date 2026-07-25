#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "InspectorConfig.h"

#pragma mark - State

static BOOL NMHooksInstalled = NO;
static BOOL NMInterfaceShown = NO;
static NSMutableArray<NSDictionary *> *NMEvents = nil;
static NSMutableArray<NSDictionary *> *NMRendererSnapshots = nil;
static NSMutableArray<NSString *> *NMInstalledHooks = nil;
static NSString *NMJSONReportPath = nil;
static NSString *NMTextReportPath = nil;
static UIButton *NMExportButton = nil;

#pragma mark - UIKit helpers

static UIWindow *NMActiveWindow(void) {
    UIApplication *application = UIApplication.sharedApplication;

    for (UIScene *scene in application.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }

        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState != UISceneActivationStateForegroundActive &&
            windowScene.activationState != UISceneActivationStateForegroundInactive) {
            continue;
        }

        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow) {
                return window;
            }
        }

        for (UIWindow *window in windowScene.windows) {
            if (!window.hidden && window.alpha > 0.0 && window.windowLevel == UIWindowLevelNormal) {
                return window;
            }
        }
    }

    return nil;
}

static UIViewController *NMTopViewController(UIViewController *controller) {
    if (!controller) {
        return nil;
    }

    if (controller.presentedViewController) {
        return NMTopViewController(controller.presentedViewController);
    }

    if ([controller isKindOfClass:UINavigationController.class]) {
        UINavigationController *navigation = (UINavigationController *)controller;
        return NMTopViewController(navigation.visibleViewController ?: navigation.topViewController);
    }

    if ([controller isKindOfClass:UITabBarController.class]) {
        UITabBarController *tabs = (UITabBarController *)controller;
        return NMTopViewController(tabs.selectedViewController);
    }

    if ([controller isKindOfClass:UISplitViewController.class]) {
        UISplitViewController *split = (UISplitViewController *)controller;
        return NMTopViewController(split.viewControllers.lastObject);
    }

    return controller;
}

static NSString *NMISO8601Now(void) {
    NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
    return [formatter stringFromDate:[NSDate date]] ?: @"";
}

#pragma mark - Safe runtime reading

static id NMSafeValue(id object, NSString *key) {
    if (!object || key.length == 0) {
        return nil;
    }

    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id NMSafeInvokeObject(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0) {
        return nil;
    }

    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) {
        return nil;
    }

    id (*sendObject)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    @try {
        return sendObject(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *NMShortDescription(id object) {
    if (!object || object == NSNull.null) {
        return @"";
    }

    NSString *text = nil;
    @try {
        text = [object description];
    } @catch (__unused NSException *exception) {
        text = @"";
    }

    if (text.length > 600) {
        return [[text substringToIndex:600] stringByAppendingString:@"…"];
    }
    return text ?: @"";
}

static NSString *NMReadableFormattedString(id formattedString) {
    if (!formattedString) {
        return @"";
    }
    if ([formattedString isKindOfClass:NSString.class]) {
        return formattedString;
    }

    for (NSString *key in @[@"simpleText", @"string", @"text"]) {
        id value = NMSafeValue(formattedString, key);
        if ([value isKindOfClass:NSString.class] && [value length] > 0) {
            return value;
        }
    }

    id runs = NMSafeValue(formattedString, @"runsArray");
    if ([runs isKindOfClass:NSArray.class]) {
        NSMutableString *combined = [NSMutableString string];
        for (id run in (NSArray *)runs) {
            id text = NMSafeValue(run, @"text");
            if ([text isKindOfClass:NSString.class]) {
                [combined appendString:text];
            }
        }
        if (combined.length > 0) {
            return combined;
        }
    }

    return NMShortDescription(formattedString);
}

static id NMEffectiveItemRenderer(id candidate) {
    if (!candidate) {
        return nil;
    }

    NSString *className = NSStringFromClass([candidate class]);
    if ([className isEqualToString:@"YTIPivotBarItemRenderer"] ||
        [className isEqualToString:@"YTIPivotBarIconOnlyItemRenderer"]) {
        return candidate;
    }

    id renderer = NMSafeInvokeObject(candidate, @"yt_pivotBarItem");
    if (renderer) {
        return renderer;
    }

    renderer = NMSafeInvokeObject(candidate, @"pivotBarItemRenderer");
    if (renderer) {
        return renderer;
    }

    renderer = NMSafeValue(candidate, @"renderer");
    if (renderer) {
        return renderer;
    }

    renderer = NMSafeValue(candidate, @"iconOnlyItemRenderer");
    if (renderer) {
        return renderer;
    }

    return candidate;
}

static NSDictionary *NMSummaryForItem(id candidate) {
    id renderer = NMEffectiveItemRenderer(candidate);
    if (!renderer) {
        return @{ @"class": @"" };
    }

    id pivotIdentifier = NMSafeValue(renderer, @"pivotIdentifier");
    id targetId = NMSafeValue(renderer, @"targetId");
    id navigationType = NMSafeValue(renderer, @"navigationType");
    id disabled = NMSafeValue(renderer, @"isDisabled");
    id titleObject = NMSafeValue(renderer, @"title");
    id endpoint = NMSafeValue(renderer, @"navigationEndpoint");

    NSMutableDictionary *summary = [NSMutableDictionary dictionary];
    summary[@"sourceClass"] = NSStringFromClass([candidate class]) ?: @"";
    summary[@"rendererClass"] = NSStringFromClass([renderer class]) ?: @"";
    summary[@"pivotIdentifier"] = [pivotIdentifier isKindOfClass:NSString.class] ? pivotIdentifier : NMShortDescription(pivotIdentifier);
    summary[@"targetId"] = [targetId isKindOfClass:NSString.class] ? targetId : NMShortDescription(targetId);
    summary[@"title"] = NMReadableFormattedString(titleObject);
    summary[@"navigationType"] = navigationType ?: NSNull.null;
    summary[@"isDisabled"] = disabled ?: NSNull.null;
    summary[@"navigationEndpointClass"] = endpoint ? (NSStringFromClass([endpoint class]) ?: @"") : @"";
    return summary;
}

static NSArray<NSDictionary *> *NMItemsFromPivotRenderer(id renderer) {
    id items = NMSafeValue(renderer, @"itemsArray");
    if (![items isKindOfClass:NSArray.class]) {
        return @[];
    }

    NSMutableArray<NSDictionary *> *result = [NSMutableArray arrayWithCapacity:[items count]];
    NSInteger index = 0;
    for (id item in (NSArray *)items) {
        NSMutableDictionary *summary = [NMSummaryForItem(item) mutableCopy];
        summary[@"index"] = @(index++);
        [result addObject:summary];
    }
    return result;
}

#pragma mark - Report writing

static NSString *NMOutputDirectory(void) {
    NSString *cacheDirectory = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [cacheDirectory stringByAppendingPathComponent:@"NikaidoInspector"];
}

static NSDictionary *NMBuildLiveReport(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSArray *events = nil;
    NSArray *snapshots = nil;
    NSArray *hooks = nil;

    @synchronized (NMEvents) {
        events = [NMEvents copy] ?: @[];
        snapshots = [NMRendererSnapshots copy] ?: @[];
        hooks = [NMInstalledHooks copy] ?: @[];
    }

    return @{
        @"inspector": @{
            @"name": @"Nikaido Inspector",
            @"version": NMInspectorVersion,
            @"generatedAt": NMISO8601Now()
        },
        @"target": @{
            @"expectedBundleID": NMTargetBundleID,
            @"expectedYouTubeVersion": NMTargetYouTubeVersion,
            @"actualBundleID": bundle.bundleIdentifier ?: @"",
            @"actualShortVersion": [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
            @"actualBuildVersion": [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"",
            @"systemVersion": UIDevice.currentDevice.systemVersion ?: @""
        },
        @"capture": @{
            @"eventCount": @(events.count),
            @"rendererSnapshotCount": @(snapshots.count),
            @"hooksInstalled": hooks
        },
        @"rendererSnapshots": snapshots,
        @"events": events
    };
}

static NSString *NMTextForLiveReport(NSDictionary *report) {
    NSDictionary *target = report[@"target"];
    NSDictionary *capture = report[@"capture"];
    NSMutableString *text = [NSMutableString string];

    [text appendFormat:@"Nikaido Inspector %@ — eventos de PivotBar\n", NMInspectorVersion];
    [text appendString:@"================================================\n"];
    [text appendFormat:@"Generado: %@\n", report[@"inspector"][@"generatedAt"]];
    [text appendFormat:@"Bundle: %@\n", target[@"actualBundleID"]];
    [text appendFormat:@"YouTube: %@ (%@)\n", target[@"actualShortVersion"], target[@"actualBuildVersion"]];
    [text appendFormat:@"iOS: %@\n", target[@"systemVersion"]];
    [text appendFormat:@"Eventos: %@\n", capture[@"eventCount"]];
    [text appendFormat:@"Snapshots del renderer: %@\n", capture[@"rendererSnapshotCount"]];
    [text appendFormat:@"Hooks: %@\n\n", [capture[@"hooksInstalled"] componentsJoinedByString:@", "]];

    [text appendString:@"===== PESTAÑAS OBSERVADAS =====\n"];
    NSInteger snapshotIndex = 0;
    for (NSDictionary *snapshot in report[@"rendererSnapshots"]) {
        [text appendFormat:@"\nSnapshot %ld — %@\n", (long)++snapshotIndex, snapshot[@"timestamp"] ?: @""];
        for (NSDictionary *item in snapshot[@"items"]) {
            [text appendFormat:@"  [%@] id=%@ | title=%@ | target=%@ | class=%@\n",
             item[@"index"] ?: @"?",
             item[@"pivotIdentifier"] ?: @"",
             item[@"title"] ?: @"",
             item[@"targetId"] ?: @"",
             item[@"rendererClass"] ?: @""];
        }
    }

    [text appendString:@"\n===== EVENTOS =====\n"];
    for (NSDictionary *event in report[@"events"]) {
        [text appendFormat:@"\n#%@ %@\n", event[@"sequence"] ?: @"?", event[@"timestamp"] ?: @""];
        [text appendFormat:@"  Hook: %@\n", event[@"hook"] ?: @""];
        [text appendFormat:@"  Clase: %@\n", event[@"objectClass"] ?: @""];
        [text appendFormat:@"  Selected antes: %@\n", event[@"selectedBefore"] ?: @""];
        [text appendFormat:@"  Selected después: %@\n", event[@"selectedAfter"] ?: @""];
        NSDictionary *item = event[@"item"];
        if ([item isKindOfClass:NSDictionary.class]) {
            [text appendFormat:@"  Item: id=%@ | title=%@ | target=%@ | class=%@\n",
             item[@"pivotIdentifier"] ?: @"",
             item[@"title"] ?: @"",
             item[@"targetId"] ?: @"",
             item[@"rendererClass"] ?: @""];
        }
        NSString *requested = event[@"requestedPivotIdentifier"];
        if (requested.length > 0) {
            [text appendFormat:@"  Identificador solicitado: %@\n", requested];
        }
    }

    return text;
}

static NSArray<NSURL *> *NMWriteLiveReport(NSError **error) {
    NSString *directory = NMOutputDirectory();
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error]) {
        return @[];
    }

    NSDictionary *report = NMBuildLiveReport();
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:error];
    if (!jsonData) {
        return @[];
    }

    NMJSONReportPath = [directory stringByAppendingPathComponent:@"NikaidoPivotEvents.json"];
    NMTextReportPath = [directory stringByAppendingPathComponent:@"NikaidoPivotEvents.txt"];

    if (![jsonData writeToFile:NMJSONReportPath options:NSDataWritingAtomic error:error]) {
        return @[];
    }

    NSString *text = NMTextForLiveReport(report);
    if (![text writeToFile:NMTextReportPath atomically:YES encoding:NSUTF8StringEncoding error:error]) {
        return @[];
    }

    return @[
        [NSURL fileURLWithPath:NMTextReportPath],
        [NSURL fileURLWithPath:NMJSONReportPath]
    ];
}

static void NMPersistReport(void) {
    NSError *error = nil;
    (void)NMWriteLiveReport(&error);
    if (error) {
        NSLog(@"[NikaidoInspector] No se pudo persistir el reporte: %@", error);
    }
}

static NSString *NMSelectedIdentifier(id object) {
    id selected = NMSafeValue(object, @"selectedPivotIdentifier");
    if ([selected isKindOfClass:NSString.class]) {
        return selected;
    }
    return NMShortDescription(selected);
}

static void NMRecordRendererSnapshot(id renderer, NSString *source) {
    if (!renderer) {
        return;
    }

    NSArray<NSDictionary *> *items = NMItemsFromPivotRenderer(renderer);
    NSDictionary *snapshot = @{
        @"timestamp": NMISO8601Now(),
        @"source": source ?: @"",
        @"rendererClass": NSStringFromClass([renderer class]) ?: @"",
        @"itemCount": @(items.count),
        @"items": items
    };

    @synchronized (NMEvents) {
        [NMRendererSnapshots addObject:snapshot];
    }
    NMPersistReport();
}

static void NMRecordEvent(NSString *hook,
                          id object,
                          id item,
                          NSString *requestedIdentifier,
                          NSString *selectedBefore,
                          NSString *selectedAfter) {
    NSMutableDictionary *event = [NSMutableDictionary dictionary];
    @synchronized (NMEvents) {
        event[@"sequence"] = @(NMEvents.count + 1);
    }
    event[@"timestamp"] = NMISO8601Now();
    event[@"hook"] = hook ?: @"";
    event[@"objectClass"] = object ? (NSStringFromClass([object class]) ?: @"") : @"";
    event[@"selectedBefore"] = selectedBefore ?: @"";
    event[@"selectedAfter"] = selectedAfter ?: @"";
    event[@"requestedPivotIdentifier"] = requestedIdentifier ?: @"";
    if (item) {
        event[@"item"] = NMSummaryForItem(item);
    }

    @synchronized (NMEvents) {
        [NMEvents addObject:event];
    }

    NSLog(@"[NikaidoInspector] %@ | requested=%@ | before=%@ | after=%@ | item=%@",
          hook, requestedIdentifier ?: @"", selectedBefore ?: @"", selectedAfter ?: @"", event[@"item"] ?: @{});
    NMPersistReport();
}

#pragma mark - Hook implementations

typedef void (*NMVoidObjectIMP)(id, SEL, id);
typedef void (*NMVoidTwoObjectsIMP)(id, SEL, id, id);
typedef void (*NMVoidTwoObjectsBoolIMP)(id, SEL, id, id, BOOL);
typedef void (*NMVoidNoArgumentsIMP)(id, SEL);

static NMVoidObjectIMP NMOriginalVCSetRenderer = NULL;
static NMVoidObjectIMP NMOriginalVCDidTapRenderer = NULL;
static NMVoidObjectIMP NMOriginalVCSelectIdentifier = NULL;
static NMVoidObjectIMP NMOriginalVCSetSelectedIdentifier = NULL;
static NMVoidObjectIMP NMOriginalVCUpdateSelectedIdentifier = NULL;
static NMVoidObjectIMP NMOriginalAppDidTapRenderer = NULL;
static NMVoidTwoObjectsIMP NMOriginalAppDelegateDidTapRenderer = NULL;
static NMVoidTwoObjectsBoolIMP NMOriginalAppDidTapPivotItem = NULL;
static NMVoidObjectIMP NMOriginalViewSelectIdentifier = NULL;
static NMVoidNoArgumentsIMP NMOriginalItemDidTapButton = NULL;

static void NMHookVCSetRenderer(id self, SEL selector, id renderer) {
    if (NMOriginalVCSetRenderer) {
        NMOriginalVCSetRenderer(self, selector, renderer);
    }
    NMRecordRendererSnapshot(renderer, @"YTPivotBarViewController setRenderer:");
}

static void NMHookVCDidTapRenderer(id self, SEL selector, id renderer) {
    NSString *before = NMSelectedIdentifier(self);
    if (NMOriginalVCDidTapRenderer) {
        NMOriginalVCDidTapRenderer(self, selector, renderer);
    }
    NMRecordEvent(@"YTPivotBarViewController didTapItemWithRenderer:", self, renderer, @"", before, NMSelectedIdentifier(self));
}

static void NMHookVCSelectIdentifier(id self, SEL selector, id identifier) {
    NSString *before = NMSelectedIdentifier(self);
    if (NMOriginalVCSelectIdentifier) {
        NMOriginalVCSelectIdentifier(self, selector, identifier);
    }
    NMRecordEvent(@"YTPivotBarViewController selectItemWithPivotIdentifier:", self, nil, NMShortDescription(identifier), before, NMSelectedIdentifier(self));
}

static void NMHookVCSetSelectedIdentifier(id self, SEL selector, id identifier) {
    NSString *before = NMSelectedIdentifier(self);
    if (NMOriginalVCSetSelectedIdentifier) {
        NMOriginalVCSetSelectedIdentifier(self, selector, identifier);
    }
    NMRecordEvent(@"YTPivotBarViewController setSelectedPivotIdentifier:", self, nil, NMShortDescription(identifier), before, NMSelectedIdentifier(self));
}

static void NMHookVCUpdateSelectedIdentifier(id self, SEL selector, id identifier) {
    NSString *before = NMSelectedIdentifier(self);
    if (NMOriginalVCUpdateSelectedIdentifier) {
        NMOriginalVCUpdateSelectedIdentifier(self, selector, identifier);
    }
    NMRecordEvent(@"YTPivotBarViewController updateViewsWithSelectedPivotIdentifier:", self, nil, NMShortDescription(identifier), before, NMSelectedIdentifier(self));
}

static void NMHookAppDidTapRenderer(id self, SEL selector, id renderer) {
    if (NMOriginalAppDidTapRenderer) {
        NMOriginalAppDidTapRenderer(self, selector, renderer);
    }
    NMRecordEvent(@"YTAppPivotBarController didTapItemWithRenderer:", self, renderer, @"", @"", @"");
}

static void NMHookAppDelegateDidTapRenderer(id self, SEL selector, id pivotViewController, id renderer) {
    NSString *before = NMSelectedIdentifier(pivotViewController);
    if (NMOriginalAppDelegateDidTapRenderer) {
        NMOriginalAppDelegateDidTapRenderer(self, selector, pivotViewController, renderer);
    }
    NMRecordEvent(@"YTAppPivotBarController pivotBarViewController:didTapItemWithRenderer:", pivotViewController, renderer, @"", before, NMSelectedIdentifier(pivotViewController));
}

static void NMHookAppDidTapPivotItem(id self, SEL selector, id item, id viewControllers, BOOL animated) {
    if (NMOriginalAppDidTapPivotItem) {
        NMOriginalAppDidTapPivotItem(self, selector, item, viewControllers, animated);
    }
    NMRecordEvent(@"YTAppPivotBarController didTapPivotBarItem:withViewControllers:animated:", self, item, @"", @"", @"");
}

static void NMHookViewSelectIdentifier(id self, SEL selector, id identifier) {
    if (NMOriginalViewSelectIdentifier) {
        NMOriginalViewSelectIdentifier(self, selector, identifier);
    }
    NMRecordEvent(@"YTPivotBarView selectItemWithPivotIdentifier:", self, nil, NMShortDescription(identifier), @"", @"");
}

static void NMHookItemDidTapButton(id self, SEL selector) {
    id renderer = NMSafeValue(self, @"renderer") ?: NMSafeValue(self, @"iconOnlyItemRenderer");
    NMRecordEvent(@"YTPivotBarItemView didTapButton", self, renderer, @"", @"", @"");
    if (NMOriginalItemDidTapButton) {
        NMOriginalItemDidTapButton(self, selector);
    }
}

#pragma mark - Hook installation

static BOOL NMInstallVoidObjectHook(NSString *className,
                                    NSString *selectorName,
                                    IMP replacement,
                                    NMVoidObjectIMP *original) {
    Class cls = objc_getClass(className.UTF8String);
    Method method = cls ? class_getInstanceMethod(cls, NSSelectorFromString(selectorName)) : NULL;
    if (!method) {
        return NO;
    }

    *original = (NMVoidObjectIMP)method_getImplementation(method);
    method_setImplementation(method, replacement);
    [NMInstalledHooks addObject:[NSString stringWithFormat:@"%@ %@", className, selectorName]];
    return YES;
}

static BOOL NMInstallVoidTwoObjectsHook(NSString *className,
                                        NSString *selectorName,
                                        IMP replacement,
                                        NMVoidTwoObjectsIMP *original) {
    Class cls = objc_getClass(className.UTF8String);
    Method method = cls ? class_getInstanceMethod(cls, NSSelectorFromString(selectorName)) : NULL;
    if (!method) {
        return NO;
    }

    *original = (NMVoidTwoObjectsIMP)method_getImplementation(method);
    method_setImplementation(method, replacement);
    [NMInstalledHooks addObject:[NSString stringWithFormat:@"%@ %@", className, selectorName]];
    return YES;
}

static BOOL NMInstallVoidTwoObjectsBoolHook(NSString *className,
                                            NSString *selectorName,
                                            IMP replacement,
                                            NMVoidTwoObjectsBoolIMP *original) {
    Class cls = objc_getClass(className.UTF8String);
    Method method = cls ? class_getInstanceMethod(cls, NSSelectorFromString(selectorName)) : NULL;
    if (!method) {
        return NO;
    }

    *original = (NMVoidTwoObjectsBoolIMP)method_getImplementation(method);
    method_setImplementation(method, replacement);
    [NMInstalledHooks addObject:[NSString stringWithFormat:@"%@ %@", className, selectorName]];
    return YES;
}

static BOOL NMInstallVoidNoArgumentsHook(NSString *className,
                                         NSString *selectorName,
                                         IMP replacement,
                                         NMVoidNoArgumentsIMP *original) {
    Class cls = objc_getClass(className.UTF8String);
    Method method = cls ? class_getInstanceMethod(cls, NSSelectorFromString(selectorName)) : NULL;
    if (!method) {
        return NO;
    }

    *original = (NMVoidNoArgumentsIMP)method_getImplementation(method);
    method_setImplementation(method, replacement);
    [NMInstalledHooks addObject:[NSString stringWithFormat:@"%@ %@", className, selectorName]];
    return YES;
}

static BOOL NMInstallHooks(void) {
    if (NMHooksInstalled) {
        return YES;
    }

    NSUInteger installedBefore = NMInstalledHooks.count;
    NMInstallVoidObjectHook(@"YTPivotBarViewController", @"setRenderer:", (IMP)NMHookVCSetRenderer, &NMOriginalVCSetRenderer);
    NMInstallVoidObjectHook(@"YTPivotBarViewController", @"didTapItemWithRenderer:", (IMP)NMHookVCDidTapRenderer, &NMOriginalVCDidTapRenderer);
    NMInstallVoidObjectHook(@"YTPivotBarViewController", @"selectItemWithPivotIdentifier:", (IMP)NMHookVCSelectIdentifier, &NMOriginalVCSelectIdentifier);
    NMInstallVoidObjectHook(@"YTPivotBarViewController", @"setSelectedPivotIdentifier:", (IMP)NMHookVCSetSelectedIdentifier, &NMOriginalVCSetSelectedIdentifier);
    NMInstallVoidObjectHook(@"YTPivotBarViewController", @"updateViewsWithSelectedPivotIdentifier:", (IMP)NMHookVCUpdateSelectedIdentifier, &NMOriginalVCUpdateSelectedIdentifier);
    NMInstallVoidObjectHook(@"YTAppPivotBarController", @"didTapItemWithRenderer:", (IMP)NMHookAppDidTapRenderer, &NMOriginalAppDidTapRenderer);
    NMInstallVoidTwoObjectsHook(@"YTAppPivotBarController", @"pivotBarViewController:didTapItemWithRenderer:", (IMP)NMHookAppDelegateDidTapRenderer, &NMOriginalAppDelegateDidTapRenderer);
    NMInstallVoidTwoObjectsBoolHook(@"YTAppPivotBarController", @"didTapPivotBarItem:withViewControllers:animated:", (IMP)NMHookAppDidTapPivotItem, &NMOriginalAppDidTapPivotItem);
    NMInstallVoidObjectHook(@"YTPivotBarView", @"selectItemWithPivotIdentifier:", (IMP)NMHookViewSelectIdentifier, &NMOriginalViewSelectIdentifier);
    NMInstallVoidNoArgumentsHook(@"YTPivotBarItemView", @"didTapButton", (IMP)NMHookItemDidTapButton, &NMOriginalItemDidTapButton);

    NMHooksInstalled = (NMInstalledHooks.count > installedBefore);
    NSLog(@"[NikaidoInspector] Hooks instalados: %@", NMInstalledHooks);
    NMPersistReport();
    return NMHooksInstalled;
}

#pragma mark - Export UI

static void NMPresentShareSheet(UIViewController *presenter, NSArray<NSURL *> *files) {
    if (!presenter || files.count == 0) {
        return;
    }

    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:files applicationActivities:nil];
    UIPopoverPresentationController *popover = share.popoverPresentationController;
    if (popover) {
        popover.sourceView = presenter.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1.0, 1.0);
        popover.permittedArrowDirections = 0;
    }
    [presenter presentViewController:share animated:YES completion:nil];
}

static void NMExportReports(void) {
    NSError *error = nil;
    NSArray<NSURL *> *files = NMWriteLiveReport(&error);
    UIViewController *presenter = NMTopViewController(NMActiveWindow().rootViewController);
    if (!presenter) {
        return;
    }

    if (error || files.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Nikaido Inspector: error"
                                                                       message:error.localizedDescription ?: @"No se pudo generar el reporte."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cerrar" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }

    NMPresentShareSheet(presenter, files);
}

static void NMAddExportButton(void) {
    UIWindow *window = NMActiveWindow();
    if (!window) {
        return;
    }

    if (NMExportButton.superview != window) {
        [NMExportButton removeFromSuperview];

        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(10.0, MAX(window.safeAreaInsets.top + 6.0, 16.0), 42.0, 42.0);
        button.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        button.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
        button.layer.cornerRadius = 21.0;
        button.layer.borderWidth = 1.0;
        button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        button.accessibilityLabel = @"Exportar reporte de Nikaido Inspector";
        button.titleLabel.font = [UIFont boldSystemFontOfSize:18.0];
        [button setTitle:@"N" forState:UIControlStateNormal];
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [button addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            NMExportReports();
        }] forControlEvents:UIControlEventTouchUpInside];

        [window addSubview:button];
        NMExportButton = button;
    }
}

static void NMShowInstructions(void) {
    if (NMInterfaceShown) {
        NMAddExportButton();
        return;
    }
    NMInterfaceShown = YES;

    NMAddExportButton();
    UIViewController *presenter = NMTopViewController(NMActiveWindow().rootViewController);
    if (!presenter) {
        return;
    }

    NSString *message = @"Cierra esta alerta y toca una vez Inicio, Shorts, Suscripciones y Tú. Después pulsa el botón N de la esquina para compartir NikaidoPivotEvents.txt y .json.";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Nikaido Inspector 0.0.2 activo"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Comenzar captura" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void NMScheduleInterface(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NMInterfaceDelaySeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!NMHooksInstalled) {
            (void)NMInstallHooks();
        }
        NMShowInstructions();
    });
}

__attribute__((constructor))
static void NMInspectorEntryPoint(void) {
    @autoreleasepool {
        NMEvents = [NSMutableArray array];
        NMRendererSnapshots = [NSMutableArray array];
        NMInstalledHooks = [NSMutableArray array];

        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        if (![bundleID isEqualToString:NMTargetBundleID]) {
            return;
        }

        (void)NMInstallHooks();
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(__unused NSNotification *notification) {
                NMScheduleInterface();
            }];

            if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
                NMScheduleInterface();
            }
        });
    }
}
