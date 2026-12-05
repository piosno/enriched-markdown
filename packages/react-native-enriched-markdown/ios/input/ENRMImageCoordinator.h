#pragma once

#import "ENRMBlockRange.h"
#import "ENRMInputImageAttachment.h"
#import "ENRMUIKit.h"

NS_ASSUME_NONNULL_BEGIN

/// Budops fork: one `imageSources` entry.
@interface ENRMInputImageSource : NSObject
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) CGFloat aspectRatio;
/// Budops fork: a non-empty title draws the image as a card (a link preview).
@property (nonatomic, copy) NSString *cardTitle;
@property (nonatomic, copy) NSString *cardSubtitle;
- (BOOL)isEqualToSource:(nullable ENRMInputImageSource *)other;
@end

/// Budops fork: keeps the block images' attachments in the input's text storage
/// in step with the block store and with what JS says the images show
/// (`imageSources`, `hiddenImageCaptions`, `imageStyle`). A changed source
/// redraws only the attachments it concerns; text, caret and scroll stay.
@interface ENRMImageCoordinator : NSObject

- (instancetype)initWithTextView:(ENRMPlatformTextView *)textView;

/// Pictures load only while the input is in a window: the view the shadow node
/// measures with never downloads (it draws known pictures from the cache).
@property (nonatomic, assign) BOOL loadingEnabled;

/// An attachment's height changed (a picture loaded): the input must lay out
/// and measure again.
@property (nonatomic, copy, nullable) void (^onLayoutChange)(void);
/// A picture failed to load; reported once per picture uri, with the image's
/// Markdown url.
@property (nonatomic, copy, nullable) void (^onImageError)(NSString *url);

- (void)setSources:(NSDictionary<NSString *, ENRMInputImageSource *> *)sources;
- (void)setHiddenCaptions:(NSSet<NSString *> *)hiddenCaptions;
- (void)setStyle:(ENRMInputImageStyle *)style;

/// Puts an attachment on every block image character within `scope` (reusing
/// the one already there for the same url) and takes attachments off every
/// other character in it.
- (void)syncAttachmentsWithBlocks:(NSArray<ENRMBlockRange *> *)blocks inScope:(NSRange)scope;

/// The attachment on the character at `location`, or nil.
- (nullable ENRMInputImageAttachment *)attachmentAtLocation:(NSUInteger)location;

/// Outlines the image whose character is at `location` (NSNotFound: none).
- (void)setSelectedImageLocation:(NSUInteger)location;

/// The plain text with each block image character spoken as its description.
- (NSString *)spokenText:(NSString *)plainText;

@end

NS_ASSUME_NONNULL_END
