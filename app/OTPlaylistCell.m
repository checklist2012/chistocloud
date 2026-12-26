#import "OTCompat.h"
#import "OTPlaylistCell.h"
#import "OTTheme.h"
#import "OTFormat.h"
#import "OTLocalization.h"

@implementation OTPlaylistCell
@synthesize playlist = _playlist;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    self.textLabel.font = [UIFont boldSystemFontOfSize:15];
    self.detailTextLabel.font = [UIFont systemFontOfSize:12];
    self.textLabel.lineBreakMode = OTLineBreakTailTruncation;
    self.detailTextLabel.lineBreakMode = OTLineBreakTailTruncation;
    return self;
}
- (void)dealloc {
    [_playlist release];
    [super dealloc];
}
+ (CGFloat)height { return OTIsPad() ? 64.0f : 58.0f; }

- (void)configureWithPlaylist:(OTPlaylist *)playlist {
    self.playlist = playlist;
    self.textLabel.text = playlist.title ?: @"";
    self.textLabel.textColor = OTColorText();
    self.detailTextLabel.textColor = OTColorTextSecondary();
    NSString *stats;
    if (playlist.localPlaylist)
        stats = [NSString stringWithFormat:OTL(@"%lu of %ld offline"),
                 (unsigned long)playlist.tracks.count, (long)playlist.trackCount];
    else if ([playlist.urn hasPrefix:@"soundcloud:system-playlists:"]) stats = OTL(@"Stations");
    else stats = [NSString stringWithFormat:OTL(@"%@ tracks  ·  %@"),
                  OTFormatCount(playlist.trackCount), OTFormatDuration(playlist.duration)];
    NSString *artist = playlist.user.username;
    self.detailTextLabel.text = artist.length ? [NSString stringWithFormat:@"%@  ·  %@", artist, stats] : stats;
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.playlist = nil;
    self.textLabel.text = nil;
    self.detailTextLabel.text = nil;
}
@end
