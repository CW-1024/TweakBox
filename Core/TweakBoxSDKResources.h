// 内置 SDK 解压校验与可用性检查。
#import <Foundation/Foundation.h>

// Call on the build worker. SDK data is extracted locally, never executed.
NSString *TweakBoxPrepareSDK(NSBundle *bundle, NSString *cacheRoot, NSError **error);

// Supported embedded SDK IDs and project overrides; nil settings means validation failed.
NSDictionary *TweakBoxSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error);
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version, NSError **error);

// Status only: never downloads or extracts on the UI thread.
BOOL TweakBoxSDKIsInstalled(NSBundle *bundle, NSString *cacheRoot, NSString *version);

// Available for selection: installed, bundled, or a locally verified pinned archive.
BOOL TweakBoxSDKIsAvailable(NSBundle *bundle, NSString *cacheRoot, NSString *version);
