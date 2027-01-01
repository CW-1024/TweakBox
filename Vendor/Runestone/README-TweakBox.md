# Runestone（vendored）

上游 simonbs/Runestone 0.5.2（MIT，见 LICENSE），源码直接并入
App target 离线编译。改动：去掉 Documentation/Resources/Theme.xcassets，
DefaultTheme 换成 TweakBox 的 GitHub 配色主题；tree-sitter 语言用
Vendor/TreeSitter 已 vendored 的解析器与查询，不用上游语言包。
