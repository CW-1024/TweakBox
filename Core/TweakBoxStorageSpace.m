// TweakBoxStorageSpace.m — 存储空间统计、安全清理与界面实现。
#import "TweakBoxStorageSpace.h"
#import "TweakBoxGlassSupport.h"
#import <sys/stat.h>
#import <CommonCrypto/CommonDigest.h>
#pragma mark - 分类与统计

static NSError *SE(NSString *text) {
    return [NSError errorWithDomain:@"com.tweakbox.storage" code:1 userInfo:@{NSLocalizedDescriptionKey : text}];
}
static NSString *Join(NSString *base, NSString *name) {
    return [base stringByAppendingPathComponent:name];
}
static BOOL RealDirectory(NSString *path) {
    struct stat st;
    return lstat(path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
}
static BOOL ProjectBucket(NSString *projects, NSString *bucket, NSString *category) {
    NSString *container = bucket.stringByDeletingLastPathComponent;
    NSString *name = container.lastPathComponent;
    NSString *expected = [category isEqual:@"projectAttachments"] ? @"Attachments" : @"Builds";
    if (![container.stringByDeletingLastPathComponent isEqual:projects] ||
        ![bucket.lastPathComponent isEqual:expected] || [name hasPrefix:@"."] ||
        [@[ @"attachments", @"builds" ] containsObject:name.lowercaseString] || !RealDirectory(projects) ||
        !RealDirectory(container) || !RealDirectory(bucket) || !RealDirectory(Join(container, name)))
        return NO;
    NSString *marker = Join(container, @".tweakbox-project-layout");
    struct stat st;
    return lstat(marker.fileSystemRepresentation, &st) == 0 && S_ISREG(st.st_mode) && st.st_size <= 1024 &&
           [[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqual:name];
}
static time_t LatestModification(NSString *path, struct stat st);
static BOOL IsProjectCleanup(NSString *category) {
    return [@[ @"projectAttachments", @"projectBuilds" ] containsObject:category];
}
static void ProjectRoots(NSString *projects, NSMutableArray *out) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:projects error:nil]) {
        NSString *container = Join(projects, name);
        // 主文件夹隐藏区的无归属构建仍按构建结果清理。
        if ([name isEqual:@".tweakbox-builds"] && RealDirectory(container)) {
            for (NSString *item in [fm contentsOfDirectoryAtPath:container error:nil]) {
                NSString *entry = Join(container, item);
                struct stat st;
                if (lstat(entry.fileSystemRepresentation, &st) == 0 && !S_ISLNK(st.st_mode))
                    [out addObject:@{@"path" : entry, @"category" : @"builds"}];
            }
            continue;
        }
        NSArray *children = RealDirectory(container) ? [fm contentsOfDirectoryAtPath:container error:nil] : nil;
        if (!children.count) {
            struct stat st;
            if (lstat(container.fileSystemRepresentation, &st) == 0 && !S_ISLNK(st.st_mode))
                [out addObject:@{@"path" : container, @"category" : @"projects"}];
            continue;
        }
        for (NSString *child in children) {
            NSString *path = Join(container, child);
            NSString *category = [child isEqual:@"Attachments"] ? @"projectAttachments" : @"projectBuilds";
            if (!ProjectBucket(projects, path, category)) {
                [out addObject:@{@"path" : path, @"category" : @"projects"}];
                continue;
            }
            for (NSString *item in [fm contentsOfDirectoryAtPath:path error:nil]) {
                NSString *entry = Join(path, item);
                struct stat st;
                if (lstat(entry.fileSystemRepresentation, &st) != 0 || S_ISLNK(st.st_mode))
                    continue;
                // 发布完成后暂存目录会被改名；未过期的暂存目录不可清理。
                if ([category isEqual:@"projectBuilds"] && [item hasPrefix:@".export-"] &&
                    [[NSUUID alloc] initWithUUIDString:[item substringFromIndex:@".export-".length]] &&
                    NSDate.date.timeIntervalSince1970 - LatestModification(entry, st) <= 86400)
                    continue;
                [out addObject:@{@"path" : entry, @"category" : category}];
            }
        }
    }
}
static NSString *Category(NSString *relative, BOOL documents) {
    NSArray *parts = relative.pathComponents;
    NSString *top = parts.firstObject ?: @"";
    if (documents) {
        if ([top isEqual:@"Projects"])
            return @"projects";
        if ([top isEqual:@".TweakBoxTrash"])
            return @"trash";
        if ([top isEqual:@"HeaderExports"])
            return @"exports";
        if ([top hasPrefix:@"HeaderExport-"]) {
            NSString *suffix = [top substringFromIndex:@"HeaderExport-".length];
            if (suffix.length >= 36 && [[NSUUID alloc] initWithUUIDString:[suffix substringToIndex:36]] &&
                (suffix.length == 36 ||
                 (suffix.length == 82 && [[suffix substringFromIndex:36] hasPrefix:@".previous-"] &&
                  [[NSUUID alloc] initWithUUIDString:[suffix substringFromIndex:46]])))
                return @"headers";
        }
        if ([top hasPrefix:@"Build-"] && [[NSUUID alloc] initWithUUIDString:[top substringFromIndex:@"Build-".length]])
            return @"builds";
    } else {
        if ([relative hasPrefix:@"Caches/TweakBoxSDK/"])
            return @"cache";
        if ([top isEqual:@"Caches"])
            return @"cache";
    }
    return @"other";
}
static NSArray *Definitions(void) {
    return @[
        @{
            @"id" : @"cache",
            @"name" : NSLocalizedString(@"SDK 与缓存", nil),
            @"impact" : NSLocalizedString(@"SDK 会在下次构建时重新解压，首次构建稍慢。", nil),
            @"clear" : @YES,
            @"symbol" : @"arrow.triangle.2.circlepath"
        },
        @{
            @"id" : @"temporary",
            @"name" : NSLocalizedString(@"过期临时文件", nil),
            @"impact" : NSLocalizedString(@"仅清理本软件生成且超过 24 小时的临时文件。", nil),
            @"clear" : @YES,
            @"symbol" : @"clock.arrow.circlepath"
        },
        @{
            @"id" : @"projectAttachments",
            @"name" : NSLocalizedString(@"项目附件", nil),
            @"impact" : NSLocalizedString(@"删除项目附件。项目源码保留。", nil),
            @"clear" : @YES,
            @"symbol" : @"paperclip"
        },
        @{
            @"id" : @"projectBuilds",
            @"name" : NSLocalizedString(@"项目构建结果", nil),
            @"impact" : NSLocalizedString(@"删除项目内的构建结果、报告与日志。项目源码保留。", nil),
            @"clear" : @YES,
            @"symbol" : @"shippingbox"
        },
        @{
            @"id" : @"builds",
            @"name" : NSLocalizedString(@"构建结果与源码快照", nil),
            @"impact" : NSLocalizedString(@"删除 dylib、deb、构建日志和快照；项目源码保留，需重新构建生成结果。", nil),
            @"clear" : @YES,
            @"symbol" : @"shippingbox"
        },
        @{
            @"id" : @"exports",
            @"name" : NSLocalizedString(@"头文件导出 ZIP", nil),
            @"impact" :
                NSLocalizedString(@"删除导出的 ZIP，包括历史备份。保留的 IPA 可再次生成；先保存需要的副本。", nil),
            @"clear" : @YES,
            @"symbol" : @"doc.zipper"
        },
        @{
            @"id" : @"headers",
            @"name" : NSLocalizedString(@"导出头文件", nil),
            @"impact" : NSLocalizedString(@"导出的头文件目录将失效。需保留原 IPA 才能重新导出。", nil),
            @"clear" : @YES,
            @"symbol" : @"curlybraces"
        },
        @{
            @"id" : @"trash",
            @"name" : NSLocalizedString(@"回收站", nil),
            @"impact" : NSLocalizedString(@"永久删除回收站内容，删除后无法恢复。", nil),
            @"clear" : @YES,
            @"symbol" : @"trash"
        }
    ];
}
// 按物理块统计且不跟随符号链接；指纹含子项，内容变化即失效已确认的清理计划。
static NSDictionary *Measure(NSString *path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0 || S_ISLNK(st.st_mode))
        return @{@"bytes" : @0, @"signature" : @"missing-or-link"};
    NSMutableData *digest = [NSMutableData dataWithLength:32];
    __block unsigned long long bytes = 0;
    NSMutableSet *inodes = [NSMutableSet new];
    void (^visit)(NSString *, struct stat) = ^(NSString *relative, struct stat s) {
        NSString *entry = [NSString stringWithFormat:@"%@|%llu|%llu|%llu|%u|%lld.%ld|%lld.%ld", relative,
                                                     (unsigned long long)s.st_dev, (unsigned long long)s.st_ino,
                                                     (unsigned long long)s.st_size, s.st_mode,
                                                     (long long)s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec,
                                                     (long long)s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec];
        NSData *data = [entry dataUsingEncoding:NSUTF8StringEncoding];
        unsigned char hash[32];
        CC_SHA256_CTX context;
        CC_SHA256_Init(&context);
        CC_SHA256_Update(&context, digest.bytes, 32);
        CC_SHA256_Update(&context, data.bytes, (CC_LONG)data.length);
        CC_SHA256_Final(hash, &context);
        memcpy(digest.mutableBytes, hash, 32);
        // 只有多链接普通文件需要记录 inode 去重。
        BOOL duplicate = NO;
        if (S_ISREG(s.st_mode) && s.st_nlink > 1) {
            NSString *inode =
                [NSString stringWithFormat:@"%llu:%llu", (unsigned long long)s.st_dev, (unsigned long long)s.st_ino];
            duplicate = [inodes containsObject:inode];
            [inodes addObject:inode];
        }
        if (!duplicate)
            bytes += (unsigned long long)s.st_blocks * 512;
    };
    visit(@"", st);
    if (S_ISDIR(st.st_mode)) {
        NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:path];
        for (NSString *relative in enumerator) {
            @autoreleasepool {
                struct stat child;
                if (lstat(Join(path, relative).fileSystemRepresentation, &child))
                    continue;
                if (S_ISLNK(child.st_mode))
                    [enumerator skipDescendants];
                visit(relative, child);
            }
        }
    }
    NSMutableString *signature = [NSMutableString new];
    for (int i = 0; i < 32; i++)
        [signature appendFormat:@"%02x", ((unsigned char *)digest.bytes)[i]];
    return @{@"bytes" : @(bytes), @"signature" : signature};
}
static void Roots(NSString *base, BOOL documents, NSMutableArray *out) {
    if (!RealDirectory(base))
        return;
    for (NSString *top in [NSFileManager.defaultManager contentsOfDirectoryAtPath:base error:nil]) {
        NSString *path = Join(base, top);
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) || S_ISLNK(st.st_mode))
            continue;
        if (!documents && [top isEqual:@"Caches"] && RealDirectory(path)) {
            for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:nil]) {
                NSString *child = Join(path, name);
                struct stat childStat;
                if (lstat(child.fileSystemRepresentation, &childStat) || S_ISLNK(childStat.st_mode))
                    continue;
                [out addObject:@{@"path" : child, @"category" : @"cache"}];
            }
            continue;
        }
        if (documents && [top isEqual:@"Projects"] && RealDirectory(path)) {
            ProjectRoots(path, out);
            continue;
        }
        [out addObject:@{@"path" : path, @"category" : Category(top, documents)}];
    }
}
static time_t LatestModification(NSString *path, struct stat st) {
    time_t latest = st.st_mtimespec.tv_sec;
    if (!S_ISDIR(st.st_mode))
        return latest;
    NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:path];
    for (NSString *relative in enumerator) {
        @autoreleasepool {
            struct stat child;
            if (lstat(Join(path, relative).fileSystemRepresentation, &child))
                continue;
            if (S_ISLNK(child.st_mode))
                [enumerator skipDescendants];
            if (child.st_mtimespec.tv_sec > latest)
                latest = child.st_mtimespec.tv_sec;
        }
    }
    return latest;
}
#pragma mark - 扫描快照

static NSDictionary *StorageScan(NSString *documents, NSString *library, NSString *temporary, NSString *bundle,
                                 void (^progress)(NSDictionary *)) {
    NSMutableArray *roots = [NSMutableArray new];
    Roots(documents, YES, roots);
    Roots(library, NO, roots);
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:temporary error:nil]) {
        NSString *path = Join(temporary, name);
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) || S_ISLNK(st.st_mode))
            continue;
        BOOL known = NO;
        for (NSString *prefix in @[
                 @"TweakBoxClassDumpImage-", @"HeaderExport-", @"TweakBoxDeb-", @"TweakBoxArchiveImport-",
                 @"TweakBoxZip-"
             ])
            if ([name hasPrefix:prefix])
                known = YES;
        BOOL old = NSDate.date.timeIntervalSince1970 - LatestModification(path, st) > 86400;
        [roots addObject:@{@"path" : path, @"category" : known && old ? @"temporary" : @"other"}];
    }
    if (bundle.length)
        [roots addObject:@{@"path" : bundle, @"category" : @"application"}];
    NSMutableArray *entries = [NSMutableArray new];
    NSMutableDictionary *totals = [NSMutableDictionary new];
    NSDictionary *fs = [NSFileManager.defaultManager attributesOfFileSystemForPath:documents error:nil] ?: @{};
    NSMutableDictionary *remaining = [NSMutableDictionary new];
    for (NSDictionary *r in roots)
        remaining[r[@"category"]] = @([remaining[r[@"category"]] integerValue] + 1);
    for (NSDictionary *root in roots) {
        @autoreleasepool {
            NSDictionary *size = nil;
            if (progress && [root[@"category"] isEqual:@"application"]) {
                static NSDictionary *cachedBundle;
                static NSString *cachedPath;
                @synchronized(NSProcessInfo.class) {
                    if (![cachedPath isEqual:root[@"path"]]) {
                        cachedBundle = Measure(root[@"path"]);
                        cachedPath = root[@"path"];
                    }
                    size = cachedBundle;
                }
            } else
                size = Measure(root[@"path"]);
            NSMutableDictionary *entry = [root mutableCopy];
            [entry addEntriesFromDictionary:size];
            entry[@"resolved"] = [root[@"path"] stringByResolvingSymlinksInPath];
            [entries addObject:entry];
            totals[root[@"category"]] =
                @([totals[root[@"category"]] unsignedLongLongValue] + [size[@"bytes"] unsignedLongLongValue]);
            remaining[root[@"category"]] = @([remaining[root[@"category"]] integerValue] - 1);
            if (progress && [remaining[root[@"category"]] integerValue] == 0) {
                NSMutableArray *partial = [NSMutableArray new];
                // 总占用含程序与项目源码等保留数据，下方只列清理项目。
                unsigned long long total = 0;
                for (NSNumber *value in totals.allValues)
                    total += value.unsignedLongLongValue;
                for (NSDictionary *d in Definitions()) {
                    NSMutableDictionary *g = [d mutableCopy];
                    g[@"bytes"] = totals[g[@"id"]] ?: @0;
                    g[@"pending"] = @([remaining[g[@"id"]] integerValue] > 0);
                    [partial addObject:g];
                }
                progress(@{
                    @"groups" : partial,
                    @"total" : @(total),
                    @"pending" : @YES,
                    @"deviceTotal" : fs[NSFileSystemSize] ?: @0,
                    @"deviceFree" : fs[NSFileSystemFreeSize] ?: @0
                });
            }
        }
    }
    NSMutableArray *groups = [NSMutableArray new];
    unsigned long long total = 0;
    for (NSNumber *value in totals.allValues)
        total += value.unsignedLongLongValue;
    for (NSDictionary *definition in Definitions()) {
        NSMutableDictionary *g = [definition mutableCopy];
        g[@"bytes"] = totals[g[@"id"]] ?: @0;
        [groups addObject:g];
    }
    return @{
        @"groups" : groups,
        @"entries" : entries,
        @"total" : @(total),
        @"deviceTotal" : fs[NSFileSystemSize] ?: @0,
        @"deviceFree" : fs[NSFileSystemFreeSize] ?: @0,
        @"documents" : documents,
        @"library" : library,
        @"temporary" : temporary,
        @"bundle" : bundle ?: @""
    };
}
#pragma mark - 条目浏览与清理

static NSDictionary *ItemRoot(NSDictionary *snapshot, NSString *category, NSString *path) {
    BOOL known = NO;
    for (NSDictionary *d in Definitions())
        if ([d[@"id"] isEqual:category])
            known = YES;
    if (!known || !path.length || ![path isEqual:path.stringByStandardizingPath])
        return nil;
    for (NSDictionary *root in snapshot[@"entries"]) {
        NSString *base = root[@"path"];
        if (![root[@"category"] isEqual:category] ||
            !([path isEqual:base] || [path hasPrefix:[base stringByAppendingString:@"/"]]))
            continue;
        if (IsProjectCleanup(category) &&
            !ProjectBucket(Join(snapshot[@"documents"], @"Projects"), base.stringByDeletingLastPathComponent, category))
            return nil;
        if (![[base stringByResolvingSymlinksInPath] isEqual:root[@"resolved"]])
            return nil;
        NSString *relative = [path substringFromIndex:base.length];
        NSString *walk = base;
        struct stat st;
        if (lstat(base.fileSystemRepresentation, &st) || S_ISLNK(st.st_mode))
            return nil;
        for (NSString *part in relative.pathComponents) {
            if ([part isEqual:@"/"] || !part.length)
                continue;
            walk = Join(walk, part);
            if (lstat(walk.fileSystemRepresentation, &st) || S_ISLNK(st.st_mode))
                return nil;
        }
        return root;
    }
    return nil;
}
static NSDictionary *StorageItem(NSDictionary *snapshot, NSString *category, NSString *path) {
    if (!ItemRoot(snapshot, category, path))
        return nil;
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st))
        return nil;
    NSMutableDictionary *item = [Measure(path) mutableCopy];
    item[@"path"] = path;
    item[@"category"] = category;
    item[@"directory"] = @(S_ISDIR(st.st_mode));
    item[@"resolved"] = path.stringByResolvingSymlinksInPath;
    return item;
}
static NSArray *TweakBoxStorageChildren(NSDictionary *snapshot, NSString *category, NSString *directory, NSError **error) {
    NSMutableArray *paths = [NSMutableArray new];
    if (directory) {
        if (!ItemRoot(snapshot, category, directory) || !RealDirectory(directory)) {
            if (error)
                *error = SE(NSLocalizedString(@"目录已变化，请刷新统计", nil));
            return nil;
        }
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:error])
            [paths addObject:Join(directory, name)];
    } else
        for (NSDictionary *root in snapshot[@"entries"])
            if ([root[@"category"] isEqual:category]) {
                NSString *path = root[@"path"];
                if ([@[ @"cache", @"exports", @"trash" ] containsObject:category] && RealDirectory(path)) {
                    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:error])
                        [paths addObject:Join(path, name)];
                } else
                    [paths addObject:path];
            }
    NSMutableArray *items = [NSMutableArray new];
    for (NSString *path in [paths sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        @autoreleasepool {
            NSDictionary *item = StorageItem(snapshot, category, path);
            if (item)
                [items addObject:item];
        }
    }
    return items;
}
static NSDictionary *TweakBoxStorageCleanItems(NSDictionary *snapshot, NSArray *items, NSError **error) {
    if (!items.count) {
        if (error)
            *error = SE(NSLocalizedString(@"请选择文件或目录", nil));
        return nil;
    }
    NSMutableArray *plan = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (NSDictionary *item in items) {
        NSString *category = item[@"category"];
        BOOL deletable = NO;
        for (NSDictionary *definition in Definitions())
            if ([definition[@"id"] isEqual:category])
                deletable = [definition[@"clear"] boolValue];
        if (!deletable) {
            if (error)
                *error = SE(NSLocalizedString(@"所选内容不能清理", nil));
            return nil;
        }
        NSString *path = item[@"path"];
        if (![path isKindOfClass:NSString.class]) {
            if (error)
                *error = SE(NSLocalizedString(@"无效文件选择", nil));
            return nil;
        }
        if ([seen containsObject:path])
            continue;
        [seen addObject:path];
        NSDictionary *now = StorageItem(snapshot, item[@"category"], path);
        if (!now || ![now[@"signature"] isEqual:item[@"signature"]] || ![now[@"resolved"] isEqual:item[@"resolved"]]) {
            if (error)
                *error = SE(NSLocalizedString(@"所选文件已变化，请重新选择", nil));
            return nil;
        }
        [plan addObject:item];
    }
    // 选中父目录即包含子项，避免重复计数与删除。
    NSMutableArray *minimal = [NSMutableArray new];
    for (NSDictionary *item in plan) {
        BOOL covered = NO;
        for (NSDictionary *parent in plan)
            if (parent != item && [item[@"path"] hasPrefix:[parent[@"path"] stringByAppendingString:@"/"]]) {
                covered = YES;
                break;
            }
        if (!covered)
            [minimal addObject:item];
    }
    unsigned long long bytes = 0;
    NSUInteger count = 0;
    for (NSDictionary *item in minimal) {
        NSDictionary *now = StorageItem(snapshot, item[@"category"], item[@"path"]);
        if (!now || ![now[@"signature"] isEqual:item[@"signature"]]) {
            if (error)
                *error = SE(NSLocalizedString(@"文件在清理期间变化，已停止剩余操作", nil));
            break;
        }
        if (![NSFileManager.defaultManager removeItemAtPath:item[@"path"] error:error])
            break;
        bytes += [item[@"bytes"] unsignedLongLongValue];
        count++;
    }
    if (count) {
        NSString *sdkRoot = Join(snapshot[@"library"], @"Caches/TweakBoxSDK");
        NSMutableSet *markers = [NSMutableSet new];
        for (NSUInteger i = 0; i < count; i++) {
            NSString *path = minimal[i][@"path"];
            if ([path hasPrefix:[sdkRoot stringByAppendingString:@"/"]]) {
                NSString *relative = [path substringFromIndex:sdkRoot.length + 1];
                NSString *digest = relative.pathComponents.firstObject;
                if (digest.length == 64)
                    [markers addObject:Join(Join(sdkRoot, digest), @".complete")];
            }
        }
        for (NSString *marker in markers)
            if (ItemRoot(snapshot, @"cache", marker))
                [NSFileManager.defaultManager removeItemAtPath:marker error:nil];
    }
    return @{@"removed" : @(bytes), @"items" : @(count)};
}

#if __has_include(<UIKit/UIKit.h>) && !defined(TWEAKBOX_STORAGE_TEST)
#import "TweakBoxTaskSupport.h"
#import "TweakBoxClassDump.h"
static NSString *Bytes(unsigned long long size) {
    return size ? [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile]
                : @"0 KB";
}
static UIViewController *StorageBrowser(NSDictionary *, NSString *, NSString *, NSMutableDictionary *, void (^)(void));

/// 分类徽章：11pt 胶囊底加细描边，文字与底色用动态色，
/// 描边图层颜色在深浅切换时刷新。
@interface TweakBoxStorageBadgeLabel : UILabel
@property (nonatomic, strong) UIColor *badgeColor;
@end
@implementation TweakBoxStorageBadgeLabel
- (void)setBadgeColor:(UIColor *)badgeColor {
    _badgeColor = badgeColor;
    self.textColor = badgeColor;
    self.backgroundColor = [badgeColor colorWithAlphaComponent:0.10];
    [self refreshBorder];
}
- (void)refreshBorder {
    self.layer.cornerRadius = 10;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.layer.borderWidth = 0.8;
    self.layer.borderColor = [[self.badgeColor colorWithAlphaComponent:0.35]
        resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self refreshBorder];
}
@end
#pragma mark - 存储空间页面

@interface TweakBoxStoragePage : UIViewController<UITableViewDataSource, UITableViewDelegate>
@property UITableView *tableView;
@property NSDictionary *snapshot;
@property NSMutableSet *selected;
@property UIButton *cleanButton;
@property BOOL working;
@property NSMutableDictionary *selectedItems;
@end
@implementation TweakBoxStoragePage
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    TweakBoxGlassApplyAppearancePreference(self);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"";
    self.navigationItem.titleView =
        TweakBoxGlassBarTitleView(NSLocalizedString(@"存储空间", nil));
    self.selectedItems = [NSMutableDictionary new];
    self.selected = [NSMutableSet new];
    TweakBoxGlassInstallPageBackground(self.view);
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    TweakBoxGlassStyleTableView(self.tableView);
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    self.tableView.contentInset = UIEdgeInsetsMake(10, 0, 84, 0);
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem =
        TweakBoxGlassBarIconButtonItem(@"arrow.clockwise", self, @selector(scan));
    self.navigationItem.rightBarButtonItem.accessibilityLabel = NSLocalizedString(@"刷新", nil);
    self.cleanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.cleanButton.translatesAutoresizingMaskIntoConstraints = NO;
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.background.cornerRadius = 18;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    configuration.baseBackgroundColor = TweakBoxAccentColor();
    configuration.baseForegroundColor = TweakBoxOnAccentColor();
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(11, 18, 11, 18);
    configuration.titleTextAttributesTransformer =
        ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
            NSMutableDictionary *result = [attributes mutableCopy];
            result[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            return result;
        };
    self.cleanButton.configuration = configuration;
    // 清理按钮写死在清理分组内底部（见 cellForRowAtIndexPath），不悬浮遮挡列表。
    [self.cleanButton addTarget:self action:@selector(confirm) forControlEvents:UIControlEventTouchUpInside];
    NSDictionary *cached = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"TweakBoxStorageSummary"];
    if ([cached[@"groups"] isKindOfClass:NSArray.class])
        self.snapshot = cached;
    if (!self.snapshot) {
        NSMutableArray *groups = [NSMutableArray new];
        for (NSDictionary *d in Definitions()) {
            NSMutableDictionary *g = [d mutableCopy];
            g[@"bytes"] = @0;
            g[@"pending"] = @YES;
            [groups addObject:g];
        }
        self.snapshot = @{@"groups" : groups, @"pending" : @YES};
    }
    [self.tableView reloadData];
    [self scan];
}
- (NSArray *)cleanupGroups {
    NSMutableArray *out = [NSMutableArray new];
    for (NSDictionary *g in self.snapshot[@"groups"])
        if ([g[@"clear"] boolValue])
            [out addObject:g];
    return out;
}
- (unsigned long long)selectedBytes {
    unsigned long long bytes = 0;
    for (NSDictionary *g in self.snapshot[@"groups"])
        if ([self.selected containsObject:g[@"id"]])
            bytes += [g[@"bytes"] unsignedLongLongValue];
    for (NSDictionary *item in self.selectedItems.allValues)
        bytes += [item[@"bytes"] unsignedLongLongValue];
    return bytes;
}
- (void)updateButton {
    UIButtonConfiguration *configuration = self.cleanButton.configuration;
    configuration.title = [NSString stringWithFormat:NSLocalizedString(@"清理所选 · %@", nil),
                                                     Bytes(self.selectedBytes)];
    self.cleanButton.configuration = configuration;
    self.cleanButton.hidden = self.selectedBytes == 0;
    self.cleanButton.enabled = !self.working && self.selectedBytes > 0;
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, !self.working);
}
- (void)scan {
    if (self.working)
        return;
    self.working = YES;
    [self updateButton];
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject,
             *lib = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
    NSString *temporary = NSTemporaryDirectory();
    static dispatch_queue_t scanQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        scanQueue = dispatch_queue_create("com.xuegao.storage.scan", DISPATCH_QUEUE_SERIAL);
    });
    __weak typeof(self) weak = self;
    dispatch_async(scanQueue, ^{
        NSDictionary *data =
            StorageScan(docs, lib, temporary, NSBundle.mainBundle.bundlePath, ^(NSDictionary *partial) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    typeof(self) page = weak;
                    if (!page)
                        return;
                    page.snapshot = partial;
                    [page.tableView reloadData];
                });
            });
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weak;
            if (!self)
                return;
            NSMutableDictionary *summary = [data mutableCopy];
            [summary removeObjectForKey:@"entries"];
            for (NSString *key in @[ @"documents", @"library", @"temporary", @"bundle" ])
                [summary removeObjectForKey:key];
            [NSUserDefaults.standardUserDefaults setObject:summary forKey:@"TweakBoxStorageSummary"];
            self.snapshot = data;
            self.working = NO;
            [self.selected removeAllObjects];
            [self.selectedItems removeAllObjects];
            self.tableView.backgroundView = nil;
            [self.tableView reloadData];
            [self updateButton];
        });
    });
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return 2;
}
// 每组三行：分组标题、玻璃组卡、脚注，与设置首页分组同一排布，
// 不用系统 insetGrouped 的小圆角卡面。
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return 3;
}
- (UITableViewCell *)textCell:(NSString *)text header:(BOOL)header top:(CGFloat)top bottom:(CGFloat)bottom {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = UIColor.clearColor;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UILabel *label = [UILabel new];
    label.text = text;
    label.numberOfLines = 0;
    label.font = header ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
                        : [UIFont systemFontOfSize:12];
    label.textColor = header ? [UIColor.labelColor colorWithAlphaComponent:0.72]
                             : UIColor.secondaryLabelColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:label];
    NSLayoutConstraint *width =
        [label.widthAnchor constraintEqualToAnchor:cell.contentView.widthAnchor constant:-44];
    width.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:cell.contentView.centerXAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.leadingAnchor constant:22],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.contentView.trailingAnchor constant:-22],
        [label.widthAnchor constraintLessThanOrEqualToConstant:728],
        width,
        [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:top],
        [label.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-bottom],
    ]];
    return cell;
}
- (UIView *)dividerWithLeading:(CGFloat)leading {
    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *line = [UIView new];
    line.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.10];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [container.heightAnchor constraintEqualToConstant:3],
        [line.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:leading],
        [line.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [line.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [line.heightAnchor constraintEqualToConstant:1],
    ]];
    return container;
}
// 设置首页同款分组大卡：28 圆角毛玻璃、卡内边距 12、行间分隔线。
- (UITableViewCell *)groupCellWithRows:(NSArray<UIView *> *)rows dividerLeading:(CGFloat)leading {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = UIColor.clearColor;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *card = TweakBoxGlassCardView(28);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:card];
    NSLayoutConstraint *width =
        [card.widthAnchor constraintEqualToAnchor:cell.contentView.widthAnchor constant:-32];
    width.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:cell.contentView.centerXAnchor],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [card.widthAnchor constraintLessThanOrEqualToConstant:728],
        width,
        [card.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [card.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
    ]];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
    ]];
    for (UIView *row in rows) {
        if (stack.arrangedSubviews.count)
            [stack addArrangedSubview:[self dividerWithLeading:leading]];
        [stack addArrangedSubview:row];
    }
    return cell;
}
- (UIView *)overviewRow:(NSInteger)row {
    unsigned long long total = [self.snapshot[@"deviceTotal"] unsignedLongLongValue],
                       free = [self.snapshot[@"deviceFree"] unsignedLongLongValue];
    UIView *view = [UIView new];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:TweakBoxGlassBadgeImage(row == 0 ? @"internaldrive.fill" : @"app.fill",
                                              UIColor.labelColor, self.traitCollection)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *title = [UILabel new];
    title.text = row == 0 ? NSLocalizedString(@"本机存储空间", nil) : NSLocalizedString(@"TweakBox 占用", nil);
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.numberOfLines = 0;
    UILabel *detail = [UILabel new];
    detail.text =
        row == 0 ? [NSString stringWithFormat:NSLocalizedString(@"已用 %@ / 共 %@\n可用 %@", nil),
                                              Bytes(total > free ? total - free : 0), Bytes(total), Bytes(free)]
                 : [NSString stringWithFormat:NSLocalizedString(@"%@ · 清理项目见下方", nil),
                                              [self.snapshot[@"pending"] boolValue]
                                                  ? NSLocalizedString(@"统计中", nil)
                                                  : Bytes([self.snapshot[@"total"] unsignedLongLongValue])];
    if (!total && row == 0)
        detail.text = NSLocalizedString(@"正在读取本机容量…", nil);
    detail.font = [UIFont systemFontOfSize:13];
    detail.textColor = UIColor.secondaryLabelColor;
    detail.numberOfLines = 0;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[ title, detail ]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;
    for (UIView *subview in @[ icon, text ]) {
        subview.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:subview];
    }
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:6],
        [icon.widthAnchor constraintEqualToConstant:42],
        [icon.heightAnchor constraintEqualToConstant:42],
        [icon.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [text.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [text.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-6],
        [text.topAnchor constraintEqualToAnchor:view.topAnchor constant:10],
        [text.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-10],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:62],
    ]];
    return view;
}
- (UIView *)cleanupRow:(NSDictionary *)g index:(NSInteger)index {
    NSString *key = g[@"id"];
    BOOL checked = [self.selected containsObject:key];
    BOOL partial = NO;
    for (NSDictionary *item in self.selectedItems.allValues)
        if ([item[@"category"] isEqual:key])
            partial = YES;
    NSString *badgeText = [key isEqual:@"trash"]                            ? NSLocalizedString(@"永久删除", nil)
                          : [key isEqual:@"headers"]                        ? NSLocalizedString(@"重要文件", nil)
                          : [@[ @"builds", @"exports" ] containsObject:key] ? NSLocalizedString(@"建议保留", nil)
                                                                            : NSLocalizedString(@"低重要性", nil);
    NSDictionary *names = @{
        @"cache" : NSLocalizedString(@"SDK 与缓存", nil),
        @"temporary" : NSLocalizedString(@"过期临时文件", nil),
        @"builds" : NSLocalizedString(@"构建文件", nil),
        @"exports" : NSLocalizedString(@"头文件 ZIP", nil),
        @"headers" : NSLocalizedString(@"导出头文件", nil),
    };
    NSDictionary *summaries = @{
        @"cache" : NSLocalizedString(@"清理后自动生成，首次构建稍慢", nil),
        @"temporary" : NSLocalizedString(@"仅删除超过 24 小时的临时文件", nil),
        @"builds" : NSLocalizedString(@"删除产物和日志，项目源码保留", nil),
        @"exports" : NSLocalizedString(@"删除导出 ZIP，分享时需重新生成", nil),
        @"headers" : NSLocalizedString(@"删除头文件，需原 IPA 重新导出", nil),
        @"trash" : NSLocalizedString(@"永久删除回收站内容，结束恢复期", nil)
    };
    UIView *view = [UIView new];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.layer.cornerRadius = 18;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    UIImageView *choice = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:checked   ? @"checkmark.circle.fill"
                                                 : partial ? @"minus.circle.fill"
                                                           : @"circle"]];
    choice.tintColor = checked || partial ? TweakBoxAccentColor() : UIColor.tertiaryLabelColor;
    choice.contentMode = UIViewContentModeScaleAspectFit;
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:TweakBoxGlassBadgeImage(TweakBoxGlassFilledSymbolName(g[@"symbol"]),
                                              UIColor.labelColor, self.traitCollection)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *title = [UILabel new];
    title.text = names[key] ?: g[@"name"];
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.numberOfLines = 1;
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    TweakBoxStorageBadgeLabel *badge = [TweakBoxStorageBadgeLabel new];
    badge.text = [NSString stringWithFormat:@"  %@  ", badgeText];
    badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    badge.badgeColor = UIColor.labelColor;
    [badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [badge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [title setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    UIView *spacer = [UIView new];
    UIStackView *heading = [[UIStackView alloc] initWithArrangedSubviews:@[ title, badge, spacer ]];
    heading.spacing = 6;
    heading.alignment = UIStackViewAlignmentCenter;
    UILabel *summary = [UILabel new];
    summary.text = summaries[key] ?: g[@"impact"];
    summary.font = [UIFont systemFontOfSize:13];
    summary.textColor = UIColor.secondaryLabelColor;
    summary.numberOfLines = 2;
    summary.lineBreakMode = NSLineBreakByTruncatingTail;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[ heading, summary ]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;
    UILabel *size = [UILabel new];
    size.text =
        [g[@"pending"] boolValue] ? NSLocalizedString(@"统计中", nil) : Bytes([g[@"bytes"] unsignedLongLongValue]);
    size.textColor = UIColor.secondaryLabelColor;
    size.font = [UIFont systemFontOfSize:13];
    [size setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [size setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    for (UIView *subview in @[ choice, icon, text, size ]) {
        subview.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:subview];
    }
    [NSLayoutConstraint activateConstraints:@[
        [choice.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:6],
        [choice.widthAnchor constraintEqualToConstant:22],
        [choice.heightAnchor constraintEqualToConstant:22],
        [choice.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [icon.leadingAnchor constraintEqualToAnchor:choice.trailingAnchor constant:12],
        [icon.widthAnchor constraintEqualToConstant:42],
        [icon.heightAnchor constraintEqualToConstant:42],
        [icon.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [text.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [text.trailingAnchor constraintEqualToAnchor:size.leadingAnchor constant:-10],
        [text.topAnchor constraintEqualToAnchor:view.topAnchor constant:10],
        [text.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-10],
        [size.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-6],
        [size.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [badge.heightAnchor constraintEqualToConstant:20],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:62],
    ]];
    // 整行点按进分类浏览，圆圈单独全选/取消，与原行为一致。
    UIButton *open = [UIButton buttonWithType:UIButtonTypeCustom];
    open.tag = index;
    open.accessibilityLabel =
        [NSString stringWithFormat:@"%@，%@，%@", g[@"name"], size.text,
                                   [badgeText stringByAppendingFormat:@"，%@", summary.text]];
    open.accessibilityValue = checked   ? NSLocalizedString(@"已选择", nil)
                              : partial ? NSLocalizedString(@"部分选择", nil)
                                        : NSLocalizedString(@"未选择", nil);
    [open addTarget:self action:@selector(openCategory:) forControlEvents:UIControlEventTouchUpInside];
    [open addTarget:self
                  action:@selector(rowPressed:)
        forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [open addTarget:self
                  action:@selector(rowReleased:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                         UIControlEventTouchDragExit | UIControlEventTouchCancel];
    open.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:open];
    UIButton *toggle = [UIButton buttonWithType:UIButtonTypeSystem];
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    toggle.accessibilityLabel = [g[@"name"] stringByAppendingString:NSLocalizedString(@"，全选或取消", nil)];
    __weak typeof(self) weak = self;
    [toggle addAction:[UIAction actionWithHandler:^(UIAction *a) {
                [weak toggleCategory:key];
            }]
        forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:toggle];
    [NSLayoutConstraint activateConstraints:@[
        [open.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [open.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [open.topAnchor constraintEqualToAnchor:view.topAnchor],
        [open.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [toggle.centerXAnchor constraintEqualToAnchor:choice.centerXAnchor],
        [toggle.centerYAnchor constraintEqualToAnchor:choice.centerYAnchor],
        [toggle.widthAnchor constraintEqualToConstant:44],
        [toggle.heightAnchor constraintEqualToConstant:44],
    ]];
    return view;
}
- (void)rowPressed:(UIButton *)sender {
    sender.superview.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.08];
}
- (void)rowReleased:(UIButton *)sender {
    sender.superview.backgroundColor = UIColor.clearColor;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    if (i.row == 0)
        return [self textCell:i.section == 0 ? NSLocalizedString(@"空间概览", nil)
                                             : NSLocalizedString(@"清理项目", nil)
                       header:YES
                          top:i.section == 0 ? 0 : 18
                       bottom:8];
    if (i.row == 2)
        return [self textCell:i.section == 0
                                  ? NSLocalizedString(@"含程序及本机数据，占用估算可能与系统统计略有差异。", nil)
                                  : NSLocalizedString(@"选择需要清理的内容，重要文件请先导出。", nil)
                       header:NO
                          top:6
                       bottom:2];
    if (i.section == 0)
        return [self groupCellWithRows:@[ [self overviewRow:0], [self overviewRow:1] ] dividerLeading:60];
    NSMutableArray *rows = [NSMutableArray new];
    NSArray *groups = self.cleanupGroups;
    for (NSInteger index = 0; index < (NSInteger)groups.count; index++)
        [rows addObject:[self cleanupRow:groups[index] index:index]];
    if (self.selectedBytes > 0) {
        // 有所选时按钮作为分组内最后一行随内容排，不悬浮遮挡。
        UIView *buttonRow = [UIView new];
        buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
        [buttonRow addSubview:self.cleanButton];
        [NSLayoutConstraint activateConstraints:@[
            [self.cleanButton.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor constant:6],
            [self.cleanButton.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor constant:-6],
            [self.cleanButton.topAnchor constraintEqualToAnchor:buttonRow.topAnchor constant:10],
            [self.cleanButton.bottomAnchor constraintEqualToAnchor:buttonRow.bottomAnchor constant:-6],
            [self.cleanButton.heightAnchor constraintGreaterThanOrEqualToConstant:46],
        ]];
        [rows addObject:buttonRow];
    }
    return [self groupCellWithRows:rows dividerLeading:94];
}
- (void)toggleCategory:(NSString *)key {
    if (self.working)
        return;
    BOOL had = [self.selected containsObject:key];
    [self.selected removeObject:key];
    for (NSString *path in self.selectedItems.allKeys)
        if ([self.selectedItems[path][@"category"] isEqual:key])
            [self.selectedItems removeObjectForKey:path];
    if (!had)
        [self.selected addObject:key];
    [self.tableView reloadData];
    [self updateButton];
}
- (void)openCategory:(UIButton *)sender {
    if (self.working)
        return;
    NSDictionary *g = self.cleanupGroups[sender.tag];
    NSString *key = g[@"id"];
    if ([self.selected containsObject:key]) {
        [self.selected removeObject:key];
        for (NSDictionary *root in self.snapshot[@"entries"])
            if ([root[@"category"] isEqual:key])
                self.selectedItems[root[@"path"]] = root;
    }
    __weak typeof(self) weak = self;
    [self.navigationController pushViewController:StorageBrowser(self.snapshot, key, nil, self.selectedItems,
                                                                 ^{
                                                                     [weak.tableView reloadData];
                                                                     [weak updateButton];
                                                                 })
                                         animated:YES];
}

- (void)message:(NSString *)title text:(NSString *)text {
    [TweakBoxGlassPresenter presentMessageFrom:self
                                         title:title
                                       message:text
                                  confirmTitle:NSLocalizedString(@"好", nil)
                                       handler:nil];
}
- (void)confirm {
    if (self.working || !self.selectedBytes)
        return;
    NSMutableArray *lines = [NSMutableArray new];
    for (NSDictionary *item in self.selectedItems.allValues)
        [lines addObject:[NSString stringWithFormat:@"%@ · %@", [item[@"path"] lastPathComponent],
                                                    Bytes([item[@"bytes"] unsignedLongLongValue])]];
    for (NSDictionary *g in self.cleanupGroups)
        if ([self.selected containsObject:g[@"id"]] ||
            [self.selectedItems.allValues
                filteredArrayUsingPredicate:[NSPredicate
                                                predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *bindings) {
                                                    return [item[@"category"] isEqual:g[@"id"]];
                                                }]]
                .count)
            [lines addObject:[NSString stringWithFormat:@"%@（%@）\n%@", g[@"name"],
                                                        Bytes([g[@"bytes"] unsignedLongLongValue]), g[@"impact"]]];
    __weak typeof(self) weakSelf = self;
    [TweakBoxGlassPresenter
        presentConfirmFrom:self
                     title:[NSString stringWithFormat:NSLocalizedString(@"清理约 %@？", nil),
                                                      Bytes(self.selectedBytes)]
                   message:[[lines componentsJoinedByString:@"\n\n"]
                               stringByAppendingString:NSLocalizedString(
                                   @"\n\n这些内容将直接删除，请确认已保存需要的文件。", nil)]
              confirmTitle:NSLocalizedString(@"确认清理", nil)
             cancelHandler:nil
            confirmHandler:^{
                [weakSelf clean];
            }];
}
- (void)clean {
    if (TweakBoxTaskIsActive() || TweakBoxClassDumpIsActive()) {
        [self message:NSLocalizedString(@"有任务正在处理", nil)
                 text:NSLocalizedString(@"请等待当前任务完成后再清理。", nil)];
        return;
    }
    self.working = YES;
    [self updateButton];
    self.navigationItem.hidesBackButton = YES;
    self.navigationController.interactivePopGestureRecognizer.enabled = NO;
    UIWindow *window = self.view.window;
    window.userInteractionEnabled = NO;
    self.navigationItem.titleView = TweakBoxGlassSpinnerView();
    NSDictionary *snapshot = self.snapshot;
    NSSet *selected = [self.selected copy];
    NSMutableArray *items = [self.selectedItems.allValues mutableCopy];
    for (NSDictionary *root in snapshot[@"entries"])
        if ([selected containsObject:root[@"category"]])
            [items addObject:root];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSDictionary *result = nil;
            if (TweakBoxTaskIsActive() || TweakBoxClassDumpIsActive())
                error = SE(NSLocalizedString(@"有任务正在处理，请稍后再试。", nil));
            else
                result = TweakBoxStorageCleanItems(snapshot, items, &error);
            dispatch_async(dispatch_get_main_queue(), ^{
                window.userInteractionEnabled = YES;
                self.navigationItem.titleView =
                    TweakBoxGlassBarTitleView(NSLocalizedString(@"存储空间", nil));
                self.navigationItem.hidesBackButton = NO;
                self.navigationController.interactivePopGestureRecognizer.enabled = YES;
                self.working = NO;
                [self scan];
                [self message:error ? NSLocalizedString(@"清理未全部完成", nil) : NSLocalizedString(@"清理完成", nil)
                         text:[NSString stringWithFormat:NSLocalizedString(@"已释放约 %@\n%@", nil),
                                                         Bytes([result[@"removed"] unsignedLongLongValue]),
                                                         error.localizedDescription
                                                             ?: NSLocalizedString(@"其他文件未作更改。", nil)]];
            });
        }
    });
}
@end

#pragma mark - 分类浏览页面

@interface TweakBoxStorageBrowser : UITableViewController
@property NSDictionary *snapshot;
@property NSString *category;
@property NSString *directory;
@property NSArray *items;
@property NSMutableDictionary *selection;
@property (copy) void (^changed)(void);
@end
@implementation TweakBoxStorageBrowser
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"";
    self.navigationItem.titleView = TweakBoxGlassBarTitleView([self barTitle]);
    TweakBoxGlassStyleTableView(self.tableView);
    self.tableView.backgroundView = TweakBoxGlassPageBackgroundView();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.contentInset = UIEdgeInsetsMake(10, 0, 92, 0);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem =
        TweakBoxGlassBarTextButtonItem(NSLocalizedString(@"全选", nil), NO, self, @selector(selectAll));
    [self loadItems];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    TweakBoxGlassApplyAppearancePreference(self);
    [self.tableView reloadData];
}
/// 顶栏标题跟随打开位置：子目录显示目录名，分类根显示分类名。
- (NSString *)barTitle {
    if (self.directory.length)
        return self.directory.lastPathComponent;
    NSDictionary *names = @{
        @"cache" : NSLocalizedString(@"SDK 与缓存", nil),
        @"temporary" : NSLocalizedString(@"过期临时文件", nil),
        @"projectAttachments" : NSLocalizedString(@"项目附件", nil),
        @"projectBuilds" : NSLocalizedString(@"项目构建结果", nil),
        @"builds" : NSLocalizedString(@"构建文件", nil),
        @"exports" : NSLocalizedString(@"头文件 ZIP", nil),
        @"headers" : NSLocalizedString(@"导出头文件", nil),
        @"trash" : NSLocalizedString(@"回收站", nil),
    };
    if (names[self.category])
        return names[self.category];
    for (NSDictionary *group in self.snapshot[@"groups"])
        if ([group[@"id"] isEqual:self.category] && group[@"name"])
            return group[@"name"];
    return NSLocalizedString(@"存储空间", nil);
}
- (void)loadItems {
    UIView *background = TweakBoxGlassPageBackgroundView();
    UIView *spinner = TweakBoxGlassSpinnerView();
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [background addSubview:spinner];
    [NSLayoutConstraint activateConstraints:@[
        [spinner.centerXAnchor constraintEqualToAnchor:background.centerXAnchor],
        [spinner.centerYAnchor constraintEqualToAnchor:background.centerYAnchor]
    ]];
    self.tableView.backgroundView = background;
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, NO);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        NSArray *items = TweakBoxStorageChildren(self.snapshot, self.category, self.directory, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.items = items ?: @[];
            self.tableView.backgroundView = self.items.count
                ? TweakBoxGlassPageBackgroundView()
                : TweakBoxGlassEmptyBackgroundView(
                      error.localizedDescription ?: NSLocalizedString(@"没有可清理文件", nil), @"tray");
            TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, self.items.count > 0);
            [self.tableView reloadData];
        });
    });
}
- (BOOL)chosen:(NSString *)path {
    for (NSString *selected in self.selection)
        if ([path isEqual:selected] || [path hasPrefix:[selected stringByAppendingString:@"/"]])
            return YES;
    return NO;
}
- (void)toggleSelection:(NSDictionary *)item {
    NSString *path = item[@"path"];
    if ([self chosen:path]) { // 取消子项前，先把已选祖先拆成兄弟项。
        for (NSString *selected in self.selection.allKeys)
            if ([path isEqual:selected] || [path hasPrefix:[selected stringByAppendingString:@"/"]]) {
                [self.selection removeObjectForKey:selected];
                if (![path isEqual:selected]) {
                    NSString *cursor = selected;
                    while (![cursor isEqual:path]) {
                        NSArray *children = TweakBoxStorageChildren(self.snapshot, self.category, cursor, nil);
                        NSString *next = nil;
                        for (NSDictionary *child in children) {
                            NSString *childPath = child[@"path"];
                            if ([path isEqual:childPath] || [path hasPrefix:[childPath stringByAppendingString:@"/"]])
                                next = childPath;
                            else
                                self.selection[childPath] = child;
                        }
                        if (!next)
                            break;
                        cursor = next;
                    }
                }
            }
    } else {
        for (NSString *selected in self.selection.allKeys)
            if ([selected hasPrefix:[path stringByAppendingString:@"/"]])
                [self.selection removeObjectForKey:selected];
        self.selection[path] = item;
    }
}
- (void)performSelection:(void (^)(void))operation {
    UIWindow *window = self.view.window;
    window.userInteractionEnabled = NO;
    self.navigationItem.titleView = TweakBoxGlassSpinnerView();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        operation();
        dispatch_async(dispatch_get_main_queue(), ^{
            window.userInteractionEnabled = YES;
            self.navigationItem.titleView = TweakBoxGlassBarTitleView([self barTitle]);
            [self.tableView reloadData];
            if (self.changed)
                self.changed();
        });
    });
}
- (void)toggle:(NSDictionary *)item {
    [self performSelection:^{
        [self toggleSelection:item];
    }];
}
- (void)selectAll {
    [self performSelection:^{
        BOOL all = YES;
        for (NSDictionary *item in self.items)
            if (![self chosen:item[@"path"]])
                all = NO;
        for (NSDictionary *item in self.items) {
            BOOL chosen = [self chosen:item[@"path"]];
            if (all ? chosen : !chosen)
                [self toggleSelection:item];
        }
    }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return 2;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? (NSInteger)self.items.count : (self.items.count ? 1 : 0);
}
// 行独立玻璃卡：20 圆角、卡内边距 16/12，与文件列表行同一档。
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = UIColor.clearColor;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (i.section == 1) {
        UILabel *label = [UILabel new];
        label.text = NSLocalizedString(@"点击目录查看内部文件，点击右侧圆圈选择清理项。", nil);
        label.font = [UIFont systemFontOfSize:12];
        label.textColor = UIColor.secondaryLabelColor;
        label.numberOfLines = 0;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:label];
        NSLayoutConstraint *width =
            [label.widthAnchor constraintEqualToAnchor:cell.contentView.widthAnchor constant:-44];
        width.priority = UILayoutPriorityRequired - 1;
        [NSLayoutConstraint activateConstraints:@[
            [label.centerXAnchor constraintEqualToAnchor:cell.contentView.centerXAnchor],
            [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.leadingAnchor constant:22],
            [label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.contentView.trailingAnchor constant:-22],
            [label.widthAnchor constraintLessThanOrEqualToConstant:728],
            width,
            [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:6],
            [label.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-2],
        ]];
        return cell;
    }
    NSDictionary *item = self.items[i.row];
    NSString *path = item[@"path"];
    UIView *card = TweakBoxGlassCardView(20);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:card];
    NSLayoutConstraint *cardWidth =
        [card.widthAnchor constraintEqualToAnchor:cell.contentView.widthAnchor constant:-32];
    cardWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:cell.contentView.centerXAnchor],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [card.widthAnchor constraintLessThanOrEqualToConstant:728],
        cardWidth,
        [card.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:6],
        [card.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-6],
    ]];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:TweakBoxGlassBadgeImage([item[@"directory"] boolValue] ? @"folder.fill" : @"doc.fill",
                                              UIColor.labelColor, self.traitCollection)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *title = [UILabel new];
    title.text =
        [NSString stringWithFormat:@"%@ · %@", path.lastPathComponent, Bytes([item[@"bytes"] unsignedLongLongValue])];
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSString *relative = path;
    for (NSString *root in @[ self.snapshot[@"documents"], self.snapshot[@"library"], self.snapshot[@"temporary"] ])
        if ([path hasPrefix:[root stringByAppendingString:@"/"]]) {
            relative =
                [NSString stringWithFormat:@"%@/%@", root.lastPathComponent, [path substringFromIndex:root.length + 1]];
            break;
        }
    UILabel *detail = [UILabel new];
    detail.text = relative;
    detail.font = [UIFont systemFontOfSize:13];
    detail.textColor = UIColor.secondaryLabelColor;
    detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[ title, detail ]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;
    UIButton *check = [UIButton buttonWithType:UIButtonTypeSystem];
    [check setImage:[UIImage systemImageNamed:[self chosen:path] ? @"checkmark.circle.fill" : @"circle"]
           forState:UIControlStateNormal];
    // 圆圈与清理列表左侧小圆圈同为 22，按钮点按区与位置不变。
    check.imageView.contentMode = UIViewContentModeScaleAspectFit;
    check.imageView.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [check.imageView.widthAnchor constraintEqualToConstant:22],
        [check.imageView.heightAnchor constraintEqualToConstant:22],
        [check.imageView.centerXAnchor constraintEqualToAnchor:check.centerXAnchor],
        [check.imageView.centerYAnchor constraintEqualToAnchor:check.centerYAnchor],
    ]];
    check.tintColor = [self chosen:path] ? TweakBoxAccentColor() : UIColor.tertiaryLabelColor;
    check.accessibilityLabel =
        [path.lastPathComponent stringByAppendingString:NSLocalizedString(@"，选择或取消", nil)];
    [check addAction:[UIAction actionWithHandler:^(UIAction *action) {
               [self toggle:item];
           }]
        forControlEvents:UIControlEventTouchUpInside];
    check.accessibilityValue =
        [self chosen:path] ? NSLocalizedString(@"已选择", nil) : NSLocalizedString(@"未选择", nil);
    // 可进入的文件夹行尾补箭头（与行尾统一箭头同档），文件行不加。
    UIImageView *chevron = nil;
    if ([item[@"directory"] boolValue]) {
        chevron = [[UIImageView alloc]
            initWithImage:[UIImage systemImageNamed:@"chevron.right"
                                  withConfiguration:[UIImageSymbolConfiguration
                                                        configurationWithPointSize:13
                                                                            weight:UIImageSymbolWeightSemibold]]];
        chevron.tintColor = UIColor.tertiaryLabelColor;
        chevron.contentMode = UIViewContentModeScaleAspectFit;
    }
    NSMutableArray *subviews = [NSMutableArray arrayWithObjects:icon, text, check, nil];
    if (chevron)
        [subviews addObject:chevron];
    for (UIView *subview in subviews) {
        subview.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:subview];
    }
    NSMutableArray *constraints = [NSMutableArray arrayWithObjects:
        [icon.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [icon.widthAnchor constraintEqualToConstant:42],
        [icon.heightAnchor constraintEqualToConstant:42],
        [icon.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [text.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [text.trailingAnchor constraintEqualToAnchor:check.leadingAnchor constant:-10],
        [text.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [text.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
        [check.widthAnchor constraintEqualToConstant:44],
        [check.heightAnchor constraintEqualToConstant:44],
        [check.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [card.heightAnchor constraintGreaterThanOrEqualToConstant:66],
        nil];
    if (chevron) {
        [constraints addObjectsFromArray:@[
            [chevron.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
            [chevron.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [check.trailingAnchor constraintEqualToAnchor:chevron.leadingAnchor constant:-2],
        ]];
    } else {
        [constraints addObject:[check.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-5]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
    [t deselectRowAtIndexPath:i animated:YES];
    if (i.section != 0)
        return;
    NSDictionary *item = self.items[i.row];
    if ([item[@"directory"] boolValue])
        [self.navigationController
            pushViewController:StorageBrowser(self.snapshot, self.category, item[@"path"], self.selection, self.changed)
                      animated:YES];
    else
        [self toggle:item];
}
@end
static UIViewController *StorageBrowser(NSDictionary *snapshot, NSString *category, NSString *directory,
                                        NSMutableDictionary *selection, void (^changed)(void)) {
    TweakBoxStorageBrowser *page = [[TweakBoxStorageBrowser alloc] initWithStyle:UITableViewStylePlain];
    page.snapshot = snapshot;
    page.category = category;
    page.directory = directory;
    page.selection = selection;
    page.changed = changed;
    return page;
}
#pragma mark - 入口

UIViewController *TweakBoxStorageController(void) {
    return [TweakBoxStoragePage new];
}
#endif
