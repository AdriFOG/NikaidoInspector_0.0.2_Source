#import "BIBinaryInspector.h"
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <stdlib.h>
#import <string.h>

static BOOL readExact(int fd, void *data, size_t count, off_t offset) {
    unsigned char *p=data;
    while(count){
        ssize_t n=pread(fd,p,count,offset);
        if(n<0 && errno==EINTR)continue;
        if(n<=0)return NO;
        p+=n;count-=(size_t)n;offset+=n;
    }
    return YES;
}
static NSString *hexDigest(const unsigned char *digest,size_t n) {
    NSMutableString *s=[NSMutableString stringWithCapacity:n*2];
    for(size_t i=0;i<n;i++)[s appendFormat:@"%02x",digest[i]];
    return s;
}
// Report only file-format metadata. No addresses, symbol tables, private keys,
// arbitrary strings, instruction bytes, or offsets into the executable.
static NSDictionary *machMetadata(int fd, off_t size) {
    struct mach_header_64 h={0};
    if(size<(off_t)sizeof(h)||!readExact(fd,&h,sizeof(h),0))return @{@"format":@"unreadable"};
    if(h.magic!=MH_MAGIC_64){
        if(h.magic==FAT_MAGIC||h.magic==FAT_CIGAM||h.magic==FAT_MAGIC_64||h.magic==FAT_CIGAM_64)
            return @{@"format":@"universal Mach-O (slice parsing not supported)"};
        return @{@"format":@"unsupported"};
    }
    NSMutableDictionary *out=[@{@"format":@"Mach-O 64-bit",@"cpu_type":@(h.cputype),@"cpu_subtype":@(h.cpusubtype),@"file_type":@(h.filetype),@"load_command_count":@(h.ncmds)} mutableCopy];
    if(h.sizeofcmds>8u*1024u*1024u || h.ncmds>16384 || (uint64_t)sizeof(h)+h.sizeofcmds>(uint64_t)size){out[@"load_commands_valid"]=@NO;return out;}
    uint8_t *buf=malloc(MAX(1u,h.sizeofcmds));
    if(!buf)return out;
    if(!readExact(fd,buf,h.sizeofcmds,sizeof(h))){free(buf);return out;}
    NSMutableArray *libs=[NSMutableArray array], *segments=[NSMutableArray array];
    uint32_t cursor=0; BOOL valid=YES;
    for(uint32_t i=0;i<h.ncmds;i++){
        if(h.sizeofcmds-cursor<sizeof(struct load_command)){valid=NO;break;}
        struct load_command lc; memcpy(&lc,buf+cursor,sizeof(lc));
        if(lc.cmdsize<sizeof(lc)||lc.cmdsize>h.sizeofcmds-cursor){valid=NO;break;}
        if((lc.cmd==LC_LOAD_DYLIB||lc.cmd==LC_LOAD_WEAK_DYLIB||lc.cmd==LC_REEXPORT_DYLIB||lc.cmd==LC_LOAD_UPWARD_DYLIB||lc.cmd==LC_LAZY_LOAD_DYLIB)&&lc.cmdsize>=sizeof(struct dylib_command)&&libs.count<256){
            struct dylib_command d;memcpy(&d,buf+cursor,sizeof(d));
            uint32_t off=d.dylib.name.offset;
            if(off>=sizeof(d)&&off<lc.cmdsize){
                const char *p=(const char*)buf+cursor+off;
                const char *end=memchr(p,0,lc.cmdsize-off);
                if(end&&end>p&&end-p<=1024){
                    NSString *s=[[NSString alloc] initWithBytes:p length:(NSUInteger)(end-p) encoding:NSUTF8StringEncoding];
                    if(s.length)[libs addObject:s.lastPathComponent];
                }
            }
        }else if(lc.cmd==LC_SEGMENT_64&&lc.cmdsize>=sizeof(struct segment_command_64)&&segments.count<128){
            struct segment_command_64 seg;memcpy(&seg,buf+cursor,sizeof(seg));
            size_t n=strnlen(seg.segname,sizeof(seg.segname));
            NSString *name=[[NSString alloc] initWithBytes:seg.segname length:n encoding:NSASCIIStringEncoding];
            [segments addObject:@{@"name":name?:@"unknown",@"file_bytes":@(seg.filesize),@"section_count":@(seg.nsects)}];
        }else if(lc.cmd==LC_BUILD_VERSION&&lc.cmdsize>=sizeof(struct build_version_command)){
            struct build_version_command v;memcpy(&v,buf+cursor,sizeof(v));
            out[@"platform"]=@(v.platform);out[@"minimum_os_encoded"]=@(v.minos);out[@"sdk_encoded"]=@(v.sdk);
        }
        cursor+=lc.cmdsize;
    }
    free(buf);out[@"load_commands_valid"]=@(valid&&cursor==h.sizeofcmds);out[@"linked_libraries"]=libs;out[@"segments"]=segments;
    return out;
}
static const char *markers[]={"gfxstream","MoltenVK","ANGLE","Vulkan","OpenGL ES","libandroid","libart","Android Runtime","QEMU","Swift","-----BEGIN CERTIFICATE-----","-----BEGIN PUBLIC KEY-----"};
static const size_t markerCount=sizeof(markers)/sizeof(markers[0]);
NSString *BICreateBinaryReport(NSString *executable, NSString *bundle, NSString *documents) {
    if(!executable.length||!bundle.length||!documents.length)return nil;
    NSString *root=bundle.stringByResolvingSymlinksInPath;
    NSString *path=executable.stringByResolvingSymlinksInPath;
    if(![path hasPrefix:[root stringByAppendingString:@"/"]])return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0)return nil;
    struct stat st={0};
    if(fstat(fd,&st)!=0||!S_ISREG(st.st_mode)||st.st_size<=0){close(fd);return nil;}
    NSMutableDictionary *report=[@{@"version":@"0.1.0-alpha.5",@"mode":@"binary_inventory",@"bundle_identifier":NSBundle.mainBundle.bundleIdentifier?:@"unknown",@"bundle_version":[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@"unknown",@"bundle_build":[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]?:@"unknown",@"executable_name":path.lastPathComponent,@"file_bytes":@(st.st_size),@"mach_o":machMetadata(fd,st.st_size)} mutableCopy];
    // At most 512 KiB + 64 bytes; keep overlap for marker boundaries.
    // SHA-256 only on a complete read; markers are fixed public terms, not raw strings.
    const size_t block=512*1024, overlap=64;
    uint8_t *buf=malloc(block+overlap);
    if(!buf){close(fd);return nil;}
    BOOL seen[sizeof(markers)/sizeof(markers[0])]={0};
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);
    uint64_t limit=MIN((uint64_t)st.st_size,1024ull*1024*1024),total=0;
    size_t carry=0; NSString *reason=@"complete";
    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
    while(total<limit){
        if(NSProcessInfo.processInfo.systemUptime-start>75.0){reason=@"time_limit";break;}
        size_t want=(size_t)MIN((uint64_t)block,limit-total);
        ssize_t n=pread(fd,buf+carry,want,(off_t)total);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){reason=@"read_incomplete";break;}
        CC_SHA256_Update(&ctx,buf+carry,(CC_LONG)n);
        size_t available=carry+(size_t)n;
        for(size_t k=0;k<markerCount;k++){
            if(seen[k])continue;
            size_t len=strlen(markers[k]); if(available<len)continue;
            const uint8_t *p=buf,*end=buf+available-len+1;
            while(p<end){
                const uint8_t *hit=memchr(p,(unsigned char)markers[k][0],(size_t)(end-p));
                if(!hit)break;
                if(memcmp(hit,markers[k],len)==0){seen[k]=YES;break;}
                p=hit+1;
            }
        }
        total+=(size_t)n;carry=MIN(overlap,available);memmove(buf,buf+available-carry,carry);
    }
    free(buf);
    struct stat after={0}; BOOL stable=fstat(fd,&after)==0&&after.st_size==st.st_size&&after.st_mtimespec.tv_sec==st.st_mtimespec.tv_sec&&after.st_mtimespec.tv_nsec==st.st_mtimespec.tv_nsec;
    close(fd);
    BOOL complete=stable&&total==(uint64_t)st.st_size;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&ctx);
    if(complete)report[@"sha256"]=hexDigest(digest,sizeof(digest));
    else if(!stable)reason=@"file_changed";
    else if(total==limit&&limit<(uint64_t)st.st_size)reason=@"byte_limit";
    NSMutableDictionary *hits=[NSMutableDictionary dictionary];
    for(size_t k=0;k<markerCount;k++)hits[[NSString stringWithUTF8String:markers[k]]]=@(seen[k]);
    report[@"public_marker_presence"]=hits;
    report[@"bytes_scanned"]=@(total);report[@"scan_complete"]=@(complete);
    report[@"stop_reason"]=reason;report[@"elapsed_ms"]=@((NSInteger)((NSProcessInfo.processInfo.systemUptime-start)*1000));
    report[@"notes"]=@[@"Marker matches are not proof of linked or working components.",@"PEM markers do not identify a license certificate or prove offline activation.",@"No raw strings, credentials, symbols, offsets, or certificate contents are exported."];
    NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil];
    if(!json||json.length>128*1024)return nil;
    NSString *file=[documents stringByAppendingPathComponent:[NSString stringWithFormat:@"BloomInspector-binary-alpha5-%@.json",NSUUID.UUID.UUIDString]];
    return [json writeToFile:file options:NSDataWritingAtomic error:nil]?file:nil;
}
