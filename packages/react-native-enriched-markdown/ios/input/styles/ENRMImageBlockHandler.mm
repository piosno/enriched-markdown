#import "ENRMImageBlockHandler.h"
#import "ENRMMarkdownSerializer.h"

/// Space above and below a picture, so it does not touch the lines around it.
static const CGFloat kENRMImageLineSpacing = 4.0;

@implementation ENRMImageBlockHandler

- (ENRMInputBlockType)blockType
{
  return ENRMInputBlockTypeImage;
}

- (void)applyAttributesToParagraphStyle:(NSMutableParagraphStyle *)paragraphStyle
                             attributes:(NSMutableDictionary<NSAttributedStringKey, id> *)attributes
                             blockRange:(ENRMBlockRange *)blockRange
                                  style:(ENRMInputFormatterStyle *)style
{
  // The attachment sets the line's height: no body line height clamps it.
  paragraphStyle.minimumLineHeight = 0;
  paragraphStyle.maximumLineHeight = 0;
  paragraphStyle.lineHeightMultiple = 0;
  paragraphStyle.firstLineHeadIndent = 0;
  paragraphStyle.headIndent = 0;
  paragraphStyle.paragraphSpacingBefore = kENRMImageLineSpacing;
  paragraphStyle.paragraphSpacing = kENRMImageLineSpacing;
}

- (NSString *)markdownLinePrefixForBlockRange:(ENRMBlockRange *)blockRange
{
  return @"";
}

- (nullable NSString *)markdownLineForBlockRange:(ENRMBlockRange *)blockRange
{
  if (!blockRange.isImage) {
    return nil;
  }
  return ENRMImageMarkdown(blockRange.imageURL, blockRange.imageAlt ?: @"");
}

@end
