#import "ENRMInputImageAttachment.h"
#import "ENRMImageDownloader.h"
#import "ENRMLocalImageLoader.h"
#import <ImageIO/ImageIO.h>
#import <React/RCTUtils.h>

// Budops fork: block images in the input (see the header).

static const CGFloat kENRMCaptionGap = 4.0;
static const CGFloat kENRMSymbolSize = 28.0;
static const CGFloat kENRMSymbolLift = 12.0;
static const CGFloat kENRMPlaceholderLabelFontSize = 13.0;
static const CGFloat kENRMStripFontSize = 12.0;
static const CGFloat kENRMSelectedBorderWidth = 2.0;
// Budops fork: a card (a link preview).
static const CGFloat kENRMCardHeight = 64.0;
static const CGFloat kENRMCardThumbnail = 48.0;
static const CGFloat kENRMCardPadding = 8.0;
static const CGFloat kENRMCardRadius = 12.0;
static const CGFloat kENRMCardThumbnailRadius = 6.0;
static const CGFloat kENRMCardDecodeSize = 160.0;
// A line narrower than this was laid out before the view had a width.
static const CGFloat kENRMFallbackWidth = 320.0;
static const CGFloat kENRMMaxWidth = 4096.0;

#pragma mark - Style

@implementation ENRMInputImageStyle

+ (instancetype)defaultStyle
{
  ENRMInputImageStyle *style = [[ENRMInputImageStyle alloc] init];
  style.maxHeight = 320;
  style.borderRadius = 8;
  style.captionFontSize = 13;
  style.placeholderColor = [RCTUIColor colorWithRed:0xEE / 255.0 green:0xF0 / 255.0 blue:0xF3 / 255.0 alpha:1];
  style.labelColor = [RCTUIColor colorWithRed:0x4B / 255.0 green:0x55 / 255.0 blue:0x63 / 255.0 alpha:1];
  style.captionColor = [RCTUIColor colorWithRed:0x6B / 255.0 green:0x72 / 255.0 blue:0x80 / 255.0 alpha:1];
  style.selectedBorderColor = [RCTUIColor colorWithRed:0x25 / 255.0 green:0x63 / 255.0 blue:0xEB / 255.0 alpha:1];
  style.cardBackgroundColor = [RCTUIColor whiteColor];
  style.cardBorderColor = [RCTUIColor colorWithRed:0xD1 / 255.0 green:0xD5 / 255.0 blue:0xDB / 255.0 alpha:1];
  style.cardTitleColor = [RCTUIColor colorWithRed:0x11 / 255.0 green:0x18 / 255.0 blue:0x27 / 255.0 alpha:1];
  return style;
}

- (BOOL)isEqualToStyle:(ENRMInputImageStyle *)other
{
  return other != nil && _maxHeight == other.maxHeight && _borderRadius == other.borderRadius &&
         _captionFontSize == other.captionFontSize && [_placeholderColor isEqual:other.placeholderColor] &&
         [_labelColor isEqual:other.labelColor] && [_captionColor isEqual:other.captionColor] &&
         [_selectedBorderColor isEqual:other.selectedBorderColor] &&
         [_cardBackgroundColor isEqual:other.cardBackgroundColor] && [_cardBorderColor isEqual:other.cardBorderColor] &&
         [_cardTitleColor isEqual:other.cardTitleColor];
}

@end

#pragma mark - Picture loading

/// A decoded picture, downscaled for a line `decodedWidth` points wide.
@interface ENRMInputPicture : NSObject
@property (nonatomic, strong) RCTUIImage *image;
@property (nonatomic, assign) CGSize naturalSize;
@property (nonatomic, assign) CGFloat decodedWidth;
@end

@implementation ENRMInputPicture
@end

typedef void (^ENRMInputPictureCompletion)(ENRMInputPicture *_Nullable picture);

static NSCache<NSString *, ENRMInputPicture *> *ENRMInputPictureCache(void)
{
  static NSCache<NSString *, ENRMInputPicture *> *cache;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    cache = [[NSCache alloc] init];
    cache.countLimit = 60;
    cache.totalCostLimit = 80 * 1024 * 1024;
  });
  return cache;
}

/// Main thread only: callbacks waiting for a picture, by uri.
static NSMutableDictionary<NSString *, NSMutableArray<ENRMInputPictureCompletion> *> *ENRMInputPicturesInFlight(void)
{
  static NSMutableDictionary *inFlight;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{ inFlight = [NSMutableDictionary dictionary]; });
  return inFlight;
}

/// The size a picture of `natural` size is drawn at in a line `width` wide.
static CGSize ENRMFittedPictureSize(CGSize natural, CGFloat width, CGFloat maxHeight)
{
  if (natural.width <= 0 || natural.height <= 0 || width <= 0) {
    return CGSizeZero;
  }
  CGFloat height = width * natural.height / natural.width;
  if (maxHeight > 0 && height > maxHeight) {
    return CGSizeMake(maxHeight * natural.width / natural.height, maxHeight);
  }
  return CGSizeMake(width, height);
}

static NSUInteger ENRMPictureCost(RCTUIImage *image)
{
  return ENRMImageByteCost(image);
}

#if !TARGET_OS_OSX

/// Decodes a local file straight to the drawn size (ImageIO thumbnail), so a
/// 12 MP camera photo never decodes whole.
static ENRMInputPicture *_Nullable ENRMDecodeLocalPicture(NSString *uri, CGFloat width, CGFloat maxHeight,
                                                          CGFloat scale)
{
  NSURL *fileURL = nil;
  if ([uri hasPrefix:@"file://"]) {
    fileURL = [NSURL URLWithString:uri];
    if (fileURL == nil) {
      NSString *path = [[uri substringFromIndex:@"file://".length] stringByRemovingPercentEncoding];
      fileURL = path != nil ? [NSURL fileURLWithPath:path] : nil;
    }
  } else {
    NSString *path = ENRMResolveLocalImagePath(uri);
    fileURL = path != nil ? [NSURL fileURLWithPath:path] : nil;
  }
  if (fileURL == nil) {
    return nil;
  }
  CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)fileURL, NULL);
  if (source == NULL) {
    return nil;
  }
  NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
  CGFloat pixelWidth = [properties[(NSString *)kCGImagePropertyPixelWidth] doubleValue];
  CGFloat pixelHeight = [properties[(NSString *)kCGImagePropertyPixelHeight] doubleValue];
  NSInteger orientation = [properties[(NSString *)kCGImagePropertyOrientation] integerValue];
  CGSize natural =
      orientation >= 5 && orientation <= 8 ? CGSizeMake(pixelHeight, pixelWidth) : CGSizeMake(pixelWidth, pixelHeight);
  CGSize fitted = ENRMFittedPictureSize(natural, width, maxHeight);
  if (fitted.width <= 0) {
    CFRelease(source);
    return nil;
  }
  CGFloat maxPixelSize = ceil(MAX(fitted.width, fitted.height) * scale);
  NSDictionary *options = @{
    (NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
    (NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
    (NSString *)kCGImageSourceShouldCacheImmediately : @YES,
    (NSString *)kCGImageSourceThumbnailMaxPixelSize : @(MIN(maxPixelSize, MAX(natural.width, natural.height))),
  };
  CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
  CFRelease(source);
  if (thumbnail == NULL) {
    return nil;
  }
  ENRMInputPicture *picture = [[ENRMInputPicture alloc] init];
  picture.image = [RCTUIImage imageWithCGImage:thumbnail scale:scale orientation:UIImageOrientationUp];
  picture.naturalSize = natural;
  picture.decodedWidth = width;
  CGImageRelease(thumbnail);
  return picture;
}

/// Downscales a downloaded picture to the drawn size.
static ENRMInputPicture *_Nullable ENRMDownscalePicture(RCTUIImage *image, CGFloat width, CGFloat maxHeight,
                                                        CGFloat scale)
{
  CGSize natural = CGSizeMake(image.size.width * image.scale, image.size.height * image.scale);
  CGSize fitted = ENRMFittedPictureSize(natural, width, maxHeight);
  if (fitted.width <= 0) {
    return nil;
  }
  RCTUIImage *drawn = image;
  if (natural.width > fitted.width * scale * 1.05) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = scale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:fitted format:format];
    drawn = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
      [image drawInRect:CGRectMake(0, 0, fitted.width, fitted.height)];
    }];
  }
  ENRMInputPicture *picture = [[ENRMInputPicture alloc] init];
  picture.image = drawn;
  picture.naturalSize = natural;
  picture.decodedWidth = width;
  return picture;
}

static void ENRMFinishPictureLoad(NSString *uri, ENRMInputPicture *_Nullable picture)
{
  dispatch_async(dispatch_get_main_queue(), ^{
    if (picture != nil) {
      [ENRMInputPictureCache() setObject:picture forKey:uri cost:ENRMPictureCost(picture.image)];
    }
    NSArray<ENRMInputPictureCompletion> *callbacks = [ENRMInputPicturesInFlight()[uri] copy];
    [ENRMInputPicturesInFlight() removeObjectForKey:uri];
    for (ENRMInputPictureCompletion callback in callbacks) {
      callback(picture);
    }
  });
}

/// Main thread. Loads `uri` (a local file, or http(s)/data: through the shared
/// image downloader and its URL cache) decoded for a line `width` wide.
static void ENRMLoadInputPicture(NSString *uri, CGFloat width, CGFloat maxHeight, ENRMInputPictureCompletion completion)
{
  NSMutableArray<ENRMInputPictureCompletion> *waiting = ENRMInputPicturesInFlight()[uri];
  if (waiting != nil) {
    [waiting addObject:[completion copy]];
    return;
  }
  ENRMInputPicturesInFlight()[uri] = [NSMutableArray arrayWithObject:[completion copy]];
  CGFloat scale = RCTScreenScale();
  dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
  if (ENRMIsLocalImageURL(uri)) {
    dispatch_async(queue, ^{ ENRMFinishPictureLoad(uri, ENRMDecodeLocalPicture(uri, width, maxHeight, scale)); });
    return;
  }
  [[ENRMImageDownloader shared]
      downloadURL:uri
          headers:nil
       completion:^(RCTUIImage *_Nullable image) {
         if (image == nil) {
           ENRMFinishPictureLoad(uri, nil);
           return;
         }
         dispatch_async(queue, ^{ ENRMFinishPictureLoad(uri, ENRMDownscalePicture(image, width, maxHeight, scale)); });
       }];
}

#endif

#pragma mark - Attachment

@implementation ENRMInputImageAttachment {
  ENRMInputPicture *_picture;
  BOOL _loading;
  BOOL _failed;
  CGFloat _lastWidth;
  RCTUIImage *_rendered;
  NSString *_renderedKey;
}

- (instancetype)initWithURL:(NSString *)url alt:(NSString *)alt style:(ENRMInputImageStyle *)style
{
  if (self = [super initWithData:nil ofType:nil]) {
    _url = [url copy];
    _alt = [alt copy] ?: @"";
    _style = style;
    _uri = @"";
    _label = @"";
    _cardTitle = @"";
    _cardSubtitle = @"";
  }
  return self;
}

- (BOOL)isCard
{
  return _cardTitle.length > 0;
}

- (void)setCardTitle:(NSString *)title subtitle:(NSString *)subtitle
{
  NSString *newTitle = title ?: @"";
  NSString *newSubtitle = subtitle ?: @"";
  if ([newTitle isEqualToString:_cardTitle] && [newSubtitle isEqualToString:_cardSubtitle]) {
    return;
  }
  _cardTitle = [newTitle copy];
  _cardSubtitle = [newSubtitle copy];
  [self invalidateRendering];
}

- (void)setAlt:(NSString *)alt
{
  _alt = [alt copy] ?: @"";
  [self invalidateRendering];
}

- (void)setStyle:(ENRMInputImageStyle *)style
{
  _style = style;
  [self invalidateRendering];
}

- (void)setCaptionHidden:(BOOL)captionHidden
{
  _captionHidden = captionHidden;
  [self invalidateRendering];
}

- (void)setSelected:(BOOL)selected
{
  _selected = selected;
  [self invalidateRendering];
}

- (void)setSourceURI:(NSString *)uri label:(NSString *)label aspectRatio:(CGFloat)aspectRatio
{
  NSString *newURI = uri ?: @"";
  BOOL uriChanged = ![newURI isEqualToString:_uri];
  _uri = [newURI copy];
  _label = [label copy] ?: @"";
  _aspectRatio = aspectRatio > 0 && isfinite(aspectRatio) ? aspectRatio : 0;
  if (uriChanged) {
    _picture = nil;
    _failed = NO;
    _loading = NO;
    [self adoptCachedPicture];
  }
  [self invalidateRendering];
  [self loadIfNeeded];
}

- (void)setLoadingEnabled:(BOOL)loadingEnabled
{
  _loadingEnabled = loadingEnabled;
  [self loadIfNeeded];
}

- (BOOL)showsPicture
{
  return _picture != nil && !_failed;
}

- (void)invalidateRendering
{
  _rendered = nil;
  _renderedKey = nil;
}

/// A picture another attachment (or input) already loaded: drawn at once.
- (void)adoptCachedPicture
{
  if (_uri.length == 0) {
    return;
  }
  ENRMInputPicture *cached = [ENRMInputPictureCache() objectForKey:_uri];
  if (cached != nil) {
    _picture = cached;
  }
}

- (void)loadIfNeeded
{
#if !TARGET_OS_OSX
  if (!_loadingEnabled || _uri.length == 0 || _loading || _failed) {
    return;
  }
  // Before the first layout the line is at most as wide as the screen.
  CGFloat width = _lastWidth > 0 ? _lastWidth : MAX(RCTScreenSize().width, kENRMFallbackWidth);
  CGFloat maxHeight = _style.maxHeight;
  if (self.isCard) {
    // A card's thumbnail is a small square: decoded small enough to crop sharply.
    width = kENRMCardDecodeSize;
    maxHeight = kENRMCardDecodeSize;
  }
  // A picture decoded for a much narrower line is decoded again.
  if (_picture != nil && width <= _picture.decodedWidth * 1.25) {
    return;
  }
  _loading = YES;
  NSString *uri = _uri;
  __weak ENRMInputImageAttachment *weakSelf = self;
  ENRMLoadInputPicture(uri, width, maxHeight,
                       ^(ENRMInputPicture *_Nullable picture) { [weakSelf didLoadPicture:picture forURI:uri]; });
#endif
}

- (void)didLoadPicture:(nullable ENRMInputPicture *)picture forURI:(NSString *)uri
{
  if (![uri isEqualToString:_uri]) {
    return; // a newer source took over
  }
  _loading = NO;
  CGFloat width = _lastWidth > 0 ? _lastWidth : kENRMFallbackWidth;
  CGFloat heightBefore = [self heightForWidth:width];
  if (picture == nil) {
    if (_picture != nil) {
      return; // a sharper decode failed; the one drawn stays
    }
    _failed = YES;
    [self invalidateRendering];
    if (_onLoadFailure) {
      _onLoadFailure(self);
    }
  } else {
    _picture = picture;
    [self invalidateRendering];
  }
  if (_onPictureChange) {
    _onPictureChange(self, fabs([self heightForWidth:width] - heightBefore) > 0.5);
  }
}

#pragma mark Sizing

- (CGFloat)pictureHeightForWidth:(CGFloat)width
{
  CGFloat maxHeight = _style.maxHeight;
  CGFloat height;
  if (self.showsPicture) {
    CGSize fitted = ENRMFittedPictureSize(_picture.naturalSize, width, maxHeight);
    height = fitted.height;
  } else {
    CGFloat ratio = _aspectRatio > 0 ? _aspectRatio : 4.0 / 3.0;
    height = width / ratio;
    if (maxHeight > 0) {
      height = MIN(height, maxHeight);
    }
  }
  return ceil(MAX(height, 1));
}

- (nullable NSString *)caption
{
  NSString *trimmed = [_alt stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  return trimmed.length > 0 && !_captionHidden ? _alt : nil;
}

- (NSDictionary<NSAttributedStringKey, id> *)captionAttributes
{
  NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
  paragraph.lineBreakMode = NSLineBreakByWordWrapping;
  return @{
    NSFontAttributeName : [UIFont systemFontOfSize:_style.captionFontSize > 0 ? _style.captionFontSize : 13],
    NSForegroundColorAttributeName : _style.captionColor ?: [RCTUIColor grayColor],
    NSParagraphStyleAttributeName : paragraph,
  };
}

- (CGFloat)captionHeightForWidth:(CGFloat)width
{
  NSString *caption = [self caption];
  if (caption == nil) {
    return 0;
  }
  CGRect bounds = [caption boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                     attributes:[self captionAttributes]
                                        context:nil];
  return kENRMCaptionGap + ceil(bounds.size.height);
}

- (CGFloat)heightForWidth:(CGFloat)width
{
  if (self.isCard) {
    return kENRMCardHeight;
  }
  return [self pictureHeightForWidth:width] + [self captionHeightForWidth:width];
}

static CGFloat ENRMUsableWidth(CGFloat proposed)
{
  if (!isfinite(proposed) || proposed <= 1) {
    return kENRMFallbackWidth;
  }
  return floor(MIN(proposed, kENRMMaxWidth));
}

- (CGRect)attachmentBoundsForTextContainer:(NSTextContainer *)textContainer
                      proposedLineFragment:(CGRect)lineFrag
                             glyphPosition:(CGPoint)position
                            characterIndex:(NSUInteger)characterIndex
{
  CGFloat width = ENRMUsableWidth(lineFrag.size.width - textContainer.lineFragmentPadding * 2);
  if (width != _lastWidth && lineFrag.size.width > 1) {
    BOOL wider = width > _lastWidth;
    _lastWidth = width;
    if (wider && !self.isCard && _picture != nil && width > _picture.decodedWidth * 1.25) {
      // Out of layout: a sharper decode reports back through onPictureChange.
      dispatch_async(dispatch_get_main_queue(), ^{ [self loadIfNeeded]; });
    }
  }
  return CGRectMake(0, 0, width, [self heightForWidth:width]);
}

#pragma mark Drawing

#if !TARGET_OS_OSX

- (nullable RCTUIImage *)imageForBounds:(CGRect)imageBounds
                          textContainer:(nullable NSTextContainer *)textContainer
                         characterIndex:(NSUInteger)charIndex
{
  CGSize size = imageBounds.size;
  if (size.width <= 0 || size.height <= 0) {
    return nil;
  }
  NSString *key = [NSString stringWithFormat:@"%.1fx%.1f|%p|%d|%d|%@|%@", size.width, size.height,
                                             (__bridge void *)_picture.image, _selected, _failed, _cardTitle, _cardSubtitle];
  if (_rendered != nil && [key isEqualToString:_renderedKey]) {
    return _rendered;
  }
  UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
  format.opaque = NO;
  UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
  _rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) { [self drawInSize:size]; }];
  _renderedKey = key;
  return _rendered;
}

- (void)drawInSize:(CGSize)size
{
  if (self.isCard) {
    [self drawCardInSize:size];
    return;
  }
  CGFloat width = size.width;
  CGFloat pictureHeight = [self pictureHeightForWidth:width];
  CGRect box = CGRectMake(0, 0, width, pictureHeight);
  CGFloat radius = MAX(0, MIN(_style.borderRadius, MIN(width, pictureHeight) / 2));
  UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:radius];

  CGContextRef context = UIGraphicsGetCurrentContext();
  CGContextSaveGState(context);
  [outline addClip];
  [(_style.placeholderColor ?: [RCTUIColor lightGrayColor]) setFill];
  UIRectFill(box);

  if (self.showsPicture) {
    CGSize fitted = ENRMFittedPictureSize(_picture.naturalSize, width, _style.maxHeight);
    CGRect pictureRect =
        CGRectMake((width - fitted.width) / 2, (pictureHeight - fitted.height) / 2, fitted.width, fitted.height);
    [_picture.image drawInRect:pictureRect];
    if (_label.length > 0) {
      [self drawStripInBox:box];
    }
  } else {
    [self drawPlaceholderInBox:box];
  }
  CGContextRestoreGState(context);

  if (_selected) {
    CGFloat inset = kENRMSelectedBorderWidth / 2;
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(box, inset, inset)
                                                      cornerRadius:MAX(0, radius - inset)];
    border.lineWidth = kENRMSelectedBorderWidth;
    [(_style.selectedBorderColor ?: [RCTUIColor systemBlueColor]) setStroke];
    [border stroke];
  }

  NSString *caption = [self caption];
  if (caption != nil) {
    CGRect captionRect =
        CGRectMake(0, pictureHeight + kENRMCaptionGap, width, size.height - pictureHeight - kENRMCaptionGap);
    [caption drawWithRect:captionRect
                  options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
               attributes:[self captionAttributes]
                  context:nil];
  }
}

/// Budops fork: a link preview as a compact card - a rounded box with a
/// hairline, the title on one line and the subtitle under it, the picture as a
/// square on the right (cropped to fill), or a link mark on a placeholder.
- (void)drawCardInSize:(CGSize)size
{
  CGRect box = CGRectMake(0.5, 0.5, size.width - 1, size.height - 1);
  UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:kENRMCardRadius];
  [(_style.cardBackgroundColor ?: [RCTUIColor whiteColor]) setFill];
  [outline fill];
  outline.lineWidth = 1;
  [(_style.cardBorderColor ?: [RCTUIColor separatorColor]) setStroke];
  [outline stroke];

  CGFloat side = kENRMCardThumbnail;
  CGRect thumb = CGRectMake(size.width - kENRMCardPadding - side, (size.height - side) / 2, side, side);
  CGContextRef context = UIGraphicsGetCurrentContext();
  CGContextSaveGState(context);
  [[UIBezierPath bezierPathWithRoundedRect:thumb cornerRadius:kENRMCardThumbnailRadius] addClip];
  [(_style.placeholderColor ?: [RCTUIColor lightGrayColor]) setFill];
  UIRectFill(thumb);
  if (self.showsPicture) {
    CGSize natural = _picture.naturalSize;
    CGFloat scale = MAX(side / MAX(natural.width, 1), side / MAX(natural.height, 1));
    CGSize filled = CGSizeMake(natural.width * scale, natural.height * scale);
    [_picture.image drawInRect:CGRectMake(CGRectGetMidX(thumb) - filled.width / 2, CGRectGetMidY(thumb) - filled.height / 2,
                                          filled.width, filled.height)];
  } else {
    RCTUIColor *color = _style.labelColor ?: [RCTUIColor darkGrayColor];
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    RCTUIImage *symbol = [[RCTUIImage systemImageNamed:@"link" withConfiguration:configuration]
        imageWithTintColor:color
             renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (symbol != nil) {
      CGSize s = symbol.size;
      [symbol drawInRect:CGRectMake(CGRectGetMidX(thumb) - s.width / 2, CGRectGetMidY(thumb) - s.height / 2, s.width, s.height)
               blendMode:kCGBlendModeNormal
                   alpha:0.7];
    }
  }
  CGContextRestoreGState(context);

  CGFloat left = 12;
  CGFloat textWidth = MAX(0, CGRectGetMinX(thumb) - 12 - left);
  NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
  paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
  UIFont *titleFont = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  UIFont *subtitleFont = [UIFont systemFontOfSize:13];
  NSDictionary *titleAttributes = @{
    NSFontAttributeName : titleFont,
    NSForegroundColorAttributeName : _style.cardTitleColor ?: [RCTUIColor labelColor],
    NSParagraphStyleAttributeName : paragraph,
  };
  NSDictionary *subtitleAttributes = @{
    NSFontAttributeName : subtitleFont,
    NSForegroundColorAttributeName : _style.captionColor ?: [RCTUIColor secondaryLabelColor],
    NSParagraphStyleAttributeName : paragraph,
  };
  BOOL hasSubtitle = _cardSubtitle.length > 0;
  CGFloat titleHeight = ceil(titleFont.lineHeight);
  CGFloat subtitleHeight = hasSubtitle ? ceil(subtitleFont.lineHeight) + 2 : 0;
  CGFloat top = (size.height - titleHeight - subtitleHeight) / 2;
  [_cardTitle drawWithRect:CGRectMake(left, top, textWidth, titleHeight)
                   options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                attributes:titleAttributes
                   context:nil];
  if (hasSubtitle) {
    [_cardSubtitle drawWithRect:CGRectMake(left, top + titleHeight + 2, textWidth, subtitleHeight)
                        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                     attributes:subtitleAttributes
                        context:nil];
  }

  if (_selected) {
    CGFloat inset = kENRMSelectedBorderWidth / 2;
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, size.width, size.height), inset, inset)
                                                      cornerRadius:kENRMCardRadius - inset];
    border.lineWidth = kENRMSelectedBorderWidth;
    [(_style.selectedBorderColor ?: [RCTUIColor systemBlueColor]) setStroke];
    [border stroke];
  }
}

/// No picture (none given, still loading or failed): an image mark over the
/// status label, centred.
- (void)drawPlaceholderInBox:(CGRect)box
{
  RCTUIColor *color = _style.labelColor ?: [RCTUIColor darkGrayColor];
  UIImageSymbolConfiguration *configuration =
      [UIImageSymbolConfiguration configurationWithPointSize:kENRMSymbolSize weight:UIImageSymbolWeightRegular];
  RCTUIImage *symbol = [[RCTUIImage systemImageNamed:@"photo" withConfiguration:configuration]
      imageWithTintColor:color
           renderingMode:UIImageRenderingModeAlwaysOriginal];
  BOOL hasLabel = _label.length > 0;
  CGFloat lift = hasLabel ? kENRMSymbolLift : 0;
  if (symbol != nil) {
    CGSize symbolSize = symbol.size;
    CGRect symbolRect =
        CGRectMake(CGRectGetMidX(box) - symbolSize.width / 2, CGRectGetMidY(box) - lift - symbolSize.height / 2,
                   symbolSize.width, symbolSize.height);
    [symbol drawInRect:symbolRect blendMode:kCGBlendModeNormal alpha:0.7];
  }
  if (hasLabel) {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = NSTextAlignmentCenter;
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
      NSFontAttributeName : [UIFont systemFontOfSize:kENRMPlaceholderLabelFontSize],
      NSForegroundColorAttributeName : color,
      NSParagraphStyleAttributeName : paragraph,
    };
    CGFloat top = CGRectGetMidY(box) + kENRMSymbolLift;
    CGRect labelRect = CGRectMake(box.origin.x + 8, top, box.size.width - 16, MAX(0, CGRectGetMaxY(box) - top - 4));
    [_label drawWithRect:labelRect
                 options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
              attributes:attributes
                 context:nil];
  }
}

/// A picture with a status (still uploading): a strip along its bottom.
- (void)drawStripInBox:(CGRect)box
{
  NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
  paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
  UIFont *font = [UIFont systemFontOfSize:kENRMStripFontSize];
  NSDictionary *attributes = @{
    NSFontAttributeName : font,
    NSForegroundColorAttributeName : [RCTUIColor whiteColor],
    NSParagraphStyleAttributeName : paragraph,
  };
  CGFloat stripHeight = ceil(font.lineHeight) + 8;
  CGRect strip = CGRectMake(box.origin.x, CGRectGetMaxY(box) - stripHeight, box.size.width, stripHeight);
  [[RCTUIColor colorWithRed:17 / 255.0 green:24 / 255.0 blue:39 / 255.0 alpha:0.6] setFill];
  UIRectFillUsingBlendMode(strip, kCGBlendModeNormal);
  [_label drawWithRect:CGRectInset(strip, 8, 4)
               options:NSStringDrawingUsesLineFragmentOrigin
            attributes:attributes
               context:nil];
}

#endif

#pragma mark Accessibility

- (NSString *)spokenDescription
{
  if (self.isCard) {
    return _cardSubtitle.length > 0 ? [NSString stringWithFormat:@"%@, %@", _cardTitle, _cardSubtitle] : _cardTitle;
  }
  NSString *alt = [_alt stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSMutableArray<NSString *> *parts = [NSMutableArray array];
  if (alt.length > 0) {
    [parts addObject:alt];
  }
  if (!self.showsPicture && _label.length > 0 && ![_label isEqualToString:alt]) {
    [parts addObject:_label];
  }
  return [parts componentsJoinedByString:@". "];
}

- (nullable NSString *)accessibilityLabel
{
  return [self spokenDescription];
}

@end
