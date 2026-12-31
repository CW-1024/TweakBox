// TweakBoxRuntimeDiagnostics.m — 构建诊断与符号索引实现。
#import "TweakBoxRuntimeDiagnostics.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
static NSString *HashBytes(const unsigned char *h) {
    NSMutableString *s = [NSMutableString new];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        [s appendFormat:@"%02x", h[i]];
    return s;
}
static NSString *Hash(NSData *d) {
    if (!d)
        return @"unavailable";
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    return HashBytes(h);
}
// 输入文件流式哈希，不设大小上限也不全量载入内存。
static NSString *HashFile(NSString *path) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle)
        return @"unavailable";
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    @try {
        NSData *chunk;
        while ((chunk = [handle readDataOfLength:1024 * 1024]).length)
            CC_SHA256_Update(&ctx, chunk.bytes, (CC_LONG)chunk.length);
    } @catch (NSException *exception) {
        [handle closeFile];
        return @"unavailable";
    }
    [handle closeFile];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(h, &ctx);
    return HashBytes(h);
}
static BOOL Span(NSUInteger n, uint64_t off, uint64_t len) {
    return off <= n && len <= n - off;
}
NSString *TweakBoxResolvedOptimization(NSDictionary *c) {
    NSString *v=c[@"optimization"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxOptimization"]?:@"release-speed";
    if ([v isEqual:@"debug"])
        return @"-O0";
    if ([v isEqual:@"release-size"])
        return @"-Os";
    if ([v isEqual:@"release-speed"])
        return @"-O2";
    return [@[ @"-O0", @"-O1", @"-O2", @"-O3", @"-Os", @"-Oz" ] containsObject:v] ? v : @"-O2";
}
BOOL TweakBoxShouldStripSymbols(NSDictionary *config) {
    NSString *policy=config[@"symbolPolicy"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxSymbolPolicy"]?:@"auto";
    return [policy isEqual:@"auto"] && ![TweakBoxResolvedOptimization(config) isEqual:@"-O0"];
}
// 裁剪镜像使用完整本地符号前，先核对段一致性。
static NSDictionary *RuntimeSections(NSData *data) {
    if (data.length < sizeof(struct mach_header_64))
        return nil;
    const uint8_t *b = data.bytes;
    struct mach_header_64 h;
    memcpy(&h, b, sizeof(h));
    if (h.magic != MH_MAGIC_64 || h.filetype != MH_DYLIB || !Span(data.length, sizeof(h), h.sizeofcmds))
        return nil;
    uint64_t off = sizeof(h), limit = sizeof(h) + h.sizeofcmds;
    NSMutableDictionary *out = [NSMutableDictionary new];
    out[@"cpu"] = @[ @(h.cputype), @(h.cpusubtype), @(h.flags) ];
    for (uint32_t i = 0; i < h.ncmds; i++) {
        struct load_command lc;
        if (!Span(limit, off, sizeof(lc)))
            return nil;
        memcpy(&lc, b + off, sizeof(lc));
        if (lc.cmdsize < sizeof(lc) || !Span(limit, off, lc.cmdsize))
            return nil;
        if (lc.cmd == LC_SEGMENT_64) {
            struct segment_command_64 seg;
            if (lc.cmdsize < sizeof(seg))
                return nil;
            memcpy(&seg, b + off, sizeof(seg));
            if (seg.nsects > (lc.cmdsize - sizeof(seg)) / sizeof(struct section_64))
                return nil;
            if (strncmp(seg.segname, "__LINKEDIT", 16) != 0) {
                NSString *segment = [[NSString alloc] initWithBytes:seg.segname
                                                             length:strnlen(seg.segname, 16)
                                                           encoding:NSUTF8StringEncoding];
                if (!segment)
                    return nil;
                out[[@"segment/" stringByAppendingString:segment]] =
                    @[ @(seg.vmaddr), @(seg.vmsize), @(seg.initprot), @(seg.maxprot) ];
                for (uint32_t j = 0; j < seg.nsects; j++) {
                    struct section_64 sec;
                    memcpy(&sec, b + off + sizeof(seg) + j * sizeof(sec), sizeof(sec));
                    NSString *name = [[NSString alloc] initWithBytes:sec.sectname
                                                              length:strnlen(sec.sectname, 16)
                                                            encoding:NSUTF8StringEncoding];
                    if (!name)
                        return nil;
                    BOOL zero = (sec.flags & SECTION_TYPE) == S_ZEROFILL ||
                                (sec.flags & SECTION_TYPE) == S_THREAD_LOCAL_ZEROFILL ||
                                (sec.flags & SECTION_TYPE) == S_GB_ZEROFILL;
                    if (!zero && !Span(data.length, sec.offset, sec.size))
                        return nil;
                    NSString *key = [NSString stringWithFormat:@"%@/%@", segment, name];
                    if (out[key])
                        return nil;
                    NSData *bytes =
                        zero ? NSData.data : [data subdataWithRange:NSMakeRange(sec.offset, (NSUInteger)sec.size)];
                    out[key] = @[ @(sec.addr), @(sec.size), @(sec.flags), bytes ];
                }
            }
        }
        off += lc.cmdsize;
    }
    return out.count > 1 ? out : nil;
}
NSDictionary *TweakBoxReleaseSymbolIndex(NSData *debug, NSData *release, NSError **error) {
    NSDictionary *a = RuntimeSections(debug), *b = RuntimeSections(release);
    NSDictionary *full = TweakBoxBinaryIndex(debug), *small = TweakBoxBinaryIndex(release);
    if (!a || ![a isEqual:b] || ![full[@"uuid"] length] || ![small[@"uuid"] length]) {
        if (error)
            *error = [NSError
                errorWithDomain:@"com.tweakbox.symbols"
                           code:1
                       userInfo:@{
                           NSLocalizedDescriptionKey : NSLocalizedString(
                               @"发布裁剪后的代码、运行数据或异常展开段与完整副本不一致，已停止导出和打包。", nil)
                       }];
        return nil;
    }
    NSMutableDictionary *index = [small mutableCopy];
    index[@"symbols"] = full[@"symbols"] ?: @[];
    index[@"debugUUID"] = full[@"uuid"];
    index[@"debugSHA256"] = full[@"sha256"];
    index[@"runtimeSectionsVerified"] = @YES;
    return index;
}
NSDictionary *TweakBoxBinaryIndex(NSData *d) {
    if (d.length < sizeof(struct mach_header_64))
        return @{};
    const uint8_t *b = d.bytes;
    struct mach_header_64 h;
    memcpy(&h, b, sizeof(h));
    if (h.magic != MH_MAGIC_64 || !Span(d.length, sizeof(h), h.sizeofcmds) || h.ncmds > 10000)
        return @{};
    uint64_t off = sizeof(h), base = UINT64_MAX;
    NSString *uuid = @"";
    struct symtab_command st = {0};
    NSMutableIndexSet *codeSections = [NSMutableIndexSet new];
    NSUInteger sectionID = 0;
    NSMutableDictionary *sectionEnds = [NSMutableDictionary new];
    for (uint32_t i = 0; i < h.ncmds; i++) {
        struct load_command c;
        if (!Span(sizeof(h) + h.sizeofcmds, off, sizeof(c)))
            return @{};
        memcpy(&c, b + off, sizeof(c));
        if (c.cmdsize < sizeof(c) || !Span(sizeof(h) + h.sizeofcmds, off, c.cmdsize))
            return @{};
        if (c.cmd == LC_UUID && c.cmdsize >= sizeof(struct uuid_command)) {
            struct uuid_command u;
            memcpy(&u, b + off, sizeof(u));
            uuid = [[NSUUID alloc] initWithUUIDBytes:u.uuid].UUIDString;
        }
        if (c.cmd == LC_SYMTAB && c.cmdsize >= sizeof(st))
            memcpy(&st, b + off, sizeof(st));
        if (c.cmd == LC_SEGMENT_64 && c.cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 s;
            memcpy(&s, b + off, sizeof(s));
            if (s.filesize && s.fileoff == 0)
                base = MIN(base, s.vmaddr);
            if (s.nsects > (c.cmdsize - sizeof(s)) / sizeof(struct section_64))
                return @{};
            for (uint32_t j = 0; j < s.nsects; j++) {
                struct section_64 sec;
                memcpy(&sec, b + off + sizeof(s) + j * sizeof(sec), sizeof(sec));
                sectionID++;
                if (sec.flags & (S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS)) {
                    [codeSections addIndex:sectionID];
                    if (sec.size <= UINT64_MAX - sec.addr)
                        sectionEnds[@(sectionID)] = @(sec.addr + sec.size);
                }
            }
        }
        off += c.cmdsize;
    }
    if (base == UINT64_MAX)
        base = 0;
    NSMutableArray *symbols = [NSMutableArray new];
    if (Span(d.length, st.symoff, (uint64_t)st.nsyms * sizeof(struct nlist_64)) &&
        Span(d.length, st.stroff, st.strsize))
        for (uint32_t i = 0; i < st.nsyms; i++) {
            struct nlist_64 n;
            memcpy(&n, b + st.symoff + i * sizeof(n), sizeof(n));
            if ((n.n_type & N_STAB) || (n.n_type & N_TYPE) != N_SECT || ![codeSections containsIndex:n.n_sect] ||
                n.n_value < base || n.n_un.n_strx >= st.strsize)
                continue;
            const char *p = (const char *)b + st.stroff + n.n_un.n_strx;
            size_t max = st.strsize - n.n_un.n_strx;
            const char *end = memchr(p, 0, max);
            if (!end)
                continue;
            NSString *name = [[NSString alloc] initWithBytes:p length:end - p encoding:NSUTF8StringEncoding];
            if (name.length)
                [symbols addObject:@{
                    @"name" : name,
                    @"offset" : @(n.n_value - base),
                    @"end" : @([sectionEnds[@(n.n_sect)] unsignedLongLongValue] >= base
                                   ? [sectionEnds[@(n.n_sect)] unsignedLongLongValue] - base
                                   : n.n_value - base)
                }];
        }
    [symbols sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"offset"] compare:b[@"offset"]];
    }];
    return @{
        @"uuid" : uuid,
        @"sha256" : Hash(d),
        @"bytes" : @(d.length),
        @"symbols" : symbols,
        @"symbolication" : @"nearest text symbol; no source-line inference"
    };
}
NSDictionary *TweakBoxBuildProvenance(NSString *root, NSArray *sources, NSDictionary *config, NSString *build) {
    NSMutableArray *inputs = [NSMutableArray new];
    NSDirectoryEnumerator *en = [NSFileManager.defaultManager enumeratorAtPath:root];
    for (NSString *f in en) {
        if ([f hasPrefix:@"."] || [f containsString:@"/."]) {
            [en skipDescendants];
            continue;
        }
        if (![@[ @"m", @"mm", @"h", @"hpp", @"c", @"cc", @"cpp", @"cxx", @"x", @"xm", @"plist", @"json" ]
                containsObject:f.pathExtension] &&
            ![@[ @"Makefile", @"control" ] containsObject:f.lastPathComponent])
            continue;
        NSString *p = [root stringByAppendingPathComponent:f];
        if (![[p stringByResolvingSymlinksInPath]
                hasPrefix:[[root stringByResolvingSymlinksInPath] stringByAppendingString:@"/"]])
            continue;
        NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
        [inputs addObject:@{
            @"file" : f,
            @"sha256" : HashFile(p),
            @"bytes" : @(a.fileSize)
        }];
    }
    return @{@"schema":@1,@"buildID":build.lastPathComponent,@"compiler":@"embedded Clang / LLVM 14",@"sdk":@"iPhoneOS 26.0 (embedded)",@"optimization":TweakBoxResolvedOptimization(config),@"profile":config[@"optimization"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxOptimization"]?:@"release-speed",@"symbolPolicy":config[@"symbolPolicy"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxSymbolPolicy"]?:@"auto",@"stripSymbols":@(TweakBoxShouldStripSymbols(config)),@"effectiveConfiguration":config,@"compiledSources":sources,@"inputs":inputs,@"runtimeVerification":NSLocalizedString(@"未验证：构建通过仅代表编译、链接和打包完成", nil)};
}
