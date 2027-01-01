// TweakBoxTreeSitter.m — tree-sitter 语法高亮桥接实现。
#import "TweakBoxTreeSitter.h"
#import "TweakBoxTreeSitterQueries.h"
#import <tree_sitter/api.h>

const TSLanguage *tree_sitter_objc(void);
const TSLanguage *tree_sitter_c(void);
const TSLanguage *tree_sitter_cpp(void);
const TSLanguage *tree_sitter_swift(void);

@implementation TweakBoxTSHighlight
@end

/// 语言名到语法与高亮查询的对应表。
static const TSLanguage *TweakBoxTSLanguage(NSString *name, NSString **query) {
    if ([name isEqualToString:@"objc"]) {
        *query = TweakBoxTSQuery_objc;
        return tree_sitter_objc();
    }
    if ([name isEqualToString:@"c"]) {
        *query = TweakBoxTSQuery_c;
        return tree_sitter_c();
    }
    if ([name isEqualToString:@"cpp"]) {
        *query = TweakBoxTSQuery_cpp;
        return tree_sitter_cpp();
    }
    if ([name isEqualToString:@"swift"]) {
        *query = TweakBoxTSQuery_swift;
        return tree_sitter_swift();
    }
    return NULL;
}

/// 编译好的查询按语言缓存，编辑器反复高亮不重复编译。
static TSQuery *TweakBoxTSCompiledQuery(NSString *name, const TSLanguage *language,
                                        NSString *source) {
    static NSMutableDictionary<NSString *, NSValue *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSValue *cached = cache[name];
        if (cached) return (TSQuery *)cached.pointerValue;
        uint32_t errorOffset = 0;
        TSQueryError error = TSQueryErrorNone;
        const char *utf8 = source.UTF8String;
        TSQuery *query = ts_query_new(language, utf8, (uint32_t)strlen(utf8),
                                      &errorOffset, &error);
        if (!query || error != TSQueryErrorNone) {
            if (query) ts_query_delete(query);
            cache[name] = [NSValue valueWithPointer:NULL];
            return NULL;
        }
        cache[name] = [NSValue valueWithPointer:query];
        return query;
    }
}

/// 节点文本（UTF-16 偏移直接对应 NSString）。
static NSString *TweakBoxTSNodeText(TSNode node, NSString *text) {
    uint32_t start = ts_node_start_byte(node) / 2;
    uint32_t end = ts_node_end_byte(node) / 2;
    if (end <= start || end > text.length) return @"";
    return [text substringWithRange:NSMakeRange(start, end - start)];
}

/// 祖先链里是否有指定类型的节点。
static BOOL TweakBoxTSHasAncestor(TSNode node, NSString *type, BOOL includeParent) {
    TSNode current = ts_node_parent(node);
    BOOL first = YES;
    while (!ts_node_is_null(current)) {
        if ((includeParent || !first) &&
            [type isEqualToString:@(ts_node_type(current))]) {
            return YES;
        }
        first = NO;
        current = ts_node_parent(current);
    }
    return NO;
}

/// 求值一条查询的谓词（#match? / #eq? / #has-ancestor? 等），
/// 不认识的谓词按通过处理，不误杀着色。
static BOOL TweakBoxTSPredicatesPass(TSQuery *query, TSQueryMatch match,
                                     NSString *text) {
    uint32_t count = 0;
    const TSQueryPredicateStep *steps =
        ts_query_predicates_for_pattern(query, match.pattern_index, &count);
    uint32_t i = 0;
    while (i < count) {
        // 谓词以 Done 步结尾：名字、参数…、Done。
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        NSString *name = nil;
        TSNode captureNode = {0};
        BOOL hasCapture = NO;
        while (i < count && steps[i].type != TSQueryPredicateStepTypeDone) {
            if (steps[i].type == TSQueryPredicateStepTypeString) {
                uint32_t length = 0;
                const char *value = ts_query_string_value_for_id(
                    query, steps[i].value_id, &length);
                NSString *string = [[NSString alloc] initWithBytes:value
                                                            length:length
                                                          encoding:NSUTF8StringEncoding];
                if (!name) name = string;
                else [args addObject:string ?: @""];
            } else if (steps[i].type == TSQueryPredicateStepTypeCapture) {
                for (uint16_t c = 0; c < match.capture_count; c++) {
                    if (match.captures[c].index == steps[i].value_id) {
                        captureNode = match.captures[c].node;
                        hasCapture = YES;
                        break;
                    }
                }
            }
            i++;
        }
        i++; // 跳过 Done
        if (!name || !hasCapture) continue;
        NSString *nodeText = TweakBoxTSNodeText(captureNode, text);
        if ([name isEqualToString:@"match?"] && args.count) {
            NSRegularExpression *regex =
                [NSRegularExpression regularExpressionWithPattern:args[0]
                                                          options:0
                                                            error:nil];
            if (regex && ![regex firstMatchInString:nodeText
                                            options:0
                                              range:NSMakeRange(0, nodeText.length)]) {
                return NO;
            }
        } else if ([name isEqualToString:@"eq?"] && args.count) {
            if (![nodeText isEqualToString:args[0]]) return NO;
        } else if ([name isEqualToString:@"not-eq?"] && args.count) {
            if ([nodeText isEqualToString:args[0]]) return NO;
        } else if (([name isEqualToString:@"has-ancestor?"] ||
                    [name isEqualToString:@"has-parent?"]) && args.count) {
            BOOL parentOnly = [name isEqualToString:@"has-parent?"];
            BOOL found = parentOnly
                ? [args[0] isEqualToString:@(ts_node_type(ts_node_parent(captureNode)))]
                : TweakBoxTSHasAncestor(captureNode, args[0], YES);
            if (!found) return NO;
        } else if (([name isEqualToString:@"not-has-ancestor?"] ||
                    [name isEqualToString:@"not-has-parent?"]) && args.count) {
            BOOL parentOnly = [name isEqualToString:@"not-has-parent?"];
            BOOL found = parentOnly
                ? [args[0] isEqualToString:@(ts_node_type(ts_node_parent(captureNode)))]
                : TweakBoxTSHasAncestor(captureNode, args[0], YES);
            if (found) return NO;
        }
    }
    return YES;
}

@implementation TweakBoxTreeSitter

+ (NSString *)languageForFileName:(NSString *)fileName {
    NSString *ext = fileName.pathExtension.lowercaseString;
    if ([@[@"m", @"h", @"x", @"xm"] containsObject:ext]) return @"objc";
    if ([@[@"c"] containsObject:ext]) return @"c";
    if ([@[@"mm", @"cc", @"cpp", @"cxx", @"hpp", @"hh", @"hxx"] containsObject:ext]) {
        return @"cpp";
    }
    if ([ext isEqualToString:@"swift"]) return @"swift";
    return nil;
}

+ (NSArray<TweakBoxTSHighlight *> *)highlightsForText:(NSString *)text
                                             language:(NSString *)language {
    NSString *source = nil;
    const TSLanguage *grammar = TweakBoxTSLanguage(language, &source);
    if (!grammar || !text.length) return @[];
    TSQuery *query = TweakBoxTSCompiledQuery(language, grammar, source);
    if (!query) return @[];

    TSParser *parser = ts_parser_new();
    if (!ts_parser_set_language(parser, grammar)) {
        ts_parser_delete(parser);
        return @[];
    }
    // UTF-16 输入：节点字节偏移除以 2 就是 NSString 偏移，
    // 中文与 emoji 都不偏移。
    NSUInteger length = text.length;
    unichar *buffer = malloc(length * sizeof(unichar));
    [text getCharacters:buffer range:NSMakeRange(0, length)];
    TSTree *tree = ts_parser_parse_string_encoding(
        parser, NULL, (const char *)buffer, (uint32_t)(length * sizeof(unichar)),
        TSInputEncodingUTF16LE);
    free(buffer);
    ts_parser_delete(parser);
    if (!tree) return @[];

    TSQueryCursor *cursor = ts_query_cursor_new();
    ts_query_cursor_exec(cursor, query, ts_tree_root_node(tree));
    NSMutableArray<TweakBoxTSHighlight *> *results = [NSMutableArray array];
    NSMutableArray<NSNumber *> *orders = [NSMutableArray array];
    TSQueryMatch match;
    while (ts_query_cursor_next_match(cursor, &match)) {
        if (!TweakBoxTSPredicatesPass(query, match, text)) continue;
        for (uint16_t c = 0; c < match.capture_count; c++) {
            TSQueryCapture capture = match.captures[c];
            uint32_t nameLength = 0;
            const char *name = ts_query_capture_name_for_id(
                query, capture.index, &nameLength);
            NSString *captureName = [[NSString alloc] initWithBytes:name
                                                             length:nameLength
                                                           encoding:NSUTF8StringEncoding];
            // 下划线开头的捕获是查询内部用的，不上色。
            if (!captureName.length || [captureName hasPrefix:@"_"]) continue;
            uint32_t start = ts_node_start_byte(capture.node) / 2;
            uint32_t end = ts_node_end_byte(capture.node) / 2;
            if (end <= start || end > length) continue;
            TweakBoxTSHighlight *highlight = [TweakBoxTSHighlight new];
            highlight.range = NSMakeRange(start, end - start);
            highlight.capture = captureName;
            [results addObject:highlight];
            [orders addObject:@(match.pattern_index)];
        }
    }
    ts_query_cursor_delete(cursor);
    ts_tree_delete(tree);

    // 大范围先上色、小范围后覆盖；同长时查询里靠后的规则赢。
    NSMutableArray<NSNumber *> *indexes = [NSMutableArray array];
    for (NSUInteger i = 0; i < results.count; i++) [indexes addObject:@(i)];
    NSArray<NSNumber *> *sorted = indexes;
    sorted = [sorted sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSUInteger lengthA = results[a.unsignedIntegerValue].range.length;
        NSUInteger lengthB = results[b.unsignedIntegerValue].range.length;
        if (lengthA != lengthB) return lengthA > lengthB ? NSOrderedAscending : NSOrderedDescending;
        return [orders[a.unsignedIntegerValue] compare:orders[b.unsignedIntegerValue]];
    }];
    NSMutableArray<TweakBoxTSHighlight *> *ordered = [NSMutableArray array];
    for (NSNumber *index in sorted) [ordered addObject:results[index.unsignedIntegerValue]];
    return ordered;
}

@end
