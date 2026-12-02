#import "ENRMImageEdits.h"
#import "ENRMInputBlockType.h"

static const unichar kNewline = '\n';

@implementation ENRMImageAdjustedEdit

- (instancetype)initWithRange:(NSRange)range text:(NSString *)text caret:(NSUInteger)caret changed:(BOOL)changed
{
  if (self = [super init]) {
    _range = range;
    _text = [text copy];
    _caret = caret;
    _changed = changed;
  }
  return self;
}

@end

static BOOL isNewlineAt(NSString *text, NSUInteger position)
{
  return position < text.length && [text characterAtIndex:position] == kNewline;
}

static BOOL containsImage(NSString *text, NSRange range, ENRMIsImageAt isImageAt)
{
  NSUInteger end = MIN(NSMaxRange(range), text.length);
  for (NSUInteger at = range.location; at < end; at++) {
    if ([text characterAtIndex:at] == kENRMImageCharacter && isImageAt(at)) {
      return YES;
    }
  }
  return NO;
}

ENRMImageAdjustedEdit *ENRMAdjustEditAroundImages(NSString *currentText, NSRange range, NSString *text,
                                                  ENRMIsImageAt isImageAt)
{
  NSUInteger length = currentText.length;
  NSUInteger start = MIN(range.location, length);
  NSUInteger end = MIN(NSMaxRange(range), length);
  NSString *inserted = text;
  NSUInteger caret = NSNotFound;

  // A deleted image takes its line along: deleting only what was on the line
  // would leave an empty line where the image stood.
  if (inserted.length == 0 && end > start && containsImage(currentText, NSMakeRange(start, end - start), isImageAt) &&
      (start == 0 || isNewlineAt(currentText, start - 1)) && (end == length || isNewlineAt(currentText, end)) &&
      !(start == 0 && end == length)) {
    if (end < length) {
      end++;
    } else {
      start--;
    }
  }

  BOOL imageBefore = start > 0 && isImageAt(start - 1);
  BOOL imageAfter = end < length && isImageAt(end);

  if (inserted.length > 0) {
    if (imageBefore && [inserted characterAtIndex:0] != kNewline) {
      inserted = [@"\n" stringByAppendingString:inserted];
    }
    if (imageAfter && [inserted characterAtIndex:inserted.length - 1] != kNewline) {
      inserted = [inserted stringByAppendingString:@"\n"];
      // The caret stays at the end of what was typed, above the image.
      caret = start + inserted.length - 1;
    } else if (imageAfter && !imageBefore && [inserted isEqualToString:@"\n"]) {
      // Enter in front of an image: a new line above it, the caret on it.
      caret = start;
    }
  } else if (end > start) {
    // A deletion that would join an image's line with its neighbour keeps the
    // line break between them.
    if (imageBefore && end < length && !isNewlineAt(currentText, end)) {
      inserted = @"\n";
    } else if (imageAfter && start > 0 && !isNewlineAt(currentText, start - 1)) {
      inserted = @"\n";
      caret = start;
    }
  }

  BOOL changed =
      start != range.location || end != NSMaxRange(range) || ![inserted isEqualToString:text] || caret != NSNotFound;
  return [[ENRMImageAdjustedEdit alloc] initWithRange:NSMakeRange(start, end - start)
                                                 text:inserted
                                                caret:caret
                                              changed:changed];
}

static ENRMImageKeyAction keyAction(ENRMImageKeyActionKind kind, NSUInteger start, NSUInteger end)
{
  return (ENRMImageKeyAction){.kind = kind, .start = start, .end = end};
}

ENRMImageKeyAction ENRMBackspaceAtImage(NSString *text, NSUInteger caret, ENRMIsImageAt isImageAt)
{
  if (caret > text.length) {
    return keyAction(ENRMImageKeyActionNone, 0, 0);
  }
  if (caret > 0 && isImageAt(caret - 1)) {
    return keyAction(ENRMImageKeyActionSelect, caret - 1, caret);
  }
  if (caret > 1 && isNewlineAt(text, caret - 1) && isImageAt(caret - 2)) {
    return keyAction(ENRMImageKeyActionSelect, caret - 2, caret - 1);
  }
  if (caret > 0 && caret < text.length && isImageAt(caret)) {
    BOOL emptyLineAbove = isNewlineAt(text, caret - 1) && (caret == 1 || isNewlineAt(text, caret - 2));
    return emptyLineAbove ? keyAction(ENRMImageKeyActionDelete, caret - 1, caret)
                          : keyAction(ENRMImageKeyActionMove, caret - 1, caret - 1);
  }
  return keyAction(ENRMImageKeyActionNone, 0, 0);
}

ENRMImageKeyAction ENRMDeleteForwardAtImage(NSString *text, NSUInteger caret, ENRMIsImageAt isImageAt)
{
  if (caret >= text.length) {
    return keyAction(ENRMImageKeyActionNone, 0, 0);
  }
  if (isImageAt(caret)) {
    return keyAction(ENRMImageKeyActionSelect, caret, caret + 1);
  }
  if (isNewlineAt(text, caret) && caret + 1 < text.length && isImageAt(caret + 1)) {
    return keyAction(ENRMImageKeyActionSelect, caret + 1, caret + 2);
  }
  if (caret > 0 && isImageAt(caret - 1) && isNewlineAt(text, caret)) {
    BOOL emptyLineBelow = caret + 1 == text.length || isNewlineAt(text, caret + 1);
    return emptyLineBelow ? keyAction(ENRMImageKeyActionDelete, caret, caret + 1)
                          : keyAction(ENRMImageKeyActionMove, caret + 1, caret + 1);
  }
  return keyAction(ENRMImageKeyActionNone, 0, 0);
}

ENRMImageInsertion ENRMImageInsertionForRange(NSString *text, NSRange range)
{
  NSUInteger start = MIN(range.location, text.length);
  NSUInteger end = MIN(NSMaxRange(range), text.length);
  BOOL atLineStart = start == 0 || isNewlineAt(text, start - 1);
  BOOL atLineEnd = end == text.length || isNewlineAt(text, end);
  ENRMImageInsertion insertion;
  insertion.lineBreakBefore = !atLineStart;
  // The caret goes to the start of the line under the image: an existing line
  // after it, or a new empty one when the image is last.
  insertion.lineBreakAfter = !(atLineEnd && end < text.length);
  insertion.imageOffset = insertion.lineBreakBefore ? 1 : 0;
  NSUInteger insertedLength = insertion.imageOffset + 1 + (insertion.lineBreakAfter ? 1 : 0);
  insertion.caretOffset = insertion.lineBreakAfter ? insertedLength : insertedLength + 1;
  return insertion;
}

NSString *ENRMImageInsertionText(ENRMImageInsertion insertion)
{
  return [NSString
      stringWithFormat:@"%@￼%@", insertion.lineBreakBefore ? @"\n" : @"", insertion.lineBreakAfter ? @"\n" : @""];
}
