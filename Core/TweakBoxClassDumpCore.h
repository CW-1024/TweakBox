// TweakBoxClassDumpCore.h — 头文件解析核心 C ABI（Rust 静态库）。
// visit_bytes 逐条回调 @interface 声明，回调返回非零继续、0 停止；
// 失败时 *error 置位，error 与返回值均用 tf_classdump_free 释放（可传 NULL）。
// 解析仅恢复 ObjC 元数据，不加载或执行镜像；加密镜像会被拒绝。
#ifndef TweakBoxClassDumpCore_h
#define TweakBoxClassDumpCore_h

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

int tf_classdump_visit_bytes(const unsigned char *data, size_t len, void *context,
                             int (*emit)(const unsigned char *chunk, size_t chunk_len, void *context), char **error);
void tf_classdump_free(char *value);

#ifdef __cplusplus
}
#endif

#endif /* TweakBoxClassDumpCore_h */
