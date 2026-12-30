// TweakBoxDylibSignature.h — dylib ad-hoc 签名校验。
#import <Foundation/Foundation.h>
#import <mach-o/loader.h>
#import <CommonCrypto/CommonDigest.h>

// 校验内置 LLD 输出的 thin ARM64 ad-hoc 签名，逐页核对代码页；
// 文件完整性校验不代表设备 trustcache 放行。
static inline uint32_t TweakBoxSigBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static inline BOOL TweakBoxValidateDylibSignature(NSData *data, NSError **error) {
    NSString * (^problem)(void) = ^NSString * {
        if (data.length < sizeof(struct mach_header_64))
            return NSLocalizedString(@"动态库 Mach-O 头不完整", nil);
        struct mach_header_64 h;
        memcpy(&h, data.bytes, sizeof(h));
        if (h.magic != MH_MAGIC_64 || h.cputype != CPU_TYPE_ARM64 || h.filetype != MH_DYLIB ||
            h.sizeofcmds > data.length - sizeof(h) || h.ncmds > h.sizeofcmds / 8)
            return NSLocalizedString(@"动态库 Mach-O 头无效", nil);
        const uint8_t *bytes = data.bytes;
        NSUInteger offset = sizeof(h), end = offset + h.sizeofcmds, signatures = 0;
        struct linkedit_data_command sig = {0};
        for (uint32_t i = 0; i < h.ncmds; i++) {
            if (offset > end || end - offset < sizeof(struct load_command))
                return NSLocalizedString(@"动态库加载命令被截断", nil);
            struct load_command c;
            memcpy(&c, bytes + offset, sizeof(c));
            if (c.cmdsize < 8 || c.cmdsize % 8 || c.cmdsize > end - offset)
                return NSLocalizedString(@"动态库加载命令长度无效", nil);
            if (c.cmd == LC_CODE_SIGNATURE) {
                if (++signatures != 1 || c.cmdsize != sizeof(sig))
                    return NSLocalizedString(@"动态库签名命令重复或无效", nil);
                memcpy(&sig, bytes + offset, sizeof(sig));
            }
            offset += c.cmdsize;
        }
        if (offset != end)
            return NSLocalizedString(@"动态库加载命令数量不一致", nil);
        if (!signatures)
            return NSLocalizedString(@"动态库缺少 ad-hoc 签名，已停止导出和打包", nil);
        if (sig.dataoff < end || sig.dataoff > data.length || sig.datasize < 12 ||
            sig.datasize > data.length - sig.dataoff)
            return NSLocalizedString(@"动态库签名范围无效", nil);
        const uint8_t *blob = bytes + sig.dataoff;
        uint32_t length = TweakBoxSigBE32(blob + 4), count = TweakBoxSigBE32(blob + 8);
        if (TweakBoxSigBE32(blob) != 0xfade0cc0 || length < 12 || length > sig.datasize || count > (length - 12) / 8)
            return NSLocalizedString(@"动态库签名 SuperBlob 无效", nil);
        NSUInteger primary = 0, directories = 0;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t slot = TweakBoxSigBE32(blob + 12 + i * 8), start = TweakBoxSigBE32(blob + 16 + i * 8);
            if (start < 12 + (uint64_t)count * 8 || start > length || length - start < 8)
                return NSLocalizedString(@"动态库签名子块偏移无效", nil);
            const uint8_t *cd = blob + start;
            uint32_t size = TweakBoxSigBE32(cd + 4);
            if (size < 8 || size > length - start)
                return NSLocalizedString(@"动态库签名子块被截断", nil);
            if (slot != 0 && !(slot >= 0x1000 && slot <= 0x1005))
                continue;
            if (slot == 0 && ++primary != 1)
                return NSLocalizedString(@"动态库主 CodeDirectory 重复", nil);
            directories++;
            if (size < 44 || TweakBoxSigBE32(cd) != 0xfade0c02)
                return NSLocalizedString(@"动态库 CodeDirectory 无效", nil);
            uint32_t version = TweakBoxSigBE32(cd + 8), flags = TweakBoxSigBE32(cd + 12), hashOffset = TweakBoxSigBE32(cd + 16),
                     special = TweakBoxSigBE32(cd + 24), slots = TweakBoxSigBE32(cd + 28);
            uint64_t limit = TweakBoxSigBE32(cd + 32);
            if (!(flags & 2) || version < 0x20001 || version > 0x20600)
                return NSLocalizedString(@"动态库不是受支持的 ad-hoc 签名", nil);
            if (version >= 0x20100 && (size < 48 || TweakBoxSigBE32(cd + 44)))
                return NSLocalizedString(@"动态库签名包含不支持的 scatter 布局", nil);
            if (version >= 0x20300) {
                if (size < 64)
                    return NSLocalizedString(@"动态库扩展 CodeDirectory 被截断", nil);
                uint64_t large = ((uint64_t)TweakBoxSigBE32(cd + 56) << 32) | TweakBoxSigBE32(cd + 60);
                if (large)
                    limit = large;
            }
            if (cd[36] != CC_SHA256_DIGEST_LENGTH || cd[37] != 2 || !cd[39] || cd[39] > 20)
                return NSLocalizedString(@"动态库签名哈希算法或页大小不受支持", nil);
            uint64_t page = 1ULL << cd[39];
            if (limit != sig.dataoff || slots != (limit + page - 1) / page || hashOffset < 44 || hashOffset > size ||
                (uint64_t)special * 32 > hashOffset - 44 || (uint64_t)slots * 32 > size - hashOffset)
                return NSLocalizedString(@"动态库签名覆盖范围或哈希表无效", nil);
            for (uint32_t n = 0; n < slots; n++) {
                uint64_t begin = (uint64_t)n * page;
                unsigned char digest[CC_SHA256_DIGEST_LENGTH];
                CC_SHA256(bytes + begin, (CC_LONG)MIN(page, limit - begin), digest);
                if (memcmp(digest, cd + hashOffset + (NSUInteger)n * 32, 32))
                    return NSLocalizedString(@"动态库签名页哈希不匹配，文件可能在签名后被修改", nil);
            }
        }
        if (primary != 1 || !directories)
            return NSLocalizedString(@"动态库缺少主 CodeDirectory", nil);
        return nil;
    };
    NSString *message = problem();
    if (message && error)
        *error = [NSError errorWithDomain:@"com.tweakbox.signature" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
    return message == nil;
}
