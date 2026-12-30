// TweakBoxLinkSupport.m — 文本视图链接识别实现。
#import "TweakBoxLinkSupport.h"
void TweakBoxEnableTextLinks(UITextView *view) {
    if (view.editable)
        return;
    if (!view.selectable)
        view.selectable = YES;
    if (view.dataDetectorTypes != UIDataDetectorTypeLink)
        view.dataDetectorTypes = UIDataDetectorTypeLink;
    NSDictionary *attributes = @{
        NSForegroundColorAttributeName : UIColor.systemBlueColor,
        NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle)
    };
    if (![view.linkTextAttributes isEqual:attributes])
        view.linkTextAttributes = attributes;
}
