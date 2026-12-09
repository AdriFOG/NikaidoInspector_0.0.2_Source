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
__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        // This library must be manually enabled only for a selected guest.
        NSString *bundle=NSBundle.mainBundle.bundleIdentifier ?: @"";
        NSString *lower=bundle.lowercaseString;
        if (!bundle.length || [lower containsString:@"bloombox"] || [lower containsString:@"livecontainer"] || [lower containsString:@"mediabloom"]) return;
        homePath=[NSHomeDirectory() copy];
        NSString *docs=[homePath stringByAppendingPathComponent:@"Documents"];
        NSString *marker=[docs stringByAppendingPathComponent:@"BloomInspector.enable"];
        NSString *target=[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
        if (![[target stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:bundle]) return;
        reportPath=[[docs stringByAppendingPathComponent:@"BloomInspector.jsonl"] copy];
        BOOL d=install(object_getClass(NSDate.class),@selector(date),(IMP)hookDate,&oldDate);
        BOOL p=install(NSFileManager.class,@selector(removeItemAtPath:error:),(IMP)hookRemovePath,&oldRemovePath);
        BOOL u=install(NSFileManager.class,@selector(removeItemAtURL:error:),(IMP)hookRemoveURL,&oldRemoveURL);
        BOOL s=install(NSUserDefaults.class,@selector(setObject:forKey:),(IMP)hookSet,&oldSet);
        BOOL n=install(NSURLSession.class,@selector(dataTaskWithRequest:completionHandler:),(IMP)hookTask,&oldTask);
        record(@"started",@{@"bundle":bundle,@"version":@"0.1.0-alpha.1",@"date":@(d),@"removePath":@(p),@"removeURL":@(u),@"preferences":@(s),@"network":@(n)});
    }
}
