// DylixDependencies.m — 引擎依赖的精简实现。
#import "DylixDependencies.h"
#import <UIKit/UIKit.h>

void DylixScreenAwakeSet(NSString *reason, BOOL active) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication.sharedApplication.idleTimerDisabled = active;
    });
}
NSString *DylixBuildInputFingerprint(NSString *root, NSDictionary *config) {
    return nil;
}
BOOL DylixBuildRestoreObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build,
                             NSString *object, NSString *cache) {
    return NO;
}
void DylixBuildSaveObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build, NSString *object,
                          NSString *cache) {}

NSString *DylixProjectSourceRoot(NSString *container) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![[fm attributesOfItemAtPath:container error:nil][NSFileType] isEqual:NSFileTypeDirectory])
        return nil;
    NSString *name = container.lastPathComponent;
    NSString *marker = [container stringByAppendingPathComponent:@".dylix-project-layout"];
    if (![[fm attributesOfItemAtPath:marker error:nil][NSFileType] isEqual:NSFileTypeRegular])
        return nil;
    NSString *record = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
    if (![record isEqual:name] || [name hasPrefix:@"."] ||
        [@[ @"builds", @"attachments" ] containsObject:name.lowercaseString])
        return nil;
    NSString *source = [container stringByAppendingPathComponent:name];
    return [[fm attributesOfItemAtPath:source error:nil][NSFileType] isEqual:NSFileTypeDirectory] ? source : nil;
}
