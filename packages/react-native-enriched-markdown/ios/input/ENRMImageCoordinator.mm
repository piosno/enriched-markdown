#import "ENRMImageCoordinator.h"

// Budops fork: block images in the input (see the header).

@implementation ENRMInputImageSource

- (BOOL)isEqualToSource:(nullable ENRMInputImageSource *)other
{
  return other != nil && [_uri isEqualToString:other.uri] && [_label isEqualToString:other.label] &&
         _aspectRatio == other.aspectRatio && [(_cardTitle ?: @"") isEqualToString:(other.cardTitle ?: @"")] &&
         [(_cardSubtitle ?: @"") isEqualToString:(other.cardSubtitle ?: @"")];
}

@end

@implementation ENRMImageCoordinator {
  __weak ENRMPlatformTextView *_textView;
  NSDictionary<NSString *, ENRMInputImageSource *> *_sources;
  NSSet<NSString *> *_hiddenCaptions;
  ENRMInputImageStyle *_style;
  NSMutableSet<NSString *> *_reportedFailures;
  __weak ENRMInputImageAttachment *_selected;
}

- (instancetype)initWithTextView:(ENRMPlatformTextView *)textView
{
  if (self = [super init]) {
    _textView = textView;
    _sources = @{};
    _hiddenCaptions = [NSSet set];
    _style = [ENRMInputImageStyle defaultStyle];
    _reportedFailures = [NSMutableSet set];
  }
  return self;
}

#pragma mark - Attachments in the text

- (void)enumerateAttachments:(void (^)(ENRMInputImageAttachment *attachment, NSRange range))block
{
  NSTextStorage *storage = _textView.textStorage;
  if (storage.length == 0) {
    return;
  }
  [storage enumerateAttribute:NSAttachmentAttributeName
                      inRange:NSMakeRange(0, storage.length)
                      options:0
                   usingBlock:^(id value, NSRange range, BOOL *stop) {
                     if ([value isKindOfClass:[ENRMInputImageAttachment class]]) {
                       block((ENRMInputImageAttachment *)value, range);
                     }
                   }];
}

- (NSRange)rangeOfAttachment:(ENRMInputImageAttachment *)attachment
{
  __block NSRange found = NSMakeRange(NSNotFound, 0);
  [self enumerateAttachments:^(ENRMInputImageAttachment *candidate, NSRange range) {
    if (candidate == attachment && found.location == NSNotFound) {
      found = range;
    }
  }];
  return found;
}

- (nullable ENRMInputImageAttachment *)attachmentAtLocation:(NSUInteger)location
{
  NSTextStorage *storage = _textView.textStorage;
  if (location >= storage.length) {
    return nil;
  }
  id value = [storage attribute:NSAttachmentAttributeName atIndex:location effectiveRange:NULL];
  return [value isKindOfClass:[ENRMInputImageAttachment class]] ? value : nil;
}

- (void)invalidateAttachment:(ENRMInputImageAttachment *)attachment layout:(BOOL)layout
{
  NSRange range = [self rangeOfAttachment:attachment];
  if (range.location == NSNotFound) {
    return;
  }
  NSLayoutManager *layoutManager = _textView.layoutManager;
  if (layout) {
    [layoutManager invalidateLayoutForCharacterRange:range actualCharacterRange:NULL];
  }
  [layoutManager invalidateDisplayForCharacterRange:range];
}

- (void)configureAttachment:(ENRMInputImageAttachment *)attachment
{
  ENRMInputImageSource *source = _sources[attachment.url];
  attachment.style = _style;
  attachment.captionHidden = [_hiddenCaptions containsObject:attachment.alt];
  [attachment setCardTitle:source.cardTitle ?: @"" subtitle:source.cardSubtitle ?: @""];
    [attachment setSourceURI:source.uri ?: @"" label:source.label ?: @"" aspectRatio:source.aspectRatio];
  __weak ENRMImageCoordinator *weakSelf = self;
  attachment.onPictureChange = ^(ENRMInputImageAttachment *changed, BOOL sizeChanged) {
    [weakSelf attachment:changed didChangeSize:sizeChanged];
  };
  attachment.onLoadFailure = ^(ENRMInputImageAttachment *failed) { [weakSelf attachmentDidFailToLoad:failed]; };
  attachment.loadingEnabled = _loadingEnabled;
}

- (void)attachment:(ENRMInputImageAttachment *)attachment didChangeSize:(BOOL)sizeChanged
{
  [self invalidateAttachment:attachment layout:sizeChanged];
  if (sizeChanged && _onLayoutChange) {
    _onLayoutChange();
  }
}

- (void)attachmentDidFailToLoad:(ENRMInputImageAttachment *)attachment
{
  if (attachment.uri.length == 0 || [_reportedFailures containsObject:attachment.uri]) {
    return;
  }
  [_reportedFailures addObject:attachment.uri];
  if (_onImageError) {
    _onImageError(attachment.url);
  }
}

#pragma mark - Props

- (void)setLoadingEnabled:(BOOL)loadingEnabled
{
  if (_loadingEnabled == loadingEnabled) {
    return;
  }
  _loadingEnabled = loadingEnabled;
  [self enumerateAttachments:^(ENRMInputImageAttachment *attachment, NSRange range) {
    attachment.loadingEnabled = loadingEnabled;
  }];
}

- (void)setSources:(NSDictionary<NSString *, ENRMInputImageSource *> *)sources
{
  NSDictionary<NSString *, ENRMInputImageSource *> *previous = _sources;
  _sources = [sources copy] ?: @{};
  __block BOOL changed = NO;
  [self enumerateAttachments:^(ENRMInputImageAttachment *attachment, NSRange range) {
    ENRMInputImageSource *source = self->_sources[attachment.url];
    ENRMInputImageSource *old = previous[attachment.url];
    if (source == old || [source isEqualToSource:old]) {
      return;
    }
    [attachment setCardTitle:source.cardTitle ?: @"" subtitle:source.cardSubtitle ?: @""];
    [attachment setSourceURI:source.uri ?: @"" label:source.label ?: @"" aspectRatio:source.aspectRatio];
    [self->_textView.layoutManager invalidateLayoutForCharacterRange:range actualCharacterRange:NULL];
    [self->_textView.layoutManager invalidateDisplayForCharacterRange:range];
    changed = YES;
  }];
  if (changed && _onLayoutChange) {
    _onLayoutChange();
  }
}

- (void)setHiddenCaptions:(NSSet<NSString *> *)hiddenCaptions
{
  if ([hiddenCaptions isEqualToSet:_hiddenCaptions]) {
    return;
  }
  _hiddenCaptions = [hiddenCaptions copy] ?: [NSSet set];
  __block BOOL changed = NO;
  [self enumerateAttachments:^(ENRMInputImageAttachment *attachment, NSRange range) {
    BOOL hidden = [self->_hiddenCaptions containsObject:attachment.alt];
    if (hidden == attachment.captionHidden) {
      return;
    }
    attachment.captionHidden = hidden;
    [self->_textView.layoutManager invalidateLayoutForCharacterRange:range actualCharacterRange:NULL];
    [self->_textView.layoutManager invalidateDisplayForCharacterRange:range];
    changed = YES;
  }];
  if (changed && _onLayoutChange) {
    _onLayoutChange();
  }
}

- (void)setStyle:(ENRMInputImageStyle *)style
{
  if ([style isEqualToStyle:_style]) {
    return;
  }
  _style = style;
  __block BOOL changed = NO;
  [self enumerateAttachments:^(ENRMInputImageAttachment *attachment, NSRange range) {
    attachment.style = style;
    [self->_textView.layoutManager invalidateLayoutForCharacterRange:range actualCharacterRange:NULL];
    [self->_textView.layoutManager invalidateDisplayForCharacterRange:range];
    changed = YES;
  }];
  if (changed && _onLayoutChange) {
    _onLayoutChange();
  }
}

#pragma mark - Sync

- (void)syncAttachmentsWithBlocks:(NSArray<ENRMBlockRange *> *)blocks inScope:(NSRange)scope
{
  NSTextStorage *storage = _textView.textStorage;
  NSUInteger length = storage.length;
  NSUInteger scopeStart = MIN(scope.location, length);
  NSUInteger scopeEnd = MIN(NSMaxRange(scope), length);
  if (scopeEnd <= scopeStart) {
    return;
  }
  NSRange scopeRange = NSMakeRange(scopeStart, scopeEnd - scopeStart);
  NSString *text = storage.string;

  NSMutableDictionary<NSNumber *, ENRMBlockRange *> *images = [NSMutableDictionary dictionary];
  for (ENRMBlockRange *block in blocks) {
    NSUInteger location = block.range.location;
    if (block.isImage && location >= scopeStart && location < scopeEnd &&
        [text characterAtIndex:location] == kENRMImageCharacter) {
      images[@(location)] = block;
    }
  }
  if (images.count == 0) {
    // The common path: nothing to do unless an attachment is left in scope.
    __block BOOL any = NO;
    [storage enumerateAttribute:NSAttachmentAttributeName
                        inRange:scopeRange
                        options:NSAttributedStringEnumerationLongestEffectiveRangeNotRequired
                     usingBlock:^(id value, NSRange range, BOOL *stop) {
                       if (value != nil) {
                         any = YES;
                         *stop = YES;
                       }
                     }];
    if (!any) {
      return;
    }
  }

  [storage beginEditing];

  // Attachments only on image characters: typed text that inherited one, or a
  // character that is no longer an image, loses it.
  NSMutableArray<NSValue *> *stray = [NSMutableArray array];
  [storage enumerateAttribute:NSAttachmentAttributeName
                      inRange:scopeRange
                      options:0
                   usingBlock:^(id value, NSRange range, BOOL *stop) {
                     if (value == nil) {
                       return;
                     }
                     for (NSUInteger index = range.location; index < NSMaxRange(range); index++) {
                       if (images[@(index)] == nil) {
                         [stray addObject:[NSValue valueWithRange:NSMakeRange(index, 1)]];
                       }
                     }
                   }];
  for (NSValue *value in stray) {
    [storage removeAttribute:NSAttachmentAttributeName range:value.rangeValue];
  }

  NSMutableSet<ENRMInputImageAttachment *> *placed = [NSMutableSet set];
  for (NSNumber *key in images) {
    ENRMBlockRange *block = images[key];
    NSRange range = NSMakeRange(key.unsignedIntegerValue, 1);
    ENRMInputImageAttachment *existing = [self attachmentAtLocation:range.location];
    ENRMInputImageAttachment *attachment = existing;
    if (attachment == nil || ![attachment.url isEqualToString:block.imageURL] || [placed containsObject:attachment]) {
      attachment = [[ENRMInputImageAttachment alloc] initWithURL:block.imageURL alt:block.imageAlt ?: @"" style:_style];
      [self configureAttachment:attachment];
      [storage addAttribute:NSAttachmentAttributeName value:attachment range:range];
    } else if (![attachment.alt isEqualToString:block.imageAlt ?: @""]) {
      attachment.alt = block.imageAlt ?: @"";
      attachment.captionHidden = [_hiddenCaptions containsObject:attachment.alt];
      [storage edited:NSTextStorageEditedAttributes range:range changeInLength:0];
    }
    [placed addObject:attachment];
    if ([storage attribute:NSBaselineOffsetAttributeName atIndex:range.location effectiveRange:NULL] != nil) {
      [storage removeAttribute:NSBaselineOffsetAttributeName range:range];
    }
  }

  [storage endEditing];
}

#pragma mark - Selection

- (void)setSelectedImageLocation:(NSUInteger)location
{
  ENRMInputImageAttachment *attachment = location == NSNotFound ? nil : [self attachmentAtLocation:location];
  ENRMInputImageAttachment *previous = _selected;
  if (attachment == previous) {
    return;
  }
  if (previous != nil) {
    previous.selected = NO;
    [self invalidateAttachment:previous layout:NO];
  }
  _selected = attachment;
  if (attachment != nil) {
    attachment.selected = YES;
    [self invalidateAttachment:attachment layout:NO];
  }
}

#pragma mark - Accessibility

- (NSString *)spokenText:(NSString *)plainText
{
  if ([plainText rangeOfString:@"￼"].location == NSNotFound) {
    return plainText;
  }
  NSMutableString *spoken = [NSMutableString stringWithCapacity:plainText.length];
  for (NSUInteger index = 0; index < plainText.length; index++) {
    unichar character = [plainText characterAtIndex:index];
    if (character != kENRMImageCharacter) {
      [spoken appendFormat:@"%C", character];
      continue;
    }
    ENRMInputImageAttachment *attachment = [self attachmentAtLocation:index];
    NSString *description = attachment.spokenDescription;
    if (description.length > 0) {
      [spoken appendString:description];
    }
  }
  return spoken;
}

@end
