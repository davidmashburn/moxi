// Same file service as the window host, without creating an application.
#import <Foundation/Foundation.h>

int moxi_file_write_utf8_atomic(const char *path, const char *text) {
    NSError *error = nil;
    return [@(text) writeToFile:@(path) atomically:YES encoding:NSUTF8StringEncoding error:&error] ? 1 : 0;
}
