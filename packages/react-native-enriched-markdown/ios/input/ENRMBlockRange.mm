#import "ENRMBlockRange.h"

@implementation ENRMBlockRange

+ (instancetype)rangeWithType:(ENRMInputBlockType)type range:(NSRange)range
{
  return [self rangeWithType:type range:range level:0];
}

+ (instancetype)rangeWithType:(ENRMInputBlockType)type range:(NSRange)range level:(NSInteger)level
{
  ENRMBlockRange *blockRange = [[ENRMBlockRange alloc] init];
  blockRange.type = type;
  blockRange.range = range;
  blockRange.level = level;
  blockRange.ordinal = 1;
  return blockRange;
}

+ (instancetype)imageRangeAtLocation:(NSUInteger)location url:(NSString *)url alt:(NSString *)alt
{
  ENRMBlockRange *blockRange = [self rangeWithType:ENRMInputBlockTypeImage range:NSMakeRange(location, 1) level:0];
  blockRange.imageURL = url;
  blockRange.imageAlt = alt ?: @"";
  return blockRange;
}

- (id)copyWithZone:(NSZone *)zone
{
  ENRMBlockRange *copy = [[ENRMBlockRange allocWithZone:zone] init];
  copy.type = _type;
  copy.range = _range;
  copy.level = _level;
  copy.ordinal = _ordinal;
  copy.imageURL = _imageURL;
  copy.imageAlt = _imageAlt;
  return copy;
}

- (instancetype)copyShiftedBy:(NSInteger)offset
{
  ENRMBlockRange *copy = [self copy];
  NSInteger location = (NSInteger)_range.location + offset;
  copy.range = NSMakeRange((NSUInteger)MAX(location, (NSInteger)0), _range.length);
  return copy;
}

- (BOOL)isImage
{
  return _type == ENRMInputBlockTypeImage && _imageURL != nil;
}

@end
