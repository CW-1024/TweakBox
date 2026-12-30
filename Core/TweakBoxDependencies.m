// TweakBoxDependencies.m — 引擎依赖的精简实现。
#import "TweakBoxDependencies.h"
#import <UIKit/UIKit.h>

void TweakBoxScreenAwakeSet(NSString *reason, BOOL active) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication.sharedApplication.idleTimerDisabled = active;
    });
}
NSString *TweakBoxBuildInputFingerprint(NSString *root, NSDictionary *config) {
    return nil;
}
BOOL TweakBoxBuildRestoreObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build,
                             NSString *object, NSString *cache) {
    return NO;
}
void TweakBoxBuildSaveObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build, NSString *object,
                          NSString *cache) {}

NSString *TweakBoxProjectSourceRoot(NSString *container) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![[fm attributesOfItemAtPath:container error:nil][NSFileType] isEqual:NSFileTypeDirectory])
        return nil;
    NSString *name = container.lastPathComponent;
    NSString *marker = [container stringByAppendingPathComponent:@".tweakBox-project-layout"];
    if (![[fm attributesOfItemAtPath:marker error:nil][NSFileType] isEqual:NSFileTypeRegular])
        return nil;
    NSString *record = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
    if (![record isEqual:name] || [name hasPrefix:@"."] ||
        [@[ @"builds", @"attachments" ] containsObject:name.lowercaseString])
        return nil;
    NSString *source = [container stringByAppendingPathComponent:name];
    return [[fm attributesOfItemAtPath:source error:nil][NSFileType] isEqual:NSFileTypeDirectory] ? source : nil;
}
