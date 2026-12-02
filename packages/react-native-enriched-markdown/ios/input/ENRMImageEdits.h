#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Budops fork: the edit rules around block images, ported from the web input
/// (src/web/input/editing/ImageEdits.ts). A block image is a line holding
/// exactly one U+FFFC; an edit that would put text on that line, merge it into
/// a neighbour or leave an empty line where an image was deleted is rewritten
/// here before it reaches the text. Pure, so each rule can be tested on its own.

/// Whether `position` holds a block image's character.
typedef BOOL (^ENRMIsImageAt)(NSUInteger position);

/// An edit after the rules: replace `range` with `text`, then put the caret at
/// `caret` (NSNotFound: at the end of the inserted text, as usual).
@interface ENRMImageAdjustedEdit : NSObject
@property (nonatomic, readonly) NSRange range;
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) NSUInteger caret;
/// Whether the rules changed the edit (or its caret).
@property (nonatomic, readonly) BOOL changed;
@end

typedef NS_ENUM(NSInteger, ENRMImageKeyActionKind) {
  ENRMImageKeyActionNone,
  /// Select the image whose character is at `start`.
  ENRMImageKeyActionSelect,
  /// Move the caret to `start`.
  ENRMImageKeyActionMove,
  /// Delete [start, end).
  ENRMImageKeyActionDelete,
};

typedef struct {
  ENRMImageKeyActionKind kind;
  NSUInteger start;
  NSUInteger end;
} ENRMImageKeyAction;

/// Where a block image goes for `insertImage` over `range`: the text to insert
/// (the U+FFFC with the line breaks it needs), the image's offset in it and the
/// caret's offset after it (both relative to `range.location`).
typedef struct {
  NSUInteger imageOffset;
  NSUInteger caretOffset;
  BOOL lineBreakBefore;
  BOOL lineBreakAfter;
} ENRMImageInsertion;

#ifdef __cplusplus
extern "C" {
#endif

/// The edit `range` → `text` rewritten for the images around it.
ENRMImageAdjustedEdit *ENRMAdjustEditAroundImages(NSString *currentText, NSRange range, NSString *text,
                                                  ENRMIsImageAt isImageAt);

/// What Backspace does at a caret next to an image, before any deletion: select
/// the image (right after it, or at the start of the line under it), or - with
/// the caret in front of an image - drop an empty line above it or step to the
/// end of the line above.
ENRMImageKeyAction ENRMBackspaceAtImage(NSString *text, NSUInteger caret, ENRMIsImageAt isImageAt);

/// The mirror of ENRMBackspaceAtImage for Delete.
ENRMImageKeyAction ENRMDeleteForwardAtImage(NSString *text, NSUInteger caret, ENRMIsImageAt isImageAt);

ENRMImageInsertion ENRMImageInsertionForRange(NSString *text, NSRange range);

/// The inserted text of an ENRMImageInsertion.
NSString *ENRMImageInsertionText(ENRMImageInsertion insertion);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
