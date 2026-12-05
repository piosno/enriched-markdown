#pragma once
#import "ENRMUIKit.h"

NS_ASSUME_NONNULL_BEGIN

/// Budops fork: how block images are drawn in the input (the `imageStyle` prop).
@interface ENRMInputImageStyle : NSObject

@property (nonatomic, assign) CGFloat maxHeight;
@property (nonatomic, assign) CGFloat borderRadius;
@property (nonatomic, assign) CGFloat captionFontSize;
@property (nonatomic, strong) RCTUIColor *placeholderColor;
@property (nonatomic, strong) RCTUIColor *labelColor;
@property (nonatomic, strong) RCTUIColor *captionColor;
@property (nonatomic, strong) RCTUIColor *selectedBorderColor;
/// Budops fork: a card (`cardTitle` set): background, hairline and title colour; the subtitle takes `captionColor`.
@property (nonatomic, strong) RCTUIColor *cardBackgroundColor;
@property (nonatomic, strong) RCTUIColor *cardBorderColor;
@property (nonatomic, strong) RCTUIColor *cardTitleColor;

/// The defaults of INPUT_IMAGE_STYLE_DEFAULTS (src/types/InputImages.ts).
+ (instancetype)defaultStyle;
- (BOOL)isEqualToStyle:(ENRMInputImageStyle *)other;

@end

/// Budops fork: a block image's picture in the input - an NSTextAttachment on
/// the image's U+FFFC that draws itself as wide as the line: the picture
/// (`contain`, at most `maxHeight` tall) or a placeholder box with an image mark
/// and the status label, a status strip over a picture that has one, the
/// caption (`alt`) under it and an outline while it is selected.
///
/// The picture is decoded off the main thread, downscaled to the drawn size,
/// and kept in a cache shared by every input, so a new attachment for a known
/// picture (another pass, the measuring view) sizes and draws at once.
@interface ENRMInputImageAttachment : NSTextAttachment

- (instancetype)initWithURL:(NSString *)url alt:(NSString *)alt style:(ENRMInputImageStyle *)style;

/// The image's Markdown url and alt (its block's payload).
@property (nonatomic, copy, readonly) NSString *url;
@property (nonatomic, copy) NSString *alt;

@property (nonatomic, strong) ENRMInputImageStyle *style;
/// The alt is drawn as a caption unless it is empty or hidden.
@property (nonatomic, assign) BOOL captionHidden;
@property (nonatomic, assign) BOOL selected;

/// What the image shows (an `imageSources` entry): the picture's uri (empty:
/// none), a status label and the aspect ratio expected before it loads (0:
/// unknown, 4:3 is used). The picture loads only while `loadingEnabled`.
@property (nonatomic, copy, readonly) NSString *uri;
@property (nonatomic, copy, readonly) NSString *label;
@property (nonatomic, assign, readonly) CGFloat aspectRatio;
- (void)setSourceURI:(NSString *)uri label:(NSString *)label aspectRatio:(CGFloat)aspectRatio;

/// Budops fork: a non-empty title draws the image as a compact card (a link
/// preview, as in Apple Notes): the title on one line, the subtitle under it
/// and the picture as a small square on the right, or a link mark without one.
@property (nonatomic, copy, readonly) NSString *cardTitle;
@property (nonatomic, copy, readonly) NSString *cardSubtitle;
@property (nonatomic, readonly) BOOL isCard;
- (void)setCardTitle:(NSString *)title subtitle:(NSString *)subtitle;

@property (nonatomic, assign) BOOL loadingEnabled;
/// Whether the picture is drawn (loaded, not failed).
@property (nonatomic, readonly) BOOL showsPicture;

/// Main thread: the picture loaded (or failed); `sizeChanged` when the drawn
/// height changed with it.
@property (nonatomic, copy, nullable) void (^onPictureChange)(ENRMInputImageAttachment *attachment, BOOL sizeChanged);
/// Main thread: the picture at `uri` failed to load.
@property (nonatomic, copy, nullable) void (^onLoadFailure)(ENRMInputImageAttachment *attachment);

/// The height drawn for a line `width` wide.
- (CGFloat)heightForWidth:(CGFloat)width;
/// Drops the drawn image, so the next draw renders the current state.
- (void)invalidateRendering;
/// What a screen reader says for the image: the alt, or the label when there
/// is no picture.
- (NSString *)spokenDescription;

@end

NS_ASSUME_NONNULL_END
