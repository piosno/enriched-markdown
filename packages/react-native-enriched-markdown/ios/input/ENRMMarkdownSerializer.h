#pragma once

#import "ENRMBlockRange.h"
#import "ENRMFormattingRange.h"

NS_ASSUME_NONNULL_BEGIN

@interface ENRMMarkdownSerializer : NSObject

+ (NSString *)serializePlainText:(NSString *)text ranges:(NSArray<ENRMFormattingRange *> *)ranges;

/// Block-aware serialization: serializes inline styles exactly as the inline-only
/// overload, then prepends each line's block prefix. `prefixProvider` is asked,
/// per block range, for the markdown line marker (e.g. @"# ", @"- "); returning
/// @"" or nil leaves the line unprefixed. With empty `blockRanges` the output is
/// identical to the inline-only overload.
+ (NSString *)serializePlainText:(NSString *)text
                          ranges:(NSArray<ENRMFormattingRange *> *)ranges
                     blockRanges:(NSArray<ENRMBlockRange *> *)blockRanges
             blockPrefixProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))prefixProvider;

/// Budops fork: as above, and `lineProvider` may write a block's whole line
/// instead (a block image's `![alt](url)`, standing for its U+FFFC). A U+FFFC no
/// block writes is dropped.
+ (NSString *)serializePlainText:(NSString *)text
                          ranges:(NSArray<ENRMFormattingRange *> *)ranges
                     blockRanges:(NSArray<ENRMBlockRange *> *)blockRanges
             blockPrefixProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))prefixProvider
               blockLineProvider:(NSString *_Nullable (^_Nullable)(ENRMBlockRange *blockRange))lineProvider;

@end

/// Budops fork: the Markdown line of a block image. The alt keeps to one line
/// and holds no brackets, and the url is written like a link destination, so
/// the line reads back as the same image.
FOUNDATION_EXPORT NSString *ENRMImageMarkdown(NSString *url, NSString *alt);

NS_ASSUME_NONNULL_END
