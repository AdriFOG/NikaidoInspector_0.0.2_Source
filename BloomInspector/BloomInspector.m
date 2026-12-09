#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <sys/stat.h>
#import <stdatomic.h>

static NSString *reportPath;
static NSString *homePath;
static os_unfair_lock logLock = OS_UNFAIR_LOCK_INIT;
static _Thread_local BOOL insideLog;
static _Atomic unsigned dateCount;
static const off_t maxLog = 2 * 1024 * 1024;
static IMP oldDate, oldRemovePath, oldRemoveURL, oldSet, oldTask;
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
            os_unfair_lock_lock(&logLock);
            int fd = open(reportPath.fileSystemRepresentation, O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW, 0600);
            if (fd >= 0) {
                struct stat st;
                if (fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_size+(off_t)data.length+1 <= maxLog) {
                    NSMutableData *line = [data mutableCopy];
                    [line appendBytes:"\n" length:1];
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
static NSArray *frames(void) {
    NSArray *a = NSThread.callStackSymbols;
    NSUInteger count = MIN(a.count, 10);
    return count > 2 ? [a subarrayWithRange:NSMakeRange(2,count-2)] : @[];
}
static id hookDate(id self, SEL cmd) {
    id result = ((id(*)(id,SEL))oldDate)(self,cmd);
    if (!insideLog) {
        unsigned n=atomic_fetch_add_explicit(&dateCount,1,memory_order_relaxed);
        if (n<20 || n%1024==0) record(@"date",@{@"count":@(n+1),@"stack":frames()});
    }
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
static void hookSet(id self, SEL cmd, id value, NSString *key) {
    // Never log preference values or arbitrary keys.
    if ([key isKindOfClass:NSString.class]) {
        NSString *lower=key.lowercaseString;
        for (NSString *term in @[@"expir",@"trial",@"deadline",@"install",@"firstlaunch",@"alpha"]) {
            if ([lower containsString:term]) {
                record(@"preference_write",@{@"category":term,@"stack":frames()}); break;
            }
        }
    }
    ((void(*)(id,SEL,id,NSString*))oldSet)(self,cmd,value,key);
}
static NSURLSessionDataTask *hookTask(id self, SEL cmd, NSURLRequest *request, void (^completion)(NSData*,NSURLResponse*,NSError*)) {
    NSString *host=request.URL.host;
    if (host.length) record(@"request_created",@{@"host":host});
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
    if (!bundle.length || [lower containsString:@"bloombox"] ||
        [lower containsString:@"livecontainer"] || [lower containsString:@"mediabloom"]) return nil;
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
    NSString *docs=[homePath stringByAppendingPathComponent:@"Documents"];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSString *candidate=[docs stringByAppendingPathComponent:@"BloomInspector.jsonl"];
    int fd=open(candidate.fileSystemRepresentation,O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW,0600);
    if(fd<0) return NO;
    struct stat st;
    BOOL valid=fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_size<maxLog;
    close(fd);
    if(!valid) return NO;
    reportPath=[candidate copy];
    BOOL d=install(object_getClass(NSDate.class),@selector(date),(IMP)hookDate,&oldDate);
    BOOL p=install(NSFileManager.class,@selector(removeItemAtPath:error:),(IMP)hookRemovePath,&oldRemovePath);
    BOOL u=install(NSFileManager.class,@selector(removeItemAtURL:error:),(IMP)hookRemoveURL,&oldRemoveURL);
    BOOL s=install(NSUserDefaults.class,@selector(setObject:forKey:),(IMP)hookSet,&oldSet);
    BOOL n=install(NSURLSession.class,@selector(dataTaskWithRequest:completionHandler:),(IMP)hookTask,&oldTask);
    running=d||p||u||s||n;
    record(@"started",@{@"bundle":bundle,@"version":@"0.1.0-alpha.2",@"date":@(d),@"removePath":@(p),@"removeURL":@(u),@"preferences":@(s),@"network":@(n)});
    return running;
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
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"BloomInspector Alpha 2" message:summary preferredStyle:UIAlertControllerStyleAlert];
    if(!running) {
        [a addAction:[UIAlertAction actionWithTitle:@"Activar diagnóstico" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            BOOL ok=activate();
            if(ok) [targetBundle() writeToFile:markerPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
            refreshButton();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                UIViewController *p=presenter();
                if(!p || [p isKindOfClass:UIAlertController.class]) return;
                UIAlertController *notice=[UIAlertController alertControllerWithTitle:ok?@"BloomInspector activado":@"No se pudo activar" message:ok?@"La bolita verde indica que se está registrando.":@"Revisa el contenedor y el espacio del reporte." preferredStyle:UIAlertControllerStyleAlert];
                [notice addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [p presentViewController:notice animated:YES completion:nil];
            });
        }]];
    } else {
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
        if([[marker stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:targetBundle()]) activate();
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
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){retryAttach(5);}];
            retryAttach(60);
        });
    }
}
