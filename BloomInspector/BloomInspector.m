#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <sys/stat.h>
#import <stdatomic.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <math.h>
#import <stdbool.h>

static NSString *reportPath;
static NSString *homePath;
static os_unfair_lock logLock = OS_UNFAIR_LOCK_INIT;
static _Thread_local BOOL insideLog;
static _Atomic unsigned dateCount;
static const off_t maxLog = 2 * 1024 * 1024;
static IMP oldDate, oldRemovePath, oldRemoveURL, oldSet, oldTask, oldGet, oldDateInterval, oldDateSinceNow;
static _Atomic unsigned guestDateCount, prefReadCount;
static NSString *guestBundlePath;
static NSString *guestExecutable;
static _Atomic bool inventoryRunning;
static const unsigned maxDateEvents=180;
static NSString *scopePath(NSString *p) {
    if (![p isKindOfClass:NSString.class]) return @"unknown";
    NSString *s = p.stringByStandardizingPath;
    if ([s hasPrefix:[homePath stringByAppendingString:@"/"]]) {
        NSString *relative = [s substringFromIndex:homePath.length+1];
        return relative.length > 300 ? [relative substringToIndex:300] : relative;
    }
    return @"outside-data-container";
}
static void record(NSString *kind, NSDictionary *details) {
    if (insideLog || !reportPath) return;
    int savedErrno = errno;
    insideLog = YES;
    @try {
        NSMutableDictionary *event = [details mutableCopy];
        event[@"event"] = kind;
        event[@"uptime"] = @(NSProcessInfo.processInfo.systemUptime);
        NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
        if (data) {
            NSMutableData *line = [data mutableCopy];
            [line appendBytes:"\n" length:1];
            os_unfair_lock_lock(&logLock);
            int fd = open(reportPath.fileSystemRepresentation, O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW, 0600);
            if (fd >= 0) {
                struct stat st;
                if (fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_size+(off_t)data.length+1 <= maxLog) {
                    const uint8_t *ptr=line.bytes;
                    size_t left=line.length;
                    while (left) {
                        ssize_t n=write(fd,ptr,left);
                        if (n<0 && errno==EINTR) continue;
                        if (n<=0) break;
                        ptr+=n; left-=(size_t)n;
                    }
                }
                close(fd);
            }
            os_unfair_lock_unlock(&logLock);
        }
    } @catch (__unused NSException *e) {}
    insideLog = NO;
    errno = savedErrno;
}
// Return only frames belonging to the selected guest bundle. No system addresses.
static NSArray *guestFrames(void) {
    if (insideLog || !guestBundlePath.length) return @[];
    insideLog=YES;
    NSMutableArray *out=[NSMutableArray array];
    @try {
        NSArray<NSNumber *> *addresses=NSThread.callStackReturnAddresses;
        for(NSUInteger i=2;i<MIN(addresses.count,24);i++){
            uintptr_t p=(uintptr_t)addresses[i].unsignedLongLongValue;
            Dl_info info={0};
            if(!dladdr((void*)p,&info)||!info.dli_fname||!info.dli_fbase) continue;
            NSString *image=[NSString stringWithUTF8String:info.dli_fname];
            if(![image hasPrefix:[guestBundlePath stringByAppendingString:@"/"]] &&
               ![image isEqualToString:guestExecutable]) continue;
            if([image.lastPathComponent hasPrefix:@"BloomInspector"]) continue;
            [out addObject:@{@"image":image.lastPathComponent ?: @"unknown",@"offset":@((unsigned long long)(p-(uintptr_t)info.dli_fbase))}];
            if(out.count>=8)break;
        }
    } @catch(__unused NSException *e) {}
    insideLog=NO;
    return out;
}
static NSArray *frames(void) { return guestFrames(); }
static void observeDate(NSString *kind) {
    if(insideLog)return;
    unsigned n=atomic_fetch_add_explicit(&dateCount,1,memory_order_relaxed);
    if(n>6000 && n%32!=0)return;
    if(atomic_load_explicit(&guestDateCount,memory_order_relaxed)>=maxDateEvents)return;
    NSArray *stack=guestFrames();
    if(!stack.count)return;
    unsigned k=atomic_fetch_add_explicit(&guestDateCount,1,memory_order_relaxed);
    if(k<maxDateEvents)record(@"guest_date",@{@"api":kind,@"stack":stack,@"count":@(k+1)});
}
static id hookDate(id self, SEL cmd) {
    id result=((id(*)(id,SEL))oldDate)(self,cmd);
    observeDate(@"+NSDate.date");
    return result;
}
static id hookDateInterval(id self, SEL cmd, NSTimeInterval t) {
    id result=((id(*)(id,SEL,NSTimeInterval))oldDateInterval)(self,cmd,t);
    observeDate(@"+NSDate.dateWithTimeIntervalSince1970:");
    return result;
}
static NSTimeInterval hookDateSinceNow(id self, SEL cmd) {
    NSTimeInterval result=((NSTimeInterval(*)(id,SEL))oldDateSinceNow)(self,cmd);
    observeDate(@"-NSDate.timeIntervalSinceNow");
    return result;
}
static BOOL hookRemovePath(id self, SEL cmd, NSString *path, NSError **error) {
    record(@"remove_path_attempt",@{@"path":scopePath(path),@"stack":frames()});
    BOOL ok=((BOOL(*)(id,SEL,NSString*,NSError**))oldRemovePath)(self,cmd,path,error);
    record(@"remove_path_result",@{@"path":scopePath(path),@"success":@(ok)});
    return ok;
}
static BOOL hookRemoveURL(id self, SEL cmd, NSURL *url, NSError **error) {
    record(@"remove_url_attempt",@{@"path":scopePath(url.path),@"stack":frames()});
    BOOL ok=((BOOL(*)(id,SEL,NSURL*,NSError**))oldRemoveURL)(self,cmd,url,error);
    record(@"remove_url_result",@{@"path":scopePath(url.path),@"success":@(ok)});
    return ok;
}
static NSString *dateCategory(NSString *key) {
    if(![key isKindOfClass:NSString.class]||key.length>180)return nil;
    NSString *s=key.lowercaseString;
    for(NSString *term in @[@"expir",@"trial",@"deadline",@"install",@"firstlaunch",@"first_launch",@"alpha",@"validuntil",@"valid_until",@"timestamp",@"createdat",@"created_at",@"starttime",@"start_time"])if([s containsString:term])return term;
    return nil;
}
static void observePreference(NSString *operation, NSString *key, id value) {
    if(insideLog)return;
    NSString *category=dateCategory(key);
    if(!category || atomic_load_explicit(&prefReadCount,memory_order_relaxed)>=120)return;
    NSArray *stack=guestFrames();
    if(!stack.count)return;
    unsigned n=atomic_fetch_add_explicit(&prefReadCount,1,memory_order_relaxed);
    if(n>=120)return;
    // Do not collect values, credentials or arbitrary preference names.
    NSString *type=value ? NSStringFromClass([value class]) : @"nil";
    record(@"guest_preference",@{@"operation":operation,@"category":category,@"value_type":type,@"stack":stack});
}
static void hookSet(id self, SEL cmd, id value, NSString *key) {
    observePreference(@"write",key,value);
    ((void(*)(id,SEL,id,NSString*))oldSet)(self,cmd,value,key);
}
static id hookGet(id self, SEL cmd, NSString *key) {
    id value=((id(*)(id,SEL,NSString*))oldGet)(self,cmd,key);
    observePreference(@"read",key,value);
    return value;
}
static NSURLSessionDataTask *hookTask(id self, SEL cmd, NSURLRequest *request, void (^completion)(NSData*,NSURLResponse*,NSError*)) {
    NSString *host=request.URL.host;
    if (!insideLog && host.length) { NSArray *stack=guestFrames(); if(stack.count)record(@"request_created",@{@"host":host,@"stack":stack}); }
    return ((id(*)(id,SEL,id,id))oldTask)(self,cmd,request,completion);
}
static BOOL install(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method m=class_getInstanceMethod(cls,selector);
    if (!m) return NO;
    *original=method_getImplementation(m);
    if (!class_addMethod(cls,selector,replacement,method_getTypeEncoding(m))) {
        method_setImplementation(m,replacement);
    }
    return YES;
}
static BOOL running = NO;
static UIButton *inspectorButton;
static NSString *targetBundle(void) {
    NSString *bundle=NSBundle.mainBundle.bundleIdentifier ?: @"";
    NSString *lower=bundle.lowercaseString;
    if (![lower isEqualToString:@"app.twoyi"]) return nil;
    return bundle;
}
static NSString *markerPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/BloomInspector.enable"];
}
// Main-thread only. Install once, after guest identification and user consent.
static BOOL activate(void) {
    if (running) return YES;
    NSString *bundle=targetBundle();
    if (!bundle) return NO;
    homePath=[NSHomeDirectory() copy];
    guestBundlePath=[NSBundle.mainBundle.bundlePath copy];
    guestExecutable=[NSBundle.mainBundle.executablePath copy];
    NSString *docs=[homePath stringByAppendingPathComponent:@"Documents"];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSString *candidate=[docs stringByAppendingPathComponent:@"BloomInspector-alpha3.jsonl"];
    int fd=open(candidate.fileSystemRepresentation,O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW,0600);
    if(fd<0) return NO;
    struct stat st;
    BOOL valid=fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_size<maxLog;
    close(fd);
    if(!valid) return NO;
    reportPath=[candidate copy];
    BOOL d=install(object_getClass(NSDate.class),@selector(date),(IMP)hookDate,&oldDate);
    BOOL di=install(object_getClass(NSDate.class),@selector(dateWithTimeIntervalSince1970:),(IMP)hookDateInterval,&oldDateInterval);
    BOOL dn=install(NSDate.class,@selector(timeIntervalSinceNow),(IMP)hookDateSinceNow,&oldDateSinceNow);
    BOOL g=install(NSUserDefaults.class,@selector(objectForKey:),(IMP)hookGet,&oldGet);
    BOOL p=install(NSFileManager.class,@selector(removeItemAtPath:error:),(IMP)hookRemovePath,&oldRemovePath);
    BOOL u=install(NSFileManager.class,@selector(removeItemAtURL:error:),(IMP)hookRemoveURL,&oldRemoveURL);
    BOOL s=install(NSUserDefaults.class,@selector(setObject:forKey:),(IMP)hookSet,&oldSet);
    BOOL n=install(NSURLSession.class,@selector(dataTaskWithRequest:completionHandler:),(IMP)hookTask,&oldTask);
    running=d||di||dn||g||p||u||s||n;
    record(@"started",@{@"bundle":bundle,@"version":@"0.1.0-alpha.3",@"date":@(d),@"dateInterval":@(di),@"dateSinceNow":@(dn),@"removePath":@(p),@"removeURL":@(u),@"preferences":@(s),@"preferenceRead":@(g),@"network":@(n)});
    return running;
}
// Metadata only: no file contents, no recursive following of symlinks.
static void inventory(void) {
    if(!running || atomic_exchange_explicit(&inventoryRunning,true,memory_order_relaxed))return;
    // dyld enumeration is a snapshot of current loaded images; no patching native imports.
    NSMutableArray *images=[NSMutableArray array];
    uint32_t total=MIN(_dyld_image_count(),4096u);
    for(uint32_t i=0;i<total && images.count<120;i++){
        const char *p=_dyld_get_image_name(i);
        if(!p)continue;
        NSString *image=[NSString stringWithUTF8String:p];
        if([image hasPrefix:[guestBundlePath stringByAppendingString:@"/"]] || [image isEqualToString:guestExecutable]){
            [images addObject:image.lastPathComponent ?: @"unknown"];
        }
    }
    record(@"guest_images",@{@"images":images,@"dyld_snapshot":@(total)});
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        @autoreleasepool {
            @try {
                NSFileManager *fm=[NSFileManager new];
                NSArray *keys=@[NSURLIsRegularFileKey,NSURLIsDirectoryKey,NSURLIsSymbolicLinkKey,NSURLFileSizeKey];
                NSMutableArray *large=[NSMutableArray array];
                NSUInteger visited=0;
                BOOL capped=NO;
                // Only own sandbox roots; exclude temp, preferences and symlink trees.
                for(NSString *root in @[@"Documents",@"Library/Application Support",@"Library/Caches"]){
                    NSString *p=[homePath stringByAppendingPathComponent:root];
                    NSString *resolved=p.stringByResolvingSymlinksInPath;
                    if(![resolved hasPrefix:[homePath.stringByResolvingSymlinksInPath stringByAppendingString:@"/"]])continue;
                    NSDirectoryEnumerator *it=[fm enumeratorAtURL:[NSURL fileURLWithPath:p isDirectory:YES] includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:^BOOL(__unused NSURL *url,__unused NSError *error){return YES;}];
                    for(NSURL *url in it){
                        if(++visited>12000){capped=YES;break;}
                        NSDictionary *v=[url resourceValuesForKeys:keys error:nil];
                        if([v[NSURLIsSymbolicLinkKey] boolValue]){[it skipDescendants];continue;}
                        if(![v[NSURLIsRegularFileKey] boolValue])continue;
                        unsigned long long size=[v[NSURLFileSizeKey] unsignedLongLongValue];
                        if(size<8ull*1024*1024)continue;
                        if(large.count>=120){capped=YES;break;}
                        NSString *relative=scopePath(url.path);
                        if(![relative isEqualToString:@"outside-data-container"])[large addObject:@{@"path":relative,@"bytes":@(size)}];
                    }
                    if(capped)break;
                }
                [large sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [b[@"bytes"] compare:a[@"bytes"]];}];
                record(@"storage_inventory",@{@"files":large,@"visited":@(visited),@"capped":@(capped),@"minimum_bytes":@(8*1024*1024)});
            } @catch(__unused NSException *e) { record(@"inventory_error",@{}); }
            atomic_store_explicit(&inventoryRunning,false,memory_order_relaxed);
        }
    });
}
static UIWindow *guestWindow(void) {
    for(UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
        for(UIWindow *w in ((UIWindowScene*)scene).windows) if(w.isKeyWindow && !w.hidden && w.rootViewController) return w;
    }
    return nil;
}
static UIViewController *presenter(void) {
    UIViewController *vc=guestWindow().rootViewController;
    while(vc) {
        if(vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc=vc.presentedViewController;
        else if([vc isKindOfClass:UINavigationController.class] && ((UINavigationController*)vc).visibleViewController!=vc) {
            UIViewController *next=((UINavigationController*)vc).visibleViewController; if(!next) break; vc=next;
        } else if([vc isKindOfClass:UITabBarController.class] && ((UITabBarController*)vc).selectedViewController!=vc) {
            UIViewController *next=((UITabBarController*)vc).selectedViewController; if(!next) break; vc=next;
        } else break;
    }
    return vc;
}
static void refreshButton(void) {
    inspectorButton.backgroundColor=running ? UIColor.systemGreenColor : UIColor.systemBlueColor;
    inspectorButton.accessibilityLabel=running ? @"BloomInspector activo" : @"Activar BloomInspector";
}
@interface BIControl : NSObject
- (void)openPanel;
@end
@implementation BIControl
- (void)openPanel {
    UIViewController *vc=presenter();
    if(!vc || [vc isKindOfClass:UIAlertController.class]) return;
    NSString *summary=running ? @"Diagnóstico activo. Solo observa. Revisa el reporte antes de compartirlo." : @"Tweak cargado. Activa el diagnóstico solo en esta app. No cambia fechas ni bloquea borrados.";
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"BloomInspector Alpha 3" message:summary preferredStyle:UIAlertControllerStyleAlert];
    if(!running) {
        [a addAction:[UIAlertAction actionWithTitle:@"Activar diagnóstico" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            BOOL ok=activate();
            if(ok) [targetBundle() writeToFile:markerPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
            refreshButton();
            if(ok) inventory();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                UIViewController *p=presenter();
                if(!p || [p isKindOfClass:UIAlertController.class]) return;
                UIAlertController *notice=[UIAlertController alertControllerWithTitle:ok?@"BloomInspector activado":@"No se pudo activar" message:ok?@"La bolita verde indica que se está registrando.":@"Revisa el contenedor y el espacio del reporte." preferredStyle:UIAlertControllerStyleAlert];
                [notice addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [p presentViewController:notice animated:YES completion:nil];
            });
        }]];
    } else {
        [a addAction:[UIAlertAction actionWithTitle:@"Escanear archivos de Android" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){inventory();}]];
        [a addAction:[UIAlertAction actionWithTitle:@"Exportar reporte" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            if(!reportPath || ![[NSFileManager defaultManager] fileExistsAtPath:reportPath]) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                UIViewController *p=presenter(); if(!p || [p isKindOfClass:UIAlertController.class]) return;
                UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:reportPath]] applicationActivities:nil];
                share.popoverPresentationController.sourceView=inspectorButton;
                share.popoverPresentationController.sourceRect=inspectorButton.bounds;
                [p presentViewController:share animated:YES completion:nil];
            });
        }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Desactivar para próximo inicio" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            [[NSFileManager defaultManager] removeItemAtPath:markerPath() error:nil];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Cerrar" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}
@end
static BIControl *control;
static BOOL attachButton(void) {
    if(!targetBundle()) return NO;
    UIWindow *window=guestWindow();
    if(!window) return NO;
    if(!running) {
        NSString *marker=[NSString stringWithContentsOfFile:markerPath() encoding:NSUTF8StringEncoding error:nil];
        if([[marker stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:targetBundle()] && activate()) inventory();
    }
    if(inspectorButton.superview==window) return YES;
    [inspectorButton removeFromSuperview];
    if(!control) control=[BIControl new];
    inspectorButton=[UIButton buttonWithType:UIButtonTypeSystem];
    inspectorButton.translatesAutoresizingMaskIntoConstraints=NO;
    [inspectorButton setTitle:@"BI" forState:UIControlStateNormal];
    [inspectorButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    inspectorButton.titleLabel.font=[UIFont boldSystemFontOfSize:14];
    inspectorButton.layer.cornerRadius=21;
    inspectorButton.layer.zPosition=10000;
    [inspectorButton addTarget:control action:@selector(openPanel) forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:inspectorButton];
    [NSLayoutConstraint activateConstraints:@[
        [inspectorButton.widthAnchor constraintEqualToConstant:42],
        [inspectorButton.heightAnchor constraintEqualToConstant:42],
        [inspectorButton.trailingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-12],
        [inspectorButton.topAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.topAnchor constant:12]
    ]];
    refreshButton();
    return YES;
}
static void retryAttach(unsigned remaining) {
    if(attachButton() || remaining==0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{retryAttach(remaining-1);});
}
__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        // Respect previously granted consent. If the guest is already identified,
        // arm before UI; otherwise attachButton retries once its window exists.
        if(NSThread.isMainThread && targetBundle()) {
            NSString *marker=[NSString stringWithContentsOfFile:markerPath() encoding:NSUTF8StringEncoding error:nil];
            if([[marker stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:targetBundle()]) activate();
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if(running) inventory();
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){retryAttach(5);}];
            retryAttach(60);
        });
    }
}
