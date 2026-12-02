#pragma once

#import "ENRMBlockHandler.h"

NS_ASSUME_NONNULL_BEGIN

/// Budops fork: block handler for a block image - a line holding exactly one
/// U+FFFC that stands for `![alt](url)`. The picture itself is the character's
/// attachment (ENRMInputImageAttachment, set by ENRMImageCoordinator); this
/// handler owns the line's paragraph style and its Markdown.
@interface ENRMImageBlockHandler : NSObject <ENRMBlockHandler>
@end

NS_ASSUME_NONNULL_END
